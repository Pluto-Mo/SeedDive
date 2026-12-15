import FreefallClient
import FreefallCore
import SwiftUI

/// The one plain screen shown once before any frame is sent: what Freefall
/// sends, and to whom, with a way to switch to Private mode.
struct ShareConsent: View {
    @ObservedObject var state: AppState
    var accepted: () -> Void
    @State var apps: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(state.disclosureText)
                .font(T.body).foregroundStyle(P.ink)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(.bottom, state.disclosureNewLine == nil ? 10 : 4)
            if let new = state.disclosureNewLine {
                Text(new).font(T.callout.weight(.semibold)).foregroundStyle(P.ink).padding(.bottom, 10)
            }
            if state.captureMode == .app {
                HStack(spacing: 8) {
                    Text(state.usesArk ? "共享应用" : "App to share").font(T.callout).foregroundStyle(P.ink2)
                    Picker("", selection: $state.privateApp) {
                        Text(state.usesArk ? "请选择应用" : "Pick an app").tag("")
                        ForEach(apps, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden().frame(width: 200)
                    .accessibilityLabel("App to share in Private mode")
                }
                .padding(.bottom, 6)
                Text(state.usesArk ? "仅共享所选应用的窗口和控件，只能操作该应用。可在浮窗更换目标。" : state.sendingText).font(T.callout).foregroundStyle(P.ink2).padding(.bottom, 12)
            } else {
                Text(state.usesArk ? "整个屏幕可能包含其他窗口。只操作一个应用时可改为单应用共享。" : Disclosure.privateModeHint).font(T.callout).foregroundStyle(P.ink2).padding(.bottom, 12)
            }
            HStack(spacing: 10) {
                Button(state.singleProvider ? "我已了解并同意" : "I understand") {
                    state.acceptDisclosure()
                    accepted()
                }
                .buttonStyle(PrimaryButton())
                .disabled(state.captureMode == .app && state.sharedApp == nil)
                Button(state.singleProvider ? (state.captureMode == .screen ? "只共享一个应用" : "共享整个屏幕") :
                       (state.captureMode == .screen ? "Use Private mode instead" : "Share the whole screen")) {
                    state.captureMode = state.captureMode == .screen ? .app : .screen
                }
                .buttonStyle(LinkButton())
            }
        }
        .onAppear { apps = SettingsView.appChoices(state.privateApp) }
    }
}

/// Standalone window for installs that finished onboarding before the
/// disclosure existed, or skipped it: shown before the first connection.
struct DisclosureView: View {
    @ObservedObject var state: AppState
    @StateObject private var perms = PermissionsModel()
    @StateObject private var mic = MicrophonePermission()
    var done: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                DropMark(size: 28)
                Text(state.usesArk ? "在这台 Mac 上使用豆包" : "Before Freefall starts").font(T.title).foregroundStyle(P.ink)
            }
            .padding(.bottom, 14)
            if state.usesArk {
                VStack(spacing: 9) {
                    permission("屏幕录制", perms.screen, "Privacy_ScreenCapture")
                    permission("辅助功能", perms.accessibility, "Privacy_Accessibility")
                    permission("麦克风", mic.status == .authorized, "Privacy_Microphone")
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 11).fill(P.surfaceSunken))
                .padding(.bottom, 12)
                .onAppear { perms.poll(); mic.refresh() }
                .onDisappear { perms.stopPolling() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    mic.refresh()
                }
                if !perms.screen || !perms.accessibility {
                    Text("如果系统仍显示旧版授权，请重新勾选 Freefall，并按系统提示重新打开。")
                        .font(T.callout).foregroundStyle(P.ink2).padding(.bottom, 12)
                }
            }
            if state.usesArk && state.disclosureAccepted && !state.needsDisclosure {
                Text(state.arkPermissionNote ?? "确认授权后，重新连接当前共享目标。")
                    .font(T.label).foregroundStyle(P.ink).padding(.bottom, 8)
                Text("文字指令可以不开麦。重新连接后，由你手动开启语音，不会重放之前的指令。")
                    .font(T.callout).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 14)
                Button("重新检测并连接") {
                    done()
                    DispatchQueue.main.async { state.retryArkAccess() }
                }.buttonStyle(PrimaryButton())
            } else {
                ShareConsent(state: state, accepted: done)
            }
            Spacer(minLength: 0)
        }
        .padding(28)
        .frame(width: 480, height: state.usesArk ? (state.disclosureAccepted ? 400 : 458) : 280, alignment: .topLeading)
        .background(P.surface)
    }

    func permission(_ name: String, _ granted: Bool, _ pane: String) -> some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(granted ? P.landed : P.ink3)
            Text(name).font(T.label)
            Spacer()
            if granted { Text("已允许").font(T.callout).foregroundStyle(P.landed) }
            else { Button("前往授权") { PermissionsModel.open(pane) }.buttonStyle(LinkButton()) }
        }
    }
}
