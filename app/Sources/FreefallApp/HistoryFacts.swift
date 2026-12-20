import AppKit
import FreefallClient
import FreefallCore

enum HistoryText {
    static func clean(_ value: String) -> String {
        BrainLaunch.redact(value, secrets: []).replacingOccurrences(
            of: #"(?i)(密码|密钥|验证码|口令|password|passcode|api[_ -]?key|token|secret)\s*[:：=是]?\s*\S+"#,
            with: "$1 [redacted]", options: .regularExpression)
    }
}

// Only a closed vocabulary can cross from command/confirmation text to disk.
// Summaries can include typed text, element values, hotkeys and coordinates.
enum HistoryAction: String, Codable {
    case button, sendButton, deleteButton, submitButton
    case click, double, press, type, focus, open, scroll, move, drag, inspect, copy, point, draw, wait, say, done, other

    init(line: String) {
        // Only recognize exact button labels from describe_command. Never
        // copy arbitrary accessibility labels or infer intent from typed text.
        if line.hasPrefix("press #") || line.hasPrefix("click #") {
            switch line.components(separatedBy: " (").last {
            case #"button "Send")"#, #"button "发送")"#: self = .sendButton
            case #"button "Delete")"#, #"button "删除")"#: self = .deleteButton
            case #"button "Submit")"#, #"button "提交")"#: self = .submitButton
            default: self = .button
            }
            return
        }
        let verb = line.split(whereSeparator: { $0.isWhitespace || $0 == "(" }).first
        self = verb.flatMap { Self(rawValue: $0.lowercased()) } ?? .other
    }

    var title: String {
        switch self {
        case .click: tr("点击", "Click")
        case .double: tr("双击", "Double-click")
        case .press: tr("按键", "Press key")
        case .button: tr("按下控件", "Press control")
        case .sendButton: tr("点击「发送」", "Press Send")
        case .deleteButton: tr("点击「删除」", "Press Delete")
        case .submitButton: tr("点击「提交」", "Press Submit")
        case .type: tr("输入文字", "Enter text")
        case .focus: tr("聚焦控件", "Focus control")
        case .open: tr("打开项目", "Open item")
        case .scroll: tr("滚动", "Scroll")
        case .move: tr("移动指针", "Move pointer")
        case .drag: tr("拖动", "Drag")
        case .inspect: tr("查看画面", "Inspect screen")
        case .copy: tr("复制画面", "Copy image")
        case .point: tr("指示位置", "Point")
        case .draw: tr("标注画面", "Annotate")
        case .wait: tr("等待", "Wait")
        case .say: tr("回复", "Reply")
        case .done: tr("结束任务", "Finish task")
        case .other: tr("操作", "Action")
        }
    }
}

struct HistoryApproval: Codable, Equatable {
    let commandID: String?
    let action: HistoryAction
    let date: Date
}

struct HistoryDecision {
    let id: String
    private let taskID: String
    private let commandID: String?
    private let action: HistoryAction

    init?(_ request: ConfirmRequest, session: String?, tasks: [TaskRecord]) {
        guard let session, let i = TaskBook.activeIndex(session: session, in: tasks) else { return nil }
        id = request.confirm_id
        taskID = tasks[i].id
        commandID = request.cmd_id
        action = HistoryAction(line: request.summary)
    }

    func resolve(_ approved: Bool, session: String?, tasks: inout [TaskRecord]) -> Bool {
        guard approved, let session, let i = TaskBook.activeIndex(session: session, in: tasks),
              tasks[i].id == taskID else { return false }
        let fact = HistoryApproval(commandID: commandID, action: action, date: Date())
        tasks[i].approvals = (tasks[i].approvals ?? []) + [fact]
        return true
    }
}

extension Step {
    static func executed(_ command: WireCommand, _ outcome: ExecOutcome) -> Step {
        let action = HistoryAction(line: command.line)
        var step = Step(id: command.cmd_id, line: action.rawValue, text: action.title,
                        status: outcome.ok ? .done : .failed, ok: outcome.ok, via: outcome.via)
        guard outcome.ok else { return step }
        switch CommandParser.parse(command.line)?.command {
        case .done(let text), .say(let text): step.result = HistoryText.clean(text)
        case .draw(let spec) where spec.shape == .answer: step.result = spec.text.map(HistoryText.clean)
        default: break
        }
        // Neither the requested target nor the current foreground app proves
        // where input went. Use only the executor's observed application.
        if outcome.via == "workspace", let name = outcome.observed["opened_app"], !name.isEmpty {
            step.applicationName = HistoryText.clean(name)
        } else if outcome.via == "pid-events", let raw = outcome.observed["pid"], let pid = pid_t(raw),
                  let name = NSRunningApplication(processIdentifier: pid)?.localizedName {
            step.applicationName = HistoryText.clean(name)
        }
        return step
    }
}
