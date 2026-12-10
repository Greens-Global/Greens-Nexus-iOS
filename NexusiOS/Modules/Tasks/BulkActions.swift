import SwiftUI

// Acting on several tasks at once (BulkActionBar.jsx): Select in a list,
// tick tasks, then set status, priority, assignee, due date or project,
// complete them, or delete them. One `POST /tasks/bulk` per change, as the web.

/// Which tasks are ticked, shared by a list's rows and its action bar.
@Observable
final class TaskSelection {
    var isActive = false
    private(set) var ids: Set<String> = []

    func toggle(_ id: String) {
        if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
    }

    func contains(_ id: String) -> Bool { ids.contains(id) }

    func selectAll(_ tasks: [TaskItem]) { ids = Set(tasks.map(\.id)) }

    /// Drops anything no longer in the list (reassigned, completed, moved,
    /// deleted), so a later action can't reach a task you can't see.
    func keepOnly(_ visible: Set<String>) {
        if !ids.isSubset(of: visible) { ids.formIntersection(visible) }
    }

    func end() {
        isActive = false
        ids = []
    }
}

extension EnvironmentValues {
    /// Set by lists that support Select; rows read it to show a tick box.
    @Entry var taskSelection: TaskSelection?
}

/// `POST /tasks/bulk` patch: only the fields being set are sent.
struct BulkPatch: Encodable {
    var status: TaskStatus?
    var priority: TaskPriority?
    var assigneeIds: [String]?
    var dueOn: String?
    var projectId: String?
    var sectionId: String?
    var completed: Bool?

    enum CodingKeys: String, CodingKey {
        case status, priority, completed
        case assigneeIds = "assignee_emails"
        case dueOn = "due_on"
        case projectId = "project_id"
        case sectionId = "section_id"
    }

    /// The same change applied to one task here, before the server answers.
    func apply(to task: inout TaskItem) {
        if let status {
            task.status = status
            task.completed = status == .completed
        }
        if let priority { task.priority = priority }
        if let assigneeIds { task.assigneeIds = assigneeIds }
        if let dueOn { task.dueOn = dueOn }
        if let projectId { task.projectId = projectId }
        if let sectionId { task.sectionId = sectionId }
        if let completed {
            task.completed = completed
            if completed { task.status = .completed } else if task.status == .completed { task.status = .notStarted }
        }
    }
}

private struct BulkBody: Encodable {
    var ids: [String]
    var patch: BulkPatch
}

/// The Dates action (BulkDatesPanel.jsx): sent as `dates` instead of a
/// patch. The server moves each task from its own stored dates.
struct BulkDates: Encodable {
    enum Op: String, CaseIterable, Identifiable {
        case shift, setDue = "set_due", setStart = "set_start", clearDue = "clear_due"
        var id: String { rawValue }
        var title: String {
            switch self {
            case .shift: "Shift"
            case .setDue: "Set due"
            case .setStart: "Set start"
            case .clearDue: "Clear due"
            }
        }
    }

    var op: Op
    var days = 0
    var skipWeekends = false
    /// `YYYY-MM-DD` for set_due / set_start.
    var on = ""

    enum CodingKeys: String, CodingKey { case op, days, on, skipWeekends = "skip_weekends" }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(op.rawValue, forKey: .op)
        switch op {
        case .shift:
            try c.encode(days, forKey: .days)
            try c.encode(skipWeekends, forKey: .skipWeekends)
        case .setDue, .setStart:
            try c.encode(on, forKey: .on)
        case .clearDue:
            break
        }
    }

    static let maxShift = 3650
}

/// `{tasks, changed, skipped, sentForApproval, blocked, blockedTasks}`.
struct BulkDatesReply: Decodable {
    struct Blocked: Decodable, Hashable {
        var title: String
        var reason: String
        enum CodingKeys: String, CodingKey { case title, reason }
        init(title: String, reason: String) {
            self.title = title
            self.reason = reason
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            title = c.text(.title, "A task")
            reason = c.text(.reason)
        }
    }

    var tasks: [TaskItem] = []
    var changed = 0
    var skipped = 0
    var sentForApproval = 0
    var blockedTasks: [Blocked] = []

    enum CodingKeys: String, CodingKey { case tasks, changed, skipped, sentForApproval, blockedTasks }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tasks = c.value(.tasks, [])
        changed = c.integer(.changed)
        skipped = c.integer(.skipped)
        sentForApproval = c.integer(.sentForApproval)
        blockedTasks = c.value(.blockedTasks, [])
    }

    /// "Moved 4 tasks. 1 without a due date was skipped."
    var summary: String {
        var parts = [changed == 0 ? "Nothing changed." : "Changed \(changed) task\(changed == 1 ? "" : "s")."]
        if sentForApproval > 0 { parts.append("\(sentForApproval) sent for approval.") }
        if skipped > 0 { parts.append("\(skipped) skipped.") }
        if !blockedTasks.isEmpty {
            parts.append("\(blockedTasks.count) not moved:")
            parts += blockedTasks.prefix(5).map { "“\($0.title)”: \($0.reason)" }
        }
        return parts.joined(separator: " ")
    }
}

private struct BulkDatesBody: Encodable {
    var ids: [String]
    var dates: BulkDates
}

private struct BulkLabelsBody: Encodable {
    var ids: [String]
    var tagsAdd: [String]
    var tagsRemove: [String]
    enum CodingKeys: String, CodingKey { case ids, tagsAdd = "tags_add", tagsRemove = "tags_remove" }
}

/// The bulk route answers the updated tasks, as a list or under `tasks`.
private struct BulkReply: Decodable {
    var tasks: [TaskItem]
    enum CodingKeys: String, CodingKey { case tasks }
    init(from decoder: Decoder) throws {
        if let list = try? decoder.singleValueContainer().decode([TaskItem].self) {
            tasks = list
        } else {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            tasks = c.value(.tasks, [])
        }
    }
}

extension NexusTaskAPI {
    func bulkUpdate(ids: [String], _ patch: BulkPatch) async throws -> [TaskItem] {
        let reply: BulkReply = try await client.post("/tasks/bulk", body: BulkBody(ids: ids, patch: patch))
        return reply.tasks
    }

    func bulkDates(ids: [String], _ change: BulkDates) async throws -> BulkDatesReply {
        try await client.post("/tasks/bulk", body: BulkDatesBody(ids: ids, dates: change))
    }

    func bulkLabels(ids: [String], add: [String], remove: [String]) async throws -> [TaskItem] {
        let reply: BulkReply = try await client.post("/tasks/bulk", body: BulkLabelsBody(ids: ids, tagsAdd: add, tagsRemove: remove))
        return reply.tasks
    }
}

extension SampleTaskService {
    func bulkUpdate(ids: [String], _ patch: BulkPatch) async throws -> [TaskItem] {
        var updated: [TaskItem] = []
        for id in ids {
            updated.append(try await updateTask(id: id, patch: TaskPatch(
                status: patch.status, priority: patch.priority, assigneeIds: patch.assigneeIds,
                projectId: patch.projectId, dueOn: patch.dueOn, completed: patch.completed, sectionId: patch.sectionId)))
        }
        return updated
    }

    /// The server's `_bulk_date_changes`: each task from its own dates.
    func bulkDates(ids: [String], _ change: BulkDates) async throws -> BulkDatesReply {
        func shift(_ day: String) -> String {
            guard change.skipWeekends else { return TaskDay.adding(change.days, to: day) }
            var d = day
            var left = abs(change.days)
            let step = change.days > 0 ? 1 : -1
            while left > 0 {
                d = TaskDay.adding(step, to: d)
                if let date = TaskDay.date(from: d), !Calendar.current.isDateInWeekend(date) { left -= 1 }
            }
            return d
        }
        var reply = BulkDatesReply()
        for id in ids {
            guard let t = tasks.first(where: { $0.id == id }) else { continue }
            var patch = TaskPatch()
            switch change.op {
            case .shift:
                guard !t.dueOn.isEmpty else { reply.skipped += 1; continue }
                patch.dueOn = shift(t.dueOn)
                if !t.startOn.isEmpty { patch.startOn = shift(t.startOn) }
            case .setDue:
                guard t.dueOn != change.on else { continue }
                patch.dueOn = change.on
                if !t.startOn.isEmpty, t.startOn > change.on { patch.startOn = change.on }
            case .setStart:
                guard t.startOn != change.on else { continue }
                patch.startOn = change.on
            case .clearDue:
                guard !t.dueOn.isEmpty else { continue }
                if t.recurrence != nil {
                    reply.blockedTasks.append(.init(title: t.title, reason: "a repeating task needs a due date"))
                    continue
                }
                patch.dueOn = ""
            }
            reply.tasks.append(try await updateTask(id: id, patch: patch))
            reply.changed += 1
        }
        return reply
    }

    /// Merged by name, case-insensitively, as task_labels.merge_tags does.
    func bulkLabels(ids: [String], add: [String], remove: [String]) async throws -> [TaskItem] {
        let drop = Set(remove.map { $0.lowercased() })
        var out: [TaskItem] = []
        for id in ids {
            guard let t = tasks.first(where: { $0.id == id }) else { continue }
            var tags = t.tags.filter { !drop.contains($0.lowercased()) }
            for name in add where !tags.contains(where: { $0.lowercased() == name.lowercased() }) { tags.append(name) }
            out.append(try await updateTask(id: id, patch: TaskPatch(tags: tags)))
        }
        return out
    }
}

extension TasksStore {
    /// Applies the change to every selected task at once, then takes the
    /// server's copies; on failure everything goes back.
    func bulkUpdate(_ ids: Set<String>, _ patch: BulkPatch) async {
        let before = tasks.filter { ids.contains($0.id) }
        withAnimation(.snappy) {
            for id in ids { patchLocally(id) { patch.apply(to: &$0) } }
        }
        do {
            for task in try await service.bulkUpdate(ids: Array(ids), patch) { patchLocally(task.id) { $0 = task } }
        } catch {
            for task in before { patchLocally(task.id) { $0 = task } }
            errorMessage = error.localizedDescription
        }
    }

    /// Shift / set / clear dates; answers the server's summary, or nil on failure.
    func bulkDates(_ ids: Set<String>, _ change: BulkDates) async -> BulkDatesReply? {
        do {
            let reply = try await service.bulkDates(ids: Array(ids), change)
            withAnimation(.snappy) { for task in reply.tasks { patchLocally(task.id) { $0 = task } } }
            return reply
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    /// Adds or removes labels on top of each task's own.
    func bulkLabels(_ ids: Set<String>, add: [String] = [], remove: [String] = []) async {
        do {
            let saved = try await service.bulkLabels(ids: Array(ids), add: add, remove: remove)
            withAnimation(.snappy) { for task in saved { patchLocally(task.id) { $0 = task } } }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Copies each task, as the web's Duplicate does (duplicateTaskData):
    /// "(copy)" on the title, a finished one starts again. Answers how many
    /// could not be copied.
    func bulkDuplicate(_ ids: Set<String>) async -> [String] {
        var failed: [String] = []
        for task in tasks.filter({ ids.contains($0.id) }) {
            let fresh = task.completed || task.status == .completed || task.status == .missed || task.status == .recurring
            let copy = NewTask(title: "\(task.title) (copy)", description: task.description,
                               status: fresh ? .notStarted : task.status, priority: task.priority,
                               assigneeIds: task.assigneeIds, followerIds: task.followerIds, ownerId: task.ownerId,
                               projectId: task.projectId, teamId: task.teamId, parentTaskId: task.parentTaskId,
                               startOn: task.startOn, dueOn: task.dueOn, tags: task.tags,
                               estimateHours: task.estimateHours, sectionId: task.sectionId)
            do {
                let made = try await service.createTask(copy)
                put(made)
                if let p = tasks.firstIndex(where: { $0.id == made.parentTaskId }), !tasks[p].subtaskIds.contains(made.id) {
                    patchLocally(tasks[p].id) { $0.subtaskIds.append(made.id) }
                }
            } catch {
                failed.append("“\(task.title)”: \(error.localizedDescription)")
            }
        }
        return failed
    }

    /// One by one, as the web does (there's no bulk delete route).
    func bulkDelete(_ ids: Set<String>) async {
        for id in ids {
            if let task = task(id) { await delete(task) }
        }
    }
}

// MARK: - Bar

/// The bar shown while selecting: count, Select all, Done, then the actions.
struct BulkActionBar: View {
    @Environment(TasksStore.self) private var store
    let selection: TaskSelection
    /// What "Select all" picks.
    let visible: [TaskItem]
    /// Sections offered by Move to section (a project list).
    var sections: [TaskSection] = []

    @State private var pickingPeople = false
    @State private var pickingDue = false
    @State private var dueDay = Date.now
    @State private var confirmingDelete = false
    /// The Dates sheet, opened on one of its four changes.
    @State private var datesOp: BulkDates.Op?
    @State private var labelMode: BulkLabelSheet.Mode?
    /// What a Dates or Duplicate run reports back.
    @State private var notice: String?

    private var count: Int { selection.ids.count }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text(count == 0 ? "Select tasks" : "\(count) selected")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.nx.ink)
                Spacer()
                Button(count == visible.count && count > 0 ? "Clear" : "Select all") {
                    if count == visible.count && count > 0 { selection.selectAll([]) } else { selection.selectAll(visible) }
                }
                Button("Done") { withAnimation(.snappy) { selection.end() } }
                    .fontWeight(.semibold)
            }
            .buttonStyle(.borderless)
            .tint(Color.nx.brand)

            // Seven equal slots, icon over label, so every action fits the
            // width (as chips they ran off the screen's edge).
            HStack(spacing: 2) {
                    action("Complete", "checkmark.circle") { apply(BulkPatch(completed: true)) }
                    Menu {
                        ForEach(TaskStatus.pickable) { status in
                            Button(status.label) { apply(BulkPatch(status: status)) }
                        }
                    } label: { chip("Status", "circle.dashed") }
                    Menu {
                        ForEach(TaskPriority.allCases) { p in
                            Button(p.label) { apply(BulkPatch(priority: p)) }
                        }
                    } label: { chip("Priority", "flag") }
                    action("Assign", "person") { pickingPeople = true }
                    Menu {
                        Button("Today") { apply(BulkPatch(dueOn: TaskDay.today)) }
                        Button("Tomorrow") { apply(BulkPatch(dueOn: TaskDay.adding(1, to: TaskDay.today))) }
                        Button("Next week") { apply(BulkPatch(dueOn: TaskDay.adding(7, to: TaskDay.today))) }
                        Button("Pick a date…") { pickingDue = true }
                        Divider()
                        Button("Shift dates…", systemImage: "arrow.left.and.right") { datesOp = .shift }
                        Button("Set start date…", systemImage: "calendar.badge.clock") { datesOp = .setStart }
                        Button("Clear due date", systemImage: "calendar.badge.minus") { applyDates(BulkDates(op: .clearDue)) }
                    } label: { chip("Dates", "calendar") }
                    Menu {
                        if !sections.isEmpty {
                            Section("Section") {
                                Button("No section") { apply(BulkPatch(sectionId: "")) }
                                ForEach(sections) { s in Button(s.name) { apply(BulkPatch(sectionId: s.id)) } }
                            }
                        }
                        Section("Project") {
                            Button("No project") { apply(BulkPatch(projectId: "", sectionId: "")) }
                            ForEach(store.activeProjects) { p in Button(p.name) { apply(BulkPatch(projectId: p.id, sectionId: "")) } }
                        }
                    } label: { chip("Move", "arrow.right.square") }
                    // Labels, Duplicate and Delete share the last slot, so
                    // the bar keeps seven that fit the width.
                    Menu {
                        Button("Add label…", systemImage: "tag") { labelMode = .add }
                        Button("Remove label…", systemImage: "tag.slash") { labelMode = .remove }
                        Divider()
                        Button("Duplicate", systemImage: "plus.square.on.square") { duplicate() }
                        Divider()
                        Button("Delete…", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                    } label: { chip("More", "ellipsis.circle") }
            }
            .disabled(count == 0)
            .opacity(count == 0 ? 0.4 : 1)
        }
        .padding(14)
        .background(Color.nx.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onChange(of: visible.map(\.id), initial: true) { _, ids in selection.keepOnly(Set(ids)) }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 6)
        // A solid panel docked under the list: rows end above it and never
        // show (or take taps) behind the actions.
        .frame(maxWidth: .infinity)
        .background {
            Color.nx.bg
                .shadow(color: .black.opacity(0.08), radius: 8, y: -2)
                .ignoresSafeArea(edges: .bottom)
        }
        .sheet(isPresented: $pickingPeople) {
            PeoplePickerSheet(title: "Assign \(count) task\(count == 1 ? "" : "s") to", selected: []) { people in
                apply(BulkPatch(assigneeIds: people))
            }
            .environment(store)
        }
        .sheet(isPresented: $pickingDue) {
            NavigationStack {
                DatePicker("Due", selection: $dueDay, in: Calendar.current.startOfDay(for: .now)..., displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .padding()
                    .navigationTitle("Due date for \(count)")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { pickingDue = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Set") {
                                pickingDue = false
                                apply(BulkPatch(dueOn: TaskDay.string(from: dueDay)))
                            }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $datesOp) { op in
            BulkDatesSheet(count: count, undated: selectedTasks.filter { $0.dueOn.isEmpty }.count, op: op) { change in
                applyDates(change)
            }
        }
        .sheet(item: $labelMode) { mode in
            BulkLabelSheet(mode: mode, selected: selectedTasks) { name in
                let ids = selection.ids
                Task {
                    if mode == .add { await store.bulkLabels(ids, add: [name]) } else { await store.bulkLabels(ids, remove: [name]) }
                }
            }
            .environment(store)
        }
        .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) {}
        }
        // An alert, not a confirmation dialog: anchored to a chip, iOS shows
        // the dialog as a popover and leaves out its Cancel button.
        .alert("Delete \(count) task\(count == 1 ? "" : "s")?", isPresented: $confirmingDelete) {
            Button("Delete", role: .destructive) {
                let ids = selection.ids
                Task {
                    await store.bulkDelete(ids)
                    selection.end()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("They go to the Recycle Bin with their subtasks.")
        }
    }

    private var selectedTasks: [TaskItem] { store.tasks.filter { selection.contains($0.id) } }

    private func applyDates(_ change: BulkDates) {
        let ids = selection.ids
        guard !ids.isEmpty else { return }
        Task {
            if let reply = await store.bulkDates(ids, change),
               reply.skipped > 0 || reply.sentForApproval > 0 || !reply.blockedTasks.isEmpty {
                notice = reply.summary
            }
        }
    }

    private func duplicate() {
        let ids = selection.ids
        guard !ids.isEmpty else { return }
        Task {
            let failed = await store.bulkDuplicate(ids)
            if !failed.isEmpty {
                notice = "\(failed.count) of \(ids.count) could not be duplicated:\n" + failed.prefix(5).joined(separator: "\n")
            }
            selection.end()
        }
    }

    private func apply(_ patch: BulkPatch) {
        let ids = selection.ids
        guard !ids.isEmpty else { return }
        Task { await store.bulkUpdate(ids, patch) }
    }

    private func chip(_ title: String, _ symbol: String, destructive: Bool = false) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .frame(height: 22)
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(destructive ? Color.nx.red : Color.nx.ink)
        .frame(maxWidth: .infinity, minHeight: 52)
        .background(Color.nx.cardRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(.rect)
    }

    private func action(_ title: String, _ symbol: String, destructive: Bool = false, perform: @escaping () -> Void) -> some View {
        Button(action: perform) { chip(title, symbol, destructive: destructive) }
            .buttonStyle(.plain)
    }
}

/// The tick box a row shows while selecting.
struct SelectionMark: View {
    let selected: Bool

    var body: some View {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 26))
            .foregroundStyle(selected ? Color.nx.brand : Color.nx.faint)
            .frame(width: 44, height: 44)
            .contentShape(Circle())
            .accessibilityLabel(selected ? "Selected" : "Not selected")
    }
}

// MARK: - Dates and labels sheets

/// Shift by N days, set the due or start date, or clear the due date on
/// every selected task (BulkDatesPanel.jsx).
struct BulkDatesSheet: View {
    @Environment(\.dismiss) private var dismiss
    let count: Int
    let undated: Int
    @State var op: BulkDates.Op
    let onApply: (BulkDates) -> Void

    @State private var days = 1
    @State private var skipWeekends = false
    @State private var day = Date.now

    private var valid: Bool { op != .shift || (days != 0 && abs(days) <= BulkDates.maxShift) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Change", selection: $op) {
                        ForEach(BulkDates.Op.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                switch op {
                case .shift:
                    Section {
                        Stepper(value: $days, in: -BulkDates.maxShift...BulkDates.maxShift) {
                            Text(days == 0 ? "0 days" : "\(days > 0 ? "Later" : "Earlier") by \(abs(days)) day\(abs(days) == 1 ? "" : "s")")
                                .monospacedDigit()
                        }
                        Toggle("Skip weekends", isOn: $skipWeekends)
                    } footer: {
                        Text("Start and due dates move together.\(skipWeekends ? " Only weekdays are counted, so every date lands on a weekday." : "")\(undated > 0 ? " \(undated) without a due date will be skipped." : "")")
                    }
                case .setDue, .setStart:
                    Section {
                        DatePicker(op == .setDue ? "Due date" : "Start date", selection: $day, displayedComponents: .date)
                            .datePickerStyle(.graphical)
                    } footer: {
                        if op == .setDue { Text("A later date that needs approval is sent as a request, as on one task.") }
                    }
                case .clearDue:
                    Section {
                        Text("Removes the due date from the selected tasks. A repeating task keeps its date.")
                            .foregroundStyle(Color.nx.dim)
                    }
                }
            }
            .navigationTitle("Dates for \(count) task\(count == 1 ? "" : "s")")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        dismiss()
                        onApply(BulkDates(op: op, days: days, skipWeekends: skipWeekends, on: TaskDay.string(from: day)))
                    }
                    .disabled(!valid)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationCornerRadius(NXRadius.sheet)
        .tint(Color.nx.brand)
    }
}

/// Add a label to, or take one off, every selected task. Add offers the
/// labels in use and creates a new one from what's typed; Remove offers the
/// selection's own labels with how many carry each.
struct BulkLabelSheet: View {
    enum Mode: String, Identifiable {
        case add, remove
        var id: String { rawValue }
    }

    @Environment(TasksStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let mode: Mode
    let selected: [TaskItem]
    let onPick: (String) -> Void
    @State private var search = ""

    private var options: [(name: String, count: Int)] {
        let source: [String] = mode == .add ? store.labelsInUse : Array(Set(selected.flatMap(\.tags)))
        let q = search.trimmingCharacters(in: .whitespaces)
        return source
            .filter { q.isEmpty || $0.localizedStandardContains(q) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { name in (name, selected.filter { $0.tags.contains(name) }.count) }
    }

    /// A typed name nobody uses yet (Add only).
    private var newName: String? {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard mode == .add, !q.isEmpty, !store.labelsInUse.contains(where: { $0.lowercased() == q.lowercased() }) else { return nil }
        return q
    }

    var body: some View {
        NavigationStack {
            List {
                if let newName {
                    Button { pick(newName) } label: { Label("Create “\(newName)”", systemImage: "plus") }
                }
                ForEach(options, id: \.name) { option in
                    Button { pick(option.name) } label: {
                        HStack {
                            Label(option.name, systemImage: "tag").foregroundStyle(Color.nx.ink)
                            Spacer()
                            if option.count > 0 {
                                Text("\(option.count) of \(selected.count)").font(NXType.caption).foregroundStyle(Color.nx.faint)
                            }
                        }
                    }
                }
                if options.isEmpty && newName == nil {
                    Text(mode == .remove ? "The selected tasks have no labels." : "No labels yet. Type a name to create one.")
                        .foregroundStyle(Color.nx.faint)
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: mode == .add ? "Search or create a label" : "Search labels")
            .navigationTitle(mode == .add ? "Add a label to \(selected.count)" : "Remove a label from \(selected.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationCornerRadius(NXRadius.sheet)
        .tint(Color.nx.brand)
    }

    private func pick(_ name: String) {
        dismiss()
        onPick(name)
    }
}
