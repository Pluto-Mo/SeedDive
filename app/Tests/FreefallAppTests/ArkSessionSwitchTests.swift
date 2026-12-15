import Foundation
import FreefallCore
import Testing
@testable import FreefallApp

@Suite struct ArkSessionSwitchTests {
    @Test func switchingRevokesUnsentCommandsAndPreviousCallbacks() {
        var pending = AppSessionRequests()
        #expect(!pending.started)
        let previous = pending.begin()
        pending.text.append("在旧应用中搜索")
        #expect(pending.take(ready: false).isEmpty)
        pending.revoke()
        #expect(pending.attempt != previous)
        #expect(pending.started)
        #expect(pending.text.isEmpty)
        let next = pending.begin()
        #expect(previous != next)
        #expect(pending.take(ready: true).isEmpty)
        pending.text.append("查看新应用")
        #expect(pending.take(ready: true) == ["查看新应用"])
        #expect(pending.take(ready: true).isEmpty)
    }

    @Test func waitsForFirstFrameBeforeRecording() {
        for status in [ConnectionStatus.off, .connecting, .unreachable("offline")] {
            #expect(!ArkAccess.microphoneReady(status: status, sessionStarted: true, needsFrame: true, frameReady: true))
        }
        #expect(!ArkAccess.microphoneReady(status: .connected, sessionStarted: false, needsFrame: true, frameReady: true))
        #expect(!ArkAccess.microphoneReady(status: .connected, sessionStarted: true, needsFrame: true, frameReady: false))
        #expect(ArkAccess.microphoneReady(status: .connected, sessionStarted: true, needsFrame: true, frameReady: true))
        #expect(ArkAccess.microphoneReady(status: .connected, sessionStarted: true, needsFrame: false, frameReady: false))
    }

    @Test func privateModeNeverAssumesScreen() {
        #expect(ArkAccess.needsTarget(.app, app: nil))
        #expect(ArkAccess.needsTarget(.app, app: "  "))
        #expect(!ArkAccess.needsTarget(.app, app: "FixtureApp"))
        #expect(!ArkAccess.needsTarget(.screen, app: nil))
    }

    @Test func discardedVoiceLeavesNoPermanentProgressText() {
        #expect(ArkSpeechCaption.afterListeningResumes(ArkSpeechCaption.listening).isEmpty)
        #expect(ArkSpeechCaption.afterListeningResumes(ArkSpeechCaption.recognizing).isEmpty)
        for result in ["已打开第二项", "单次语音过长，请分成短句重说。"] {
            #expect(ArkSpeechCaption.afterListeningResumes(result) == result)
        }
    }

    @Test func delayedStartupCanExpireOnlyTheOriginalUnsentRequest() {
        var requests = AppSessionRequests()
        requests.text.append("点击搜索")
        let id = requests.pendingID
        _ = requests.begin()
        #expect(requests.stillPending(id))
        #expect(requests.take(ready: false).isEmpty)
        #expect(requests.stillPending(id))
        requests.revoke()
        #expect(!requests.stillPending(id))
        requests.text.append("点击搜索")
        let next = requests.pendingID
        #expect(next != id && !requests.stillPending(id))
        #expect(requests.take(ready: true) == ["点击搜索"])
        #expect(!requests.stillPending(next))
    }

    @Test func onlyRetiresUnfinishedRecordsFromTheOldSession() {
        let now = Date(timeIntervalSince1970: 500)
        var items: [TaskRecord] = []
        for (i, pair) in [("s1", "active"), ("s1", "queued"), ("s1", "done"), ("s10", "active")].enumerated() {
            items.append(TaskRecord(id: String(i), run: TaskBook.run(session: pair.0, task: String(i)),
                                    title: "Test", state: pair.1, started: now, mode: "dry-run"))
        }
        #expect(!TaskBook.retire(session: nil, in: &items, now: now))
        #expect(TaskBook.retire(session: "s1", in: &items, now: now))
        #expect(items.map(\.state) == ["stopped", "stopped", "done", "active"])
        #expect(items[0].ended == now)
        #expect(items[1].ended == now)
        #expect(items[3].ended == nil)
        #expect(!TaskBook.retire(session: "s1", in: &items, now: now))
    }

    @Test func fourExplicitModesPreserveDriveConsent() {
        #expect(InputMode.allCases.map(\.arkTitle) == ["预演", "后台", "前台", "指导"])
        for mode in InputMode.allCases {
            #expect(!mode.arkHint.isEmpty)
            #expect(BrainLaunch.effectiveMode(requested: mode, provider: Doubao.name, driveConsent: true) == mode)
            let guarded = BrainLaunch.effectiveMode(requested: mode, provider: Doubao.name, driveConsent: false)
            #expect(guarded == (mode == .drive ? .background : mode))
        }
    }
}
