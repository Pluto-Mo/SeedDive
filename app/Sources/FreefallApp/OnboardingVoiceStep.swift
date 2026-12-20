import FreefallClient
import FreefallCore
import SwiftUI

extension OnboardingView {
    var showPointingExample: Bool {
        primaryEnabled && grantedCount == 3 && state.shortcutNote == nil && state.provider != "Demo"
    }

    var pointingExample: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("「这两处差在哪？」", "“What’s different between these two?”"))
                .font(.system(size: 18, weight: .semibold)).foregroundStyle(P.ink)
            HStack(spacing: 8) {
                Text(tr("指向第一处，按住", "At the first spot, hold"))
                SeedKeycap(text: state.companion.talk.display, lit: true)
                Image(systemName: "arrow.right").foregroundStyle(P.accent).accessibilityHidden(true)
                Text(tr("边问边移动鼠标", "Move the pointer as you ask"))
                Image(systemName: "arrow.right").foregroundStyle(P.accent).accessibilityHidden(true)
                Text(tr("到第二处松开", "Release at the second spot"))
            }
            .font(T.body).foregroundStyle(P.ink)
            Text(tr("从小岛切到「指导」，在同一张共享画面里指两处。松手时一起提问，不会点击。",
                    "Choose Guide in the island. Point to two places in one shared view. Releasing asks without clicking."))
                .font(T.callout).lineSpacing(2).foregroundStyle(P.ink2)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    var talkHint: String {
        if let issue = state.shortcutNote { return issue }
        let key = state.companion.talk.display
        return micGranted ? tr("按住 \(key) 说话", "Hold \(key) to talk")
            : tr("开启麦克风后，按住 \(key) 说话", "Allow microphone access to talk with \(key)")
    }

    var speechNote: String {
        state.speechModel.isEmpty && !state.voiceLocal
            ? tr("仅在选择后下载。稍后可以在语音设置中更改。", "Nothing downloads until you pick a model. You can continue without one and pick it later in Settings > Voice.")
            : tr("语音留在本机，连续语音关闭，转写的文字仍会发送给所选模型。", "Your voice stays on this Mac, so Live mode stays off. The text of what you say still goes to your model.")
    }
}
