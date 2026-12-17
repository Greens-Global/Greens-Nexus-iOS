import SwiftUI
import UIKit

// Task detail parity with the web drawer (TaskDetailDrawer.jsx,
// CommentThread.jsx, Checklist.jsx, TimeTracking.jsx, MyDayToggle.jsx):
// comment actions, checklist rename / convert, editing time, and the ⋯ menu's
// Duplicate, Save as template, Copy link, Milestone and My Day.

// MARK: - Bodies and replies

/// `PATCH /tasks/comments/{id}` (CommentUpdate in backend/routers/tasks.py).
/// Only the fields set are sent; `assigneeEmail` "" clears the assignee.
struct CommentPatch: Encodable {
    var body: String?
    var pinned: Bool?
    var resolved: Bool?
    var assigneeEmail: String?

    enum CodingKeys: String, CodingKey {
        case body, pinned, resolved
        case assigneeEmail = "assignee_email"
    }
}

extension TaskComment {
    /// The reactions the server accepts (task_util.COMMENT_REACTIONS), in order.
    static let reactionChoices = ["👍", "❤️", "🎉", "👏", "😂", "🔥", "👀", "✅"]
}

/// `POST /tasks/checklist/{id}/convert` answers the new subtask and the
/// parent with its checklist recounted.
struct ChecklistConversion: Decodable {
    var subtask: TaskItem
    var task: TaskItem
}

/// `POST /tasks/{id}/as-template` (SaveAsTemplateBody): `parts` from
/// TEMPLATE_PARTS; nil keeps all of them.
struct SaveTemplateBody: Encodable {
    var name: String
    var description: String = ""
    var parts: [String]?

    /// TEMPLATE_PARTS in the web dialog's order, with its labels.
    static let partChoices: [(key: String, label: String)] = [
        ("subtasks", "Subtasks"), ("assignees", "Assignees"), ("followers", "Collaborators"),
        ("fields", "Field values"), ("recurrence", "Recurrence"), ("description", "Description"), ("checklist", "Checklists"),
    ]
}

// MARK: - Live routes

extension NexusTaskAPI {
    func editComment(id: String, _ patch: CommentPatch) async throws -> TaskComment {
        try await client.patch("/tasks/comments/\(id)", body: patch)
    }
    func deleteComment(id: String) async throws { try await client.delete("/tasks/comments/\(id)") }
    func reactToComment(id: String, emoji: String) async throws -> TaskComment {
        try await client.post("/tasks/comments/\(id)/reactions", body: ["emoji": JSONValue.string(emoji)])
    }
    func renameChecklistItem(id: String, title: String) async throws {
        try await client.fire("PATCH", "/tasks/checklist/\(id)", body: ["title": JSONValue.string(title)])
    }
    func convertChecklistItem(id: String) async throws -> ChecklistConversion {
        try await client.post("/tasks/checklist/\(id)/convert")
    }
    func saveAsTemplate(taskId: String, _ body: SaveTemplateBody) async throws -> TaskTemplate {
        try await client.post("/tasks/\(taskId)/as-template", body: body)
    }
}

// MARK: - Sample routes

extension SampleTaskService {
    func saveAsTemplate(taskId: String, _ body: SaveTemplateBody) async throws -> TaskTemplate {
        let all = try await fetchTasks(since: "").tasks
        guard let task = all.first(where: { $0.id == taskId }) else {
            throw NexusAPIError(status: 404, payload: Data(#"{"detail":"Task not found"}"#.utf8))
        }
        let name = body.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? task.title : body.name
        let keep = Set(body.parts ?? SaveTemplateBody.partChoices.map(\.key))
        let subtasks = keep.contains("subtasks") ? all.filter { $0.parentTaskId == taskId }.map(\.title) : []
        let template = TaskTemplate(id: UUID().uuidString, name: name, description: body.description,
                                    subtaskCount: subtasks.count, checklistCount: keep.contains("checklist") ? task.checklistTotal : 0,
                                    projectId: task.projectId)
        savedTemplates.append(template)
        savedTemplateSubtasks[template.id] = subtasks
        return template
    }
}

// MARK: - Task links

enum TaskLink {
    /// The web's "Copy Task Link" (`/tasks?task=<id>`, lib/recordRef.js),
    /// on the production site.
    static func web(_ taskId: String) -> URL {
        var parts = URLComponents(string: "https://nexus.greensglobal.com/tasks")!
        parts.queryItems = [URLQueryItem(name: "task", value: taskId)]
        return parts.url!
    }
}

// MARK: - Duplicate

/// Duplicate Task (DuplicateTaskModal): a name and what to bring over. The
/// copy is made the way the web makes it, through Create Task: what the task
/// is, never its comments, files, history or time. `onMade` gets the copy.
struct DuplicateTaskSheet: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let task: TaskItem
    var onMade: (TaskItem) -> Void = { _ in }

    @State private var title = ""
    @State private var subtasks = true
    @State private var assignees = true
    @State private var collaborators = true
    @State private var dates = true
    @State private var recurrence = true
    @State private var description = true
    @State private var busy = false

    private var subtaskList: [TaskItem] { store.subtasks(of: task) }
    private var repeats: Bool { task.recurrence != nil && task.parentTaskId.isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section("Task name") {
                    TextField("Task name", text: $title)
                        .submitLabel(.done)
                        .onSubmit(duplicate)
                }
                Section {
                    part("Subtasks", isOn: $subtasks, count: subtaskList.count, none: subtaskList.isEmpty ? "This task has none" : nil)
                    part("Assignees", isOn: $assignees)
                    part("Collaborators", isOn: $collaborators)
                    part("Start and due dates", isOn: $dates)
                    part("Recurrence", isOn: $recurrence, none: repeats ? nil : "This task doesn't repeat")
                    part("Description", isOn: $description)
                } header: {
                    Text("Bring over")
                } footer: {
                    Text("Comments, files, history and logged time are never copied.")
                }
            }
            .navigationTitle("Duplicate task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Duplicate", role: .nxConfirm, action: duplicate)
                        .disabled(busy || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                title = "\(task.title) (copy)"
                recurrence = repeats
            }
        }
        .presentationDetents([.large])
        .tint(Color.nx.brand)
    }

    /// One "bring over" toggle; a part the task has nothing of is greyed out and says why.
    private func part(_ label: String, isOn: Binding<Bool>, count: Int = 0, none: String? = nil) -> some View {
        Toggle(isOn: none == nil ? isOn : .constant(false)) {
            VStack(alignment: .leading, spacing: 2) {
                Text(count > 0 ? "\(label) (\(count))" : label)
                if let none { Text(none).font(.caption).foregroundStyle(Color.nx.faint) }
            }
        }
        .disabled(none != nil)
    }

    /// The create body for one copy (duplicateTaskData + duplicateWith in
    /// the web's lib.js / TaskDetailDrawer.jsx). A copy starts Not Started
    /// when the original was recurring, missed or completed.
    private func copy(of t: TaskItem, title: String, parentId: String, keepRule: Bool) -> NewTask {
        let fresh = [.recurring, .missed, .completed].contains(t.status) || t.completed
        var new = NewTask(title: title)
        new.description = description ? t.description : ""
        new.status = fresh ? .notStarted : t.status
        new.priority = t.priority
        new.assigneeIds = assignees ? t.assigneeIds : []
        new.ownerId = assignees ? t.ownerId : ""
        new.followerIds = collaborators ? t.followerIds : []
        new.projectId = t.projectId
        new.teamId = t.teamId
        new.sectionId = parentId.isEmpty ? t.sectionId : ""
        new.parentTaskId = parentId
        new.startOn = dates ? t.startOn : ""
        new.dueOn = dates ? t.dueOn : ""
        new.tags = t.tags
        new.estimateHours = t.estimateHours
        if keepRule, let rule = t.recurrence {
            new.recurrence = rule
            new.status = .recurring
        }
        return new
    }

    private func duplicate() {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !busy else { return }
        busy = true
        let subs = subtasks ? subtaskList : []
        Task {
            defer { busy = false }
            guard let made = await store.create(copy(of: task, title: name, parentId: "", keepRule: recurrence && repeats)) else { return }
            // Create Task has no "also in" projects or milestone; they follow in one update.
            if !task.projectIds.isEmpty || task.isMilestone {
                let extra = task.projectIds, milestone = task.isMilestone
                await store.update(made.id, TaskPatch(projectIds: extra.isEmpty ? nil : extra, isMilestone: milestone ? true : nil)) {
                    $0.projectIds = extra
                    $0.isMilestone = milestone
                }
            }
            for sub in subs {
                await store.create(copy(of: sub, title: sub.title, parentId: made.id, keepRule: false))
            }
            onMade(made)
            dismiss()
        }
    }
}

// MARK: - Save as template

/// Save as Template (SaveTemplateModal): name, description and what to keep.
/// The server reads the task itself; dates are kept relative to the due date.
struct SaveTemplateSheet: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let task: TaskItem

    @State private var name = ""
    @State private var note = ""
    @State private var keep: Set<String> = Set(SaveTemplateBody.partChoices.map(\.key))
    @State private var busy = false
    @State private var error: String?

    /// Parts this task has nothing of: listed, greyed out, never sent.
    private var nothing: [String: String] {
        var out: [String: String] = [:]
        if store.subtasks(of: task).isEmpty { out["subtasks"] = "This task has none" }
        if task.recurrence == nil { out["recurrence"] = "This task doesn't repeat" }
        return out
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Template name", text: $name)
                    TextField("What it's for (optional)", text: $note, axis: .vertical)
                        .lineLimit(1...4)
                }
                Section {
                    ForEach(SaveTemplateBody.partChoices, id: \.key) { part in
                        let why = nothing[part.key]
                        Toggle(isOn: Binding(get: { why == nil && keep.contains(part.key) },
                                             set: { on in if on { keep.insert(part.key) } else { keep.remove(part.key) } })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(part.label)
                                if let why { Text(why).font(.caption).foregroundStyle(Color.nx.faint) }
                            }
                        }
                        .disabled(why != nil)
                    }
                } header: {
                    Text("Keep")
                } footer: {
                    Text("Dates are kept relative to the due date, so a template starts on whatever date you pick. Comments, files and history are never copied.")
                }
                if let error {
                    Section { Text(error).foregroundStyle(Color.nx.redInk) }
                }
            }
            .navigationTitle("Save as template")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", role: .nxConfirm, action: save)
                        .disabled(busy || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { name = task.title }
        }
        .presentationDetents([.large])
        .tint(Color.nx.brand)
    }

    private func save() {
        busy = true
        error = nil
        let parts = SaveTemplateBody.partChoices.map(\.key).filter { nothing[$0] == nil && keep.contains($0) }
        let body = SaveTemplateBody(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                    description: note.trimmingCharacters(in: .whitespacesAndNewlines), parts: parts)
        Task {
            defer { busy = false }
            do {
                _ = try await store.service.saveAsTemplate(taskId: task.id, body)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

// MARK: - Edit time

/// Changes one of your own closed entries: minutes, note, billable
/// (`PATCH /tasks/time/{id}`; 1 to 1440 minutes, as the server allows).
struct EditTimeSheet: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let entry: TaskTimeEntry
    var onSaved: () async -> Void = {}

    @State private var hours = 0
    @State private var minutes = 0
    @State private var note = ""
    @State private var billable = false
    @State private var saving = false

    private var total: Int { hours * 60 + minutes }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Picker("Hours", selection: $hours) {
                            ForEach(0...24, id: \.self) { Text("\($0) h").tag($0) }
                        }
                        .pickerStyle(.wheel)
                        Picker("Minutes", selection: $minutes) {
                            ForEach(0...59, id: \.self) { Text("\($0) min").tag($0) }
                        }
                        .pickerStyle(.wheel)
                    }
                    .frame(height: 140)
                } footer: {
                    Text("\(TaskDay.label(for: entry.day)) · \(entry.taskTitle)")
                }
                Section {
                    TextField("Note (optional)", text: $note, axis: .vertical)
                    Toggle("Billable", isOn: $billable)
                }
            }
            .navigationTitle("Edit time")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", role: .nxConfirm) {
                        saving = true
                        let patch = TimeEntryPatch(minutes: total == entry.minutes ? nil : total,
                                                   note: note == entry.note ? nil : note,
                                                   billable: billable == entry.billable ? nil : billable)
                        Task {
                            if await store.updateTime(entry, patch) {
                                await onSaved()
                                dismiss()
                            }
                            saving = false
                        }
                    }
                    .disabled(saving || total < 1 || total > 1440)
                }
            }
            .onAppear {
                hours = entry.minutes / 60
                minutes = entry.minutes % 60
                note = entry.note
                billable = entry.billable
            }
        }
        .presentationDetents([.large])
        .tint(Color.nx.brand)
    }
}

// MARK: - Edit comment

/// The author's edit of a comment's text. Mentions already in it are kept
/// as mentions; other formatting from the web editor becomes plain text.
struct CommentEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    let comment: TaskComment
    let onSave: (String) async -> Bool

    @State private var text = ""
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                TextField("Comment", text: $text, axis: .vertical)
                    .lineLimit(3...12)
            }
            .navigationTitle("Edit comment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", role: .nxConfirm) {
                        saving = true
                        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        Task {
                            if await onSave(CommentHTML.body(trimmed, mentions: CommentHTML.mentions(in: comment.body))) { dismiss() }
                            saving = false
                        }
                    }
                    .disabled(saving || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { text = String(CommentHTML.display(comment.body).characters) }
        }
        .presentationDetents([.medium, .large])
        .tint(Color.nx.brand)
    }
}
