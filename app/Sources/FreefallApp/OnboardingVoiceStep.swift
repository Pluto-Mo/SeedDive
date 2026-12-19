import FreefallClient
import FreefallCore
import SwiftUI

/// Step 3, Voice: the talk shortcut, then speech to text. The on-device
/// models are the installer from Settings > Voice (`SpeechModels`): size,
/// installed state, the recommended default, download progress and Cancel.
/// Nothing downloads until the user picks a model, and nothing is bundled in
/// the DMG; every file is checked against its SHA-256 by the brain before it
/// counts. Continuing with no model is fine: speech then goes to the cloud,
/// or the user types instead.
extension OnboardingView {
    @ViewBuilder var voiceStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName:"waveform").font(.system(size: 17, weight:.semibold)).foregroundStyle(P.accent)
                Text(tr("按住", "Hold")).font(.system(.title3, weight: .semibold)).foregroundStyle(SetupTheme.ink)
                if state.companion.talk == .defaultTalk {
                    SeedKeycap(text: "⌃ control")
                    Text("+").font(.title3).foregroundStyle(SetupTheme.ink2)
                    SeedKeycap(text: "space")
                } else {
                    SeedKeycap(text: state.companion.talk.display)
                }
                Text(tr("在任何应用里说话", "to talk, in any app.")).font(.system(.title3, weight: .semibold)).foregroundStyle(SetupTheme.ink)
            }
            .accessibilityElement(children: .ignore)
            .obLabel(tr("按住 \(state.companion.talk.display) 说话。","Hold \(state.companion.talk.words) to talk, in any app. Change it in Settings > Shortcuts."))

            speechModelList

            SetupSwitch(title: tr("朗读回复", "Also speak replies"), detail: tr("回复始终显示为文字，开启后还会读给你听。", "Off by default. Answers are always written on screen; this reads them out loud too."),
                     isOn: $state.voiceOn, hint: tr("打开或关闭朗读，始终保留文字。", "Turns spoken replies on or off. Answers stay written on screen either way."))
            if state.voiceOn {
                HStack(spacing: 12) {
                    if state.singlePlatform {
                        Label(tr("本机系统语音","On this Mac"), systemImage:"desktopcomputer").font(T.callout).foregroundStyle(P.ink2)
                        Spacer()
                    } else {
                    SetupSegments(label: tr("朗读方式", "Reply voice"), options: [(SpeechSettings.Engine.system, tr("本机系统语音", "On this Mac")), (.openai, "OpenAI")],
                               selection: Binding(get: { state.voiceEngine }, set: { e in
                                   state.voiceEngine = e
                                   state.voiceName = ""
                               }))
                    }
                    Button { state.playTestReply() } label: {
                        Label(tr("试听", "Play a test reply"), systemImage: "speaker.wave.2.fill").labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(SetupSecondaryButton())
                    .obControl(tr("试听", "Play a test reply"), hint: tr("朗读示例，不会打开麦克风。", "Speaks one sample line in the chosen voice. No microphone needed."))
                }
                Text(voiceNote).font(.callout).foregroundStyle(SetupTheme.ink2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { if !isStatic { speech.refresh() } }
    }

    var voiceNote: String {
        if state.singlePlatform || state.voiceEngine == .system { return tr("朗读由本机完成，回复文字不会额外发往云端。", "Spoken on this Mac. Nothing leaves it.") }
        return state.keyIsSaved("OPENAI_API_KEY")
            ? tr("每次朗读都会把回复文字发给 OpenAI。", "Each reply's text goes to OpenAI.") : tr("需要 OpenAI 密钥，添加之前由本机朗读。", "Needs an OpenAI key. Until then it speaks on this Mac.")
    }

    // MARK: Speech to text

    @ViewBuilder var speechModelList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(tr("语音转文字", "Speech to text")).font(.system(.headline)).foregroundStyle(SetupTheme.ink)
                .obLabel(tr("语音转文字", "Speech to text")).accessibilityAddTraits(.isHeader)
            if !speech.available {
                Text(tr("本机转写需要 Python 3.12 或 3.13，可改用云端或稍后设置。", "On-device speech needs Python 3.12 or 3.13 in this brain. You can still use the cloud, or set it up later in Settings > Voice."))
                    .font(.callout).foregroundStyle(SetupTheme.ink2).fixedSize(horizontal: false, vertical: true)
            } else if speech.needsRuntime {
                Text(tr("当前服务未安装本机转写组件，可使用云端或打包版本。", "On-device speech is not part of this brain. Freefall.dmg includes it. You can still use the cloud."))
                    .font(.callout).foregroundStyle(SetupTheme.ink2).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 0) {
                ForEach(Array(LocalSpeechModel.all.enumerated()), id: \.element.id) { i, m in
                    if i > 0 { Rectangle().fill(SetupTheme.line).frame(height: 1).padding(.leading, 14) }
                    speechRow(m)
                }
                Rectangle().fill(SetupTheme.line).frame(height: 1).padding(.leading, 14)
                cloudRow
            }
            .background(RoundedRectangle(cornerRadius: 14).fill(SetupTheme.card))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(SetupTheme.line, lineWidth: 1))
            Text(speechNote).font(.callout).foregroundStyle(SetupTheme.ink2).fixedSize(horizontal: false, vertical: true)
        }
    }

    var speechNote: String {
        state.speechModel.isEmpty && !state.voiceLocal
            ? tr("仅在选择后下载。稍后可以在语音设置中更改。", "Nothing downloads until you pick a model. You can continue without one and pick it later in Settings > Voice.")
            : tr("语音留在本机，连续语音关闭，转写的文字仍会发送给所选模型。", "Your voice stays on this Mac, so Live mode stays off. The text of what you say still goes to your model.")
    }

    func speechRow(_ m: LocalSpeechModel) -> some View {
        let s = speech.state(m.id)
        let inUse = state.speechModel == m.id && s == .ready
        return HStack(spacing: 12) {
            Image(systemName: inUse ? "checkmark.circle.fill" : "waveform")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(inUse ? SetupTheme.accentText : SetupTheme.ink2)
                .frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(m.name).font(.system(.body, weight: .semibold)).foregroundStyle(SetupTheme.ink)
                    Text(m.isDefault && !SeedLanguage.chinese ? tr("推荐  \(m.size)", "Recommended · \(m.size)") : m.size).font(.callout).foregroundStyle(SetupTheme.ink2)
                }
                if case .downloading(let p) = s {
                    HStack(spacing: 8) {
                        SetupProgressBar(value: p).frame(width: 180)
                        Text(tr("已下载 \(Int(p * 100))%", "Downloading \(Int(p * 100))%")).font(.callout.monospacedDigit()).foregroundStyle(SetupTheme.ink2)
                    }
                } else if case .failed(let why) = s {
                    Text(why).font(.callout).foregroundStyle(SetupTheme.ink).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(m.displayNote).font(T.caption).foregroundStyle(SetupTheme.ink2).lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            speechAction(m, s, inUse: inUse)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder func speechAction(_ m: LocalSpeechModel, _ s: SpeechModelState, inUse: Bool) -> some View {
        switch s {
        case .checking, .unavailable:
            if speech.available && !speech.needsRuntime && !isStatic { ProgressView().controlSize(.small) }
        case .missing, .failed:
            Button(s == .missing ? tr("下载", "Download") : tr("重试", "Try again")) { download(m) }
                .buttonStyle(SetupSecondaryButton())
                .disabled(speech.working != nil || speech.needsRuntime || !speech.available)
                .obControl(tr("下载 \(m.name)", "Download \(m.name)"), hint: tr("从 Hugging Face 下载 \(m.size) 并校验文件，本机完成转写。", "Downloads \(m.size) once from Hugging Face, checks every file, then keeps your voice on this Mac"))
        case .downloading:
            Button(tr("取消", "Cancel")) { speech.cancel() }
                .buttonStyle(SetupSecondaryButton())
                .obControl(tr("取消下载", "Cancel download"), hint: tr("停止下载 \(m.name)，不会保留未完成文件。", "Stops the \(m.name) download. Nothing half-downloaded is kept."))
        case .ready:
            if inUse {
                SetupStatus(on: true, onText: tr("使用中", "In use")).obLabel(tr("正在使用 \(m.name)", "\(m.name): in use"))
            } else {
                Button(tr("使用", "Use")) { state.speechModel = m.id }
                    .buttonStyle(SetupSecondaryButton())
                    .obControl(tr("使用 \(m.name)", "Use \(m.name)"), hint: tr("使用已下载的本机模型转写。", "Already on this Mac. Turns your speech into text here."))
            }
        }
    }

    func download(_ m: LocalSpeechModel) {
        speech.install(m.id) { [state] in state.speechModel = m.id }
    }

    var cloudRow: some View {
        let on = state.speechModel.isEmpty && !state.voiceLocal
        return HStack(spacing: 12) {
            Image(systemName: on ? "checkmark.circle.fill" : "cloud")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(on ? SetupTheme.accentText : SetupTheme.ink2)
                .frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(state.usesDoubaoLive ? tr("云端 · 豆包 Seed","Cloud · Doubao Seed") : tr("云端","Cloud")).font(.system(.body, weight: .semibold)).foregroundStyle(SetupTheme.ink)
                Text(tr("无需下载。语音发送给你同意的服务商。", "No download. Your voice goes with your request, to the companies you agreed to."))
                    .font(.callout).foregroundStyle(SetupTheme.ink2).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            if on {
                SetupStatus(on: true, onText: tr("使用中", "In use")).obLabel(tr("云端转写，使用中", "Cloud speech to text: in use"))
            } else {
                Button(tr("使用", "Use")) { state.speechModel = ""; if state.voiceLocal { state.setVoiceLocal(false) } }
                    .buttonStyle(SetupSecondaryButton())
                    .obControl(tr("使用云端转写", "Use cloud speech to text"), hint: tr("录音会和请求一并发往云端。", "Sends your voice with your request instead of keeping it on this Mac"))
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
    }
}

/// A thin progress bar drawn in SwiftUI (so it also renders to PNG).
struct SetupProgressBar: View {
    let value: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(SetupTheme.line)
                Capsule().fill(P.primaryFill).frame(width: g.size.width * min(1, max(0, value)))
            }
        }
        .frame(height: 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("下载进度", "Download progress"))
        .accessibilityValue("\(Int(value * 100)) percent")
    }
}
