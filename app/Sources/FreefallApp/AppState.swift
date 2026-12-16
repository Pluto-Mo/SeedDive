import AppKit
import AVFoundation
import Combine
import FreefallClient
import FreefallCore
import Security

/// One executed line and its six clocks (ms), for the popover and History.
struct Step: Identifiable, Codable, Equatable {
    enum Status: String, Codable { case done, active, waiting, todo, failed }
    var id: String  // cmd_id
    var line: String
    var text: String  // plain words: "Typed \"Jev\""
    var status: Status
    var ok = true
    var via = ""
    var see: Double?, send: Double?, think: Double?, act: Double?, app: Double?, check: Double?
    var waitedMs: Double?  // confirmation wait inside Act
    var totalMs: Double { [see, send, think, act, app, check].compactMap { $0 }.reduce(0, +) }
}

struct TaskRecord: Identifiable, Codable, Equatable {
    /// A UUID the app assigns when it first sees the task. Older history.json
    /// records kept the brain's task id here; they still load.
    var id: String
    /// "<brain session>/<task id>": the brain numbers tasks from 1 in every
    /// session, so the raw task id is not unique. Nil in older records.
    var run: String?
    var title: String
    var state: String  // active | queued | done | stopped
    var started: Date
    var ended: Date?
    var mode: String
    var notes: [String] = []
    var steps: [Step] = []
    var duration: Double { (ended ?? Date()).timeIntervalSince(started) }
    var landed: Bool { state == "done" }
}

/// History bookkeeping: brain events land on the record of their own run.
enum TaskBook {
    static func run(session: String?, task: String) -> String { "\(session ?? "")/\(task)" }

    /// Applies a task update; a task first seen gets a new record (fresh
    /// UUID, start time and mode) even when an older run had the same task id.
    static func update(_ t: TaskUpdated, session: String?, mode: String, in tasks: inout [TaskRecord], now: Date = Date()) {
        let key = run(session: session, task: t.task_id)
        if let i = tasks.firstIndex(where: { $0.run == key }) {
            tasks[i].state = t.state
            tasks[i].title = t.title
            if let n = t.notes { tasks[i].notes = n }
            if t.state == "done" || t.state == "stopped" { tasks[i].ended = tasks[i].ended ?? now }
        } else {
            let ended: Date? = t.state == "done" || t.state == "stopped" ? now : nil
            tasks.insert(TaskRecord(id: UUID().uuidString, run: key, title: t.title, state: t.state, started: now, ended: ended,
                                    mode: mode, notes: t.notes ?? []), at: 0)
        }
    }

    /// A closed session cannot report its last task updates. Retire only
    /// its unfinished records. Task IDs are reused by the next connection.
    @discardableResult
    static func retire(session: String?, in tasks: inout [TaskRecord], now: Date = Date()) -> Bool {
        guard let session else { return false }
        let prefix = run(session: session, task: "")
        var changed = false
        for i in tasks.indices where tasks[i].run?.hasPrefix(prefix) == true
            && (tasks[i].state == "active" || tasks[i].state == "queued") {
            tasks[i].state = "stopped"
            tasks[i].ended = now
            changed = true
        }
        return changed
    }

    /// The active task of this session (never a stale record from history).
    static func activeIndex(session: String?, in tasks: [TaskRecord]) -> Int? {
        let prefix = run(session: session, task: "")
        return tasks.firstIndex { $0.state == "active" && ($0.run?.hasPrefix(prefix) ?? false) }
    }

    /// Records a finished command as a step of the active task, matching
    /// command ids within that record only.
    static func record(_ step: Step, session: String?, in tasks: inout [TaskRecord]) {
        guard let i = activeIndex(session: session, in: tasks) else { return }
        if let j = tasks[i].steps.firstIndex(where: { $0.id == step.id }) { tasks[i].steps[j] = step } else { tasks[i].steps.append(step) }
    }

    /// The step a clock report belongs to: command ids restart with each
    /// brain session, so only this session's records are searched.
    static func stepIndex(cmd: String, session: String?, in tasks: [TaskRecord]) -> (Int, Int)? {
        let prefix = run(session: session, task: "")
        for i in tasks.indices where tasks[i].run?.hasPrefix(prefix) ?? false {
            if let j = tasks[i].steps.firstIndex(where: { $0.id == cmd }) { return (i, j) }
        }
        return nil
    }
}

enum ConnectionStatus: Equatable { case off, connecting, connected, unreachable(String) }

enum ArkSpeechCaption {
    static let listening = "正在听你说…"
    static let recognizing = "正在理解语音和当前画面…"

    /// An echo or a conversation in the room may intentionally have no transcript.
    static func afterListeningResumes(_ text: String) -> String {
        text == listening || text == recognizing ? "" : text
    }
}

/// One recording gesture. Only timing and delivery state survive a packet.
/// The audio callback stamps the packet, then the main queue handles it.
final class ArkMicRound {
    let continuous: Bool
    private var readyAt: TimeInterval?
    private var lastPacket: TimeInterval
    private(set) var sentAudio = false

    init(continuous: Bool, now: TimeInterval) {
        self.continuous = continuous
        lastPacket = now
    }

    func liveStarted(at time: TimeInterval) {
        if continuous && readyAt == nil { readyAt = time }
    }

    func stalled(at time: TimeInterval) -> Bool { time - lastPacket >= 2.5 }

    func receive(_ pcm: Data, at time: TimeInterval) -> (level: Double, send: Bool)? {
        guard !pcm.isEmpty, pcm.count.isMultiple(of: 2) else { return nil }
        lastPacket = max(lastPacket, time)  // quiet audio still proves the tap is running
        var samples = [Int16](repeating: 0, count: pcm.count / 2)
        _ = samples.withUnsafeMutableBytes { pcm.copyBytes(to: $0) }  // macOS is little-endian
        // Before live.state the brain would store the audio as push-to-talk.
        let send = continuous ? (readyAt.map { time >= $0 } ?? false) : (sentAudio || samples.contains { $0 != 0 })
        sentAudio = sentAudio || send
        return (AudioLevel.level(samples), send)
    }

    static func bars(_ level: Double) -> Int { min(5, max(0, Int(ceil(level * 7)))) }
}

/// Scope pending user actions to one connection attempt. Replacing a mode
/// or target revokes both unsubmitted text and delayed connect callbacks.
struct AppSessionRequests {
    private(set) var attempt = UUID()
    private(set) var started = false
    private(set) var pendingID = UUID()
    var text: [String] = [] {
        didSet { pendingID = UUID() }
    }

    func stillPending(_ id: UUID) -> Bool {
        pendingID == id && !text.isEmpty
    }

    mutating func begin() -> UUID {
        started = true
        attempt = UUID()
        return attempt
    }

    mutating func revoke() {
        attempt = UUID()
        text.removeAll()
    }

    mutating func take(ready: Bool) -> [String] {
        guard ready else { return [] }
        defer { text.removeAll() }
        return text
    }
}

/// The brain uses Listening between tasks even when the client microphone is closed.
struct MenuBarActivity {
    let label: BuddyState
    let microphoneOpen: Bool

    var displayLabel: BuddyState {
        guard label == .idle || label == .listening else { return label }
        return microphoneOpen ? .listening : .idle
    }

    var isActive: Bool {
        microphoneOpen || label == .thinking || label == .working || label == .waiting
    }
}

/// Text and read-only guidance do not need permission to use the microphone.
enum ArkAccess {
    static func microphoneReady(status: ConnectionStatus, sessionStarted: Bool, needsFrame: Bool, frameReady: Bool) -> Bool {
        status == .connected && sessionStarted && (!needsFrame || frameReady)
    }

    static func needsTarget(_ capture: CaptureMode, app: String?) -> Bool {
        capture == .app && (app?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    static func missing(screen: Bool, accessibility: Bool, microphone: Bool,
                        mode: InputMode, voice: Bool) -> String? {
        var names: [String] = []
        if !screen { names.append("屏幕录制") }
        if (mode == .background || mode == .drive) && !accessibility { names.append("辅助功能") }
        if voice && !microphone { names.append("麦克风") }
        return names.isEmpty ? nil : "请先允许" + names.joined(separator: "、") + "。"
    }
}

/// App-wide state. Settings persist in UserDefaults, history in Application
/// Support, API keys in the Keychain (never in files).
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var mode: InputMode {
        didSet {
            defaults.set(mode.rawValue, forKey: "mode")
            if mode != oldValue { changeSession() }
        }
    }
    @Published var brainURL: String { didSet { defaults.set(brainURL, forKey: "brainURL") } }
    @Published var provider: String {
        didSet {
            defaults.set(provider, forKey: "provider")
            // A previous provider must not keep the microphone or screen while
            // a different provider or its disclosure is being configured.
            if oldValue != provider, singleProvider || BrainLaunch.provider(named: oldValue).singleProvider {
                barDetail = ""
                arkPermissionNote = nil
                arkCaptureIssue = nil
                arkFrameReady = false
                hideBar()
                revokeSession()
            }
        }
    }
    @Published var model: String { didSet { defaults.set(model, forKey: "model") } }
    @Published var driveConsent: Bool { didSet { defaults.set(driveConsent, forKey: "driveConsent"); if !driveConsent && mode == .drive { mode = .background } } }
    /// Ask before sending, deleting, paying or entering credentials (default
    /// on). Off: Freefall never asks. Sent to the brain in session.create.
    @Published var confirmRisky: Bool { didSet { defaults.set(confirmRisky, forKey: "confirmRisky"); captureChanged(oldValue != confirmRisky) } }
    @Published var countdown: Int { didSet { defaults.set(countdown, forKey: "countdown") } }
    @Published var showBuddy: Bool { didSet { defaults.set(showBuddy, forKey: "showBuddy"); overlay.model.visible = showBuddy } }
    @Published var followCursor: Bool { didSet { defaults.set(followCursor, forKey: "followCursor"); overlay.model.followPointer = followCursor } }
    @Published var speed: Double { didSet { defaults.set(speed, forKey: "speed") } }
    @Published var letModelSeeFreefall: Bool { didSet { defaults.set(letModelSeeFreefall, forKey: "seeFreefall") } }
    @Published var onboarded: Bool { didSet { defaults.set(onboarded, forKey: "onboarded") } }
    /// `screen` (default): the whole display goes to the model. `app`: Private
    /// mode, only `privateApp`'s windows.
    @Published var captureMode: CaptureMode { didSet { defaults.set(captureMode.rawValue, forKey: "captureMode"); captureChanged(oldValue != captureMode) } }
    @Published var privateApp: String { didSet { defaults.set(privateApp, forKey: "privateApp"); captureChanged(oldValue != privateApp && captureMode == .app) } }
    /// The companies the user accepted in the disclosure (what Freefall
    /// sends, and to whom). Stored as a set, so turning Live on or switching
    /// the model to a company not in it asks again before any frame or audio
    /// goes there.
    @Published var consent: Disclosure.Consent {
        didSet { defaults.set(consent.stored, forKey: "disclosureRecipients") }
    }
    /// Live was asked for, but its company is not accepted yet: the
    /// disclosure names it, and accepting turns Live on.
    @Published var wantsLive = false
    /// Who receives data right now (with the Live model while Live is on or asked for).
    var shownRecipients: [String] { recipients(includeLive: live || wantsLive) }
    /// Accepted, and the acceptance covers everyone who would receive data now.
    /// No frame is sent before this (connect() waits for it).
    var disclosureAccepted: Bool { consent.covers(shownRecipients) }
    /// Set when something wanted to connect before the disclosure was accepted.
    @Published var needsDisclosure = false
    /// Shows the disclosure window (set by the app delegate).
    var showDisclosure: () -> Void = {}
    var releaseCommandFocus: () -> Void = {}
    var showSettings: (SettingsView.Pane) -> Void = { _ in }
    @Published var settingsPane: SettingsView.Pane? = .general
    var showBar: () -> Void = {}
    var hideBar: () -> Void = {}
    @Published var barDetail = ""
    @Published var barHidden = false
    @Published var arkPermissionNote: String?
    @Published var arkCaptureIssue: String?
    @Published var arkFrameReady = false
    @Published var arkStartupSlow = false

    /// Never queue an operation behind a permission prompt, or start a mic
    /// merely because a system dialog was approved after a key release.
    func arkReady(voice: Bool) -> Bool {
        guard usesArk else { return true }
        arkPermissionNote = ArkAccess.missing(screen: CGPreflightScreenCaptureAccess(),
            accessibility: AXIsProcessTrusted(), microphone: MicStreamer.permission == .authorized,
            mode: effectiveMode, voice: voice)
        guard let message = arkPermissionNote else { return true }
        wantsLive = false
        if live { endLive(notify: true) }
        if listening { silenceInput(); session?.userStop() }
        failPending(message)
        barDetail = message
        if session == nil { status = .off }
        revealBar()
        showDisclosure()
        return false
    }

    func retryArkAccess() {
        guard usesArk else { return }
        wantsLive = false
        arkPermissionNote = nil
        liveDetail = nil
        barDetail = ""
        connect()
    }

    func minimizeBar() {
        stop()
        barHidden = true
        hideBar()
    }

    func revealBar() {
        guard usesArk else { return }
        barHidden = false
        showBar()
    }

    @Published var autoStartBrain: Bool { didSet { defaults.set(autoStartBrain, forKey: "autoStartBrain") } }
    /// How much pointer motion counts as "you took control" in Drive and Dry-run.
    @Published var pointerTolerance: PointerTolerance {
        didSet {
            defaults.set(pointerTolerance.rawValue, forKey: "pointerTolerance")
            if pointerTolerance != oldValue, session != nil { connect() }  // the input tap reads it at session start
        }
    }

    // Spoken replies (Settings > Voice). Applied to the next session.
    @Published var voiceOn: Bool { didSet { defaults.set(voiceOn, forKey: "voiceOn"); speechChanged() } }
    @Published var voiceEngine: SpeechSettings.Engine { didSet { defaults.set(voiceEngine.rawValue, forKey: "voiceEngine"); speechChanged() } }
    @Published var voiceName: String { didSet { defaults.set(voiceName, forKey: "voiceName"); speechChanged() } }
    @Published var voiceRate: Double { didSet { defaults.set(voiceRate, forKey: "voiceRate"); speechChanged() } }

    var speechSettings: SpeechSettings {
        if singleProvider {
            return SpeechSettings(enabled: voiceOn, engine: .system,
                                  voice: voiceEngine == .system && !voiceName.isEmpty ? voiceName : nil, rate: voiceRate)
        }
        return SpeechSettings(enabled: voiceOn, engine: voiceEngine, voice: voiceName.isEmpty ? nil : voiceName, rate: voiceRate)
    }

    /// The running session keeps its engine; swap it for the new settings.
    func speechChanged() {
        session?.setSpeech(speechSettings, key: { KeychainStore.read(account: "OPENAI_API_KEY") })
    }

    @Published var status: ConnectionStatus = .off
    @Published var label: BuddyState = .idle
    @Published var tasks: [TaskRecord] = []
    @Published var draft = ""
    @Published var listening = false
    @Published var live = false
    @Published var liveReady = false
    @Published var liveDetail: String?
    @Published var liveProvider: String { didSet { defaults.set(liveProvider, forKey: "liveProvider") } }
    /// One line about the brain: who runs it, or what went wrong, in plain words.
    @Published var brainNote: String?
    /// "Use my ChatGPT plan": is the user's Codex CLI there and signed in (category only).
    @Published var chatgptSignIn: ChatGPTPlan.SignIn = .unchecked
    /// The first-run dry run: nil = not run, else what happened.
    @Published var demo: DemoState = .idle

    enum DemoState: Equatable { case idle, running, done(planned: Int, said: String), failed(String) }

    let defaults = UserDefaults.standard
    let overlay = OverlayController()
    let brain = BrainProcess()
    private var requests = AppSessionRequests()
    private var pendingText: [String] {
        get { requests.text }
        set { requests.text = newValue }
    }
    var forcedMode: InputMode?
    var session: ClientSession?
    private var mic: MicStreamer?
    private var micRound: ArkMicRound?
    private var micTimer: Timer?
    private weak var closingLive: ClientSession?
    @Published private(set) var micBars: Int?
    var audioSeq: UInt32 = 0
    var confirmStarted: [String: Date] = [:]
    /// The brain session task and command ids belong to (set on connect).
    var brainSession: String?

    init() {
        let d = UserDefaults.standard
        let savedMode = InputMode(rawValue: d.string(forKey: "mode") ?? "") ?? .background
        mode = savedMode == .drive && !d.bool(forKey: "driveConsent") ? .background : savedMode
        brainURL = d.string(forKey: "brainURL") ?? Freefall.defaultBrainURL
        provider = d.string(forKey: "provider") ?? "OpenAI"
        model = d.string(forKey: "model") ?? BrainLaunch.provider(named: d.string(forKey: "provider") ?? "OpenAI").defaultModel
        driveConsent = d.bool(forKey: "driveConsent")
        confirmRisky = d.object(forKey: "confirmRisky") as? Bool ?? true
        countdown = d.object(forKey: "countdown") as? Int ?? 3
        showBuddy = d.object(forKey: "showBuddy") as? Bool ?? true
        followCursor = d.object(forKey: "followCursor") as? Bool ?? true
        speed = d.object(forKey: "speed") as? Double ?? 0.5
        letModelSeeFreefall = d.bool(forKey: "seeFreefall")
        onboarded = d.bool(forKey: "onboarded")
        captureMode = CaptureMode(rawValue: d.string(forKey: "captureMode") ?? "") ?? .defaultMode
        privateApp = d.string(forKey: "privateApp") ?? ""
        consent = Disclosure.Consent()
        liveProvider = LiveProviders.forApp(d.string(forKey: "liveProvider"))
        autoStartBrain = d.object(forKey: "autoStartBrain") as? Bool ?? true
        voiceOn = d.object(forKey: "voiceOn") as? Bool ?? true
        voiceEngine = SpeechSettings.Engine(rawValue: d.string(forKey: "voiceEngine") ?? "") ?? .system  // cloud is opt-in
        voiceName = d.string(forKey: "voiceName") ?? ""
        voiceRate = d.object(forKey: "voiceRate") as? Double ?? 0.5
        pointerTolerance = PointerTolerance(rawValue: d.string(forKey: "pointerTolerance") ?? "") ?? .standard
        tasks = HistoryStore.load()
        // Before the set existed a plain flag was stored. An old `true`
        // counts as accepted for the current recipients (Live off): turning
        // Live on, or a new company, asks again.
        consent = Disclosure.Consent.load(stored: d.stringArray(forKey: "disclosureRecipients"),
                                          legacyAccepted: !singleProvider && d.bool(forKey: "disclosureAccepted"),
                                          legacyRecipients: { self.recipients(includeLive: false) })
        if d.object(forKey: "disclosureAccepted") != nil {
            d.set(consent.stored, forKey: "disclosureRecipients")
            d.removeObject(forKey: "disclosureAccepted")
        }
    }

    var providerSpec: String { BrainLaunch.spec(provider: provider, model: model) }
    var profile: BrainLaunch.Provider { BrainLaunch.provider(named: provider) }
    var usesArk: Bool { profile.vendor == "ark" }
    var singleProvider: Bool { profile.singleProvider }
    var platformName: String { usesArk ? "火山方舟" : "千问 AI 平台" }
    var keyTitle: String { usesArk ? "方舟" : "千问" }
    var liveTitle: String { usesArk ? "豆包 · 连续语音" : "Live · 千问实时语音" }
    var liveHint: String { usesArk ? "按句发给豆包，开口可打断" : "持续发送麦克风音频和定期截取的画面" }
    var selectedLiveProvider: String { LiveProviders.forApp(liveProvider, planner: providerSpec) }

    // MARK: - What leaves the Mac

    /// Who receives data: the model's company, the Live model's (only while
    /// Live is on), and OpenAI when its key is saved (speech-to-text and the
    /// safety check).
    func recipients(includeLive: Bool) -> [String] {
        Disclosure.recipients(provider: provider, model: model, liveProvider: includeLive ? selectedLiveProvider : nil,
                              openAIKey: !singleProvider && KeychainStore.has(account: "OPENAI_API_KEY"), localBaseURL: localBaseURL)
    }

    /// Where the Local (Ollama) model runs, as the brain will read it.
    var localBaseURL: String? {
        let config = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/freefall/config.toml")
        return Disclosure.ollamaBaseURL(env: ProcessInfo.processInfo.environment,
                                        configText: try? String(contentsOf: config, encoding: .utf8))
    }

    var disclosureText: String { Disclosure.firstRun(recipients: shownRecipients) }

    /// The app Private mode shares, nil when none is picked.
    var sharedApp: String? { privateApp.isEmpty ? nil : privateApp }

    var menuBarActivity: MenuBarActivity {
        MenuBarActivity(label: status == .connected ? label : .idle, microphoneOpen: listening || live)
    }

    /// The streaming indicator line, while connected.
    var sendingText: String {
        if usesArk {
            if needsTarget { return "尚未选择共享应用。" }
            let scope = captureMode == .app ? "仅限 \(sharedApp ?? "") 的窗口与控件" : "当前显示器画面与控件"
            let audio = live ? "连续语音已开，停顿后按句发送" : listening ? "录音中，结束后发送" : "麦克风已关"
            if status != .connected || !arkFrameReady {
                return "\(scope) · 等待画面 · \(audio)"
            }
            return "\(scope) · 任务发给火山方舟 · \(audio)"
        }
        return Disclosure.indicator(capture: captureMode, targetApp: sharedApp, recipients: recipients(includeLive: live),
                                    active: menuBarActivity.isActive)
    }

    /// Apps Private mode can share: running apps with a Dock icon, not Freefall.
    static func shareableApps() -> [String] {
        let own = ProcessInfo.processInfo.processIdentifier
        let names = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != own }
            .compactMap(\.localizedName)
        return Array(Set(names)).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    var needsTarget: Bool { ArkAccess.needsTarget(captureMode, app: sharedApp) }

    /// Break the old connection before starting a new one. A partial
    /// utterance must not be completed against the next target.
    private func silenceInput() {
        micTimer?.invalidate()
        micTimer = nil
        micRound = nil
        mic?.stop()
        mic = nil
        micBars = nil
        listening = false
        live = false
        liveReady = false
        wantsLive = false
        liveDetail = nil
        overlay.model.setMicLevel(0)
    }

    private func retireTasks() {
        if brainSession != nil, TaskBook.retire(session: brainSession, in: &tasks) { HistoryStore.save(tasks) }
        brainSession = nil
        confirmStarted.removeAll()
    }

    private func revokeSession() {
        requests.revoke()
        let previous = session
        session = nil
        silenceInput()
        previous?.userStop()
        previous?.close()
        retireTasks()
        if demo == .running {
            demo = .failed("Session changed")
            forcedMode = nil
        }
        arkFrameReady = false
        arkCaptureIssue = nil
        arkPermissionNote = nil
        barDetail = ""
        brainNote = nil
        label = .idle
        status = .off
        overlay.model.bubble = nil
        overlay.model.clearInk()
        overlay.model.set(state: .idle)
    }

    /// Never start a connection from a settings edit during onboarding.
    /// Reconnect after an empty Private selection once an app is chosen.
    private func changeSession() {
        guard requests.started || !pendingText.isEmpty || wantsLive else { return }
        let reconnect = requests.started && onboarded
        revokeSession()
        if reconnect && disclosureAccepted { connect() }
    }

    func captureChanged(_ changed: Bool) {
        if changed { changeSession() }
    }

    func acceptDisclosure() {
        let wanted = needsDisclosure  // something tried to connect before
        let liveWanted = wantsLive
        consent.accept(shownRecipients)
        needsDisclosure = false
        wantsLive = false
        let ticket = requests.attempt
        // Let the disclosure window close before requesting a permission
        // or showing it again with a different set of controls.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.requests.attempt == ticket else { return }
            if liveWanted {
                self.setLive(true)
            } else if wanted || !self.pendingText.isEmpty || self.demo == .running {
                self.connect()
            }
        }
    }

    /// Shown under the disclosure when it comes back: the companies added
    /// since the user last agreed (nil on the first run).
    var disclosureNewLine: String? {
        consent.accepted == nil ? nil : Disclosure.newRecipientsLine(consent.unaccepted(shownRecipients))
    }

    var menuBarTitle: String {
        if usesArk {
            let scope = captureMode == .app ? (sharedApp ?? "待选择") : "全屏"
            return "\(scope) · 豆包" + (live || listening ? " · 麦开" : "")
        }
        return Disclosure.menuBarTitle(capture: captureMode, targetApp: sharedApp, recipients: recipients(includeLive: live),
                                       active: menuBarActivity.isActive)
    }

    /// What the session gets: Demo forces dry run whatever the mode switch says.
    var effectiveMode: InputMode {
        BrainLaunch.effectiveMode(requested: forcedMode ?? mode, provider: provider, driveConsent: driveConsent)
    }

    /// Keychain accounts handed to the brain we start, as environment variables
    /// of that process only: the selected provider's, the Live model's, and
    /// OpenAI's (speech-to-text, safety checker). Read only for our own brain.
    var keyAccountsForBrain: [String] {
        BrainLaunch.brainKeyAccounts(provider: provider, liveProvider: selectedLiveProvider)
    }

    /// What to say when the app uses a brain it did not start.
    var externalBrainNote: String {
        let account = BrainLaunch.provider(named: provider).keyAccount
        return BrainLaunch.externalBrainNote(brainURL: brainURL, provider: provider,
                                             keySaved: account.map { KeychainStore.has(account: $0) } ?? false)
    }

    /// Plain-words check before a real run: does the picked provider have a key?
    var missingKey: String? {
        let p = BrainLaunch.provider(named: provider)
        guard let account = p.keyAccount, !KeychainStore.has(account: account) else { return nil }
        return "\(p.name) needs a key. Paste it in Settings > Models."
    }

    var current: TaskRecord? { tasks.first { $0.state == "active" } }
    var recent: [TaskRecord] { Array(tasks.filter { $0.state != "active" }.prefix(3)) }

    // MARK: - Session

    /// Start the local brain if needed (and allowed), then open the session.
    func connect() {
        let attempt = requests.begin()
        if let previous = session {
            session = nil
            silenceInput()
            previous.userStop()
            previous.close()
            retireTasks()
            label = .idle
        }
        // Nothing is captured or sent before the user accepted the disclosure.
        guard disclosureAccepted else {
            status = .off
            needsDisclosure = true
            showDisclosure()
            return
        }
        if needsTarget {
            let message = usesArk ? "请在共享设置中选择一个应用。" : "Choose an app to share in Privacy settings."
            arkFrameReady = false
            brainNote = message
            status = .off
            failPending(message)
            if usesArk && !barHidden { showBar() }
            return
        }
        if usesArk {
            arkFrameReady = false
            arkCaptureIssue = nil
            guard arkReady(voice: live) else { return }
        }
        guard let url = BrainLaunch.sessionURL(brainURL) else {
            let why = "Enter a valid ws:// or wss:// address in Settings > Brain."
            status = .unreachable(why)
            brainNote = why
            failPending(why)
            return
        }
        status = .connecting
        arkStartupSlow = false
        if usesArk && onboarded && !barHidden { showBar() }
        guard autoStartBrain, BrainLaunch.localEndpoint(url.absoluteString) != nil else {
            brainNote = brain.running ? nil : externalBrainNote  // keys are never pushed to a brain we did not start
            openSession(at: url)
            return
        }
        brainNote = brain.running ? nil : "Starting the brain"
        if usesArk {
            // Waiting for macOS to confirm Keychain access can take longer
            // than the normal local startup. Keep the controls visible.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, self.requests.attempt == attempt, self.status == .connecting,
                      self.usesArk, self.session == nil else { return }
                self.arkStartupSlow = true
            }
        }
        let accounts = keyAccountsForBrain
        brain.ensure(brainURL: url.absoluteString, providerSpec: providerSpec, keys: { KeychainStore.keys(for: accounts) }) { [weak self] outcome in
            // A newer connect() owns the session now; this completion is stale.
            guard let self, self.requests.attempt == attempt else { return }
            switch outcome {
            case .started:
                self.brainNote = nil
                self.openSession(at: url)
            case .alreadyRunning:
                self.brainNote = self.brain.running ? nil : self.externalBrainNote
                self.openSession(at: url)
            case .failed(let why):
                self.brainNote = why
                self.status = .unreachable(why)
                self.failPending(why)
                if self.singleProvider && self.live { self.endLive(notify: false) }
            }
        }
    }

    /// A key or the model changed: restart the brain we started so it picks them up.
    func brainSettingsChanged() {
        if singleProvider {
            if live { endLive(notify: true) }
            if onboarded { connect() }  // ensure compares provider and Keychain fingerprint
            return
        }
        guard brain.running else {
            if session != nil { connect() }  // re-apply the effective mode (Demo = dry run)
            return
        }
        DispatchQueue.global().async { [self] in
            brain.stop()
            DispatchQueue.main.async { self.connect() }
        }
    }

    func failPending(_ why: String) {
        // Keep an unsent first request editable. It is never retried
        // automatically, nor restored when the mode or target changes.
        if usesArk, demo != .running, draft.isEmpty, let text = pendingText.first { draft = text }
        pendingText.removeAll()
        if demo == .running {
            demo = .failed(why)
            forcedMode = nil  // the next session uses the mode the user picked
        }
    }

    func openSession(at url: URL) {
        session?.close()
        var cfg = SessionConfig()
        cfg.brainURL = url
        cfg.mode = effectiveMode
        cfg.driveConsent = driveConsent
        cfg.captureMode = captureMode
        cfg.targetApp = captureMode == .app ? sharedApp : nil  // Private mode: input and capture stay in that app
        cfg.confirmations = confirmRisky
        cfg.captureEnabled = disclosureAccepted
        cfg.pointerTolerance = pointerTolerance
        cfg.capture.includeOwnWindows = letModelSeeFreefall
        overlay.setVisibleToCapture(letModelSeeFreefall)
        cfg.speakLive = true
        cfg.requiredPlannerVendor = singleProvider ? profile.vendor : nil
        cfg.speech = speechSettings
        // Read only when the cloud voice is picked; it stays in this process.
        cfg.speechKey = { KeychainStore.read(account: "OPENAI_API_KEY") }
        let s = ClientSession(config: cfg, overlay: overlay)
        s.events.connected = { [weak self, weak s] c in
            guard let self, let s, self.session === s else { return }
            self.status = .connected
            if self.usesArk && !self.barHidden && self.onboarded { self.showBar() }
            self.brainSession = c.session
            self.sendPending(on: s)
            if self.usesArk {
                // A minimized or unavailable window can leave a healthy
                // socket without frames. Never replay a request much later.
                DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self, weak s] in
                    guard let self, let s, self.session === s, self.status == .connected,
                          !self.arkFrameReady, self.arkCaptureIssue == nil else { return }
                    let reason = "尚未收到画面，请显示共享窗口后重连。"
                    self.arkCaptureIssue = reason
                    self.failPending(reason)
                }
            }
        }
        s.events.disconnected = { [weak self, weak s] why in
            // A session we closed on purpose (reconnect, demo) reports late; ignore it.
            guard let self, let s, self.session === s else { return }
            self.session = nil
            self.silenceInput()
            self.retireTasks()
            self.arkFrameReady = false
            self.label = .idle
            self.status = .unreachable(why)
            if self.singleProvider { self.brainNote = why }
            self.failPending(why)
        }
        s.events.liveState = { [weak self, weak s] l in
            guard let self, let s, self.session === s else { return }
            // A late acknowledgement belongs to the closing Live round.
            if self.closingLive === s {
                if !l.on { self.closingLive = nil }
                return
            }
            if l.on && !self.live { s.stopLive(); return }
            if l.on { self.micRound?.liveStarted(at: ProcessInfo.processInfo.systemUptime) }
            self.liveReady = l.on
            self.liveDetail = l.error ?? l.provider.map { "\($0.split(separator: ":").last ?? "") · \(Int((l.fps ?? 1).rounded())) fps" }
            if l.on && self.usesArk { self.liveDetail = "正在听 · 停顿后发送，开口可打断" }
            if !l.on && self.live { self.endLive(notify: false) }
            if self.singleProvider && !l.on {
                // endLive closes the microphone and resets the overlay. Keep
                // the failure visible in the popover until the next attempt.
                self.liveDetail = l.error == "live session closed" ? self.keyTitle + "语音已断开，请重试。" : l.error
                if let error = self.liveDetail { self.overlay.model.showError(error) }
            }
        }
        s.events.say = { [weak self, weak s] text in
            guard let self, let s, self.session === s else { return }
            self.demoSaid = text
            if self.usesArk { self.barDetail = text }
        }
        s.events.liveTranscript = { [weak self, weak s] transcript in
            guard let self, let s, self.session === s, self.usesArk, self.live else { return }
            self.barDetail = transcript.text
        }
        s.events.liveActivity = { [weak self, weak s] activity in
            guard let self, let s, self.session === s, self.usesArk, self.live, activity.who == "user" else { return }
            self.barDetail = activity.active ? ArkSpeechCaption.listening : ArkSpeechCaption.recognizing
        }
        s.events.willMoveCapture = { [weak self, weak s] in
            guard let self, let s, self.session === s else { return }
            // Retire the microphone round before its tail is flushed. Never
            // replay a queued command against a new screen or restart Live.
            self.silenceInput()
            self.arkFrameReady = false
            self.failPending("共享窗口已切换显示器，请重新发出指令。")
            if self.usesArk {
                self.arkCaptureIssue = "共享窗口已切换显示器。正在获取新画面，请稍候。"
            }
        }
        s.events.frame = { [weak self, weak s] _ in
            guard let self, let s, self.session === s, self.usesArk, !self.arkFrameReady else { return }
            if self.arkCaptureIssue != nil {
                self.barDetail = "画面已恢复，请重新发送指令。"
            }
            self.arkCaptureIssue = nil
            self.arkFrameReady = true
            self.sendPending(on: s)
        }
        s.events.error = { [weak self, weak s] error in
            guard let self, let s, self.session === s, self.usesArk else { return }
            if error.code == "target_exited" {
                // Retire history, voice and pending actions bound to the old
                // process. A relaunch gets its own session and fresh frames.
                self.changeSession()
                self.arkCaptureIssue = "共享应用已退出，旧任务已取消。请重新打开目标应用。"
            } else if error.code == "capture_stalled" {
                self.silenceInput()
                s.userStop()
                self.arkFrameReady = false
                self.failPending(error.message)
                self.arkCaptureIssue = "共享窗口没有新画面，已暂停。请还原窗口或重新连接。"
            } else if error.code == "capture_start" {
                self.arkFrameReady = false
                if self.live { self.endLive(notify: true) }
                if self.listening { self.silenceInput(); s.userStop() }
                self.failPending(error.message)
                self.arkCaptureIssue = !CGPreflightScreenCaptureAccess()
                    ? "请允许屏幕录制，再重新打开 Freefall。"
                    : self.captureMode == .app ? "请让共享应用的窗口显示在当前桌面，再点重连。" : "屏幕录制启动失败，请重连。"
            } else {
                self.barDetail = error.message
            }
        }
        s.events.label = { [weak self, weak s] l in
            guard let self, let s, self.session === s else { return }
            self.label = BuddyState(label: l.label)
            if self.usesArk && self.live && l.label == "Listening" {
                self.barDetail = ArkSpeechCaption.afterListeningResumes(self.barDetail)
            }
            if self.usesArk && l.label == "Paused" && self.arkCaptureIssue == nil {
                let reason = s.pausedByInput ? "检测到键鼠接管，本轮已暂停。" : "操作已暂停。"
                self.barDetail = reason + (self.live ? "语音仍开启，请说新指令。" : "可以发送新指令。")
            }
        }
        s.events.task = { [weak self, weak s] t in
            guard let self, let s, self.session === s else { return }
            self.taskUpdated(t)
        }
        s.events.commandDone = { [weak self, weak s] c, out in
            guard let self, let s, self.session === s else { return }
            self.commandDone(c, out)
        }
        s.events.clock = { [weak self, weak s] c in
            guard let self, let s, self.session === s else { return }
            self.clock(c)
        }
        s.events.log = { NSLog("Freefall: %@", $0) }
        status = .connecting
        session = s
        s.start()
    }

    private func sendPending(on active: ClientSession) {
        guard session === active, status == .connected else { return }
        for text in requests.take(ready: !usesArk || arkFrameReady) { active.sendText(text) }
    }

    func ask(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        if needsTarget { showSettings(.privacy); return }
        if usesArk {
            guard !disclosureAccepted || arkReady(voice: false) else { return }
            guard arkCaptureIssue == nil else { return }
            session?.stopSpeaking()
            barDetail = t
            liveDetail = live ? liveDetail : nil
        }
        releaseCommandFocus()
        if let session, status == .connected, disclosureAccepted, !usesArk || arkFrameReady {
            session.sendText(t)  // also resumes input after a stop
        } else {
            // Sent once the session is up (the brain may take a few seconds to start).
            if usesArk && !pendingText.isEmpty {
                barDetail = "已有一条指令等待连接，请稍后再发送。"
                return
            }
            pendingText.append(t)
            if usesArk {
                let id = requests.pendingID
                // This deadline also covers setup before the socket opens.
                // A prompt approved much later must not trigger a stale click.
                DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                    guard let self, self.usesArk, self.requests.stillPending(id) else { return }
                    let note = "连接尚未就绪，旧指令已取消。请在就绪后重新发送。"
                    self.failPending(note)
                    self.barDetail = note
                }
            }
            if status != .connecting && (status != .connected || session == nil || !disclosureAccepted) {
                connect()
                if pendingText.isEmpty && status != .connected { return }
            }
        }
        draft = ""
    }

    // MARK: - First-run dry run

    var demoSaid = ""
    var demoTaskID: String?

    /// A safe first run: a dry-run session (nothing is posted to any app) with
    /// the picked model, or the scripted Demo model when no key is set.
    func runDemo() {
        if let missing = missingKey {
            demo = .failed(missing + " Or go back and pick the Demo model.")
            return
        }
        demo = .running
        demoInstant = false
        demoSaid = ""
        demoTaskID = nil
        forcedMode = .dryRun
        pendingText = ["Find the most obvious button on screen and say what it does. Dry run: do not change anything."]
        connect()
    }

    /// The first value moment, before any key: an instant command in a dry
    /// run. The brain matches "scroll down" before any model call, so it
    /// works with no model key and makes no network call.
    var demoInstant = false
    static let instantDemoText = "scroll down"

    func runInstantDemo() {
        demo = .running
        demoInstant = true
        demoSaid = ""
        demoTaskID = nil
        forcedMode = .dryRun
        pendingText = [Self.instantDemoText]
        connect()
    }

    /// Called from task updates; finishes the demo and returns to the chosen mode.
    func demoProgress(_ t: TaskUpdated) {
        guard demo == .running else { return }
        if demoTaskID == nil { demoTaskID = t.task_id }
        guard t.task_id == demoTaskID, t.state == "done" || t.state == "stopped" else { return }
        let key = TaskBook.run(session: brainSession, task: t.task_id)
        let planned = tasks.first { $0.run == key }?.steps.count ?? 0
        demo = t.state == "done" ? .done(planned: planned, said: demoSaid)
            : .failed(t.notes?.last ?? "The dry run stopped before it finished.")
        forcedMode = nil
        connect()
    }

    func stop() {
        pendingText.removeAll()
        if live { endLive(notify: true) } else { silenceInput() }
        if usesArk { barDetail = "已停止。可以输入新指令或重新开启语音。" }
        session?.userStop()
    }

    /// Recording is initiated only by the user's current gesture. In
    /// particular a release during startup cannot send an empty utterance.
    private func readyForVoice() -> ClientSession? {
        guard !needsTarget else { showSettings(.privacy); return nil }
        guard arkReady(voice: true) else { return nil }
        if let closingLive, closingLive === session {
            if usesArk { barDetail = "正在关闭上一次语音，请稍后重试。" }
            return nil
        }
        if let session, ArkAccess.microphoneReady(status: status, sessionStarted: session.sessionID != nil,
                                                  needsFrame: usesArk, frameReady: arkFrameReady) {
            return session
        }
        if status != .connecting && (status != .connected || arkCaptureIssue != nil) { connect() }
        let note = singleProvider ? "尚未就绪，本次没有录音。连接并收到画面后请重试。" : "Not recording. Try again when ready."
        if usesArk { barDetail = note }
        overlay.model.showError(note)
        return nil
    }

    private func startMicrophone(on active: ClientSession, continuous: Bool) throws {
        // Reusing a streamer's callbacks lets an old tap write into a new round.
        let source = MicStreamer()
        let round = ArkMicRound(continuous: continuous, now: ProcessInfo.processInfo.systemUptime)
        source.onChunk = { [weak self, weak active, weak round] data in
            let captured = ProcessInfo.processInfo.systemUptime
            DispatchQueue.main.async { [weak self, weak active, weak round] in
                guard let self, let active, let round, self.session === active, self.micRound === round,
                      let packet = round.receive(data, at: captured) else { return }
                self.overlay.model.setMicLevel(packet.level)
                let bars = ArkMicRound.bars(packet.level)
                if self.usesArk && bars != self.micBars { self.micBars = bars }
                if packet.send {
                    self.audioSeq &+= 1
                    active.sendAudio(data, seq: self.audioSeq)
                }
            }
        }
        try source.start(voiceProcessing: continuous && usesArk)
        mic = source
        micRound = round
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self, weak active, weak round] timer in
            guard let self, let active, let round, self.session === active, self.micRound === round else {
                timer.invalidate()
                return
            }
            guard round.stalled(at: ProcessInfo.processInfo.systemUptime) else { return }
            if self.live {
                self.endLive(notify: true)
            } else {
                self.silenceInput()
                if round.sentAudio { active.userStop() }  // discard unfinished push-to-talk
            }
            let message = self.usesArk ? "未收到麦克风数据，已关麦。请检查输入设备后重试。" : "No microphone data. Check input and retry."
            self.liveDetail = message
            self.overlay.model.showError(message)
        }
        micTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    // MARK: - Live

    /// Live on: the mic streams continuously to the live model, which watches
    /// the screen and acts through the same safety gate and modes.
    func setLive(_ on: Bool) {
        if on == live { return }
        if !on {
            releaseCommandFocus()
            wantsLive = false
            endLive(notify: true)
            return
        }
        if usesArk { barDetail = ""; revealBar() }
        // The Live model's company must be in what the user accepted; if it
        // is new, ask first (accepting turns Live on). No audio or frame before.
        guard consent.covers(recipients(includeLive: true)) else {
            wantsLive = true
            needsDisclosure = true
            showDisclosure()
            return
        }
        guard let active = readyForVoice() else { return }
        if singleProvider && autoStartBrain && BrainLaunch.localEndpoint(brainURL) != nil && missingKey != nil {
            liveDetail = "请先在 Models 中保存" + keyTitle + "密钥。"
            return
        }
        if listening { return }  // finish or cancel push-to-talk explicitly first
        releaseCommandFocus()
        active.stopSpeaking()
        do { try startMicrophone(on: active, continuous: true) } catch {
            if usesArk { liveDetail = "无法启动麦克风，请检查录音授权和输入设备。" }
            overlay.model.showError((error as? MicStreamer.StartError)?.message ?? "Microphone unavailable")
            return
        }
        live = true
        liveReady = false
        liveDetail = singleProvider ? "正在连接…" : "Starting"
        active.startLive(provider: selectedLiveProvider)
        overlay.model.set(state: .listening)
    }

    func endLive(notify: Bool) {
        guard live else { return }
        silenceInput()
        if usesArk {
            session?.stopSpeaking()
            barDetail = "连续语音已关。按住 ⌃ 空格说一句，或输入文字。"
        }
        if notify {
            closingLive = session
            session?.stopLive()
        }
        overlay.model.setMicLevel(0)
        overlay.model.set(state: .idle)
    }

    /// Push to talk: hold ⌃Space. In Live mode the mic is already open.
    func startListening() {
        session?.stopSpeaking()  // the talk shortcut silences Freefall at once
        guard !listening, !live else { return }
        if usesArk { revealBar() }
        guard disclosureAccepted else { needsDisclosure = true; showDisclosure(); return }
        guard let active = readyForVoice() else { return }
        if usesArk { liveDetail = nil; barDetail = "正在录音。松开快捷键，或点击停止录音并发送。" }
        active.resumeInput()
        do {
            try startMicrophone(on: active, continuous: false)
            listening = true
            overlay.model.set(state: .listening)
        } catch {
            if usesArk { barDetail = "无法启动麦克风，请检查录音授权和输入设备。" }
            overlay.model.showError((error as? MicStreamer.StartError)?.message ?? "Microphone unavailable")
        }
    }

    func stopListening() {
        guard listening, !live, let mic, mic.running, let round = micRound else { return }
        guard let active = session, status == .connected, active.sessionID != nil else {
            silenceInput()
            if usesArk { barDetail = "连接已中断，录音未发送。" }
            return
        }
        releaseCommandFocus()
        micTimer?.invalidate()
        mic.stop()  // flush queues the short tail behind all complete packets
        DispatchQueue.main.async { [weak self, weak active, weak round] in
            guard let self, let active, let round, self.session === active, self.micRound === round else { return }
            self.silenceInput()
            guard round.sentAudio else {
                if self.usesArk { self.barDetail = "没有收到声音，请按住快捷键再说一次。" }
                self.overlay.model.set(state: .idle)
                return
            }
            if self.usesArk { self.barDetail = "正在理解语音…" }
            active.endAudio()
            self.overlay.model.set(state: .thinking)
        }
    }

    // MARK: - Task bookkeeping

    func taskUpdated(_ t: TaskUpdated) {
        if usesArk && t.state == "active" { barDetail = t.title }
        if usesArk && t.state == "done" && effectiveMode == .dryRun && barDetail == t.title {
            barDetail = "预演结束，没有实际点击或输入。"
        }
        TaskBook.update(t, session: brainSession, mode: effectiveMode.rawValue, in: &tasks)
        HistoryStore.save(tasks)
        demoProgress(t)
    }

    func commandDone(_ c: WireCommand, _ out: ExecOutcome) {
        var s = Step(id: c.cmd_id, line: c.line, text: Step.words(for: c.line), status: out.ok ? .done : .failed, ok: out.ok, via: out.via)
        if let w = confirmStarted.removeValue(forKey: c.cmd_id) { s.waitedMs = Date().timeIntervalSince(w) * 1000 }
        TaskBook.record(s, session: brainSession, in: &tasks)
    }

    func clock(_ c: ClockReport) {
        guard let (i, j) = TaskBook.stepIndex(cmd: c.cmd_id, session: brainSession, in: tasks) else { return }
        tasks[i].steps[j].see = c.obs
        tasks[i].steps[j].send = c.net
        tasks[i].steps[j].think = c.inf
        tasks[i].steps[j].act = c.disp
        tasks[i].steps[j].app = c.app
        tasks[i].steps[j].check = c.fb
        HistoryStore.save(tasks)
    }
}

extension Step {
    /// Plain words for a command line ("click 712 116" -> "Clicked").
    static func words(for line: String) -> String {
        guard let c = CommandParser.parse(line)?.command else { return line }
        switch c {
        case .type(let t): return "Typed \"\(t)\""
        case .click: return "Clicked"
        case .double: return "Double-clicked"
        case .press(let k): return "Pressed \(k.joined(separator: "+"))"
        case .scroll: return "Scrolled"
        case .drag: return "Dragged"
        case .move: return "Moved"
        case .wait(let ms): return "Waited \(ms) ms"
        case .say(let t): return "Said \"\(t)\""
        case .done(let t): return t.isEmpty ? "Done" : t
        case .inspect: return "Looked closer"
        case .pressElement: return "Pressed"
        case .typeElement(_, let t): return "Typed \"\(t)\""
        case .focusElement: return "Focused"
        case .open(let name): return "Opened \(name)"
        case .pointAt(_, _, let l), .pointElement(_, let l): return l.isEmpty ? "Pointed" : "Pointed at \"\(l)\""
        case .circle: return "Circled"
        case .arrow: return "Drew an arrow"
        case .highlight: return "Highlighted"
        case .clearInk: return "Cleared the drawings"
        default: return line
        }
    }
}

enum HistoryStore {
    static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Freefall")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("history.json")
    }
    static func load() -> [TaskRecord] {
        guard let d = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([TaskRecord].self, from: d)) ?? []
    }
    static func save(_ t: [TaskRecord]) {
        if let d = try? JSONEncoder().encode(Array(t.prefix(200))) { try? d.write(to: url, options: .atomic) }
    }
}

/// Permission checks; none of these prompt.
final class PermissionsModel: ObservableObject {
    @Published var screen = CGPreflightScreenCaptureAccess()
    @Published var accessibility = AXIsProcessTrusted()
    // Microphone state lives in MicrophonePermission (FreefallClient/Audio.swift).
    private var timer: Timer?

    func poll() {
        stopPolling()
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
    }
    func stopPolling() {
        timer?.invalidate()
        timer = nil
    }
    func refresh() {
        screen = CGPreflightScreenCaptureAccess()
        accessibility = AXIsProcessTrusted()
    }
    static func open(_ pane: String) {
        // macOS lists an app under a privacy setting only after the app has asked for it.
        switch pane {
        case "Privacy_Microphone":
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                AVCaptureDevice.requestAccess(for: .audio) { _ in }
                return
            }
        case "Privacy_ScreenCapture":
            if !CGPreflightScreenCaptureAccess() { _ = CGRequestScreenCaptureAccess() }
        case "Privacy_Accessibility":
            if !AXIsProcessTrusted() {
                _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            }
        default: break
        }
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(u) }
    }
}
