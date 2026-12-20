import FreefallClient
import FreefallCore
import SwiftUI

extension TaskRecord {
    var statusTitle: String {
        if needsInput == true { return tr("等你回答", "Needs an answer") }
        guard SeedLanguage.chinese else { return historyStatus.label }
        switch state {
        case "active": return "进行中"
        case "queued": return "排队中"
        case "done": return "已完成"
        case "stopped": return "已停止"
        case "interrupted": return "已中断"
        default: return "未知状态"
        }
    }
    var modeTitle: String { InputMode(rawValue: mode)?.title ?? mode }
}

extension TaskRecord {
    var historyResult: String {
        let replies = steps.compactMap(\.result).filter { !$0.isEmpty }
        var lines = notes.filter { !$0.isEmpty }
        if let last = replies.last, !lines.contains(last) { lines.append(last) }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var historyApps: [String] {
        var seen = Set<String>()
        return steps.compactMap(\.applicationName).filter { seen.insert($0).inserted }
    }
}

struct HistoryTiming {
    let values: [Double]
    let waiting: Double
    init(_ step: Step) {
        values = [step.see, step.send, step.think, step.act, step.app, step.check].map {
            guard let v = $0, v.isFinite else { return 0 }
            return max(0, v)
        }
        waiting = min(values[3], max(0, step.waitedMs ?? 0))
    }
    var total: Double { values.reduce(0, +) }
    var segments: [Double] {
        [values[0], values[1], values[2], values[3] - waiting, waiting, values[4], values[5]]
    }
}

struct HistoryView: View {
    @ObservedObject var state: AppState
    @ViewState var selection: String?
    @ViewState var query = ""
    @ViewState var hover: String?
    @ViewState var copyFeedback: String?

    private static func searchTerm(_ query: String) -> String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    static func filter(_ tasks: [TaskRecord], matching query: String) -> [TaskRecord] {
        let term = searchTerm(query)
        return term.isEmpty ? tasks : tasks.filter { task in
            ([task.title, task.historyResult] + task.historyApps).contains { $0.localizedCaseInsensitiveContains(term) }
        }
    }

    static func detailTask(from tasks: [TaskRecord], matching query: String, selection: String?) -> TaskRecord? {
        let visible = filter(tasks, matching: query)
        return visible.first { $0.id == selection } ?? visible.first { $0.state != "active" } ?? visible.first
    }

    private func groups(for tasks: [TaskRecord]) -> [(String, [TaskRecord])] {
        let cal = Calendar.current
        var today: [TaskRecord] = [], yesterday: [TaskRecord] = [], earlier: [TaskRecord] = []
        for task in tasks {
            if cal.isDateInToday(task.started) { today.append(task) }
            else if cal.isDateInYesterday(task.started) { yesterday.append(task) }
            else { earlier.append(task) }
        }
        return [(tr("今天", "Today"), today), (tr("昨天", "Yesterday"), yesterday), (tr("更早", "Earlier"), earlier)]
            .filter { !$0.1.isEmpty }
    }

    var body: some View {
        let visible = Self.detailTask(from: state.tasks, matching: query, selection: selection)
        HStack(spacing: 0) {
            index(visible?.id)
            Rectangle().fill(P.hairline).frame(width: 1)
            if let task = visible {
                detail(task).id(task.id)
            } else { empty }
        }
        .frame(width: 976, height: 640)
        .ignoresSafeArea().foregroundStyle(P.ink).tint(P.brand).background(P.surface)
        .onAppear { if selection == nil { selection = visible?.id } }
        .onChange(of: visible?.id) { _, _ in copyFeedback = nil }
    }

    private func index(_ selected: String?) -> some View {
        let visible = Self.filter(state.tasks, matching: query)
        let groups = groups(for: visible)
        let completed = visible.filter(\.landed).count
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                SeedMark(size: 21)
                Text(tr("任务记录", "History")).font(.system(size: 19, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                if !Self.searchTerm(query).isEmpty {
                    Text(tr("\(visible.count) 条结果", "\(visible.count) \(visible.count == 1 ? "match" : "matches")"))
                        .font(T.callout).foregroundStyle(P.ink2).monospacedDigit()
                } else if completed > 0 {
                    Text(tr("已完成 \(completed)/\(visible.count)", "\(completed) of \(visible.count) done"))
                        .font(T.callout).foregroundStyle(P.ink2).monospacedDigit()
                } else if !visible.isEmpty {
                    Text("\(visible.count)").font(T.callout).foregroundStyle(P.ink2).monospacedDigit()
                }
            }.padding(.horizontal, 20).padding(.top, 36)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(P.ink3)
                TextField(tr("搜索任务", "Search tasks"), text: $query).textFieldStyle(.plain)
                    .accessibilityLabel(tr("搜索任务", "Search tasks"))
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(SeedIconButton(size: 20)).accessibilityLabel(tr("清除搜索", "Clear search"))
                }
            }.padding(.horizontal, 10).frame(height: 32).background(P.surface, in: RoundedRectangle(cornerRadius: 8)).padding(.horizontal, 16)
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(groups, id: \.0) { group in
                            Text(group.0).font(T.label).foregroundStyle(P.ink2).padding(.leading, 9)
                                .padding(.top, 9).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
                            ForEach(group.1) { task in row(task, selected: selected == task.id) }
                        }
                    }.padding(.horizontal, 10).padding(.bottom, 16)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onMoveCommand { direction in
                    guard direction == .up || direction == .down else { return }
                    let records = groups.flatMap(\.1)
                    guard let i = records.firstIndex(where: { $0.id == selected }) else { return }
                    selection = records[max(0, min(records.count - 1, i + (direction == .up ? -1 : 1)))].id
                }
                .onChange(of: selection) { _, id in
                    if let id { reader.scrollTo(id) }
                }
            }
        }.frame(width: 276).background(P.surfaceSunken)
    }

    func row(_ task: TaskRecord, selected: Bool) -> some View {
        Button { selection = task.id } label: {
            HStack(alignment: .top, spacing: 8) {
                historyMark(task, on: selected ? P.tint : hover == task.id ? P.quiet : P.surfaceSunken)
                VStack(alignment: .leading, spacing: 4) {
                    Text(task.title).font(.system(size: 13, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? P.accent : P.ink).lineLimit(1).truncationMode(.middle)
                    HStack(spacing: 4) {
                        Text(task.started.formatted(date: .omitted, time: .shortened))
                        Text(status(task)).foregroundStyle(isWaiting(task) ? P.hold : P.ink2)
                        Text(task.modeTitle).lineLimit(1).layoutPriority(-1)
                        Spacer(minLength: 1)
                    }.font(T.caption).foregroundStyle(P.ink2).lineLimit(1)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? P.tint : hover == task.id ? P.quiet : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 ? task.id : nil }.help(task.title)
        .accessibilityElement(children: .combine).accessibilityValue(status(task))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    var empty: some View {
        let noTasks = Self.searchTerm(query).isEmpty
        return VStack(spacing: 12) {
            Text(noTasks ? tr("还没有任务", "No tasks yet") : tr("没有匹配的任务", "No matching tasks")).font(T.title)
            if noTasks {
                Text(tr("从小岛发起任务后，在这里回看结果和步骤。", "Start a task in Agent Island to see its result and steps here."))
                    .font(T.body).foregroundStyle(P.ink2)
            } else {
                Button(tr("清除搜索", "Clear search")) { query = "" }.buttonStyle(SeedSecondaryButton())
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func isWaiting(_ task: TaskRecord) -> Bool {
        state.current?.id == task.id && (state.pendingDecision != nil || (task.run == nil && state.waitingForDecision))
    }

    private func status(_ task: TaskRecord) -> String {
        isWaiting(task) ? tr("等你确认", "Needs approval") : task.statusTitle
    }

    private var rule: some View { Rectangle().fill(P.hairline).frame(height: 1) }

    @ViewBuilder private func historyMark(_ task: TaskRecord, on background: Color) -> some View {
        let status = isWaiting(task) ? IslandSignal.waiting : task.historySignal
        if status == .idle {
            Image(systemName: "stop.fill").font(T.caption).foregroundStyle(P.ink2)
                .frame(width: 18, height: 18).accessibilityHidden(true)
        } else {
            IslandMark(signal: status, size: 18, background: background, still: true)
        }
    }

    private func detail(_ task: TaskRecord) -> some View {
        let result = task.historyResult
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    historyMark(task, on: P.surface)
                    Text(status(task)).foregroundStyle(isWaiting(task) ? P.hold : P.ink)
                }
                Text(task.modeTitle)
                Spacer()
                Text(task.started.formatted(.dateTime.year().month().day().hour().minute().locale(Locale(identifier: SeedLanguage.current.rawValue))))
            }
            .font(T.callout).foregroundStyle(P.ink2)
            .padding(.horizontal, 40).padding(.top, 38).padding(.bottom, 18)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        Text(task.title).font(.system(size: 24, weight: .semibold))
                            .lineSpacing(4).textSelection(.enabled).accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 8)
                        if !result.isEmpty {
                            let copied = copyFeedback == tr("已复制", "Copied")
                            Button {
                                let ok = state.pasteboard.write(result)
                                copyFeedback = ok ? tr("已复制", "Copied") : tr("复制失败", "Copy failed")
                                if ok {
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                                        if copyFeedback == tr("已复制", "Copied") { copyFeedback = nil }
                                    }
                                }
                            } label: {
                                Label(copied ? tr("已复制", "Copied") : (copyFeedback ?? tr("复制结果", "Copy result")),
                                      systemImage: copied ? "checkmark" : "doc.on.doc")
                                    .font(T.callout)
                                    .foregroundStyle(copied ? P.success : P.accent)
                            }
                            .buttonStyle(.plain)
                            .fixedSize()
                        }
                    }
                    if isWaiting(task) {
                        Text(tr("请在 Agent Island 核对操作和对象。", "Review the action and target in Agent Island."))
                            .foregroundStyle(P.hold)
                    }
                    if !result.isEmpty {
                        Text(result).font(.system(size: 16)).lineSpacing(6).textSelection(.enabled)
                    } else {
                        Text(task.state == "active" || task.state == "queued"
                             ? tr("进行中", "In progress") : tr("暂无结果", "No result"))
                            .foregroundStyle(P.ink2)
                    }
                    let hasApps = !task.historyApps.isEmpty
                    let approvals = task.approvals ?? []
                    if hasApps || !approvals.isEmpty {
                        rule.padding(.vertical, 4)
                        Grid(alignment: .topLeading, horizontalSpacing: 32, verticalSpacing: 16) {
                            if hasApps {
                                GridRow {
                                    Text(tr("应用", "Apps")).foregroundStyle(P.ink2)
                                    Text(task.historyApps.joined(separator: tr("、", ", ")))
                                }
                            }
                            if !approvals.isEmpty {
                                GridRow {
                                    Text(tr("已批准", "Approved")).foregroundStyle(P.ink2)
                                    VStack(alignment: .leading, spacing: 8) {
                                        ForEach(Array(approvals.enumerated()), id: \.offset) { _, approval in
                                            HStack {
                                                Text(approval.action.title)
                                                if let id = approval.commandID,
                                                   let app = task.steps.first(where: { $0.id == id })?.applicationName {
                                                    Text(app)
                                                }
                                                Text(approval.date.formatted(date: .omitted, time: .standard)).foregroundStyle(P.ink2)
                                            }
                                        }
                                    }
                                }
                            }
                        }.font(T.body)
                    }
                    let readableSteps = task.steps.filter { !$0.text.isEmpty }
                    if !readableSteps.isEmpty {
                        DisclosureGroup(tr("查看经过（\(readableSteps.count) 步）", "Steps (\(readableSteps.count))")) {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(Array(readableSteps.enumerated()), id: \.offset) { idx, step in
                                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                                        Text("\(idx + 1).").font(T.caption).foregroundStyle(P.ink3).monospacedDigit()
                                            .frame(width: 22, alignment: .trailing)
                                        Text(step.text).font(T.callout).foregroundStyle(step.status == .failed ? P.danger : P.ink2)
                                        Spacer(minLength: 0)
                                    }
                                }
                            }.padding(.top, 10)
                        }
                        .font(T.callout).foregroundStyle(P.ink2)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 40).padding(.bottom, 32)
            }.scrollBounceBehavior(.basedOnSize)
            if state.current?.id == task.id {
                HStack {
                    Spacer()
                    if let decision = state.pendingDecision {
                        Button(tr("拒绝", "Decline")) { state.decline(decision) }.buttonStyle(SeedSecondaryButton())
                    }
                    StopControl(action: state.stop)
                }.padding(.horizontal, 40).frame(height: 68).background(P.surface)
            }
        }
    }
}
