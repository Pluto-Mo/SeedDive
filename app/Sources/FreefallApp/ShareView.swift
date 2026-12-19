import AppKit
import FreefallClient
import FreefallCore
import SwiftUI

struct ShareConsent: View {
    @ObservedObject var state: AppState
    var accepted: () -> Void
    @ViewState var apps: [String] = []
    @Environment(\.onboardingStatic) var isStatic

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            VStack(alignment: .leading, spacing: 6) {
                Label(tr("数据接收方", "Recipients"), systemImage: "lock.shield")
                    .font(T.label).foregroundStyle(P.ink2)
                Text(state.shownRecipients.isEmpty ? tr("仅这台 Mac", "Only this Mac") : state.recipientNames)
                    .font(.system(size: 17, weight: .semibold)).foregroundStyle(P.accent)
                Text(state.disclosureText).font(T.body).lineSpacing(4).foregroundStyle(P.ink)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                if let new = state.disclosureNewLine {
                    Label(new, systemImage: "plus.circle").font(T.label).foregroundStyle(P.hold)
                }
            }.padding(15).frame(maxWidth: .infinity, alignment: .leading).seedSurface(fill: P.surfaceSunken)
            SetupSegments(label: tr("共享范围", "Share"), options: [
                (CaptureMode.screen, tr("整个屏幕", "Entire screen")), (.app, tr("仅一个应用", "One app"))
            ], selection: $state.captureMode)
            if state.captureMode == .app {
                HStack {
                    Label(tr("共享应用", "Shared app"), systemImage: "macwindow").font(T.label).foregroundStyle(P.ink2)
                    Spacer()
                    Picker(tr("共享应用", "App to share"), selection: $state.privateApp) {
                        Text(tr("选择应用", "Pick an app")).tag("")
                        ForEach(apps, id: \.self) { Text($0).tag($0) }
                    }.seedPicker(tr("共享应用", "Shared app"), value: state.privateApp.isEmpty ? tr("选择应用", "Pick an app") : state.privateApp).frame(width: 214)
                        .accessibilityLabel(tr("选择仅共享的应用", "App to share in Private mode"))
                }
            }
            Text(state.captureMode == .app ? state.sendingText :
                    tr("会共享当前显示器的可见窗口。要缩小范围，请选「仅一个应用」。",
                       "Visible windows on the current display may be included. Choose One app to limit sharing."))
                .font(T.callout).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(tr("我已了解并继续", "I understand")) {
                    state.acceptDisclosure()
                    accepted()
                }.buttonStyle(SeedPrimaryButton(large: true))
                    .disabled(state.needsTarget)
            }
        }
        .onAppear { apps = isStatic ? [state.privateApp].filter { !$0.isEmpty } : SettingsView.appChoices(state.privateApp) }
    }
}

struct DisclosureView: View {
    @ObservedObject var state: AppState
    var done: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            SeedWordmark(size: 18)
            Text(tr("确认共享范围", "Review sharing"))
                .font(T.display).foregroundStyle(P.ink).accessibilityAddTraits(.isHeader)
            ScrollView { ShareConsent(state: state, accepted: done).padding(2) }
                .scrollBounceBehavior(.basedOnSize)
        }
        .padding(26).frame(width: 510, height: 508, alignment: .topLeading)
        .tint(P.accent).background(P.surface)
    }
}
