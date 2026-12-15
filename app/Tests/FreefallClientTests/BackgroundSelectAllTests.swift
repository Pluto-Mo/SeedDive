import ApplicationServices
import Foundation
import Testing
@testable import FreefallClient
@testable import FreefallCore

/// No app, desktop, or real input. The fake field implements replacement at
/// the selection and insertion at the caret, including UTF-16 range offsets.
@Suite struct BackgroundSelectAllTests {
    final class Field {
        var value = "海棠"
        var range = NSRange(location: 2, length: 0)
        var focused = true
        var writes: [String] = []
        var reads = 0

        func field() -> Executor.AXTextField {
            var field = Executor.AXTextField(readValue: { self.reads += 1; return self.value }, isSettable: { _ in true },
                set: { attribute, text in
                    self.writes.append(attribute)
                    self.value = attribute == kAXValueAttribute ? text :
                        (self.value as NSString).replacingCharacters(in: self.range, with: text)
                    self.range = NSRange(location: self.value.utf16.count, length: 0)
                    return true
                })
            field.readRange = { self.range }
            field.setRange = { self.range = $0; return true }
            return field
        }
    }

    /// Stub open so the public type command can route to the fake pid.
    func executor() -> Executor {
        let ex = Executor(mode: .background, poster: RecordingPoster())
        ex.resolveOpen = { _ in .app(path: "/tmp/FixtureApp.app") }
        ex.performOpen = { _, _ in nil }
        ex.runningPID = { _ in 42 }
        _ = ex.execute(.open(target: "FixtureApp"), mapping: nil)
        ex.axTypeSettleTimeout = 0
        return ex
    }

    @Test func fullSelectionPrefersOneValueWriteWhenSelectedTextIsIgnored() {
        for canWriteValue in [true, false] {
            let ex = executor(), input = Field()
            var field = input.field()
            field.isSettable = { canWriteValue || $0 != kAXValueAttribute }
            let write = field.set
            field.set = { attr, text in
                if canWriteValue && attr == kAXSelectedTextAttribute {
                    input.writes.append(attr)
                    return true  // simulated WebKit no-op
                }
                return write(attr, text)
            }
            _ = ex.selectAll(field: field, pid: 42, planned: []) { _ in true }
            #expect(ex.execute(.type(text: "新月🍎"), mapping: nil).ok)
            #expect(input.value == "新月🍎")
            #expect(input.writes == [canWriteValue ? kAXValueAttribute : kAXSelectedTextAttribute])
        }
    }

    @Test func onlyAnExactSelectAllWithoutHeldInputMatches() {
        var held = HeldState()
        #expect(Executor.isSelectAll(["cmd", "a"], held: held))
        #expect(Executor.isSelectAll(["rightcmd", "a"], held: held))
        for keys in [["cmd", "c"], ["cmd", "shift", "a"], ["a"], ["control", "a"]] {
            #expect(!Executor.isSelectAll(keys, held: held))
        }
        held.keys = ["shift"]
        #expect(!Executor.isSelectAll(["cmd", "a"], held: held))
    }

    @Test func typeReplacesTheWholeUTF16RangeEvenWhenTheValueIsUnchanged() {
        let ex = executor(), input = Field()
        input.value = "海棠🍎"
        for text in ["新月", "新月"] {
            let selected = ex.selectAll(field: input.field(), pid: 42, planned: []) { _ in input.focused }
            #expect(selected.ok && selected.via == "ax-select-all")
            #expect(input.range == NSRange(location: 0, length: input.value.utf16.count))
            let out = ex.execute(.type(text: text), mapping: nil)
            #expect(out.ok && out.via == "ax-value")
            #expect(input.value == text && ex.selectedAll == nil)
        }
        #expect(input.writes == [kAXValueAttribute, kAXValueAttribute])
        #expect(ex.postedCount == 0)
    }

    @Test func selectedElementUsesTheWholeValueWhenSelectedTextIsUnsupported() throws {
        let ex = executor(), input = Field()
        var field = input.field()
        field.isSettable = { $0 != kAXSelectedTextAttribute }
        // An opaque handle only. No attributes or actions are requested.
        let handle = AXNode.application(pid: ProcessInfo.processInfo.processIdentifier)
        _ = ex.selectAll(field: field, pid: 42, planned: []) { node in
            node.map { CFEqual($0.element, handle.element) } ?? true
        }
        let selection = try #require(ex.selectedAll)
        let out = ex.replaceSelection(selection, text: "新月", pid: 42, requested: handle, planned: [])
        #expect(out.ok && out.via == "ax-value")
        #expect(input.writes == [kAXValueAttribute] && input.value == "新月")
    }

    @Test func refusesChangedProcessFocusValueOrRangeWithoutSendingKeys() {
        for change in ["pid", "focus", "value", "range"] {
            let ex = executor(), input = Field()
            let pid: pid_t = change == "pid" ? 41 : 42
            _ = ex.selectAll(field: input.field(), pid: pid, planned: []) { _ in input.focused }
            if change == "focus" { input.focused = false }
            if change == "value" { input.value = "海风" }  // same length
            if change == "range" { input.range = NSRange(location: 2, length: 0) }
            let out = ex.execute(.type(text: "新月"), mapping: nil)
            #expect(!out.ok && out.error == "stale_target")
            #expect(ex.selectedAll == nil && input.writes.isEmpty && ex.postedCount == 0)
        }
    }

    @Test func anotherElementAndChangedUTF16LengthInvalidateSelection() throws {
        let ex = executor(), input = Field()
        let handle = AXNode.application(pid: ProcessInfo.processInfo.processIdentifier)
        _ = ex.selectAll(field: input.field(), pid: 42, planned: []) { $0 == nil }
        let selection = try #require(ex.selectedAll)
        let out = ex.replaceSelection(selection, text: "新月", pid: 42, requested: handle, planned: [])
        #expect(!out.ok && out.error == "stale_target" && input.writes.isEmpty)
        input.value = "é"
        _ = ex.selectAll(field: input.field(), pid: 42, planned: []) { _ in true }
        input.value = "e\u{301}"  // Swift strings compare equal but the AX range has changed.
        #expect(ex.execute(.type(text: "新月"), mapping: nil).error == "stale_target")
        #expect(input.writes.isEmpty && ex.postedCount == 0)
    }

    @Test func refusesIgnoredSelectionAndDoesNotRetryAnUnverifiedWrite() {
        let ex = executor(), input = Field()
        var field = input.field()
        field.setRange = { _ in true }  // reports success but leaves the caret in place
        #expect(ex.selectAll(field: field, pid: 42, planned: []) { _ in true }.error == "selection_unverified")
        #expect(ex.selectedAll == nil)
        field = input.field()
        field.set = { attribute, text in input.writes.append(attribute); input.value += text; return true }
        _ = ex.selectAll(field: field, pid: 42, planned: []) { _ in true }
        let out = ex.execute(.type(text: "新月"), mapping: nil)
        #expect(!out.ok && out.error == "replacement_unverified")
        #expect(input.writes.count == 1 && ex.postedCount == 0)
    }

    @Test func stopClearsSelectionAndSecureFieldsAreNeverRead() {
        let ex = executor(), input = Field()
        _ = ex.selectAll(field: input.field(), pid: 42, planned: []) { _ in true }
        ex.releaseAll()
        #expect(ex.selectedAll == nil)
        let password = Field()
        var secure = password.field()
        secure.isSecure = true
        #expect(!ex.selectAll(field: secure, pid: 42, planned: []) { _ in true }.ok)
        #expect(ex.axType("example", field: secure, planned: [])?.ok == true)
        #expect(password.reads == 0 && ex.selectedAll == nil)
    }
}
