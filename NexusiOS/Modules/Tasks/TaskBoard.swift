import SwiftUI

// The Board (views/board.jsx, boardLayout.js): columns by status, priority,
// section or due date, optional swimlanes inside each column, cards that drag
// between columns and lanes, and WIP limits on status columns.

/// What the columns are.
enum BoardColumns: String, CaseIterable, Identifiable {
    case status, priority, section, due
    var id: String { rawValue }
    var title: String {
        switch self {
        case .status: "Status"
        case .priority: "Priority"
        case .section: "Section"
        case .due: "Due date"
        }
    }
}

/// What splits each column into lanes. The column dimension is never a lane.
enum BoardLanes: String, CaseIterable, Identifiable {
    case none, assignee, priority, label
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: "No swimlanes"
        case .assignee: "Assignee"
        case .priority: "Priority"
        case .label: "Label"
        }
    }
}

/// One column: its key, title, dot colour and whether cards may land in it.
struct BoardColumn: Identifiable {
    let id: String
    let title: String
    let color: Color
    var acceptsDrops = true
}

/// WIP limits per status column, on this device only, as on the web
/// (localStorage `nexus.board.wip:<scope>`): they warn, they don't block.
enum BoardWIP {
    static func limits(_ scope: String) -> [String: Int] {
        guard let data = UserDefaults.standard.data(forKey: "nexus.board.wip:\(scope)"),
              let limits = try? JSONDecoder().decode([String: Int].self, from: data) else { return [:] }
        return limits
    }

    static func save(_ limits: [String: Int], scope: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(limits), forKey: "nexus.board.wip:\(scope)")
    }
}

struct TaskBoard: View {
    @Environment(TasksStore.self) private var store
    /// The tasks on the board (filtering already applied).
    let tasks: [TaskItem]
    /// `mine` or `project:<id>`: whose WIP limits these are.
    let scope: String
    /// The project, when the board is a project's (enables Section columns).
    var projectId: String?

    @State private var columns: BoardColumns = .status
    @State private var lanes: BoardLanes = .none
    @State private var wip: [String: Int] = [:]
    @State private var editingLimit: BoardColumn?
    @State private var limitText = ""
    /// The column a card is being dragged over, for the highlight.
    @State private var dropTarget: String?
    /// The column scrolled to the leading edge.
    @State private var visibleColumn: String?
    /// Paging while a card hovers at an edge.
    @State private var edgePaging: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            controls
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(columnList) { column in
                        columnView(column)
                    }
                }
                .scrollTargetLayout()
            }
            // Margins rather than padding, so each column snaps to the gutter.
            .contentMargins(.horizontal, NXSpace.gutter, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
            .scrollPosition(id: $visibleColumn, anchor: .leading)
            .scrollIndicators(.hidden)
            // Hold a dragged card at either edge to page one column over.
            .overlay(alignment: .leading) { edgeZone(step: -1) }
            .overlay(alignment: .trailing) { edgeZone(step: 1) }
        }
        .overlay { if !store.hasLoaded { ProgressView() } }
        .onAppear { wip = BoardWIP.limits(scope) }
        .onChange(of: projectId) { if columns == .section { columns = .status } }
        .alert("WIP limit", isPresented: Binding(get: { editingLimit != nil }, set: { if !$0 { editingLimit = nil } })) {
            TextField("No limit", text: $limitText).keyboardType(.numberPad)
            Button("Save") { saveLimit() }
            if let column = editingLimit, wip[column.id] != nil {
                Button("Remove limit", role: .destructive) { limitText = ""; saveLimit() }
            }
            Button("Cancel", role: .cancel) { editingLimit = nil }
        } message: {
            Text("Most cards allowed in \(editingLimit?.title ?? "this column"). Going over shows a warning; it doesn't block.")
        }
    }

    // MARK: Controls

    private var columnChoices: [BoardColumns] {
        let hasSections = projectId.map { !store.sections(inProject: $0).isEmpty } ?? false
        return BoardColumns.allCases.filter { $0 != .section || hasSections }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Menu {
                Picker("Columns", selection: $columns) {
                    ForEach(columnChoices) { Text($0.title).tag($0) }
                }
            } label: {
                controlLabel("Columns: \(columns.title)", systemImage: "rectangle.split.3x1")
            }
            Menu {
                Picker("Swimlanes", selection: $lanes) {
                    ForEach(BoardLanes.allCases.filter { $0.rawValue != columns.rawValue }) { Text($0.title).tag($0) }
                }
            } label: {
                controlLabel(lanes == .none ? "Swimlanes" : "Lanes: \(lanes.title)", systemImage: "rectangle.split.1x2")
            }
            Spacer()
        }
        .padding(.horizontal, NXSpace.gutter)
        .onChange(of: columns) { if lanes.rawValue == columns.rawValue { lanes = .none } }
    }

    private func controlLabel(_ text: String, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color.nx.ink)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(Color.nx.cardRaised, in: Capsule())
    }

    // MARK: Columns

    private var columnList: [BoardColumn] {
        switch columns {
        case .status:
            return TaskStatus.pickable.map { BoardColumn(id: $0.rawValue, title: $0.label, color: $0.color) }
        case .priority:
            return TaskPriority.allCases.map { BoardColumn(id: $0.rawValue, title: $0.label, color: $0.color) }
        case .section:
            let sections = projectId.map { store.sections(inProject: $0) } ?? []
            return [BoardColumn(id: "", title: "No section", color: Color.nx.faint)]
                + sections.map { BoardColumn(id: $0.id, title: $0.name, color: Color.nx.blueInk) }
        case .due:
            return [
                BoardColumn(id: "overdue", title: "Overdue", color: Color.nx.red, acceptsDrops: false),
                BoardColumn(id: "today", title: "Today", color: Color.nx.orange),
                BoardColumn(id: "tomorrow", title: "Tomorrow", color: Color.nx.orange),
                BoardColumn(id: "week", title: "This week", color: Color.nx.blueInk),
                BoardColumn(id: "nextWeek", title: "Next week", color: Color.nx.blueInk),
                BoardColumn(id: "later", title: "Later", color: Color.nx.faint),
                BoardColumn(id: "none", title: "No date", color: Color.nx.faint),
                BoardColumn(id: "completed", title: "Completed", color: Color.nx.green),
            ]
        }
    }

    /// The column a task sits in.
    private func columnKey(_ task: TaskItem) -> String {
        switch columns {
        case .status: return task.status == .missed ? TaskStatus.completed.rawValue : task.status.rawValue
        case .priority: return task.priority.rawValue
        case .section:
            let known = Set((projectId.map { store.sections(inProject: $0) } ?? []).map(\.id))
            return known.contains(task.sectionId) ? task.sectionId : ""
        case .due: return Self.dueBucket(task)
        }
    }

    /// boardLayout.js due buckets: the week runs to the coming Sunday.
    static func dueBucket(_ task: TaskItem, today: String = TaskDay.today) -> String {
        if task.completed { return "completed" }
        guard !task.dueOn.isEmpty else { return "none" }
        let tomorrow = TaskDay.adding(1, to: today)
        let weekEnd = TaskDay.adding(Self.daysToSunday(today), to: today)
        let nextWeekEnd = TaskDay.adding(7, to: weekEnd)
        if task.dueOn < today { return "overdue" }
        if task.dueOn == today { return "today" }
        if task.dueOn == tomorrow { return "tomorrow" }
        if task.dueOn <= weekEnd { return "week" }
        if task.dueOn <= nextWeekEnd { return "nextWeek" }
        return "later"
    }

    private static func daysToSunday(_ day: String) -> Int {
        guard let date = TaskDay.date(from: day) else { return 6 }
        return (8 - Calendar(identifier: .gregorian).component(.weekday, from: date)) % 7
    }

    /// The first day of a due bucket, where a dropped card lands.
    private static func firstDay(of bucket: String, today: String = TaskDay.today) -> String? {
        let weekEnd = TaskDay.adding(daysToSunday(today), to: today)
        return switch bucket {
        case "today": today
        case "tomorrow": TaskDay.adding(1, to: today)
        case "week": TaskDay.adding(2, to: today) <= weekEnd ? TaskDay.adding(2, to: today) : weekEnd
        case "nextWeek": TaskDay.adding(1, to: weekEnd)
        case "later": TaskDay.adding(8, to: weekEnd)
        default: nil
        }
    }

    private func columnView(_ column: BoardColumn) -> some View {
        let cards = tasks.filter { columnKey($0) == column.id }.sorted { TasksStore.byDueThenPriority($0, $1) }
        let limit = columns == .status ? wip[column.id] : nil
        let over = limit.map { cards.count > $0 } ?? false
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                header(column, count: cards.count, limit: limit, over: over)
                if over {
                    Label("Over WIP limit", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.nx.red)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.nx.redBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                ForEach(laneGroups(cards), id: \.key) { lane in
                    if lanes != .none {
                        Text(lane.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.nx.dim)
                            .padding(.top, 4)
                    }
                    laneDrop(column: column, lane: lane.key) {
                        VStack(spacing: 10) {
                            ForEach(lane.tasks) { task in
                                TaskRow(task: task, dragToken: BoardCard(taskId: task.id, lane: lane.key).token, compact: true)
                            }
                            if lane.tasks.isEmpty {
                                emptySlot(column)
                            }
                        }
                    }
                }
            }
            .padding(.bottom, 16)
        }
        .scrollIndicators(.hidden)
        .padding(6)
        // Anywhere in the column takes a drop (the lanes only cover the cards);
        // a drop here changes the column and keeps the card's lane.
        .dropDestination(for: String.self) { tokens, _ in
            guard column.acceptsDrops else { return false }
            let cards = tokens.compactMap(BoardCard.init(token:))
            for card in cards {
                guard let task = store.task(card.taskId) else { continue }
                Task { await drop(task, from: card.lane, column: column.id, lane: card.lane) }
            }
            return !cards.isEmpty
        } isTargeted: { on in
            if on { dropTarget = column.id } else if dropTarget == column.id { dropTarget = nil }
        }
        .background(dropTarget == column.id ? column.color.opacity(0.12) : .clear,
                    in: RoundedRectangle(cornerRadius: NXRadius.card + 6, style: .continuous))
        .containerRelativeFrame(.horizontal) { length, _ in length * 0.94 }
    }

    private func header(_ column: BoardColumn, count: Int, limit: Int?, over: Bool) -> some View {
        HStack(spacing: 10) {
            Circle().fill(column.color).frame(width: 10, height: 10)
            Text(column.title).font(NXType.title).tracking(-0.4).foregroundStyle(Color.nx.ink).lineLimit(1)
            Group {
                if let limit {
                    Text("\(count) / \(limit)")
                } else {
                    Text(count, format: .number)
                }
            }
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(over ? Color.nx.red : Color.nx.faint)
            Spacer()
            if columns == .status {
                Menu {
                    Button(limit == nil ? "Set WIP limit" : "Change WIP limit", systemImage: "gauge.with.dots.needle.67percent") {
                        limitText = limit.map(String.init) ?? ""
                        editingLimit = column
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Color.nx.dim)
                        .frame(width: 32, height: 32)
                        .contentShape(.rect)
                }
                .accessibilityLabel("\(column.title) options")
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// A thin strip at the board's edge that pages one column over while a
    /// dragged card rests on it (a ScrollView doesn't scroll sideways for
    /// a drag by itself).
    private func edgeZone(step: Int) -> some View {
        Color.clear
            .frame(width: 28)
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .dropDestination(for: String.self) { _, _ in false } isTargeted: { over in
                edgePaging?.cancel()
                guard over else { return }
                // One column after a short rest at the edge, then one more
                // every 1.2s for as long as the card stays there.
                edgePaging = Task {
                    try? await Task.sleep(for: .milliseconds(600))
                    while !Task.isCancelled {
                        page(step)
                        try? await Task.sleep(for: .milliseconds(1200))
                    }
                }
            }
    }

    private func page(_ step: Int) {
        let ids = columnList.map(\.id)
        let current = visibleColumn.flatMap { ids.firstIndex(of: $0) } ?? 0
        let next = min(max(current + step, 0), ids.count - 1)
        guard next != current else { return }
        withAnimation(.snappy) { visibleColumn = ids[next] }
    }

    private func emptySlot(_ column: BoardColumn) -> some View {
        Text(column.acceptsDrops ? "Drop cards here" : "Nothing here")
            .font(.system(size: 15))
            .foregroundStyle(Color.nx.faint)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
            .background(Color.nx.card.opacity(0.6), in: RoundedRectangle(cornerRadius: NXRadius.card, style: .continuous))
    }

    private func saveLimit() {
        guard let column = editingLimit else { return }
        if let n = Int(limitText.trimmingCharacters(in: .whitespaces)), n > 0 { wip[column.id] = n } else { wip[column.id] = nil }
        BoardWIP.save(wip, scope: scope)
        editingLimit = nil
    }

    // MARK: Lanes

    private struct Lane {
        let key: String
        let title: String
        var tasks: [TaskItem]
    }

    /// A column's cards split by the lane choice; one unnamed lane when off.
    /// A card with two assignees (or labels) shows in both lanes.
    private func laneGroups(_ cards: [TaskItem]) -> [Lane] {
        switch lanes {
        case .none:
            return [Lane(key: "", title: "", tasks: cards)]
        case .priority:
            return TaskPriority.allCases.map { p in Lane(key: p.rawValue, title: p.label, tasks: cards.filter { $0.priority == p }) }
                .filter { !$0.tasks.isEmpty }
                .ifEmpty(Lane(key: TaskPriority.medium.rawValue, title: TaskPriority.medium.label, tasks: []))
        case .assignee:
            let people = Array(Set(tasks.flatMap(\.assigneeIds))).sorted()
            var result = people.map { email in
                Lane(key: email, title: email == store.myEmail ? "Me" : TaskPeople.displayName(for: email),
                     tasks: cards.filter { $0.assigneeIds.contains(email) })
            }
            result.append(Lane(key: "", title: "Unassigned", tasks: cards.filter { $0.assigneeIds.isEmpty }))
            return result.filter { !$0.tasks.isEmpty }.ifEmpty(Lane(key: "", title: "Unassigned", tasks: []))
        case .label:
            let labels = Array(Set(tasks.flatMap(\.tags))).sorted()
            var result = labels.map { label in Lane(key: label, title: label, tasks: cards.filter { $0.tags.contains(label) }) }
            result.append(Lane(key: "", title: "No label", tasks: cards.filter { $0.tags.isEmpty }))
            return result.filter { !$0.tasks.isEmpty }.ifEmpty(Lane(key: "", title: "No label", tasks: []))
        }
    }

    // MARK: Drops

    private func laneDrop<Content: View>(column: BoardColumn, lane: String, @ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .top)
            .contentShape(.rect)
            .dropDestination(for: String.self) { tokens, _ in
                guard column.acceptsDrops else { return false }
                let cards = tokens.compactMap(BoardCard.init(token:))
                for card in cards {
                    guard let task = store.task(card.taskId) else { continue }
                    Task { await drop(task, from: card.lane, column: column.id, lane: lane) }
                }
                return !cards.isEmpty
            } isTargeted: { on in
                if on { dropTarget = column.id } else if dropTarget == column.id { dropTarget = nil }
            }
    }

    /// board.jsx drop rules: the column sets its field; a lane change swaps
    /// the source lane's value for the target's.
    private func drop(_ task: TaskItem, from sourceLane: String, column: String, lane: String) async {
        if columnKey(task) != column {
            switch columns {
            case .status:
                if let status = TaskStatus(rawValue: column) { await store.setStatus(task, status) }
            case .priority:
                if let p = TaskPriority(rawValue: column) {
                    await store.update(task.id, TaskPatch(priority: p)) { $0.priority = p }
                }
            case .section:
                await store.move(task, toSection: column)
            case .due:
                if column == "completed" {
                    if !task.completed { await store.toggleComplete(task) }
                } else if column == "none" {
                    await store.unschedule(task)
                } else if let day = Self.firstDay(of: column) {
                    await store.moveToDay(task, day)
                }
            }
        }
        guard lanes != .none, sourceLane != lane, let current = store.task(task.id) else { return }
        switch lanes {
        case .none: break
        case .priority:
            if let p = TaskPriority(rawValue: lane) {
                await store.update(current.id, TaskPatch(priority: p)) { $0.priority = p }
            }
        case .assignee:
            var people = current.assigneeIds.filter { $0 != sourceLane }
            if !lane.isEmpty, !people.contains(lane) { people.append(lane) }
            let next = people
            await store.update(current.id, TaskPatch(assigneeIds: next)) { $0.assigneeIds = next }
        case .label:
            var tags = current.tags.filter { $0 != sourceLane }
            if !lane.isEmpty, !tags.contains(lane) { tags.append(lane) }
            let next = tags
            await store.update(current.id, TaskPatch(tags: next)) { $0.tags = next }
        }
    }
}

/// What a dragged card carries: the task and the lane it left, as one string
/// (String is already Transferable).
nonisolated private struct BoardCard {
    let taskId: String
    let lane: String

    var token: String { "nexus-card:\(taskId)|\(lane)" }

    init(taskId: String, lane: String) {
        self.taskId = taskId
        self.lane = lane
    }

    init?(token: String) {
        guard token.hasPrefix("nexus-card:") else { return nil }
        let body = token.dropFirst("nexus-card:".count)
        let parts = body.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        guard let id = parts.first, !id.isEmpty else { return nil }
        taskId = String(id)
        lane = parts.count > 1 ? String(parts[1]) : ""
    }
}

private extension Array {
    /// The array, or `[fallback]` when it's empty (an empty lane is still a
    /// place to drop).
    func ifEmpty(_ fallback: Element) -> [Element] { isEmpty ? [fallback] : self }
}
