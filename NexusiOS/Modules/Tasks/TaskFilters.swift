import SwiftUI

// Filters, list Group by / Sort and saved views (lib.js EMPTY_FILTER,
// matchesFilter, sortTasks, groupTasks; productivity.jsx FiltersBody,
// DateBody, SortBody, GroupBody, SavedViews; routers/task_config.py).

// MARK: - Filter

/// What a task list shows. The web's EMPTY_FILTER fields, plus `completion`
/// (the app's Show: Incomplete / Completed / All).
struct TaskFilter: Equatable {
    var completion: CompletionFilter = .incomplete
    var statuses: Set<TaskStatus> = []
    var priorities: Set<TaskPriority> = []
    var assigneeIds: Set<String> = []
    /// People on the task's follower list (the web's "collaborators").
    var collaboratorIds: Set<String> = []
    var projectIds: Set<String> = []
    var teamIds: Set<String> = []
    /// Labels, by key (`labelKey`): any of them matches.
    var tags: Set<String> = []
    /// Only tasks made from (or linked to) a ticket.
    var fromTicket = false
    var due: DueFilter = .any
    /// Custom range, `YYYY-MM-DD` or "".
    var dueFrom = ""
    var dueTo = ""
    /// Statuses a saved view names that this app doesn't know (a project's
    /// own), kept so saving again doesn't drop them.
    var otherStatuses: [String] = []
    /// Saved-view filter keys the app doesn't edit (`search`, `customFields`,
    /// anything newer), kept untouched for the round trip.
    var extras: [String: JSONValue] = [:]

    enum DueFilter: String, CaseIterable, Identifiable {
        case any, overdue, today, week, none
        var id: String { rawValue }
        var title: String {
            switch self {
            case .any: "Any date"
            case .overdue: "Overdue"
            case .today: "Due today"
            case .week: "Due this week"
            case .none: "No due date"
            }
        }
    }

    /// The web's label key: trimmed, single-spaced, lower case.
    static func labelKey(_ label: String) -> String {
        label.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    var dateActive: Bool { due != .any || !dueFrom.isEmpty || !dueTo.isEmpty }

    /// The badge on the filter button (productivity.jsx activeFilterCount,
    /// plus one for a date filter). Show isn't counted: it always has a value.
    func activeCount(hideAssignee: Bool = false, lockedProject: Bool = false) -> Int {
        (hideAssignee ? 0 : assigneeIds.count) + collaboratorIds.count + statuses.count + otherStatuses.count
            + priorities.count + (fromTicket ? 1 : 0) + (lockedProject ? 0 : projectIds.count)
            + teamIds.count + tags.count + (dateActive ? 1 : 0)
    }

    /// Everything back to empty, keeping Show.
    func cleared() -> TaskFilter { TaskFilter(completion: completion) }

    /// `matchesFilter`. `completion: false` leaves completion alone (the
    /// Board shows its own Completed column). With `store`, a subtask counts
    /// as being in its parent's project.
    func matches(_ task: TaskItem, completion useCompletion: Bool = true, store: TasksStore? = nil) -> Bool {
        if useCompletion {
            switch completion {
            case .incomplete: if task.completed { return false }
            case .completed: if !task.completed { return false }
            case .all: break
            }
        }
        if !assigneeIds.isEmpty && !task.assigneeIds.contains(where: assigneeIds.contains) { return false }
        if !collaboratorIds.isEmpty && !task.followerIds.contains(where: collaboratorIds.contains) { return false }
        if !statuses.isEmpty || !otherStatuses.isEmpty {
            if !statuses.contains(task.status) && !otherStatuses.contains(task.status.rawValue) { return false }
        }
        if !priorities.isEmpty && !priorities.contains(task.priority) { return false }
        if !teamIds.isEmpty && !teamIds.contains(task.teamId) { return false }
        if !projectIds.isEmpty {
            let ids = store?.effectiveProjectIds(task) ?? ([task.projectId] + task.projectIds)
            if !ids.contains(where: projectIds.contains) { return false }
        }
        if !tags.isEmpty && !task.tags.contains(where: { tags.contains(Self.labelKey($0)) }) { return false }
        if fromTicket && task.sourceTicketId.isEmpty { return false }
        return dueMatches(task)
    }

    /// lib.js dueMatches: the range first, then the preset.
    private func dueMatches(_ task: TaskItem) -> Bool {
        let dueOn = String(task.dueOn.prefix(10))
        if !dueFrom.isEmpty && (dueOn.isEmpty || dueOn < dueFrom) { return false }
        if !dueTo.isEmpty && (dueOn.isEmpty || dueOn > dueTo) { return false }
        let today = TaskDay.today
        return switch due {
        case .any: true
        case .none: dueOn.isEmpty
        case .overdue: !dueOn.isEmpty && dueOn < today && !task.completed
        case .today: dueOn == today
        case .week: !dueOn.isEmpty && dueOn >= today && dueOn <= TaskDay.adding(7, to: today)
        }
    }
}

extension TasksStore {
    /// A task's projects, walking up from a subtask (whose own projectId is
    /// blank) to its parent; bounded so a bad parent pointer can't hang.
    func effectiveProjectIds(_ task: TaskItem) -> [String] {
        var current = task
        for _ in 0..<12 {
            let own = ([current.projectId] + current.projectIds).filter { !$0.isEmpty }
            if !own.isEmpty || current.parentTaskId.isEmpty { return own }
            guard let parent = self.task(current.parentTaskId) else { return own }
            current = parent
        }
        return []
    }
}

// MARK: - Saved view JSON

extension JSONValue: Decodable {
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Int.self) { self = .int(v) }
        else if let v = try? c.decode(Double.self) { self = .double(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }
}

extension JSONValue: Equatable {
    static func == (lhs: JSONValue, rhs: JSONValue) -> Bool {
        switch (lhs, rhs) {
        case let (.string(a), .string(b)): a == b
        case let (.bool(a), .bool(b)): a == b
        case let (.int(a), .int(b)): a == b
        case let (.double(a), .double(b)): a == b
        case (.null, .null): true
        case let (.array(a), .array(b)): a == b
        case let (.object(a), .object(b)): a == b
        default: false
        }
    }

    var stringValue: String? { if case .string(let s) = self { s } else { nil } }
    var boolValue: Bool? { if case .bool(let b) = self { b } else { nil } }
    var strings: [String] {
        if case .array(let items) = self { items.compactMap(\.stringValue) } else { [] }
    }
}

extension TaskFilter {
    /// The keys this app reads and writes in a saved view's `filters`.
    private static let knownKeys: Set<String> = [
        "assigneeIds", "collaboratorIds", "statuses", "priorities", "teamIds", "projectIds",
        "tags", "due", "dueFrom", "dueTo", "fromTicket",
    ]

    /// From a saved view's `filters` (the web's `{...EMPTY_FILTER, ...v.filters}`).
    /// Show becomes All when the view asks for Completed tasks.
    init(savedFilters f: [String: JSONValue], completion: CompletionFilter) {
        self.init(completion: completion)
        assigneeIds = Set(f["assigneeIds"]?.strings ?? [])
        collaboratorIds = Set(f["collaboratorIds"]?.strings ?? [])
        let rawStatuses = f["statuses"]?.strings ?? []
        statuses = Set(rawStatuses.compactMap(TaskStatus.init(rawValue:)))
        otherStatuses = rawStatuses.filter { TaskStatus(rawValue: $0) == nil }
        priorities = Set((f["priorities"]?.strings ?? []).compactMap(TaskPriority.init(rawValue:)))
        teamIds = Set(f["teamIds"]?.strings ?? [])
        projectIds = Set(f["projectIds"]?.strings ?? [])
        tags = Set((f["tags"]?.strings ?? []).map { Self.labelKey($0) })
        fromTicket = f["fromTicket"]?.boolValue ?? false
        due = DueFilter(rawValue: f["due"]?.stringValue ?? "") ?? .any
        dueFrom = String((f["dueFrom"]?.stringValue ?? "").prefix(10))
        dueTo = String((f["dueTo"]?.stringValue ?? "").prefix(10))
        extras = f.filter { !Self.knownKeys.contains($0.key) }
        if statuses.contains(.completed) && completion == .incomplete { self.completion = .all }
    }

    /// The web's filter shape, with the keys this app doesn't edit passed through.
    var savedFilters: [String: JSONValue] {
        func list(_ s: some Sequence<String>) -> JSONValue { .array(s.sorted().map { .string($0) }) }
        var out = extras
        out["assigneeIds"] = list(assigneeIds)
        out["collaboratorIds"] = list(collaboratorIds)
        out["statuses"] = .array((TaskStatus.allCases.filter(statuses.contains).map(\.rawValue) + otherStatuses).map { .string($0) })
        out["priorities"] = .array(TaskPriority.allCases.filter(priorities.contains).map { .string($0.rawValue) })
        out["teamIds"] = list(teamIds)
        out["projectIds"] = list(projectIds)
        out["tags"] = list(tags)
        out["due"] = .string(due.rawValue)
        out["dueFrom"] = dueFrom.isEmpty ? .null : .string(dueFrom)
        out["dueTo"] = dueTo.isEmpty ? .null : .string(dueTo)
        out["fromTicket"] = .bool(fromTicket)
        if out["search"] == nil { out["search"] = "" }
        if out["customFields"] == nil { out["customFields"] = .object([:]) }
        return out
    }
}

// MARK: - Group by & sort

/// The List's Group by (MY_GROUP_OPTIONS, the phone-sized cut).
enum TaskGroupBy: String, CaseIterable, Identifiable {
    case date, status, priority, project, none
    var id: String { rawValue }
    var title: String {
        switch self {
        case .date: "Due date"
        case .status: "Status"
        case .priority: "Priority"
        case .project: "Project"
        case .none: "None"
        }
    }
}

/// The List's Sort (SORT_OPTIONS). Manual keeps each group's own order.
enum TaskSortKey: String, CaseIterable, Identifiable {
    case manual, dueOn, priority, title, status
    var id: String { rawValue }
    var title: String {
        switch self {
        case .manual: "Manual"
        case .dueOn: "Due date"
        case .priority: "Priority"
        case .title: "Title"
        case .status: "Status"
        }
    }
}

/// `@AppStorage` keys shared by the List and the filter sheet.
enum TaskListPrefs {
    static let group = "tasks.list.groupBy"
    static let sort = "tasks.list.sortKey"
    static let descending = "tasks.list.sortDescending"
}

/// A list group with its dot colour and what "Add task" under it defaults to.
struct TaskListGroup: Identifiable {
    let id: String
    let title: String
    let color: Color
    var tasks: [TaskItem]
    var draft = TaskDraft()
}

extension TasksStore {
    /// `sortTasks`: Manual leaves the order alone; descending reverses.
    static func sorted(_ list: [TaskItem], by key: TaskSortKey, descending: Bool) -> [TaskItem] {
        let out: [TaskItem] = switch key {
        case .manual: list
        case .dueOn: list.sorted { ($0.dueOn.isEmpty ? "9999" : $0.dueOn) < ($1.dueOn.isEmpty ? "9999" : $1.dueOn) }
        case .priority: list.sorted { $0.priority.rank < $1.priority.rank }
        case .title: list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .status:
            list.sorted { (TaskStatus.allCases.firstIndex(of: $0.status) ?? 0) < (TaskStatus.allCases.firstIndex(of: $1.status) ?? 0) }
        }
        return descending ? out.reversed() : out
    }

    /// `groupTasks` for the List: each group in "due, then priority" order
    /// before the sort is applied.
    func listGroups(_ list: [TaskItem], by group: TaskGroupBy) -> [TaskListGroup] {
        let base = list.sorted { Self.byDueThenPriority($0, $1) }
        switch group {
        case .date:
            return Self.dueBuckets(base).map { bucket in
                TaskListGroup(id: bucket.id, title: bucket.title, color: MyTasksView.dotColor(bucket.id), tasks: bucket.tasks,
                              draft: TaskDraft(dueOn: MyTasksView.defaultDue(for: bucket.id)))
            }
        case .status:
            return TaskStatus.allCases.compactMap { status in
                let rows = base.filter { $0.status == status }
                return rows.isEmpty ? nil : TaskListGroup(id: status.rawValue, title: status.label, color: status.color, tasks: rows)
            }
        case .priority:
            return TaskPriority.allCases.compactMap { p in
                let rows = base.filter { $0.priority == p }
                return rows.isEmpty ? nil : TaskListGroup(id: p.rawValue, title: p.label, color: Color.nx.priority(p), tasks: rows)
            }
        case .project:
            var byProject: [String: [TaskItem]] = [:]
            for t in base { byProject[effectiveProjectIds(t).first ?? "", default: []].append(t) }
            let named = byProject.keys.filter { !$0.isEmpty }
                .map { id in (id, project(id)?.name ?? "Other project") }
                .sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }
            var out = named.map { id, name in
                TaskListGroup(id: id, title: name, color: project(id)?.tint ?? Color.nx.faint,
                              tasks: byProject[id] ?? [], draft: TaskDraft(projectId: id))
            }
            if let loose = byProject[""], !loose.isEmpty {
                out.append(TaskListGroup(id: "-", title: "No project", color: Color.nx.faint, tasks: loose))
            }
            return out
        case .none:
            return [TaskListGroup(id: "all", title: "", color: Color.nx.faint, tasks: base)]
        }
    }
}

// MARK: - Saved views

/// `saved_view_to_dict`.
struct TaskSavedView: Identifiable {
    var id: String
    var name: String
    /// list | board | calendar | timeline
    var view: String = "list"
    var filters: [String: JSONValue] = [:]
    /// `{key, dir}`
    var sort: [String: JSONValue] = [:]
    var group: String = "none"
    var boardColumns: String = ""
}

extension TaskSavedView: Decodable {
    enum CodingKeys: String, CodingKey { case id, name, view, filters, sort, group, boardColumns }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.text(.id)
        name = c.text(.name, "Untitled view")
        view = c.text(.view, "list")
        filters = c.value(.filters, [String: JSONValue]())
        sort = c.value(.sort, [String: JSONValue]())
        group = c.text(.group, "none")
        boardColumns = c.text(.boardColumns)
    }
}

/// `SavedViewBody` (snake-case `board_columns` is left out: the app has no
/// Board columns choice, and the server defaults it to Status).
struct SavedViewBody: Encodable {
    var name: String
    var view: String
    var filters: [String: JSONValue]
    var sort: [String: JSONValue]
    var group: String
}

extension NexusTaskAPI {
    func fetchSavedViews() async throws -> [TaskSavedView] { try await client.get("/task-saved-views") }
    func createSavedView(_ body: SavedViewBody) async throws -> TaskSavedView {
        try await client.post("/task-saved-views", body: body)
    }
    func deleteSavedView(id: String) async throws { try await client.delete("/task-saved-views/\(id)") }
}

extension SampleTaskService {
    func fetchSavedViews() async throws -> [TaskSavedView] { savedViewList }
    func createSavedView(_ body: SavedViewBody) async throws -> TaskSavedView {
        let view = TaskSavedView(id: UUID().uuidString, name: body.name, view: body.view, filters: body.filters,
                                 sort: body.sort, group: body.group)
        savedViewList.append(view)
        return view
    }
    func deleteSavedView(id: String) async throws { savedViewList.removeAll { $0.id == id } }
}

extension TasksStore {
    func loadSavedViews() async {
        do { savedViews = try await service.fetchSavedViews() } catch {
            if savedViews == nil { savedViews = [] }
        }
    }

    @discardableResult
    func saveView(_ body: SavedViewBody) async -> Bool {
        do {
            let made = try await service.createSavedView(body)
            withAnimation(.snappy) { savedViews = (savedViews ?? []) + [made] }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func deleteSavedView(_ view: TaskSavedView) async {
        let before = savedViews
        withAnimation(.snappy) { savedViews?.removeAll { $0.id == view.id } }
        do { try await service.deleteSavedView(id: view.id) } catch {
            savedViews = before
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Filter button

/// The filter button at the end of a chip row: an icon with the active count.
struct TaskFilterButton: View {
    let count: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: count > 0 ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(count > 0 ? Color.nx.brand : Color.nx.dim)
                .frame(width: 34, height: 34)
                .background(Color.nx.cardRaised, in: Circle())
                .overlay(alignment: .topTrailing) {
                    if count > 0 {
                        Text(count, format: .number)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .frame(minWidth: 17, minHeight: 17)
                            .background(Color.nx.brand, in: Capsule())
                            .offset(x: 4, y: -4)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count > 0 ? "Filters, \(count) on" : "Filters")
    }
}

// MARK: - Filter sheet

/// The Filters sheet (MobileFilters' Filters / Date / Sort / Group / Saved
/// Views, as one Form).
struct TaskFilterSheet: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Binding var filter: TaskFilter
    /// My Tasks: no Assignee (it's mine). Inside a project: no Project.
    var hideAssignee = false
    var lockedProjectId: String?
    /// The view the filter is for ("list", "board", "calendar"); Group & Sort
    /// show on the list, saved views wherever this is set.
    var view: String?
    /// Applying a saved view may switch to the view it was saved on.
    var onApplyView: ((String) -> Void)?

    @AppStorage(TaskListPrefs.group) private var groupBy: TaskGroupBy = .date
    @AppStorage(TaskListPrefs.sort) private var sortKey: TaskSortKey = .manual
    @AppStorage(TaskListPrefs.descending) private var descending = false
    @State private var naming = false
    @State private var viewName = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Show") {
                    Picker("Show", selection: $filter.completion) {
                        ForEach(CompletionFilter.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }

                if view == "list" { listOptions }

                Section("Due date") {
                    Picker("Due", selection: $filter.due) {
                        ForEach(TaskFilter.DueFilter.allCases) { Text($0.title).tag($0) }
                    }
                    dayToggle("From", day: $filter.dueFrom)
                    dayToggle("To", day: $filter.dueTo)
                }

                Section("Filters") {
                    MultiPickRow(title: "Status", options: TaskStatus.allCases.map { ($0.rawValue, $0.label) },
                                 selection: rawSet($filter.statuses))
                    MultiPickRow(title: "Priority", options: TaskPriority.allCases.map { ($0.rawValue, $0.label) },
                                 selection: rawSet($filter.priorities))
                    if !hideAssignee {
                        MultiPickRow(title: "Assignee", options: people, selection: $filter.assigneeIds)
                    }
                    MultiPickRow(title: "Collaborator", options: people, selection: $filter.collaboratorIds)
                    if lockedProjectId == nil {
                        MultiPickRow(title: "Project", options: store.activeProjects.map { ($0.id, $0.name) },
                                     selection: $filter.projectIds)
                    }
                    MultiPickRow(title: "Team", options: teams, selection: $filter.teamIds)
                    MultiPickRow(title: "Labels", options: labels, selection: $filter.tags, footer: "Tasks with any of these labels.")
                    Toggle("From a ticket", isOn: $filter.fromTicket)
                }

                if view != nil { savedViewsSection }

                if filter.activeCount(hideAssignee: hideAssignee, lockedProject: lockedProjectId != nil) > 0 {
                    Section {
                        Button("Clear all", role: .destructive) {
                            withAnimation { filter = filter.cleared() }
                        }
                    }
                }
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task { if view != nil && store.savedViews == nil { await store.loadSavedViews() } }
        }
        .presentationDetents([.medium, .large])
    }

    private var listOptions: some View {
        Section("Group & sort") {
            Picker("Group by", selection: $groupBy) {
                ForEach(TaskGroupBy.allCases) { Text($0.title).tag($0) }
            }
            Picker("Sort", selection: $sortKey) {
                ForEach(TaskSortKey.allCases) { Text($0.title).tag($0) }
            }
            if sortKey != .manual {
                Toggle("Reverse order", isOn: $descending)
            }
        }
    }

    @ViewBuilder
    private var savedViewsSection: some View {
        Section {
            if let views = store.savedViews {
                if views.isEmpty {
                    Text("No saved views yet.").foregroundStyle(Color.nx.dim)
                }
                ForEach(views) { saved in
                    Button {
                        apply(saved)
                    } label: {
                        HStack {
                            Text(saved.name).foregroundStyle(Color.nx.ink)
                            Spacer()
                            Text(saved.view.capitalized).font(.system(size: 13)).foregroundStyle(Color.nx.faint)
                        }
                    }
                }
                .onDelete { offsets in
                    let gone = offsets.map { views[$0] }
                    Task { for v in gone { await store.deleteSavedView(v) } }
                }
            } else {
                ProgressView()
            }
            Button("Save current view…", systemImage: "bookmark") {
                viewName = ""
                naming = true
            }
            .alert("Save view", isPresented: $naming) {
                TextField("View name", text: $viewName)
                Button("Cancel", role: .cancel) {}
                Button("Save") { save() }
            } message: {
                Text("Saves these filters\(view == "list" ? ", the grouping and the sort" : "") under a name.")
            }
        } header: {
            Text("Saved views")
        } footer: {
            Text("Saved views are shared with Nexus on the web. Swipe to delete.")
        }
    }

    // MARK: Options

    private var people: [(String, String)] {
        store.knownPeople.map { ($0, $0 == store.myEmail ? "Me" : TaskPeople.displayName(for: $0)) }
    }

    private var teams: [(String, String)] {
        let list = lockedProjectId.map { store.teams(forProject: $0) } ?? store.teams
        return list.map { ($0.id, $0.name) }
    }

    /// Labels in use, by key, named as most tasks spell them.
    private var labels: [(String, String)] {
        var names: [String: String] = [:]
        for label in store.labelsInUse { names[TaskFilter.labelKey(label)] = names[TaskFilter.labelKey(label)] ?? label }
        for key in filter.tags where names[key] == nil { names[key] = key }
        return names.sorted { $0.value.localizedStandardCompare($1.value) == .orderedAscending }.map { ($0.key, $0.value) }
    }

    private func rawSet<T: RawRepresentable & Hashable & CaseIterable>(_ binding: Binding<Set<T>>) -> Binding<Set<String>> where T.RawValue == String {
        Binding(
            get: { Set(binding.wrappedValue.map(\.rawValue)) },
            set: { binding.wrappedValue = Set($0.compactMap(T.init(rawValue:))) }
        )
    }

    /// A From / To bound: off, or a day.
    private func dayToggle(_ title: String, day: Binding<String>) -> some View {
        Group {
            Toggle(title, isOn: Binding(
                get: { !day.wrappedValue.isEmpty },
                set: { day.wrappedValue = $0 ? TaskDay.today : "" }
            ))
            if !day.wrappedValue.isEmpty {
                DatePicker("\(title) day", selection: Binding(
                    get: { TaskDay.date(from: day.wrappedValue) ?? .now },
                    set: { day.wrappedValue = TaskDay.string(from: $0) }
                ), displayedComponents: .date)
            }
        }
    }

    // MARK: Saved views

    private func save() {
        let name = viewName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let view else { return }
        let isList = view == "list"
        let body = SavedViewBody(name: name, view: view, filters: filter.savedFilters,
                                 sort: isList ? ["key": .string(sortKey.rawValue), "dir": .string(descending ? "desc" : "asc")] : [:],
                                 group: isList ? groupBy.rawValue : "none")
        Task { await store.saveView(body) }
    }

    /// TasksWorkspace.applyView: filters, sort and (on the list) grouping.
    private func apply(_ saved: TaskSavedView) {
        filter = TaskFilter(savedFilters: saved.filters, completion: filter.completion)
        if let key = saved.sort["key"]?.stringValue {
            sortKey = TaskSortKey(rawValue: key) ?? .manual
            descending = saved.sort["dir"]?.stringValue == "desc"
        }
        if saved.view == "list", let group = TaskGroupBy(rawValue: saved.group) { groupBy = group }
        onApplyView?(saved.view)
        dismiss()
    }
}

/// A Form row that opens a checklist of options; shows what's picked.
struct MultiPickRow: View {
    let title: String
    let options: [(String, String)]
    @Binding var selection: Set<String>
    var footer: String?

    var body: some View {
        NavigationLink {
            List {
                Section {
                    if options.isEmpty {
                        Text("Nothing to choose from yet.").foregroundStyle(Color.nx.dim)
                    }
                    ForEach(options, id: \.0) { id, label in
                        Button {
                            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
                        } label: {
                            HStack {
                                Text(label).foregroundStyle(Color.nx.ink)
                                Spacer()
                                if selection.contains(id) {
                                    Image(systemName: "checkmark").foregroundStyle(Color.nx.brand).fontWeight(.semibold)
                                }
                            }
                        }
                    }
                } footer: {
                    if let footer { Text(footer) }
                }
            }
            .navigationTitle(title)
            .toolbar {
                if !selection.isEmpty {
                    ToolbarItem(placement: .primaryAction) { Button("Clear") { selection = [] } }
                }
            }
        } label: {
            LabeledContent(title, value: summary)
        }
    }

    private var summary: String {
        let picked = options.filter { selection.contains($0.0) }.map(\.1)
        switch selection.count {
        case 0: return "Any"
        case 1: return picked.first ?? "1 selected"
        default: return "\(selection.count) selected"
        }
    }
}
