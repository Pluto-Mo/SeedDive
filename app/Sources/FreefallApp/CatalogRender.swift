import AppKit
import FreefallClient
import FreefallCore
import SwiftUI

/// Offline visual regression fixtures. Rasterize only our NSHostingView.
/// No CGWindow capture, session, account checks, hotkeys, input or real tasks.
@MainActor
enum CatalogRender {
    static func run(to path: String) -> Bool {
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        let suite = "com.starixs.SeedDive.catalog.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return false }
        defer { defaults.removePersistentDomain(forName: suite) }
        KeychainStore.service = suite
        defaults.set(Doubao.name, forKey: "provider")
        defaults.set(Doubao.model, forKey: "model")
        AppState.memoryDirectory = directory.appendingPathComponent("sample-memory")
        Shots.isolateSettings(store: defaults)
        NSApp.setActivationPolicy(.prohibited)
        let state = AppState.shared
        state.quietSessions = true
        state.readPermissions = { .init(screenRecording: true, accessibility: false, microphone: .notAsked) }
        state.recordReadiness = { _ in }
        state.keyIsSaved = { _ in false }
        state.chatgptSignIn = .missing
        state.agentAccounts = OnboardingRender.accounts([])
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for dark in [false, true] {
                let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                NSApp.appearance = appearance
                func save<V: View>(_ name: String, _ view: V) throws {
                    let file = directory.appendingPathComponent(name + (dark ? "-dark.png" : "-light.png"))
                    try render(view.environment(\.onboardingStatic, true)
                               .environment(\.colorScheme, dark ? .dark : .light), appearance: appearance, to: file)
                }
                OnboardingRender.reset(state)
                state.status = .connected
                state.label = .idle
                state.tasks = []
                state.answer = nil
                state.answerIsProblem = false
                state.brainNote = nil
                state.arkFrameReady = true
                state.draft = ""
                state.consent = Disclosure.Consent(accepted: Set(state.recipients(includeLive: false)))
                for pane in SettingsView.Pane.allCases {
                    state.settingsPane = pane
                    try save("settings-" + pane.rawValue.lowercased(), SettingsView(state: state))
                }
                try save("history-empty", HistoryView(state: state))
                try save("sharing", DisclosureView(state: state))
                state.keyIsSaved = { $0 == Doubao.key }
                try save("command", ArkBar(state: state, hide: {}, settings: {}))
                try save("ready", PopoverView(state: state))
                state.captureMode = .app
                state.privateApp = "Safari"
                state.draft = tr("帮我找到上次会议的纪要", "Find the notes from our last meeting")
                state.mode = .guide
                try save("command-guide", ArkBar(state: state, hide: {}, settings: {}))
                state.arkFrameReady = false
                state.status = .unreachable(tr("本机服务没有响应，请检查连接。", "The local service is unavailable. Check the connection."))
                state.brainNote = tr("连接已断开。恢复后可继续输入。", "The connection dropped. Reconnect to continue.")
                try save("command-offline", ArkBar(state: state, hide: {}, settings: {}))
                try save("offline", PopoverView(state: state))
                state.brainNote = nil
                state.draft = ""
                state.arkFrameReady = true
                state.status = .connected
                state.live = true
                state.liveReady = true
                state.micBars = 4
                state.label = .listening
                try save("command-live", ArkBar(state: state, hide: {}, settings: {}))
                state.live = false
                state.liveReady = false
                state.micBars = nil
                state.label = .idle
                state.mode = .background
                state.answer = tr("找到了两份会议纪要。最新一份是周五的产品设计评审，另一份是周三的项目例会。", "I found two sets of meeting notes. The latest is Friday’s design review, followed by Wednesday’s project sync.")
                try save("reply", PopoverView(state: state))
                state.answer = nil
                state.privateApp = ""
                state.captureMode = .screen
                _ = Shots.sample()
                state.arkFrameReady = true
                try save("history", HistoryView(state: state))
                try save("activity", PopoverView(state: state))
                try save("compact", PopoverView(state: state, maximumHeight: 466))
                let prompt = tr("将「设计评审纪要」发送给林小满？", "Send the design review notes to Lin?")
                try save("approve", DecisionBar(summary: prompt, remaining: 3, total: 5, onApprove: { _ in }, onCancel: {}).padding(18))
                try save("approval-long", DecisionBar(summary: String(repeating: prompt + " ", count: 4), remaining: 2, total: 5, hovering: true,
                                                      onApprove: { _ in }, onCancel: {}).padding(18))
                try save("pointer", PointerStates())
                let heading = tr("## 导出检索结果", "## Export your search results")
                let lines = (1...14).map { i in
                    tr("\(i). 核对第 \(i) 条记录的标题和来源，确认后再导出。", "\(i). Review the title and source of result \(i) before exporting.")
                }
                try save("long-answer", DrawShots.answer(([heading] + lines).joined(separator: "\n")))
                try save("approval-hidden", DrawShots.decision(CGPoint(x: 628, y: 245), hidden: true))
                try save("approval-left", DrawShots.decision(CGPoint(x: 0, y: 0), hidden: false))
                try save("stage", DemoStageView(card: DemoCard()).frame(width: 600, height: 360))
            }
        } catch {
            print("Could not render the view catalog. \(error)")
            return false
        }
        return true
    }

    static func render<V: View>(_ view: V, appearance: NSAppearance?, to file: URL) throws {
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        guard size.width >= 1, size.height >= 1, size.width <= 2048, size.height <= 3000 else { throw CocoaError(.fileWriteUnknown) }
        let rect = NSRect(x: -20_000, y: -20_000, width: ceil(size.width), height: ceil(size.height))
        let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = appearance
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.contentView = host
        window.setFrameOrigin(rect.origin)
        window.orderFrontRegardless()
        defer { window.orderOut(nil); window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        // Let standard text fields, pickers and scroll views complete layout.
        RunLoop.main.run(until: Date().addingTimeInterval(0.065))
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw CocoaError(.fileWriteUnknown) }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: file, options: .atomic)
        print("\(file.lastPathComponent) \(rep.pixelsWide) × \(rep.pixelsHigh)")
    }
}

private struct PointerStates: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 25) {
            ForEach([0, 4], id: \.self) { start in
                HStack(spacing: 18) {
                    ForEach(Array(BuddyState.allCases.dropFirst(start).prefix(4)), id: \.self) { state in
                        VStack(spacing: 10) {
                            GuidePointer(state: state, micLevel: 0.7, time: 0.4)
                            ActivityBadge(state: state, text: state.localizedWord, time: 0.5, onStop: {})
                        }.frame(width: 167)
                    }
                }
            }
        }.padding(28).background(P.surfaceSunken)
    }
}
