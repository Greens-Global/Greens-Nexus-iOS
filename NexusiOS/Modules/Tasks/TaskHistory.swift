import SwiftUI

// A task's history and due-date agreement (TaskDetailDrawer.jsx activity,
// FieldHistoryPopover.jsx, DueNegotiation.jsx), and moving a task to
// another project (MoveTaskModal.jsx / TasksContext.moveTask).

/// `dueProposal`: a proposed date, or an extension request awaiting approval.
struct DueProposal: Hashable, Decodable {
    var dueOn: String = ""
    var by: String = ""
    var at: String = ""
    var note: String = ""
    /// "extension" for an extension request.
    var kind: String = ""
    var approvers: [String] = []

    enum CodingKeys: String, CodingKey { case dueOn, by, at, note, kind, approvers }

    init(dueOn: String, by: String, note: String = "", kind: String = "", approvers: [String] = []) {
        self.dueOn = dueOn
        self.by = by
        self.note = note
        self.kind = kind
        self.approvers = approvers
        at = ISO8601DateFormatter().string(from: .now)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dueOn = String(c.text(.dueOn).prefix(10))
        by = c.text(.by)
        at = c.text(.at)
        note = c.text(.note)
        kind = c.text(.kind)
        approvers = c.value(.approvers, [])
    }
}

/// `GET /tasks/{id}/activity`: one line of a task's history, already worded
/// by the server ("changed the due date to 14 Nov").
struct TaskActivity: Identifiable, Hashable, Decodable {
    var id: String
    var type: String = ""
    var actorId: String = ""
    var at: String = ""
    var detail: String = ""

    enum CodingKeys: String, CodingKey { case id, type, actorId, at, detail }

    init(id: String, type: String, actorId: String, at: String, detail: String) {
        self.id = id
        self.type = type
        self.actorId = actorId
        self.at = at
        self.detail = detail
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        type = c.text(.type)
        actorId = c.text(.actorId)
        at = c.text(.at)
        detail = c.text(.detail)
    }

    var systemImage: String {
        switch type {
        case "created": "plus.circle"
        case "commented", "comment_assigned", "comment_resolved": "text.bubble"
        case "completed", "task_completed": "checkmark.circle"
        case "status_changed": "circle.dashed"
        case "assigned", "assignee_changed": "person"
        case let t where t.hasPrefix("due"): "calendar"
        case "attached", "attachment_changed", "attachment_removed": "paperclip"
        case "time_logged": "clock"
        case "moved": "arrow.right.square"
        case "deleted", "purged": "trash"
        case "restored": "arrow.uturn.backward"
        case "automation": "gearshape.2"
        default: "pencil"
        }
    }
}

/// `GET /tasks/{id}/history`: one field change, with the names the values
/// had at the time in `labels`.
struct FieldChange: Identifiable, Hashable, Decodable {
    var id: String
    var at: String = ""
    var actorId: String = ""
    var field: String = ""
    var label: String = ""
    var from: HistoryValue = .null
    var to: HistoryValue = .null
    var labels: [String: ChangeLabel] = [:]

    struct ChangeLabel: Hashable, Decodable {
        var label: String = ""
        enum CodingKeys: String, CodingKey { case label }
        init(label: String) { self.label = label }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            label = c.text(.label)
        }
    }

    enum CodingKeys: String, CodingKey { case id, at, actorId, field, label, from, to, labels }

    init(id: String, actorId: String, field: String, label: String, from: HistoryValue, to: HistoryValue) {
        self.id = id
        self.actorId = actorId
        self.field = field
        self.label = label
        self.from = from
        self.to = to
        at = ISO8601DateFormatter().string(from: .now)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        at = c.text(.at)
        actorId = c.text(.actorId)
        field = c.text(.field)
        label = c.text(.label)
        from = (try? c.decode(HistoryValue.self, forKey: .from)) ?? .null
        to = (try? c.decode(HistoryValue.self, forKey: .to)) ?? .null
        labels = c.value(.labels, [:])
    }

    /// A value as words (fieldHistory.js historyValueParts, simplified).
    func words(_ value: HistoryValue) -> String {
        switch value {
        case .null: return "Empty"
        case .bool(let b): return b ? "Yes" : "No"
        case .number(let n): return n == n.rounded() ? String(Int(n)) : String(n)
        case .string(let s):
            if s.isEmpty { return "Empty" }
            if let named = labels[s]?.label, !named.isEmpty { return named }
            if field == "dueOn" || field == "startOn" { return TaskDay.label(for: s) }
            if s.contains("@") { return TaskPeople.displayName(for: s) }
            if let status = TaskStatus(rawValue: s) { return status.label }
            if let priority = TaskPriority(rawValue: s) { return priority.label }
            return s
        case .array(let items):
            let parts = items.map { words($0) }.filter { $0 != "Empty" }
            return parts.isEmpty ? "Empty" : parts.joined(separator: ", ")
        case .object: return "Changed"
        }
    }
}

/// A field's value before or after a change: whatever JSON the server kept.
enum HistoryValue: Hashable, Decodable {
    case null, bool(Bool), number(Double), string(String), array([HistoryValue]), object

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([HistoryValue].self) { self = .array(a) }
        else { self = .object }
    }
}

private struct HistoryPage: Decodable {
    var items: [FieldChange]
    enum CodingKeys: String, CodingKey { case items }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = c.value(.items, [])
    }
}

private struct DueProposeBody: Encodable {
    var dueOn: String
    var note: String
    enum CodingKeys: String, CodingKey {
        case note
        case dueOn = "due_on"
    }
}

private struct DueRespondBody: Encodable {
    var accept: Bool
    var note: String
    var counterOn: String?
    enum CodingKeys: String, CodingKey {
        case accept, note
        case counterOn = "counter_on"
    }
}

// MARK: - Live routes

extension NexusTaskAPI {
    func fetchActivity(taskId: String) async throws -> [TaskActivity] { try await client.get("/tasks/\(taskId)/activity") }
    func fetchHistory(taskId: String) async throws -> [FieldChange] {
        let page: HistoryPage = try await client.get("/tasks/\(taskId)/history", query: ["limit": "100"])
        return page.items
    }
    func confirmDue(taskId: String) async throws -> TaskItem { try await client.post("/tasks/\(taskId)/due/confirm") }
    func proposeDue(taskId: String, dueOn: String, note: String) async throws -> TaskItem {
        try await client.post("/tasks/\(taskId)/due/propose", body: DueProposeBody(dueOn: dueOn, note: note))
    }
    func respondDue(taskId: String, accept: Bool, note: String, counterOn: String?) async throws -> TaskItem {
        try await client.post("/tasks/\(taskId)/due/respond", body: DueRespondBody(accept: accept, note: note, counterOn: counterOn))
    }
    func withdrawDue(taskId: String) async throws -> TaskItem { try await client.post("/tasks/\(taskId)/due/withdraw") }
}

// MARK: - Sample routes

extension SampleTaskService {
    func fetchActivity(taskId: String) async throws -> [TaskActivity] {
        activityLog.filter { $0.taskId == taskId }.map(\.activity).sorted { $0.at > $1.at }
    }

    func fetchHistory(taskId: String) async throws -> [FieldChange] {
        activityLog.filter { $0.taskId == taskId }.compactMap(\.change).sorted { $0.at > $1.at }
    }

    private func current(_ id: String) async throws -> TaskItem {
        guard let t = try await fetchTasks(since: "").tasks.first(where: { $0.id == id }) else {
            throw NexusAPIError(status: 404, payload: Data(#"{"detail":"Task not found"}"#.utf8))
        }
        return t
    }

    func confirmDue(taskId: String) async throws -> TaskItem {
        setDueAgreement(taskId, agreement: "accepted", proposal: nil)
        log(taskId, type: "due_confirmed", detail: "confirmed the due date")
        return try await current(taskId)
    }

    func proposeDue(taskId: String, dueOn: String, note: String) async throws -> TaskItem {
        setDueAgreement(taskId, agreement: "proposed", proposal: DueProposal(dueOn: dueOn, by: myEmail, note: note))
        log(taskId, type: "due_proposed", detail: "proposed \(TaskDay.label(for: dueOn)) instead")
        return try await current(taskId)
    }

    func respondDue(taskId: String, accept: Bool, note: String, counterOn: String?) async throws -> TaskItem {
        let t = try await current(taskId)
        if accept, let proposed = t.dueProposal?.dueOn {
            _ = try await updateTask(id: taskId, patch: TaskPatch(dueOn: proposed))
            setDueAgreement(taskId, agreement: "accepted", proposal: nil)
            log(taskId, type: "due_answered", detail: "accepted \(TaskDay.label(for: proposed))")
        } else if let counterOn {
            _ = try await updateTask(id: taskId, patch: TaskPatch(dueOn: counterOn))
            setDueAgreement(taskId, agreement: "pending", proposal: nil)
            log(taskId, type: "due_answered", detail: "suggested \(TaskDay.label(for: counterOn)) instead")
        } else {
            setDueAgreement(taskId, agreement: t.dueProposal?.kind == "extension" ? "accepted" : "pending", proposal: nil)
            log(taskId, type: "due_answered", detail: "kept the current due date")
        }
        return try await current(taskId)
    }

    func withdrawDue(taskId: String) async throws -> TaskItem {
        setDueAgreement(taskId, agreement: "accepted", proposal: nil)
        log(taskId, type: "due_answered", detail: "withdrew the extension request")
        return try await current(taskId)
    }
}

// MARK: - Store

extension TasksStore {
    func activity(for taskId: String) async -> [TaskActivity] {
        (try? await service.fetchActivity(taskId: taskId)) ?? []
    }

    func history(for taskId: String) async -> [FieldChange] {
        (try? await service.fetchHistory(taskId: taskId)) ?? []
    }

    /// A due-date agreement step; the server answers the whole task.
    func dueStep(_ taskId: String, _ work: () async throws -> TaskItem) async {
        do {
            let saved = try await work()
            await refresh(saved.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Moves a task (and its subtasks, server-side) into another project.
    /// Its section doesn't carry over; it lands under No section.
    func move(_ task: TaskItem, toProject projectId: String) async {
        await update(task.id, TaskPatch(projectId: projectId, parentTaskId: task.isSubtask ? "" : nil, sectionId: "")) {
            $0.projectId = projectId
            $0.sectionId = ""
            if $0.isSubtask { $0.parentTaskId = "" }
        }
    }
}

// MARK: - Activity section

/// The task's history: everything that happened, or only field changes
/// shown as from → to.
struct TaskActivitySection: View {
    @Environment(TasksStore.self) private var store
    let task: TaskItem
    @State private var showFields = false
    @State private var activity: [TaskActivity] = []
    @State private var changes: [FieldChange] = []
    @State private var expanded = false

    var body: some View {
        Section {
            Picker("Show", selection: $showFields) {
                Text("All activity").tag(false)
                Text("Field changes").tag(true)
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())

            if showFields {
                if changes.isEmpty { empty("No field changes yet.") }
                ForEach(expanded ? changes : Array(changes.prefix(5))) { change in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(TaskPeople.displayName(for: change.actorId)) changed \(change.label.isEmpty ? change.field : change.label)")
                            .font(.subheadline.weight(.medium))
                        HStack(spacing: 6) {
                            Text(change.words(change.from)).strikethrough().foregroundStyle(Color.nx.faint)
                            Image(systemName: "arrow.right").font(.caption2).foregroundStyle(Color.nx.faint)
                            Text(change.words(change.to)).foregroundStyle(Color.nx.ink)
                        }
                        .font(.caption)
                        .lineLimit(2)
                        when(change.at)
                    }
                }
                more(changes.count)
            } else {
                if activity.isEmpty { empty("Nothing yet.") }
                ForEach(expanded ? activity : Array(activity.prefix(5))) { item in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: item.systemImage)
                            .foregroundStyle(Color.nx.dim)
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(Text(TaskPeople.displayName(for: item.actorId)).fontWeight(.semibold)) \(item.detail)")
                                .font(.subheadline)
                            when(item.at)
                        }
                    }
                }
                more(activity.count)
            }
        } header: {
            Text("Activity")
        }
        .task(id: "\(task.id)|\(task.modifiedAt)|\(task.commentIds.count)") {
            activity = await store.activity(for: task.id)
            changes = await store.history(for: task.id)
        }
    }

    private func when(_ iso: String) -> some View {
        Group {
            if let date = TaskDay.timestamp(from: iso) {
                Text(date, format: .relative(presentation: .named))
            }
        }
        .font(.caption)
        .foregroundStyle(Color.nx.faint)
    }

    private func empty(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(Color.nx.faint)
    }

    @ViewBuilder
    private func more(_ count: Int) -> some View {
        if count > 5 {
            Button(expanded ? "Show less" : "Show all \(count)") { withAnimation { expanded.toggle() } }
                .font(.subheadline.weight(.semibold))
        }
    }
}

// MARK: - Due-date agreement

/// The due date's agreement state and what this person can do about it
/// (DueNegotiation.jsx): confirm or propose, accept / decline / counter,
/// approve or decline an extension, or withdraw one.
struct DueAgreementBanner: View {
    @Environment(TasksStore.self) private var store
    let task: TaskItem
    @State private var proposing: ProposeMode?
    @State private var proposedDay = Date.now
    @State private var note = ""

    enum ProposeMode: Identifiable {
        case propose, counter
        var id: Self { self }
    }

    var body: some View {
        let me = store.myEmail.lowercased()
        let isAssignee = task.assigneeIds.map { $0.lowercased() }.contains(me)
        let proposal = task.dueProposal
        Group {
            switch task.dueAgreement {
            case "pending" where !task.dueOn.isEmpty && !task.completed:
                banner(icon: "calendar.badge.exclamationmark", tint: Color.nx.orange,
                       text: isAssignee
                       ? "\(name(task.requesterId)) set this due date. Confirm it, or propose another."
                       : "Waiting for \(assigneeNames) to confirm the due date.") {
                    if isAssignee {
                        Button("Confirm") { step { try await store.service.confirmDue(taskId: task.id) } }
                            .buttonStyle(.nxPrimary)
                        Button("Propose date") { startPropose(.propose) }
                            .buttonStyle(.nxSecondary)
                    }
                }
            case "proposed":
                let canAnswer = !isAssignee || me == task.requesterId.lowercased()
                banner(icon: "calendar.badge.clock", tint: Color.nx.blueInk,
                       text: "\(name(proposal?.by ?? "")) proposed \(TaskDay.label(for: proposal?.dueOn ?? ""))\(noteText(proposal))") {
                    if canAnswer {
                        Button("Accept") { step { try await store.service.respondDue(taskId: task.id, accept: true, note: "", counterOn: nil) } }
                            .buttonStyle(.nxPrimary)
                        Button("Counter") { startPropose(.counter) }
                            .buttonStyle(.nxSecondary)
                        Button("Decline", role: .destructive) {
                            step { try await store.service.respondDue(taskId: task.id, accept: false, note: "", counterOn: nil) }
                        }
                        .buttonStyle(.nxSecondary)
                    }
                }
            case "extension_requested":
                let approver = proposal?.approvers.map { $0.lowercased() }.contains(me) ?? false
                let asker = me == proposal?.by.lowercased() || isAssignee
                banner(icon: "hourglass", tint: Color.nx.orange,
                       text: "\(name(proposal?.by ?? "")) asked to move the due date to \(TaskDay.label(for: proposal?.dueOn ?? ""))\(noteText(proposal))") {
                    if approver && !isAssignee {
                        Button("Approve") { step { try await store.service.respondDue(taskId: task.id, accept: true, note: "", counterOn: nil) } }
                            .buttonStyle(.nxPrimary)
                        Button("Decline", role: .destructive) {
                            step { try await store.service.respondDue(taskId: task.id, accept: false, note: "", counterOn: nil) }
                        }
                        .buttonStyle(.nxSecondary)
                    } else if asker {
                        Button("Withdraw request") { step { try await store.service.withdrawDue(taskId: task.id) } }
                            .buttonStyle(.nxSecondary)
                    }
                }
            default:
                EmptyView()
            }
        }
        .sheet(item: $proposing) { mode in
            NavigationStack {
                Form {
                    DatePicker(mode == .counter ? "Counter with" : "Propose", selection: $proposedDay,
                               in: Calendar.current.startOfDay(for: .now)..., displayedComponents: .date)
                        .datePickerStyle(.graphical)
                    if mode == .propose {
                        TextField("Why? (optional)", text: $note, axis: .vertical)
                    }
                }
                .navigationTitle(mode == .counter ? "Counter-propose" : "Propose a due date")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { proposing = nil } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Send") {
                            let day = TaskDay.string(from: proposedDay)
                            let text = note
                            proposing = nil
                            step {
                                mode == .counter
                                ? try await store.service.respondDue(taskId: task.id, accept: false, note: "", counterOn: day)
                                : try await store.service.proposeDue(taskId: task.id, dueOn: day, note: text)
                            }
                        }
                        .disabled(TaskDay.string(from: proposedDay) == task.dueOn)
                    }
                }
            }
            .presentationDetents([.large])
        }
    }

    private var assigneeNames: String {
        task.assigneeIds.isEmpty ? "the assignee" : task.assigneeIds.map { TaskPeople.displayName(for: $0) }.joined(separator: ", ")
    }

    private func name(_ email: String) -> String {
        email.isEmpty ? "Someone" : email.lowercased() == store.myEmail.lowercased() ? "You" : TaskPeople.displayName(for: email)
    }

    private func noteText(_ proposal: DueProposal?) -> String {
        guard let note = proposal?.note, !note.isEmpty else { return "." }
        return ": “\(note)”"
    }

    private func startPropose(_ mode: ProposeMode) {
        proposedDay = TaskDay.date(from: task.dueOn) ?? .now
        note = ""
        proposing = mode
    }

    private func step(_ work: @escaping () async throws -> TaskItem) {
        Task { await store.dueStep(task.id, work) }
    }

    private func banner<Actions: View>(icon: String, tint: Color, text: String, @ViewBuilder actions: () -> Actions) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text(text).font(.subheadline).foregroundStyle(Color.nx.ink)
            } icon: {
                Image(systemName: icon).foregroundStyle(tint)
            }
            HStack(spacing: 8) { actions() }
                .controlSize(.small)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Move to project

/// Picks the project a task moves to; its subtasks follow, sections don't.
struct MoveToProjectSheet: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let task: TaskItem
    @State private var search = ""

    var body: some View {
        let projects = store.activeProjects.filter { search.isEmpty || $0.name.localizedStandardContains(search) }
        NavigationStack {
            List {
                if !task.projectId.isEmpty {
                    Section {
                        Button("Remove from project", systemImage: "folder.badge.minus") { move(to: "") }
                            .foregroundStyle(Color.nx.red)
                    }
                }
                Section {
                    ForEach(projects) { project in
                        Button {
                            move(to: project.id)
                        } label: {
                            HStack {
                                IconChip(systemImage: "folder.fill", tint: project.tint, size: 30, filled: true)
                                Text(project.name).foregroundStyle(Color.nx.ink)
                                Spacer()
                                if project.id == task.projectId { Image(systemName: "checkmark").foregroundStyle(Color.nx.brand) }
                            }
                        }
                        .disabled(project.id == task.projectId)
                    }
                } footer: {
                    Text(task.subtaskIds.isEmpty ? "The task leaves its section and lands under No section."
                                                 : "Its subtasks move with it. Sections don't carry over.")
                }
            }
            .searchable(text: $search, prompt: "Find a project")
            .navigationTitle(task.isSubtask ? "Move out to a project" : "Move to project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func move(to projectId: String) {
        Task {
            await store.move(task, toProject: projectId)
            dismiss()
        }
    }
}
