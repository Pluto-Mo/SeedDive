import AppKit
import FreefallClient
import FreefallCore
import SwiftUI
import Testing
@testable import FreefallApp

// MARK: - Contrast (WCAG 2.1 AA)

@Test func onboardingTextMeetsAAContrastInLightAndDark() {
    #expect(abs(SetupTheme.contrast(0x000000, 0xFFFFFF) - 21) < 0.01)
    for p in SetupTheme.textPairs {
        let light = SetupTheme.contrast(p.text.light, p.on.light)
        let dark = SetupTheme.contrast(p.text.dark, p.on.dark)
        #expect(light >= 4.5, "\(p.name), light: \(light)")
        #expect(dark >= 4.5, "\(p.name), dark: \(dark)")
    }
}

@Test func heroTextAndControlsStandOut() {
    // The welcome's words sit on the sky; every stop of it passes AA.
    for stop in SetupTheme.skyLight { #expect(SetupTheme.contrast(SetupTheme.heroInkHex.light, stop) >= 4.5) }
    for stop in SetupTheme.skyDark { #expect(SetupTheme.contrast(SetupTheme.heroInkHex.dark, stop) >= 4.5) }
    // Buttons and selected borders against the page: 3:1 for non-text (WCAG 1.4.11).
    #expect(SetupTheme.contrast(SetupTheme.actionHex.light, SetupTheme.surfaceHex.light) >= 3)
    #expect(SetupTheme.contrast(SetupTheme.actionHex.dark, SetupTheme.surfaceHex.dark) >= 3)
    #expect(SetupTheme.contrast(SetupTheme.okHex.light, SetupTheme.cardHex.light) >= 3)
    #expect(SetupTheme.contrast(SetupTheme.okHex.dark, SetupTheme.cardHex.dark) >= 3)
}

// MARK: - VoiceOver labels on every screen
//
// SwiftUI builds its AppKit accessibility tree only for a connected
// accessibility client, so a test process sees an empty tree. Instead every
// onboarding control sets its label and hint through `obControl` (and every
// heading or status through `obLabel`), which records what it set while the
// real view body runs. Each screen is rendered once and the record checked.

@MainActor
func onboardingState() -> AppState {
    KeychainStore.service = "com.starixs.SeedDive.onboarding-tests"  // never the real keys
    let suite = "com.starixs.SeedDive.onboarding-tests"
    let store = UserDefaults(suiteName: suite)!  // never the real settings
    store.removePersistentDomain(forName: suite)
    let s = AppState(store: store)
    s.keyIsSaved = { _ in false }
    s.chatgptSignIn = .chatgpt  // no `codex` process in tests
    s.agentAccounts = [.codex: .signedIn, .claude: .missing, .antigravity: .missing]  // no CLI runs in tests
    s.speechModel = ""
    s.provider = "OpenAI"
    s.model = "gpt-6-luna"
    s.captureMode = .screen
    s.voiceOn = true
    s.consent = Disclosure.Consent(accepted: Set(s.recipients(includeLive: false)))
    return s
}

/// Renders one screen and returns what it gave VoiceOver. Yields the main
/// actor first, so tests in other suites waiting on the main queue keep running.
@MainActor
func spoken(_ step: OnboardingStep, _ state: AppState) async -> [OBAccessibilityLog.Entry] {
    try? await Task.sleep(nanoseconds: 2_000_000)
    _ = NSApplication.shared
    OBAccessibilityLog.entries = []
    OBAccessibilityLog.recording = true
    defer { OBAccessibilityLog.recording = false }
    var install = SpeechInstall()  // no brain is asked in tests
    for m in LocalSpeechModel.all { install.status(line: "\(m.id) missing") }
    let r = ImageRenderer(content: OnboardingView(state: state, flow: .walked(to: step), previewGrants: [true, false, false],
                                                  speechPreview: install)
        .environment(\.onboardingStatic, true))
    r.scale = 0.25  // only the view bodies matter here, not the pixels
    let image = r.cgImage
    #expect(image != nil, "\(step.name): did not render")
    return OBAccessibilityLog.entries
}

/// What each screen must give VoiceOver, controls and text.
let expectedLabels: [OnboardingStep: [String]] = SeedLanguage.chinese ? [
    .agent: ["第 1 步，共 3 步，模型与共享", "选择你的模型", "先试一次向下滚动", "本机账号", "使用 ChatGPT", "重新检测",
             "其他模型", "使用离线体验模型", "跳过", "继续"],
    .share: ["第 1 步，共 3 步，模型与共享，共享范围", "选择共享范围", "SeedDive 会把所选画面",
             "共享: 整个屏幕", "共享: 仅一个应用", "返回", "我已了解"],
    .permissions: ["第 2 步，共 3 步，系统权限", "按需开启系统权限", "辅助功能，已授权", "屏幕录制，未授权",
                   "麦克风，未授权", "返回", "继续"],
    .voice: ["第 3 步，共 3 步，语音偏好", "选一种说话方式", "说话。", "语音转文字", "下载 Parakeet v3",
             "云端转写", "朗读回复", "朗读方式: 本机系统语音", "朗读方式: OpenAI", "试听", "跳过", "继续"],
    .practice: ["可选择练习", "试试第一条指令", "开始演示", "练习，", "在我的屏幕上预演", "操作模式: 后台",
                "操作模式: 只做指导", "连按两次退出键，停止所有操作", "需先确认", "从任意应用打开指令面板",
                "登录时启动 SeedDive", "记住最近的任务", "返回", "完成设置"],
] : [
    .agent: ["Step 1 of 3: Agent", "Pick your agent", "See it work first: try scroll down", "Signed in on this Mac", "Use ChatGPT", "Check again",
             "Configure manually", "Just looking? Use the Demo model", "Skip", "Continue"],
    .share: ["Step 1 of 3: Agent, what is sent", "What is sent, and to whom", "SeedDive sends your screen",
             "Share: Whole screen", "Share: Private mode: one app", "Back", "I understand"],
    .permissions: ["Step 2 of 3: Permissions", "Let SeedDive see, hear and act", "Accessibility: ", "Screen Recording: ",
                   "Microphone: ", "Back", "Continue"],
    .voice: ["Step 3 of 3: Voice", "Talk to it", "to talk, in any app", "Speech to text", "Download Parakeet v3",
             "Cloud speech to text", "Also speak replies", "Reply voice: On this Mac", "Reply voice: OpenAI",
             "Play a test reply", "Skip", "Continue"],
    .practice: ["Practice, optional", "Try it safely", "Show me", "Practice: ", "on your screen", "Mode: Background",
                "Mode: Guide", "Press Escape twice to stop everything", "asks first", "to open SeedDive from any app",
                "Open SeedDive at login", "Remember my recent tasks", "Back", "Done"],
]

@MainActor
@Test func doubaoIsAvailableDuringManualSetup() async {
    let state = onboardingState()
    state.provider = "Doubao"
    state.model = BrainLaunch.provider(named: state.provider).defaultModel
    state.keyIsSaved = { $0 == "ARK_API_KEY" }
    let entries = await spoken(.agent, state)
    #expect(entries.contains { $0.control && $0.label == tr("模型服务商，豆包", "Provider: Doubao") })
    #expect(entries.contains { $0.control && $0.label == tr("管理方舟密钥", "Manage Ark keys") })
    #expect(ArkKeyHelp.destination.scheme == "https")
    #expect(ArkKeyHelp.destination.host == "ark.volcengine.com")
    #expect(ArkKeyHelp.destination.query == nil)
    #expect(state.recipients(includeLive: false) == ["Volcengine Ark (Doubao)"])
}

@MainActor
@Test func everyOnboardingScreenGivesVoiceOverLabelsAndHints() async {
    let state = onboardingState()
    for step in OnboardingStep.allCases {
        let entries = await spoken(step, state)
        let labels = entries.map(\.label)
        #expect(entries.contains { $0.control }, "\(step.name): no controls")
        for want in expectedLabels[step] ?? [] {
            #expect(labels.contains { $0.contains(want) }, "\(step.name): nothing labelled \"\(want)\"")
        }
        for e in entries {
            #expect(!e.label.isEmpty, "\(step.name): an element with no label")
            if e.control { #expect(!(e.hint ?? "").isEmpty, "\(step.name): \"\(e.label)\" has no hint") }
        }
    }
}

@MainActor
@Test func skipIsNeverOfferedOnTheDisclosureOrPermissions() async {
    let state = onboardingState()
    for step in OnboardingStep.allCases {
        let offersSkip = await spoken(step, state).contains { $0.control && $0.label == tr("跳过", "Skip") }
        #expect(offersSkip == OnboardingFlow.walked(to: step).canSkip, "\(step.name)")
        if step == .share || step == .permissions { #expect(!offersSkip, "\(step.name) offers Skip") }
    }
}

@MainActor
@Test func theDisclosureShownIsTheDisclosureTextWordForWord() async {
    let state = onboardingState()
    let entries = await spoken(.share, state)
    #expect(entries.contains { $0.label == state.disclosureText })
}

@MainActor
@Test func theAgentPageOffersSignedInAccountsBeforeManualSetup() async {
    let state = onboardingState()
    var labels = await spoken(.agent, state).map(\.label)
    #expect(labels.contains(tr("使用 ChatGPT", "Use ChatGPT")) && labels.contains(tr("其他模型", "Configure manually")))
    // Folded while an account is signed in and no key is saved: no key field yet.
    #expect(!labels.contains(tr("OpenAI API 密钥", "OpenAI API key")))
    // Nothing signed in: the manual setup is open, with the checked key field.
    state.agentAccounts = [.codex: .signedOut, .claude: .missing, .antigravity: .timedOut]
    labels = await spoken(.agent, state).map(\.label)
    #expect(!labels.contains(tr("使用 ChatGPT", "Use ChatGPT")))
    #expect(labels.contains(tr("未找到已登录账号", "No signed-in agent found on this Mac. Set one up below.")))
    #expect(labels.contains(tr("OpenAI API 密钥", "OpenAI API key")) && labels.contains(tr("验证并保存密钥", "Check and save key")))
    // A Claude sign-in leads to an Anthropic key, never to the Claude plan.
    state.agentAccounts = [.codex: .missing, .claude: .signedIn, .antigravity: .missing]
    labels = await spoken(.agent, state).map(\.label)
    #expect(labels.contains(tr("配置 Anthropic", "Add Anthropic key")))
    #expect(!labels.contains { $0.hasPrefix(tr("使用 Claude", "Use Claude")) })
}
