import FreefallClient
import FreefallCore
import SwiftUI

extension SettingsView {
    private var microphoneName: String {
        guard let uid = state.companion.microphoneUID else { return tr("系统默认", "System default") }
        return microphoneList.first { $0.uid == uid }?.name ?? tr("已断开，使用系统默认", "Disconnected (system default)")
    }

    private var spokenLanguage: String {
        if state.voiceLanguage.isEmpty { return tr("自动检测", "Detect automatically") }
        let name = BrainLaunch.Voice.languages.first { $0.code == state.voiceLanguage }?.name ?? state.voiceLanguage
        return tr(Locale(identifier: "zh-Hans").localizedString(forLanguageCode: state.voiceLanguage) ?? name, name)
    }

    @ViewBuilder var voice: some View {
        PreferenceGroup(tr("声音输入", "Audio input"), icon: "mic") {
            PreferenceRow(tr("麦克风", "Microphone")) {
                Picker(tr("麦克风", "Microphone"), selection: Binding(get: { state.companion.microphoneUID ?? "" },
                                                                set: { state.companion.microphoneUID = $0.isEmpty ? nil : $0 })) {
                    Text(tr("系统默认", "System default")).tag("")
                    ForEach(microphoneList) { Text($0.name).tag($0.uid) }
                    if let uid = state.companion.microphoneUID, MicrophoneChoice.resolve(uid: uid, in: microphoneList) == nil {
                        Text(tr("已断开，使用系统默认", "Disconnected (system default)")).tag(uid)
                    }
                }.seedPicker(tr("麦克风", "Microphone"), value: microphoneName).frame(width: 231)
            }
            PreferenceRow(tr("输入格式", "Format")) {
                Text(tr("24 kHz · 单声道 · 40 ms", "24 kHz · mono · 40 ms")).font(T.mono).foregroundStyle(P.ink2)
            }
            PreferenceHint(tr("按住说话时录音。开启连续语音后，麦克风会保持打开。设备断开时回到系统默认输入。",
                              "The mic opens while you hold the talk keys and stays open in Live. If disconnected, the system input takes over."))
        }.onAppear { if !preview { microphoneList = state.microphones.inputDevices() } }
        PreferenceGroup(tr("语音转文字", "Speech to text"), icon: "waveform") {
            PreferenceRow(tr("口语语言", "Spoken language")) {
                Picker(tr("口语语言", "Spoken language"), selection: Binding(get: { state.voiceLanguage }, set: { code in
                    state.voiceLanguage = code
                    state.brainSettingsChanged()
                })) {
                    ForEach(BrainLaunch.Voice.languages, id: \.code) { option in
                        let name = option.code == "" ? "自动检测" : Locale(identifier: "zh-Hans").localizedString(forLanguageCode: option.code) ?? option.name
                        Text(tr(name, option.name)).tag(option.code)
                    }
                }.seedPicker(tr("口语语言", "Spoken language"), value: spokenLanguage).frame(width: 231)
            }
            PreferenceSwitch(tr("使用本机 Whisper 服务", "Use a local Whisper server"),
                             tr("请先在 \(BrainLaunch.Voice.localURL) 配置服务。音频仅留在本机，转写文字发给规划模型。此时无法使用连续语音。",
                                "Set up Whisper at \(BrainLaunch.Voice.localURL) first. Audio stays on this Mac. Only the transcript goes to your model. Live stays off."),
                             Binding(get: { state.voiceLocal }, set: { state.setVoiceLocal($0) }))
            if let m = LocalSpeechModel.named(state.speechModel) {
                PreferenceHint(tr("下方已选择 \(m.name)，会优先使用该模型，连续语音仍然关闭。",
                                  "\(m.name) below takes precedence and keeps Live off even if you turn this switch off."))
            }
        }
        if state.providerSpec == LiveProviders.doubao {
            PreferenceGroup(tr("豆包连续语音", "Doubao Live"), icon: "waveform.and.mic") {
                PreferenceSwitch(tr("使用豆包 Seed 处理连续语音", "Use Doubao Seed for Live"),
                                 tr("在指令面板打开连续语音后，停顿时将一段录音发送到火山方舟。执行请求时再发送当前画面。再次说话可打断，回复由本机朗读。",
                                    "Start Live in the command panel. Each pause sends a voice clip to Volcengine Ark. Accepted requests send a fresh screen. Speak to interrupt. Replies use the system voice."),
                                 Binding(get: { state.doubaoLive }, set: {
                                     state.doubaoLive = $0
                                     state.brainSettingsChanged()
                                 }))
                .disabled(state.live || state.wantsLive || state.listening || state.current != nil
                          || state.voiceKeptLocal || state.voiceStaysLocal || state.status == .connecting)
            }
        }
        SpeechRecognitionSection(state: state)
        spokenReplies
    }

    var cloudSpeechNote: String {
        if state.usesDoubaoLive {
            return tr("豆包连续语音由本机朗读，不会把回复发给 OpenAI。",
                      "Doubao Live uses On this Mac for spoken replies and never sends them to OpenAI.")
        }
        return tr("每段回复文字会使用你的密钥发送到 OpenAI。按说话快捷键或 Esc 停止。",
                  "Each reply goes to OpenAI with your key. The talk keys or Esc stop it at once.")
    }

    var spokenReplies: some View {
        PreferenceGroup(tr("朗读回复", "Spoken replies"), icon: "speaker.wave.2") {
            PreferenceSwitch(tr("朗读回复", "Speak replies"), tr("始终显示文字，开启后同时朗读。", "The text stays visible while you listen."), $state.voiceOn)
            let local = state.speechSettings.engine == .system
            PreferenceRow(tr("朗读方式", "Voice engine")) {
                if state.singlePlatform {
                    StatusTag(text: tr("本机系统语音", "On this Mac"), color: P.accent, symbol: "desktopcomputer")
                } else {
                    SetupSegments(label: tr("朗读方式", "Voice engine"), options: [(SpeechSettings.Engine.system, tr("本机系统语音", "On this Mac")), (.openai, "OpenAI")],
                                  selection: $state.voiceEngine).frame(width: 262)
                        .disabled(!state.voiceOn)
                        .onChange(of: state.voiceEngine) { _, _ in state.voiceName = "" }
                }
            }
            PreferenceRow(tr("声音", "Voice")) {
                let voices = local && !preview ? SystemSpeech.voices : []
                let voice = Binding(get: {
                    if local { return voices.contains { $0.id == state.voiceName } ? state.voiceName : "" }
                    return SpeechSettings.cloudVoices.contains(state.voiceName) ? state.voiceName : ""
                }, set: { state.voiceName = $0 })
                Picker(tr("声音", "Voice"), selection: voice) {
                    Text(tr("默认", "Default")).tag("")
                    if local {
                        ForEach(voices, id: \.id) { v in Text(v.name).tag(v.id) }
                    } else {
                        ForEach(SpeechSettings.cloudVoices, id: \.self) { Text($0.capitalized).tag($0) }
                    }
                }.seedPicker(tr("声音", "Voice"), value: voice.wrappedValue.isEmpty ? tr("默认", "Default")
                                  : voices.first { $0.id == state.voiceName }?.name ?? voice.wrappedValue.capitalized).frame(width: 211)
                Button(tr("试听", "Play sample")) { state.playTestReply() }
                    .accessibilityHint(tr("用所选声音朗读示例，无需麦克风。", "Speak a sample in the chosen voice, without the mic."))
            }.disabled(!state.voiceOn)
            PreferenceRow(tr("语速", "Speech rate")) {
                Text(tr("慢", "Slow")).font(T.caption).foregroundStyle(P.ink3)
                SeedRange(value: $state.voiceRate).frame(width: 180, height: 28).accessibilityLabel(tr("语速", "Speech rate"))
                Text(tr("快", "Fast")).font(T.caption).foregroundStyle(P.ink3)
            }.disabled(!state.voiceOn)
            PreferenceHint(local ? tr("使用系统朗读时无需密钥，回复文字不会额外发往云端。按说话快捷键或 Esc 停止。",
                                      "System speech uses no key and sends no text off this Mac. The talk keys or Esc stop it.")
                : state.keyIsSaved("OPENAI_API_KEY") ? cloudSpeechNote
                : tr("请在模型设置中添加 OpenAI 密钥，添加前由本机朗读。", "Add an OpenAI key in Models. Until then this Mac speaks replies."))
        }
    }
}
