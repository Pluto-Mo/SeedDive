import FreefallClient
import FreefallCore
import SwiftUI

/// Shared by the menu bar and the fallback window on displays with a notch.
struct PopoverView: View {
    @ObservedObject var state: AppState
    var openSettings: () -> Void = {}
    var openHistory: () -> Void = {}
    var maximumHeight: CGFloat?
    @ViewState private var activityHeight: CGFloat = 0

    func makeController() -> NSHostingController<PopoverView> {
        let host = NSHostingController(rootView: self)
        host.sizingOptions = [.preferredContentSize]
        host.view.setFrameSize(host.preferredContentSize)
        return host
    }

    var statusText: (String, Color) {
        switch state.status {
        case .off: return ("Not connected", P.ink3)
        case .connecting: return ("Connecting", P.hold)
        case .unreachable: return ("Not reachable", P.danger)
        case .connected:
            if let warning = state.menuBarMicWarning { return (warning, P.danger) }
            let s = state.menuBarActivity.displayLabel
            return s == .idle ? ("Ready", P.success) : (s.word, s.dot)
        }
    }

    private var statusLabel: String {
        switch state.status {
        case .off: return tr("未连接", statusText.0)
        case .connecting: return tr("正在连接", statusText.0)
        case .unreachable: return tr("连接中断", statusText.0)
        case .connected:
            if state.menuBarMicWarning != nil { return tr("未收到声音", statusText.0) }
            if state.usesArk && !state.arkFrameReady { return tr("等待画面", "Waiting for screen") }
            return state.menuBarActivity.displayLabel.localizedWord
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                header
                if state.status == .connected { sending }
                CommandComposer(state: state)
                HStack(spacing: 6) {
                    SeedKeycap(text: state.companion.talk.display, small: true)
                    Text(tr("按住说话", "Hold to talk")).font(T.caption)
                        .accessibilityLabel(tr("按住 \(state.companion.talk.words) 说话", "Hold \(state.companion.talk.words) to talk"))
                    Spacer()
                    if state.usesArk {
                        Button { state.revealBar() } label: {
                            Label(tr("打开浮窗", "Float controls"), systemImage: "rectangle.on.rectangle")
                        }.buttonStyle(SeedActionLink())
                    } else {
                        Text(tr("试试「向下滚动」", "Try “scroll down”")).font(T.caption)
                            .help(SeedDive.instantExamples.joined(separator: ", "))
                    }
                }.foregroundStyle(P.ink2)
                VStack(alignment: .leading, spacing: 7) {
                    ModeRail(mode: $state.mode, driveAllowed: state.driveConsent,
                             lockedAction: { state.settingsPane = .safety; openSettings() }, compact: true)
                    Text(BrainLaunch.provider(named: state.provider).scripted && state.mode != .guide
                         ? tr("离线体验只展示计划，不会点击或输入。", "Demo previews actions without sending input.")
                         : state.effectiveMode.note)
                        .font(T.callout).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
            .background(LinearGradient(colors: [P.tint.opacity(0.66), P.surface, P.surface],
                                       startPoint: .topLeading, endPoint: .bottom))
            Rectangle().fill(P.hairline).frame(height: 1)
            if maximumHeight != nil {
                ScrollView {
                    activity.onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { activityHeight = $0 }
                }
                .frame(idealHeight: activityHeight, maxHeight: activityHeight)
                .scrollBounceBehavior(.basedOnSize)
            } else { activity }
            Rectangle().fill(P.hairline).frame(height: 1)
            footer
        }
        .frame(width: 360).frame(maxHeight: maximumHeight).fixedSize(horizontal: false, vertical: true)
        .font(T.body).foregroundStyle(P.ink).tint(P.accent).background(P.surface)
    }

    private var header: some View {
        HStack(spacing: 7) {
            SeedWordmark(size: 19)
            Spacer()
            if state.current != nil || state.listening || state.live { StopControl(action: state.stop) }
            else { StatusTag(text: statusLabel, color: statusText.1) }
            Button(action: openSettings) { Image(systemName: "slider.horizontal.3") }
                .buttonStyle(SeedIconButton())
                .accessibilityLabel(tr("设置", "Settings"))
        }
    }

    private var sending: some View {
        Button { state.settingsPane = .privacy; openSettings() } label: {
            HStack(spacing: 6) {
                Image(systemName: state.captureMode == .app ? "macwindow" : "display")
                Text(state.sendingText).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 1)
                Image(systemName: "chevron.right").font(.system(size: 10))
            }.font(T.callout).foregroundStyle(P.ink2).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(state.sendingText)
    }

    private var activity: some View {
        VStack(alignment: .leading, spacing: 12) {
            if state.status != .connected, let note = state.brainNote {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: "wifi.exclamationmark").foregroundStyle(P.danger)
                    Text(note).font(T.callout).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    Spacer(minLength: 0)
                    if case .unreachable = state.status {
                        Button(tr("重试", "Retry")) { state.connect() }.buttonStyle(SeedActionLink())
                    }
                }
            }
            if let offer = state.modelOffer { modelOffer(offer) }
            if let note = state.talkMovedNote ?? state.shortcutNote {
                notice(note, symbol: "keyboard") {
                    if state.talkMovedNote != nil {
                        Button(tr("知道了", "OK")) { state.talkMovedNote = nil }.buttonStyle(SeedActionLink())
                    } else {
                        Button(tr("更改", "Change")) { state.settingsPane = .shortcuts; openSettings() }.buttonStyle(SeedActionLink())
                    }
                }
            }
            if let note = state.updateNote {
                notice(note, symbol: "arrow.down.circle") {
                    Button(tr("查看", "View")) { state.openUpdate() }.buttonStyle(SeedActionLink())
                    Button(tr("稍后", "Later")) { state.updateNote = nil }.buttonStyle(SeedActionLink())
                }
            }
            liveToggle
            if let answer = state.answer { answerCard(answer) }
            if let task = state.current { now(task) }
            recent
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(P.surfaceSunken)
    }

    private func notice<Trailing: View>(_ text: String, symbol: String,
                                       @ViewBuilder actions: () -> Trailing) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: symbol).foregroundStyle(P.hold)
            Text(text).font(T.callout).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            actions()
        }.accessibilityElement(children: .contain)
    }

    private func modelOffer(_ offer: ModelChoice.Offer) -> some View {
        let demo = BrainLaunch.provider(named: state.provider).scripted
        let reason = demo ? "离线体验只展示操作计划，不会点击或输入。" : "\(state.provider) 需要先配置密钥。"
        let next = offer.provider == ChatGPTPlan.providerName ? "可使用本机已登录的 ChatGPT 订阅。"
            : offer.provider.map { "已在本机保存 \($0) 密钥。" } ?? "可在模型设置中选择服务。"
        let action = offer.provider == ChatGPTPlan.providerName ? "使用 ChatGPT 订阅"
            : offer.provider.map { "使用 \($0)" } ?? "配置模型"
        return VStack(alignment: .leading, spacing: 9) {
            Label(tr(reason + next, offer.note), systemImage: "info.circle").font(T.callout)
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(P.ink)
            HStack(spacing: 10) {
                Button(tr(action, offer.title)) {
                    if !state.acceptModelOffer() { state.settingsPane = .models; openSettings() }
                }.buttonStyle(SeedPrimaryButton())
                if offer.provider != nil {
                    Button(tr("其他模型", "Other models")) {
                        state.settingsPane = .models; openSettings()
                    }.buttonStyle(SeedActionLink())
                }
            }
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).seedSurface(fill: P.warning)
            .onAppear { if state.chatgptSignIn == .unchecked { state.checkChatGPTPlan() } }
    }

    private var liveToggle: some View {
        Toggle(isOn: Binding(get: { state.live }, set: { state.setLive($0) })) {
            HStack(spacing: 9) {
                Image(systemName: "waveform").font(.system(size: 15, weight: .medium))
                    .foregroundStyle(state.live ? P.success : P.accent)
                    .frame(width: 31, height: 31).background(state.live ? P.positive : P.tint, in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    Text(tr("连续语音", "Hands-free voice")).font(T.headline)
                    Text(state.live ? (state.liveDetail ?? statusLabel) : state.usesDoubaoLive
                         ? tr("豆包 Seed 按句识别", "Doubao Seed, one phrase at a time")
                         : tr("实时收音，持续共享画面", "Stream audio and screen together"))
                        .font(T.caption).foregroundStyle(P.ink2).lineLimit(2)
                }
            }
        }.toggleStyle(SeedSwitch()).accessibilityLabel(tr("连续语音", "Live mode"))
    }

    private func answerCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label(state.answerIsProblem ? tr("遇到问题", "What happened") : tr("回答", "Answer"),
                      systemImage: state.answerIsProblem ? "exclamationmark.circle" : "text.quote")
                    .font(T.headline).foregroundStyle(state.answerIsProblem ? P.danger : P.accent)
                Spacer()
                Button { state.answer = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(SeedIconButton(size: 28)).accessibilityLabel(tr("关闭", "Dismiss"))
            }
            Text(text).font(T.body).lineSpacing(3).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button(tr("复制", "Copy")) { state.copyAnswer() }.buttonStyle(SeedSecondaryButton())
                if state.answerIsProblem {
                    Button(tr("复制诊断报告", "Copy a report")) { state.copyReport() }.buttonStyle(SeedSecondaryButton())
                        .help(DiagnosticReport.contents)
                } else {
                    Button(tr("插入", "Insert")) { state.insertAnswer() }.buttonStyle(SeedSecondaryButton())
                        .help(tr("在当前模式和安全检查下输入到之前的编辑框。", "Types into the previously focused field with safety checks."))
                }
                Spacer()
                if let note = state.answerNote { Text(note).font(T.caption).foregroundStyle(P.ink2) }
            }
        }.padding(12).seedSurface()
    }

    private func now(_ task: TaskRecord) -> some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { tick in
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    StatusTag(text: statusLabel, color: statusText.1)
                    Spacer()
                    Text(elapsed(task.duration ?? 0)).font(T.mono).foregroundStyle(P.ink3)
                }
                Text(task.title).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                ForEach(task.steps) { step in
                    HStack(spacing: 8) {
                        ActionGlyph(status: step.status, time: tick.date.timeIntervalSinceReferenceDate)
                        Text(step.text).font(T.callout).lineLimit(2).foregroundStyle(step.status == .todo ? P.ink3 : P.ink)
                        Spacer(minLength: 2)
                        if step.status == .waiting { Text(tr("待确认", "Waiting")).foregroundStyle(P.hold).font(T.caption) }
                        else if step.totalMs > 0 { Text(formatDuration(step.totalMs / 1000)).font(T.mono).foregroundStyle(P.ink3) }
                    }.frame(minHeight: 21).accessibilityElement(children: .combine)
                        .accessibilityValue(step.status.rawValue)
                }
            }.padding(13).frame(maxWidth: .infinity, alignment: .leading).seedSurface()
        }
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(text: tr("最近任务", "Recent tasks"), trailing:
                AnyView(Button(tr("全部记录", "See all"), action: openHistory).buttonStyle(SeedActionLink())))
            if state.recent.isEmpty {
                Text(tr("完成第一次预演后，这里会保留执行步骤。", "Your first preview will appear here."))
                    .font(T.callout).foregroundStyle(P.ink2).padding(.vertical, 6)
            }
            ForEach(state.recent) { task in
                HStack(spacing: 8) {
                    ActionGlyph(status: task.historyStatus.glyph)
                    Text(task.title).font(T.callout).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 2)
                    Text(task.duration.map(formatDuration) ?? "—").font(T.mono).foregroundStyle(P.ink3)
                    Text(ago(task.started)).font(T.caption).foregroundStyle(P.ink3)
                }.frame(height: 22).accessibilityElement(children: .combine).accessibilityValue(task.statusTitle)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 15) {
            Button(action: openHistory) {
                Label(tr("历史", "History"), systemImage: "clock.arrow.circlepath")
            }.buttonStyle(SeedActionLink(color: P.ink2))
            Button(action: openSettings) {
                Label(tr("设置", "Settings"), systemImage: "gearshape")
            }.buttonStyle(SeedActionLink(color: P.ink2))
            Spacer()
            Button { NSApp.terminate(nil) } label: {
                Label(tr("退出", "Quit"), systemImage: "power")
            }.buttonStyle(SeedActionLink(color: P.ink2))
        }
        .padding(.horizontal, 17).frame(height: 42)
    }

    func elapsed(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }
    func ago(_ d: Date) -> String {
        let s = Date().timeIntervalSince(d)
        if s < 3600 { return tr("\(max(1, Int(s / 60))) 分前", "\(max(1, Int(s / 60))) m") }
        if s < 86400 { return tr("\(Int(s / 3600)) 小时前", "\(Int(s / 3600)) h") }
        return d.formatted(.dateTime.month().day())
    }
}
