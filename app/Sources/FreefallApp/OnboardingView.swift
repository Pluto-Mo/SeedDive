import AppKit
import FreefallClient
import FreefallCore
import SwiftUI

/// First run: three steps (Agent, Permissions, Voice), then an optional
/// practice run. FreefallCore `OnboardingFlow` holds the order and the gates.
/// 852 x 640, hidden title bar. The agent page and the voice page live in
/// OnboardingAgentStep.swift and OnboardingVoiceStep.swift.
///
/// Gates kept from before: nothing is captured or sent before the disclosure
/// is accepted for everyone who would receive data (`AppState.connect()`
/// still refuses on its own), Skip never passes the disclosure or the
/// permissions page, and the only thing that can send (a dry run on your own
/// screen) needs the consent at that moment. A first run that is closed or
/// relaunched resumes on the page it left (`OnboardingFlow.resume`).
struct OnboardingView: View {
    @ObservedObject var state: AppState
    @StateObject var perms = PermissionsModel()
    @StateObject var mic = MicrophonePermission()
    @StateObject var speech: SpeechModels
    @ViewState var flow: OnboardingFlow
    @ViewState var keyDraft = KeychainDraft()
    @ViewState var keyCheck: KeyCheckPhase = .idle
    @ViewState var manualOpen: Bool?
    @ViewState var apps: [String] = []
    @ViewState var guide: GuidePhase
    @ViewState var guideTask: Task<Void, Never>?
    @ViewState var launchAtLogin = false
    @ViewState var launchNote: String?
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.colorScheme) var scheme
    @Environment(\.onboardingStatic) var isStatic
    @ScaledMetric(relativeTo: .largeTitle) var titleSize: CGFloat = 28
    @ScaledMetric(relativeTo: .title3) var subtitleSize: CGFloat = 15
    /// Screenshots only: Accessibility, Screen Recording, Microphone as shown.
    var previewGrants: [Bool]?
    var finish: () -> Void

    static let size = CGSize(width: 852, height: 640)
    /// The practice stage's height (PracticeScene coordinates).
    static let practiceHeight: CGFloat = 168

    init(state: AppState, flow: OnboardingFlow = OnboardingFlow(), guide: GuidePhase = .idle,
         previewGrants: [Bool]? = nil, speechPreview: SpeechInstall? = nil, keyCheck: KeyCheckPhase = .idle,
         manualOpen: Bool? = nil, finish: @escaping () -> Void = {}) {
        self.state = state
        _flow = State(initialValue: flow)
        _guide = State(initialValue: guide)
        _speech = StateObject(wrappedValue: SpeechModels(preview: speechPreview))
        _keyCheck = State(initialValue: keyCheck)
        _manualOpen = State(initialValue: manualOpen)
        self.previewGrants = previewGrants
        self.finish = finish
    }

    var facts: OnboardingFlow.Facts {
        OnboardingFlow.Facts(consentCovered: state.disclosureAccepted, permissionsGranted: grantedCount == 3)
    }

    var body: some View {
        ZStack {
            P.surface
            stepPage
                .id(flow.step)
                .transition(pageTransition)
        }
        .frame(width: Self.size.width)
        .frame(minHeight: Self.size.height, maxHeight: isStatic ? nil : Self.size.height)
        .ignoresSafeArea()
        .tint(P.accent)
        .onAppear {
            guard !isStatic else { return }
            perms.poll()
            mic.refresh()
            apps = SettingsView.appChoices(state.privateApp)
            launchAtLogin = state.loginItem.isOn
            launchNote = state.loginItem.note
            if !isStatic { remember(flow.step) }
        }
        .onDisappear {
            perms.stopPolling()
            guideTask?.cancel()
            state.testVoice?.stop()
        }
        .onChange(of: flow.step) { _, step in if !isStatic { remember(step) } }
        // Back from System Settings: pick up a switch turned on there.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard !isStatic else { return }
            mic.refresh()
            perms.refresh()
        }
    }

    /// A first run resumes here after a relaunch (Run onboarding again starts over).
    func remember(_ step: OnboardingStep) {
        if !state.onboarded { state.onboardingResumeStep = step.key }
    }

    var pageTransition: AnyTransition {
        reduceMotion ? .identity : .opacity
    }

    var pageAnimation: Animation {
        reduceMotion ? .linear(duration: 0) : .easeInOut(duration: 0.22)
    }

    // MARK: - Moves

    func move(_ change: (inout OnboardingFlow) -> Bool) {
        var f = flow
        guard change(&f) else { return }
        if f.finished { complete(); return }
        withAnimation(pageAnimation) { flow = f }
    }

    func primary() {
        if flow.step == .share { state.acceptDisclosure() }
        move { $0.next(facts) }
    }

    func complete() {
        guideTask?.cancel()
        state.testVoice?.stop()
        state.onboarded = true
        state.onboardingResumeStep = nil
        finish()
    }

    var primaryTitle: String {
        switch flow.step {
        case .share: return tr("我已了解", "I understand")
        case .practice: return tr("完成设置", "Done")
        default: return tr("继续", "Continue")
        }
    }

    var primaryEnabled: Bool {
        switch flow.step {
        case .share: return !(state.captureMode == .app && state.sharedApp == nil)
        case .practice: return flow.canFinish(facts)
        default: return true
        }
    }

    var primaryHint: String {
        switch flow.step {
        case .share: return tr("确认共享内容和接收方后继续，确认前不发送数据。", "Agrees to what is sent and to whom, then goes on. Nothing is sent before this.")
        case .practice: return tr("完成设置，之后可以在设置页更改。", "Finishes setup. You can change all of this in Settings.")
        case .permissions: return tr("前往语音设置。", "Goes to Voice")
        default:
            var f = flow
            return f.next(facts) ? tr("前往下一步。", "Goes to \(f.step.name)") : tr("前往下一步。", "Goes to the next step")
        }
    }

    // MARK: - Layout

    var stepPage: some View {
        HStack(spacing: 0) {
            SetupSidebar(step: flow.step, recipients: state.shownRecipients.map(AppState.recipientLabel), grants: grants,
                         privateApp: state.captureMode == .app ? (state.sharedApp ?? tr("一个应用", "One app")) : nil,
                         phase: guide, progress: progressLabel)
            VStack(spacing: 0) {
                header.padding(.top, 41).padding(.horizontal, 34).padding(.bottom, 18)
                scrolling {
                    VStack(alignment: .leading, spacing: 0) { stepBody }
                        .padding(.horizontal, 34).padding(.vertical, 3).padding(.bottom, 14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Rectangle().fill(P.hairline).frame(height: 1).accessibilityHidden(true)
                footer.padding(.horizontal, 34).padding(.vertical, 16)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder func scrolling<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        if isStatic {
            content().fixedSize(horizontal: false, vertical: true).frame(maxHeight: .infinity, alignment: .top)
        } else {
            ScrollView { content() }.frame(maxHeight: .infinity).scrollBounceBehavior(.basedOnSize)
        }
    }

    var progressLabel: String {
        guard let tab = flow.step.tab else { return tr("三步设置已完成，可选择练习。", "All three steps done. Practice, optional.") }
        if SeedLanguage.chinese { return "第 \(tab.number) 步，共 3 步，\(tab.titleForSetup)" + (flow.step == .share ? "，共享范围" : "") }
        return "Step \(tab.number) of \(OnboardingFlow.tabCount): \(tab.name)"
            + (flow.step == .share ? ", what is sent" : "")
    }

    var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(copy.title)
                .font(.system(size: titleSize, weight: .semibold)).tracking(-0.55)
                .foregroundStyle(SetupTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .obLabel(copy.title)
                .accessibilityAddTraits(.isHeader)
            Text(copy.subtitle)
                .font(.system(size: subtitleSize - 1)).lineSpacing(3)
                .foregroundStyle(SetupTheme.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    var footer: some View {
        HStack(spacing: 14) {
            if flow.canGoBack {
                Button { move { $0.back() } } label: {
                    Label(tr("返回", "Back"), systemImage: "chevron.left").labelStyle(.titleAndIcon)
                }
                .buttonStyle(SetupTextButton())
                .keyboardShortcut(.cancelAction)
                .obControl(tr("返回", "Back"), hint: tr("回到上一步，也可按 Esc。", "Goes to the previous step. Esc also goes back."))
            }
            Spacer()
            if let note = footerNote {
                Text(note).font(.system(.callout, weight: .medium)).foregroundStyle(SetupTheme.ink2)
            }
            if flow.canSkip {
                Button(tr("跳过", "Skip")) { move { $0.skip(facts) } }
                    .buttonStyle(SetupTextButton())
                    .obControl(tr("跳过", "Skip"), hint: skipHint)
            }
            Button(action: primary) {
                HStack(spacing: 9) {
                    Text(primaryTitle)
                    Image(systemName: flow.step == .practice ? "checkmark" : "arrow.right")
                        .font(.system(size: 12, weight: .semibold))
                }
            }
                .buttonStyle(SetupPrimaryButton())
                .keyboardShortcut(.defaultAction)
                .disabled(!primaryEnabled)
                .obControl(primaryTitle, hint: primaryHint + tr("也可以按回车键。", ". Return also does this."))
        }
    }

    var skipHint: String {
        if let target = flow.skipTarget(facts) { return tr("保留默认设置并继续。", "Keeps the defaults and goes to \(target.name)") }
        return tr("保留默认设置并完成。", "Keeps the defaults and finishes setup")
    }

    var footerNote: String? {
        switch flow.step {
        case .permissions: return tr("已授权 \(grantedCount) / 3", "\(grantedCount) of 3 allowed")
        case .practice where !flow.canFinish(facts): return tr("请先确认数据去向", "Agree to what is sent first")
        default: return nil
        }
    }

    // MARK: - Copy

    struct Copy { let title, subtitle: String }

    var copy: Copy {
        switch flow.step {
        case .agent: return Copy(title: tr("选择你的模型", "Pick your agent"), subtitle: tr("用豆包 Seed 读懂屏幕和语音，或选择你已在使用的服务。", "It plans every step. Use an account already on this Mac, or set one up."))
        case .share: return Copy(title: tr("选择共享范围", "What is sent, and to whom"), subtitle: tr("确认接收方与共享内容后，才能发送第一张画面。", "Nothing leaves your Mac until you agree."))
        case .permissions:
            return grantedCount == 3
                ? Copy(title: tr("权限已就绪", "All allowed"), subtitle: tr("屏幕、操作和语音权限均已开启。", "Freefall can see, hear and act. Nothing more to do here."))
                : Copy(title: tr("按需开启系统权限", "Let Freefall see, hear and act"), subtitle: tr("尚未授权的功能可稍后开启。需要重启时，会从这一步继续。", "Allowed ones fold away. Each button opens the right page in System Settings."))
        case .voice: return Copy(title: tr("选一种说话方式", "Talk to it"), subtitle: tr("按住快捷键说一句，或在工作面板中开启连续语音。", "Pick a speech model to keep your voice on this Mac. Answers appear written on screen."))
        case .practice: return Copy(title: tr("试试第一条指令", "Try it safely"), subtitle: tr("左侧是模拟通讯录。先看演示，再决定是否在自己的屏幕上预演。", "Optional. A practice app, right here; nothing on your Mac is touched."))
        }
    }

    @ViewBuilder var stepBody: some View {
        switch flow.step {
        case .agent: agentStep
        case .share: shareStep
        case .permissions: permissionsStep
        case .voice: voiceStep
        case .practice: practiceStep
        }
    }

    // MARK: - 1b. What is sent

    @ViewBuilder var shareStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(tr("数据接收方", "Recipients"), systemImage: "lock.shield").font(T.headline).foregroundStyle(P.ink)
            Text(state.shownRecipients.isEmpty ? tr("仅这台 Mac", "Only this Mac") : state.recipientNames)
                .font(.system(size: 17, weight: .semibold)).foregroundStyle(P.accent)
            // The disclosure itself, word for word (Disclosure.firstRun).
            Text(state.disclosureText)
                .font(T.body).lineSpacing(4).foregroundStyle(SetupTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .obLabel(state.disclosureText)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14).fill(SetupTheme.card))
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2).fill(SetupTheme.action).frame(width: 4).padding(.vertical, 14)
                        .accessibilityHidden(true)
                }
            Text(tr("按住说话未能转写时，系统可尝试在本机识别，不会再把录音送到云端。", Disclosure.onDeviceSpeech))
                .font(.callout).foregroundStyle(SetupTheme.ink2)
                .fixedSize(horizontal: false, vertical: true)
            if let new = state.disclosureNewLine {
                Label(new, systemImage: "exclamationmark.circle.fill")
                    .font(.system(.body, weight: .semibold)).foregroundStyle(SetupTheme.ink)
            }
            HStack(spacing: 12) {
                Text(tr("共享", "Share")).font(.system(.callout, weight: .semibold)).foregroundStyle(SetupTheme.ink2)
                SetupSegments(label: tr("共享", "Share"), options: [(CaptureMode.screen, tr("整个屏幕", "Whole screen")), (CaptureMode.app, tr("仅一个应用", "Private mode: one app"))],
                           selection: $state.captureMode)
            }
            if state.captureMode == .app {
                privateAppRow
                Text(state.sendingText + tr("。", ".")).font(.callout).foregroundStyle(SetupTheme.ink2)
            } else {
                Text(tr("单应用模式只共享你选择的应用窗口。", Disclosure.privateModeHint) + tr(" 可以在这里或设置的隐私页更改。", " Turn it on here or later in Settings > Privacy."))
                    .font(.callout).foregroundStyle(SetupTheme.ink2).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    var privateAppRow: some View {
        HStack(spacing: 10) {
            Text(tr("共享应用", "App to share")).font(.system(.callout, weight: .semibold)).foregroundStyle(SetupTheme.ink2)
            Group {
                if isStatic {
                    SetupField(text: state.privateApp.isEmpty ? tr("选择应用", "Pick an app") : state.privateApp, placeholder: state.privateApp.isEmpty,
                                menu: true).frame(width: 220)
                } else {
                    Picker(tr("共享应用", "App to share"), selection: $state.privateApp) {
                        Text(tr("选择应用", "Pick an app")).tag("")
                        ForEach(apps, id: \.self) { Text($0).tag($0) }
                    }
                    .seedPicker(tr("共享应用", "Shared app"), value: state.privateApp.isEmpty ? tr("选择应用", "Pick an app") : state.privateApp).frame(width: 220)
                }
            }
            .obControl(tr("选择仅共享的应用", "App to share in Private mode"), hint: tr("仅发送这个应用的窗口，其他内容遮黑。", "Only this app's windows are sent. The rest is blacked out."))
        }
    }

    // MARK: - 2. Permissions

    var axGranted: Bool { previewGrants?[0] ?? perms.accessibility }
    var screenGranted: Bool { previewGrants?[1] ?? perms.screen }
    var micGranted: Bool { previewGrants?[2] ?? (mic.status == .authorized) }
    var grants: [Bool] { [axGranted, screenGranted, micGranted] }
    var grantedCount: Int { grants.filter { $0 }.count }

    struct PermissionInfo {
        let icon, name, why, pane: String
    }

    static let permissionInfo = [
        PermissionInfo(icon: "hand.tap.fill", name: tr("辅助功能", ControlPermission.name()),
                       why: tr("允许助手点击控件并输入文字。", "Press buttons and type for you. Stops the moment you touch the mouse."), pane: "Privacy_Accessibility"),
        PermissionInfo(icon: "rectangle.dashed.badge.record", name: tr("屏幕录制", "Screen Recording"),
                       why: tr("理解你选择的画面，定位按钮和文本框。", "See your screen, so it knows where to click."), pane: "Privacy_ScreenCapture"),
        PermissionInfo(icon: "mic.fill", name: tr("麦克风", "Microphone"),
                       why: tr("用于按住说话和连续语音，可随时关麦。", "Hear you while you hold the talk keys."), pane: "Privacy_Microphone"),
    ]

    @ViewBuilder var permissionsStep: some View {
        let focus = PermissionFocus.rows(grants)
        VStack(spacing: 10) {
            ForEach(0..<3, id: \.self) { i in
                if focus[i] == .done {
                    permissionDone(Self.permissionInfo[i])
                } else {
                    permissionRow(i, current: focus[i] == .current)
                }
            }
        }
        if grantedCount < 3 {
            Text(tr("可继续设置。稍后到「设置 → 隐私」补充授权。", "Not now? Continue, and turn them on later in Settings > Privacy. If macOS asks to quit and reopen, setup comes back here."))
                .font(.callout).foregroundStyle(SetupTheme.ink2).padding(.top, 12).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// An allowed permission, folded to one line.
    func permissionDone(_ p: PermissionInfo) -> some View {
        HStack(spacing: 12) {
            Image(systemName: p.icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(SetupTheme.ink2)
                .frame(width: 28).accessibilityHidden(true)
            Text(p.name).font(.system(.body, weight: .semibold)).foregroundStyle(SetupTheme.ink)
            Spacer()
            SetupStatus(on: true, onText: tr("已授权", "Allowed"))
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12).fill(SetupTheme.card))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(SetupTheme.ok, lineWidth: 1.5))
        .accessibilityElement(children: .ignore)
        .obLabel(tr("\(p.name)，已授权", "\(p.name): allowed"))
    }

    func permissionRow(_ i: Int, current: Bool) -> some View {
        let p = Self.permissionInfo[i]
        let isMic = i == 2
        let button = isMic && mic.status == .notDetermined ? tr("允许", "Allow") : tr("打开设置", "Open Settings")
        return HStack(spacing: 14) {
            Image(systemName: p.icon).font(.system(size: 17, weight: .semibold)).foregroundStyle(SetupTheme.ink)
                .frame(width: 36, height: 36)
                .background(RoundedRectangle(cornerRadius: 11).fill(current ? P.surface : P.tint))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(p.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(SetupTheme.ink)
                Text(p.why).font(.callout).foregroundStyle(SetupTheme.ink2).fixedSize(horizontal: false, vertical: true)
                if isMic, let note = micNote { Text(note).font(.system(.callout, weight: .semibold)).foregroundStyle(SetupTheme.ink) }
                if i == 0, let note = ControlPermission.note() {
                    Text(tr("如系统名称有所变化，请查找 \(ControlPermission.name())。", note)).font(.callout).foregroundStyle(SetupTheme.ink2).fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            SetupStatus(on: false, onText: tr("已授权", "Allowed"), offText: current ? tr("下一项", "Next") : tr("未开启", "Not yet"))
                .accessibilityElement(children: .ignore)
                .obLabel(tr("\(p.name)，未授权", "\(p.name): not allowed yet"))
            Button(button) {
                if isMic {
                    Task { await mic.resolve { PermissionsModel.open(p.pane) } }
                } else {
                    PermissionsModel.open(p.pane)
                }
            }
            .buttonStyle(current ? AnyButtonStyle(SetupPrimaryButton()) : AnyButtonStyle(SetupSecondaryButton()))
            .disabled(isMic && mic.requesting)
            .obControl(isMic && mic.status == .notDetermined ? tr("允许\(p.name)", "Allow \(p.name)") : tr("打开\(p.name)系统设置", "Open System Settings for \(p.name)"),
                       hint: isMic && mic.status == .notDetermined ? tr("系统将询问是否允许。", "macOS asks you once") : tr("在隐私与安全性中的\(p.name)页面允许 SeedDive。", "Opens Privacy & Security > \(p.name). Turn on Freefall there."))
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14).fill(current ? SetupTheme.cardOn : SetupTheme.card))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(current ? P.accent : P.hairline, lineWidth: current ? 1.25 : 0.8))
    }

    var micNote: String? {
        switch mic.status {
        case .denied: return tr("请在系统设置的「隐私与安全性 → 麦克风」中允许 SeedDive。", "Turn on Freefall in Privacy & Security > Microphone.")
        case .restricted: return tr("这台 Mac 限制了麦克风访问。", "Your Mac restricts microphone access.")
        default: return nil
        }
    }

    // MARK: - Practice (optional)

    @ViewBuilder var practiceStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Button { runGuide() } label: {
                    Label(guide == .idle ? tr("开始演示", "Show me") : tr("再看一次", "Run again"), systemImage: "play.fill").labelStyle(.titleAndIcon)
                }
                .buttonStyle(SetupSecondaryButton())
                .disabled(guide.running)
                .obControl(guide == .idle ? tr("开始演示", "Show me") : tr("再看一次", "Run again"),
                           hint: tr("演示仅使用旁边的模拟通讯录，不会操作这台 Mac。", "Freefall searches a practice directory in the picture above. Nothing on your Mac is touched."))
                Text(guide.caption).font(.system(.body, weight: .medium)).foregroundStyle(SetupTheme.ink2)
                    .obLabel(tr("练习，\(guide.caption)", "Practice: \(guide.caption)"))
            }
            HStack(spacing: 10) {
                Button(hasKey ? tr("在我的屏幕上预演", "Or try a dry run on your own screen") : tr("在我的屏幕上预演「向下滚动」", "Or try \u{201C}\(AppState.instantDemoText)\u{201D} on your screen")) {
                    hasKey ? state.runDemo() : state.runInstantDemo()
                }
                .buttonStyle(SetupTextButton(accent: true))
                .disabled(!flow.maySend(facts) || state.demo == .running)
                .obControl(hasKey ? tr("在我的屏幕上预演", "Try a dry run on your own screen") : tr("在我的屏幕上预演向下滚动", "Try \(AppState.instantDemoText) on your screen"),
                           hint: tr("所选模型会根据真实屏幕规划操作，不会实际点击。", "Dry run: Freefall looks and plans on your real screen, and clicks nothing. Uses the model you picked."))
                if let line = demoLine { Text(line).font(.callout).foregroundStyle(SetupTheme.ink2).lineLimit(2) }
            }
            HStack(spacing: 12) {
                Text(tr("操作模式", "Mode")).font(.system(.callout, weight: .semibold)).foregroundStyle(SetupTheme.ink2)
                SetupSegments(label: tr("操作模式", "Mode"), options: [(InputMode.background, tr("后台操作", "Background: acts for you")),
                                                    (.guide, tr("只做指导", "Guide: points, you click"))],
                           selection: $state.mode)
            }
            VStack(alignment: .leading, spacing: 6) {
                safetyRow(lead: HStack(spacing: 4) { SeedKeycap(text: "esc", small: true); SeedKeycap(text: "esc", small: true) },
                          text: tr("连按两次 Esc，停止所有操作。", "Press Esc twice to stop everything, any time."),
                          spoken: tr("连按两次退出键，停止所有操作。", "Press Escape twice to stop everything, any time."))
                safetyRow(lead: Image(systemName: "hand.raised.fill").font(.system(size: 16, weight: .semibold)).foregroundStyle(SetupTheme.ink),
                          text: state.confirmRisky
                            ? tr("发送、删除、购买、付款和密码操作需先确认。", "It asks first before sends, deletes, purchases, payments and passwords.")
                            : tr("确认已关闭，可在「设置 → 安全」重新开启。", "Asking first is off. Turn it on in Settings > Safety."))
            }
            VStack(spacing: 10) {
                SetupSwitch(title: tr("登录时启动 SeedDive", "Open Freefall at login"), detail: launchNote,
                         isOn: Binding(get: { launchAtLogin }, set: { on in
                             state.loginItem.set(on)
                             launchAtLogin = state.loginItem.isOn
                             launchNote = state.loginItem.note
                         }), hint: tr("登录时启动 SeedDive。", "Starts Freefall when you log in"))
                SetupSwitch(title: tr("记住最近的任务", "Remember my recent tasks"), detail: tr("内容保存在本机，每次请求会附带简短摘要。", "Kept on this Mac. A short summary goes with each request."),
                         isOn: $state.companion.memoryEnabled, hint: tr("将最近任务和偏好记在本机。", "Memory of your recent tasks and stated preferences"))
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14).fill(SetupTheme.card))
            openLine
        }
    }

    func safetyRow<Lead: View>(lead: Lead, text: String, spoken: String? = nil) -> some View {
        HStack(spacing: 12) {
            lead.frame(width: 78, alignment: .leading).accessibilityHidden(true)
            Text(text).font(.system(.body, weight: .semibold)).foregroundStyle(SetupTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .obLabel(spoken ?? text)
    }

    /// How to open the command box later, also when the menu-bar icon hides behind the notch.
    /// Only a shortcut that works on this Mac is offered; a clash is said plainly.
    var openLine: some View {
        let open = state.workingOpenShortcut
        let fallback = tr("通过菜单栏图标或从访达打开 SeedDive。", "Open Freefall any time from its menu-bar icon, or open the app again from Finder.")
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                if let open { SeedKeycap(text: open.display) }
                Text(open == nil ? fallback : tr("从任意应用打开指令面板。", "opens Freefall from any app, even when its menu-bar icon is hidden."))
                    .font(.system(.body, weight: .semibold)).foregroundStyle(SetupTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let note = state.openShortcutNote {
                Label(note, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(SetupTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .obLabel((open.map { tr("按 \($0.display) 从任意应用打开指令面板。", "Press \($0.words) to open Freefall from any app, even when its menu-bar icon is hidden.") }
                  ?? fallback) + (state.openShortcutNote.map { " " + $0 } ?? ""))
    }

    var demoLine: String? {
        switch state.demo {
        case .idle: return nil
        case .running: return state.brainNote ?? tr("正在根据当前画面规划", "Planning on your screen")
        case .done(let n, _): return state.demoInstant ? tr("预演完成，没有实际移动。", "Ran instantly. Dry run, nothing moved.") : tr("已规划 \(n) 步，没有实际点击。", "Planned \(n) step\(n == 1 ? "" : "s"). Nothing was clicked.")
        case .failed(let why): return why
        }
    }

    func runGuide() {
        guideTask?.cancel()
        guideTask = Task { @MainActor in
            for phase in GuidePhase.script {
                withAnimation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.8)) { guide = phase }
                AccessibilityNotification.Announcement(phase.caption).post()
                do { try await Task.sleep(for: .milliseconds(reduceMotion ? 700 : 1100)) } catch { return }
            }
            if state.voiceOn { state.playTestReply(tr("找到一项结果，林小满。", "Found one result: Jev Lindqvist.")) }
        }
    }

}

/// A button style chosen at run time (the current permission is the primary one).
struct AnyButtonStyle: ButtonStyle {
    private let make: (Configuration) -> AnyView
    init<S: ButtonStyle>(_ style: S) { make = { AnyView(style.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}

// MARK: - The practice run

/// The scripted first try: Background mode on a practice directory drawn in
/// the window. No model, no capture, no event is posted.
enum GuidePhase: Int, CaseIterable {
    case idle, asked, clickField, typing, pressSearch, done

    static let script: [GuidePhase] = [.asked, .clickField, .typing, .pressSearch, .done]

    var running: Bool { self != .idle && self != .done }

    var caption: String {
        switch self {
        case .idle: return tr("看看助手如何查找联系人。", "Watch it search a practice app.")
        case .asked: return tr("在通讯录里查找林小满。", "You said: search the directory for Jev.")
        case .clickField: return tr("正在选择搜索框", "Clicking the search field")
        case .typing: return tr("正在输入林小满", "Typing Jev")
        case .pressSearch: return tr("正在点击搜索", "Pressing Search")
        case .done: return tr("已找到联系人，鼠标仍在原位。", "Done. Your pointer never moved.")
        }
    }
}

// MARK: - Environment

private struct OnboardingStaticKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// True while rendering onboarding to PNG: AppKit-backed controls are
    /// drawn as lookalikes, which ImageRenderer can draw.
    var onboardingStatic: Bool {
        get { self[OnboardingStaticKey.self] }
        set { self[OnboardingStaticKey.self] = newValue }
    }
}

/// A text field or menu drawn in SwiftUI (PNG renderer only).
struct SetupField: View {
    let text: String
    var placeholder = false
    var mono = false
    var menu = false
    var body: some View {
        HStack {
            Text(text).font(mono ? .system(.body, design: .monospaced) : .body)
                .foregroundStyle(placeholder ? SetupTheme.ink2 : SetupTheme.ink).lineLimit(1)
            Spacer(minLength: 4)
            if menu { Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(SetupTheme.ink2) }
        }
        .padding(.horizontal, 11).frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 9).fill(SetupTheme.surface))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(P.hairlineStrong, lineWidth: 0.8))
    }
}
