import AppKit
import FreefallClient
import FreefallCore
import SwiftUI

extension AppState {
    var sharingScope: String {
        if captureMode == .screen { return tr("整个屏幕", "Entire screen") }
        guard let app = sharedApp else { return tr("请选择要共享的应用", "Choose an app to share") }
        return tr("仅共享「\(app)」", "Share only \(app)")
    }
}

struct SharingControls: View {
    @ObservedObject var state: AppState
    let apps: [String]

    var body: some View {
        SetupSegments(label: tr("共享范围", "Sharing scope"), options: [
            (CaptureMode.screen, tr("整个屏幕", "Entire screen")),
            (CaptureMode.app, tr("仅一个应用", "One app"))
        ], selection: $state.captureMode)
        if state.captureMode == .app {
            PreferenceRow(tr("共享应用", "App to share")) {
                Picker(tr("共享应用", "App to share"), selection: $state.privateApp) {
                    Text(tr("选择应用", "Choose an app")).tag("")
                    ForEach(apps, id: \.self) { Text($0).tag($0) }
                }
                .seedPicker(tr("共享应用", "App to share"),
                            value: state.privateApp.isEmpty ? tr("选择应用", "Choose an app") : state.privateApp)
                .frame(width: 240)
                .accessibilityLabel(tr("选择仅共享的应用", "App to share in Private mode"))
            }
        }
    }
}

struct DisclosureView: View {
    @ObservedObject var state: AppState
    var done: () -> Void = {}

    @ViewState private var apps: [String] = []
    @Environment(\.onboardingStatic) private var isStatic

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Text(tr("确认共享范围", "Review sharing"))
                        .font(T.display).accessibilityAddTraits(.isHeader)
                    PreferenceGroup(tr("共享范围", "Sharing scope"), icon: "macwindow") {
                        SharingControls(state: state, apps: apps)
                        Text(state.captureMode == .app ? state.sendingText :
                                tr("会共享当前显示器的可见窗口。要缩小范围，请选「仅一个应用」。",
                                   "Visible windows on the current display may be included. Choose One app to limit sharing."))
                            .font(T.callout).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
                    }
                    PreferenceGroup(tr("数据接收方", "Recipients"), icon: "lock.shield") {
                        Text(state.shownRecipients.isEmpty ? tr("仅这台 Mac", "Only this Mac") : state.recipientNames)
                            .font(.system(size: 17, weight: .semibold)).foregroundStyle(P.accent)
                        Text(state.disclosureText).font(T.body).lineSpacing(4).foregroundStyle(P.ink)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        if let new = state.disclosureNewLine {
                            Label(new, systemImage: "plus.circle").font(T.label).foregroundStyle(P.hold)
                        }
                    }
                }.padding(24)
            }.scrollBounceBehavior(.basedOnSize)
            Rectangle().fill(P.hairline).frame(height: 1)
            HStack(spacing: 16) {
                Text(state.sharingScope).font(T.callout).lineLimit(2).truncationMode(.middle)
                    .foregroundStyle(state.needsTarget ? P.hold : P.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(tr("确认共享并继续", "Confirm sharing")) {
                    state.acceptDisclosure()
                    done()
                }.buttonStyle(SeedPrimaryButton(large: true))
                    .fixedSize().disabled(state.needsTarget)
            }
            .padding(.horizontal, 24).padding(.vertical, 16)
        }
        .frame(width: 510, height: 508, alignment: .topLeading)
        .onAppear { apps = isStatic ? [state.privateApp].filter { !$0.isEmpty } : SettingsView.appChoices(state.privateApp) }
        .font(T.body).foregroundStyle(P.ink).tint(P.accent).background(P.surface)
    }
}
