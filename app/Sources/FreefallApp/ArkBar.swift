import AppKit
import FreefallClient
import FreefallCore
import SwiftUI

/// SeedDive displays Doubao voice and action status in this Chinese panel.
/// Displaying status must leave keyboard focus in the shared application.
final class ArkPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(state: AppState, hide: @escaping () -> Void, settings: @escaping () -> Void) {
        let host = NSHostingView(rootView: ArkBar(state: state, hide: hide, settings: settings))
        super.init(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "Freefall · 豆包"
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        contentView = host
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        sharingType = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    }

    /// An editable, nonactivating panel can still be the key window.
    /// Explicitly return keyboard input to the app after submission.
    func finishEditing() {
        endEditing(for: nil)
        makeFirstResponder(nil)
        if isKeyWindow { resignKey() }
    }

    func present() {
        if !isVisible, let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            let bounds = screen.visibleFrame
            setFrameTopLeftPoint(NSPoint(x: (bounds.midX - frame.width / 2).rounded(), y: bounds.maxY - 12))
        }
        orderFrontRegardless()
    }
}

extension InputMode {
    var arkTitle: String {
        switch self {
        case .guide: return "指导"
        case .dryRun: return "预演"
        case .drive: return "前台"
        case .background: return "后台"
        }
    }

    var arkHint: String {
        switch self {
        case .guide: return "指给你看，由你操作。"
        case .dryRun: return "模拟操作，不实际点击。移动鼠标可接管。"
        case .drive: return "实际操作你的键鼠，移动鼠标可接管。"
        case .background: return "实际操作目标应用，鼠标保持原位。"
        }
    }
}

struct ArkModes: View {
    @ObservedObject var state: AppState

    var body: some View {
        HStack(spacing: 2) {
            ForEach(InputMode.allCases, id: \.self) { choice in
                let selected = state.effectiveMode == choice
                let locked = choice == .drive && !state.driveConsent
                Button {
                    if locked {
                        state.showSettings(.safety)
                    } else if choice != state.mode {
                        state.mode = choice
                    }
                } label: {
                    HStack(spacing: 3) {
                        if locked { Image(systemName: "lock.fill").font(.system(size: 10)) }
                        Text(choice.arkTitle).font(.system(size: 12, weight: selected ? .semibold : .regular))
                    }
                    .foregroundStyle(selected ? P.canopyDeep : P.ink2)
                    .frame(maxWidth: .infinity, minHeight: 24)
                    .background(RoundedRectangle(cornerRadius: Theme.Radius.segment).fill(selected ? P.surface : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(locked ? "前台已锁定，打开安全设置" : choice.arkTitle)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(locked ? "请先在安全设置中允许前台控制，再手动选择前台。" : choice.arkHint + "切换时会停止任务并关闭麦克风。")
            }
        }
        .padding(2).background(RoundedRectangle(cornerRadius: 9).fill(P.surfaceSunken))
    }
}

/// The meter reflects local input only. It never replaces the response or error.
private struct ArkMicLevel: View {
    let bars: Int?

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(0..<5, id: \.self) { i in
                Capsule()
                    .fill(i < (bars ?? 0) ? P.canopyDeep : P.ink3.opacity(0.45))
                    .frame(width: 3, height: CGFloat(4 + 3 * i))
            }
        }
        .frame(width: 23, height: 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("本机麦克风电平")
        .accessibilityValue(bars.map { "\($0) 格，共 5 格" } ?? "等待收音")
        .help("本机输入电平。灰色表示音量很低，彩色格越多表示声音越响。")
    }
}

struct ArkBar: View {
    @ObservedObject var state: AppState
    var hide: () -> Void
    var settings: () -> Void
    @FocusState private var typing: Bool

    private var status: String {
        if state.needsTarget { return "待选择" }
        if case .unreachable = state.status { return "连接中断" }
        if state.arkPermissionNote != nil { return "待授权" }
        if state.arkCaptureIssue != nil { return "无画面" }
        if state.status == .off { return "未连接" }
        if state.status == .connecting { return "连接中" }
        if !state.arkFrameReady { return "等待画面" }
        if state.live && !state.liveReady { return "语音连接中" }
        if (state.listening || state.live) && state.micBars == nil { return "等待收音" }
        if state.listening { return "录音中" }
        if state.label == .waiting { return "等待确认" }
        if state.label == .thinking { return "理解中" }
        if state.label == .working { return "执行中" }
        return state.live ? "正在听" : "已就绪"
    }

    private var retry: Bool {
        if state.needsTarget { return false }
        if case .unreachable = state.status { return true }
        return state.arkCaptureIssue != nil || state.status == .off
    }

    private var detail: String {
        if state.needsTarget { return "请点击上方共享按钮，选择要查看和操作的应用。" }
        if case .unreachable(let error) = state.status {
            return error == "Drive requires Input Monitoring" ? "前台模式需要允许输入监控，请在系统隐私设置中授权后重连。" : error
        }
        if let note = state.arkPermissionNote ?? state.arkCaptureIssue { return note }
        if state.status == .connecting {
            return state.arkStartupSlow
                ? "正在启动本机服务。如出现钥匙串弹窗，请核对申请方是 Freefall 后确认。"
                : "正在连接新会话，麦克风已关。画面就绪后可以说话。"
        }
        if state.status == .off { return "尚未连接，请点重连。" }
        if !state.arkFrameReady { return "正在准备画面，请保持目标窗口可见。" }
        if !state.live, let error = state.liveDetail { return error }
        if state.live && !state.liveReady { return "语音正在连接，请等到显示“正在听”再说话。" }
        if !state.barDetail.isEmpty { return state.barDetail }
        if state.live { return "说完后稍停。执行和朗读时，直接开口就能打断。" }
        return state.effectiveMode.arkHint + "按住 ⌃ 空格说话，点麦克风连续对话。"
    }

    private func send() {
        guard !state.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        typing = false
        state.ask(state.draft)
    }

    var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 7) {
                DropMark(size: 17)
                Text("豆包").font(.system(size: 13, weight: .semibold))
                Button { state.showSettings(.privacy) } label: {
                    HStack(spacing: 3) {
                        Image(systemName: state.captureMode == .app ? "macwindow" : "display")
                        Text(state.captureMode == .app ? state.sharedApp.map { "仅限 \($0)" } ?? "选择共享应用" : "共享整个屏幕")
                            .lineLimit(1).truncationMode(.middle)
                        Image(systemName: "chevron.down").font(.system(size: 9))
                    }.font(T.callout).foregroundStyle(P.canopyDeep).contentShape(Rectangle())
                }
                .help(state.captureMode == .app ? "仅查看和操作所选应用。点击更换目标应用。" : "当前共享整个显示器。点击改为只共享一个应用。")
                Spacer(minLength: 4)
                if state.live || state.listening {
                    ArkMicLevel(bars: state.micBars)
                } else {
                    Circle().fill(P.ink3).frame(width: 6, height: 6)
                }
                Text(status).font(T.caption).foregroundStyle(P.ink2).fixedSize()
                if state.arkPermissionNote != nil {
                    Button("授权") { state.showDisclosure() }.foregroundStyle(P.canopyDeep)
                } else if retry {
                    Button("重连") { state.retryArkAccess() }.foregroundStyle(P.canopyDeep)
                }
                Button(action: state.stop) {
                    Label("停止", systemImage: "stop.fill").font(T.label).foregroundStyle(P.cutaway)
                }.help("停止任务并关麦，也可以连按两次 Esc")
                Button(action: settings) { Image(systemName: "gearshape").frame(width: 22, height: 20) }
                    .accessibilityLabel("设置")
                Button(action: hide) { Image(systemName: "xmark").frame(width: 20, height: 20) }
                    .accessibilityLabel("停止并收起")
            }.font(T.body)
            ArkModes(state: state)
            HStack(spacing: 9) {
                Button {
                    typing = false
                    if state.listening { state.stopListening() }
                    else { state.setLive(!state.live) }
                } label: {
                    Image(systemName: state.listening ? "stop.fill" : state.live ? "waveform" : "mic.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(state.live ? Color.white : P.canopyDeep)
                        .frame(width: 29, height: 29)
                        .background(Circle().fill(state.live ? P.canopy : P.canopySoft))
                }
                .keyboardShortcut("d", modifiers: .command)
                .accessibilityLabel(state.listening ? "停止录音并发送" : state.live ? "关闭连续语音" : "开启连续语音")
                .help(state.listening ? "停止录音并发送" : "切换连续语音 ⌘D")
                TextField("输入指令，或问我该点哪里", text: $state.draft)
                    .font(.system(size: 14)).textFieldStyle(.plain)
                    .frame(maxWidth: .infinity, minHeight: 32)
                    .contentShape(Rectangle())
                    .onSubmit(send).focused($typing).accessibilityLabel("输入指令")
                    .onTapGesture { typing = true }
                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 24))
                        .foregroundStyle(state.draft.isEmpty ? P.ink3 : P.canopyDeep)
                }.disabled(state.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityLabel("发送指令")
            }
            .padding(.horizontal, 7).frame(height: 41)
            .background(RoundedRectangle(cornerRadius: 11).fill(P.surfaceSunken))
            Text(detail).font(T.callout).foregroundStyle(P.ink2)
                .lineLimit(2).frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32, alignment: .leading)
                .help(detail)
        }
        .foregroundStyle(P.ink).buttonStyle(.plain)
        .padding(.horizontal, 15).padding(.vertical, 12).frame(width: 490)
        .background(P.surface)
        .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 19, style: .continuous).strokeBorder(P.hairlineStrong, lineWidth: 0.7))
    }
}
