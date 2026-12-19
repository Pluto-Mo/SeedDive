import FreefallClient
import FreefallCore
import SwiftUI

extension TaskRecord {
    var statusTitle: String {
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

/// Both the plot and VoiceOver use the same six clocks. Confirmation time is
/// inside Act. Never add it to a duration again, even in a sparse legacy log.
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
    static let labels = [tr("采集", "See"), tr("发送", "Send"), tr("推理", "Think"), tr("操作", "Act"),
                         tr("等待确认", "Your approval"), tr("应用", "App"), tr("检查", "Check")]
    static let colors = [P.ink3, P.cyan, P.sky, P.indigo, P.hold, P.success, P.ink2]
    var description: String {
        zip(Self.labels, segments).map { "\($0) \(String(format: "%.0f", $1)) ms" }.joined(separator: " · ")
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
        return term.isEmpty ? tasks : tasks.filter { $0.title.localizedCaseInsensitiveContains(term) }
    }

    static func detailTask(from tasks: [TaskRecord], matching query: String, selection: String?) -> TaskRecord? {
        let visible = filter(tasks, matching: query)
        return visible.first { $0.id == selection } ?? visible.first { $0.state != "active" } ?? visible.first
    }

    var groups: [(String, [TaskRecord])] {
        let cal = Calendar.current
        var today: [TaskRecord] = [], yesterday: [TaskRecord] = [], earlier: [TaskRecord] = []
        for task in Self.filter(state.tasks, matching: query) {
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
        .frame(width: 910, height: 628)
        .ignoresSafeArea().foregroundStyle(P.ink).tint(P.brand).background(P.surfaceSunken)
        .onAppear { if selection == nil { selection = visible?.id } }
        .onChange(of: visible?.id) { _, _ in copyFeedback = nil }
    }

    private func index(_ selected: String?) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 9) {
                SeedMark(size: 23)
                Text(tr("任务记录", "History")).font(.system(size: 19, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("\(state.tasks.count)").font(T.monoStrong).foregroundStyle(P.ink2)
            }.padding(.horizontal, 19).padding(.top, 38)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(P.ink3)
                TextField(tr("搜索任务", "Search tasks"), text: $query).textFieldStyle(.plain)
                    .accessibilityLabel(tr("搜索任务", "Search tasks"))
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(SeedIconButton(size: 20)).accessibilityLabel(tr("清除搜索", "Clear search"))
                }
            }.padding(.horizontal, 10).frame(height: 34).seedSurface(radius: 10, fill: P.surfaceSunken).padding(.horizontal, 15)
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
        }.frame(width: 263).background(P.surface)
    }

    func row(_ task: TaskRecord, selected: Bool) -> some View {
        Button { selection = task.id } label: {
            HStack(alignment: .top, spacing: 9) {
                ActionGlyph(status: task.historyStatus.glyph)
                VStack(alignment: .leading, spacing: 6) {
                    Text(task.title).font(.system(size: 13, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? P.accent : P.ink).lineLimit(1).truncationMode(.middle)
                    HStack(spacing: 6) {
                        Text(task.started.formatted(date: .omitted, time: .shortened))
                        Text("·")
                        Text(task.modeTitle)
                        Spacer(minLength: 1)
                        if let duration = task.duration { Text(formatDuration(duration)).monospacedDigit() }
                    }.font(T.caption).foregroundStyle(P.ink2)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 11).frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? P.tint : hover == task.id ? P.quiet : .clear, in: RoundedRectangle(cornerRadius: 11))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 ? task.id : nil }.help(task.title)
        .accessibilityElement(children: .combine).accessibilityValue(task.statusTitle)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    var empty: some View {
        let noTasks = Self.searchTerm(query).isEmpty
        return VStack(spacing: 14) {
            if noTasks { OrbitArtwork(size: 118).padding(.bottom, 16) }
            else { Image(systemName: "text.magnifyingglass").font(.system(size: 33, weight: .light)).foregroundStyle(P.accent) }
            Text(noTasks ? tr("还没有任务", "No tasks yet") : tr("没有匹配的任务", "No matching tasks")).font(T.title)
            if noTasks {
                Text(tr("发出第一条指令后，可在这里查看执行步骤。", "Your first request and its steps will appear here.")).font(T.body).foregroundStyle(P.ink2)
            } else {
                Button(tr("清除搜索", "Clear search")) { query = "" }.buttonStyle(SeedSecondaryButton())
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    func detail(_ task: TaskRecord) -> some View {
        let times = task.steps.map(HistoryTiming.init)
        let scale = max(1, times.map(\.total).max() ?? 1)
        let waiting = times.map(\.waiting).reduce(0, +)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                let glyph = ActionGlyph(status: task.historyStatus.glyph)
                StatusTag(text: task.statusTitle, color: glyph.hue, symbol: glyph.icon)
                Text(task.started.formatted(date: .abbreviated, time: .shortened)).font(T.callout).foregroundStyle(P.ink2)
                Spacer()
                Text(task.modeTitle).font(T.label).foregroundStyle(P.ink2)
            }.padding(.horizontal, 26).padding(.top, 36).padding(.bottom, 13)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(task.title).font(.system(size: 23, weight: .semibold)).textSelection(.enabled)
                        .lineSpacing(3).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    HStack(spacing: 0) {
                        metric(tr("任务用时", "Elapsed"), task.duration.map(formatDuration) ?? "—")
                        Rectangle().fill(P.hairline).frame(width: 1, height: 30)
                        metric(tr("操作步骤", "Actions"), String(task.steps.count))
                        Rectangle().fill(P.hairline).frame(width: 1, height: 30)
                        metric(tr("等待确认", "Waiting for you"), waiting > 0 ? formatDuration(waiting / 1000) : "—")
                    }.padding(.vertical, 15).seedSurface()
                    if !task.notes.isEmpty {
                        HStack(alignment: .firstTextBaseline, spacing: 9) {
                            Image(systemName: "text.alignleft").foregroundStyle(P.accent)
                            Text(task.notes.joined(separator: "\n")).font(T.body).foregroundStyle(P.ink2)
                                .lineSpacing(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }.padding(.horizontal, 4)
                    }
                    if task.steps.isEmpty {
                        PreferenceHint(tr("这条记录还没有执行步骤。", "No steps are recorded for this task."))
                    } else {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text(tr("步骤耗时", "Action timing")).font(T.headline).accessibilityAddTraits(.isHeader)
                                Spacer()
                                Text(tr("最长一步", "Longest step") + "  " + formatDuration(scale / 1000))
                                    .font(T.caption).foregroundStyle(P.ink2)
                            }
                            legend
                            LazyVStack(spacing: 0) {
                                ForEach(Array(task.steps.enumerated()), id: \.offset) { i, step in
                                    Rectangle().fill(P.hairline).frame(height: 0.8)
                                    actionRow(i + 1, step, time: times[i], scale: scale)
                                }
                            }
                        }.padding(17).seedSurface()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 26).padding(.bottom, 22)
            }.scrollBounceBehavior(.basedOnSize)
            Rectangle().fill(P.hairline).frame(height: 0.8)
            HStack(spacing: 13) {
                if let message = copyFeedback { PreferenceHint(message) }
                Spacer()
                Button {
                    let log = task.steps.map { "\($0.line)\t\(String(format: "%.2f s", $0.totalMs / 1000))" }.joined(separator: "\n")
                    copyFeedback = state.pasteboard.write(log) ? tr("已复制", "Copied") : tr("复制失败", "Copy failed")
                } label: { Label(tr("复制日志", "Copy log"), systemImage: "doc.on.doc") }
                    .buttonStyle(SeedSecondaryButton()).disabled(task.steps.isEmpty)
                Button {
                    state.mode = .dryRun
                    state.ask(task.title, replay: true)
                } label: { Label(tr("预演回放", "Replay in Dry run"), systemImage: "arrow.clockwise") }
                    .buttonStyle(SeedPrimaryButton())
                    .help(tr("仅演示步骤，不会点击或输入。", "Preview the task without clicking or typing."))
            }.padding(.horizontal, 26).frame(height: 64).background(P.surface)
        }
    }

    func metric(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(name).font(T.callout).foregroundStyle(P.ink2)
            Text(value).font(.system(size: 20, weight: .medium)).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).accessibilityElement(children: .combine)
    }

    var legend: some View {
        HStack(spacing: 13) {
            ForEach(0..<7, id: \.self) { i in
                HStack(spacing: 4) {
                    if i == 4 { WaitPattern().frame(width: 10, height: 10).clipShape(RoundedRectangle(cornerRadius: 2)) }
                    else { Circle().fill(HistoryTiming.colors[i]).frame(width: 7, height: 7) }
                    Text(HistoryTiming.labels[i]).font(T.caption).foregroundStyle(P.ink2)
                }
            }
        }.accessibilityHidden(true)
    }

    func actionRow(_ n: Int, _ step: Step, time: HistoryTiming, scale: Double) -> some View {
        HStack(spacing: 10) {
            Text(String(format: "%02d", n)).font(T.mono).foregroundStyle(P.ink3)
            ActionGlyph(status: step.ok ? step.status : .failed)
            VStack(alignment: .leading, spacing: 5) {
                Text(step.text.isEmpty ? step.line : step.text).font(T.body).lineLimit(1)
                if !step.text.isEmpty { Text(step.line).font(T.mono).foregroundStyle(P.ink2).lineLimit(1).truncationMode(.middle) }
            }.frame(width: 181, alignment: .leading).help(step.text + "\n" + step.line)
            GeometryReader { proxy in
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { i in
                        let width = proxy.size.width * (time.segments[i] / scale)
                        if i == 4 { WaitPattern().frame(width: width) }
                        else { Rectangle().fill(HistoryTiming.colors[i]).frame(width: width) }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).background(P.quiet).clipShape(Capsule())
            }.frame(height: 9).help(time.description)
            Text(time.total == 0 ? "—" : String(format: "%.2f s", time.total / 1000)).font(T.monoStrong.monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.72).frame(width: 73, alignment: .trailing)
        }.padding(.vertical, 12)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tr("第 \(n) 步，", "Action \(n), ") + step.text + ", " + time.description)
    }
}

struct WaitPattern: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(P.warning))
            var ribbons = Path()
            for x in stride(from: -size.height, to: size.width, by: 5) {
                ribbons.move(to: CGPoint(x: x, y: size.height))
                ribbons.addLine(to: CGPoint(x: x + size.height, y: 0))
            }
            context.stroke(ribbons, with: .color(P.hold), lineWidth: 1.6)
        }.clipped()
    }
}
