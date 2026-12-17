import SwiftUI
import UIKit

/// A task's full page: the core of the web's TaskDetailDrawer (fields,
/// description, subtasks, checklist, comments).
struct TaskDetailView: View {
    @Environment(TasksStore.self) private var store
    // Optional: the Tasks previews run without the Tickets module.
    @Environment(TicketsStore.self) private var tickets: TicketsStore?
    @Environment(AppRouter.self) private var router: AppRouter?
    @Environment(\.dismiss) private var dismiss
    let taskId: String

    @State private var title = ""
    @State private var notes = ""
    @State private var checklist: [TaskChecklistItem] = []
    @State private var newChecklistItem = ""
    @State private var newSubtask = ""
    @State private var confirmDelete = false
    @State private var movingTask: TaskItem?
    @State private var sheet: FieldSheet?
    @State private var action: ActionSheet?
    /// A copy made by Duplicate, opened once its sheet has gone.
    @State private var madeCopy: String?
    @State private var openedCopy: String?
    /// Whether the task is on today's My Day; nil until it's known.
    @State private var renaming: TaskChecklistItem?
    @State private var renameText = ""
    @State private var linkCopied = false

    /// Field editors that need a sheet.
    private enum FieldSheet: String, Identifiable {
        case assignees, collaborators, owner, projects, recurrence, blocker
        var id: String { rawValue }
    }
    /// The ⋯ menu's dialogs.
    private enum ActionSheet: String, Identifiable {
        case duplicate, template
        var id: String { rawValue }
    }
    @FocusState private var focus: Field?

    private enum Field { case title, notes, checklist, subtask, comment }

    var body: some View {
        if let task = store.task(taskId) {
            form(task)
                .hidesModuleCapsule()
                .navigationTitle(task.code.isEmpty ? "Task" : task.code)
                .navigationBarTitleDisplayMode(.inline)
                .task(id: taskId) { await loadExtras(task) }
                .toolbar {
                    // My Day's sun (MyDayToggle.jsx): filled while the task is on today's list.
                    if store.myDay.phase == .ready {
                        let on = store.isInMyDay(task)
                        ToolbarItem(placement: .primaryAction) {
                            Button(on ? "Remove from My Day" : "Add to My Day", systemImage: on ? "sun.max.fill" : "sun.max") {
                                setMyDay(task, !on)
                            }
                            .foregroundStyle(on ? Color.nx.orange : Color.nx.dim)
                        }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        optionsMenu(task)
                    }
                }
                .sheet(item: $movingTask) { MoveToProjectSheet(task: $0).environment(store) }
                .sheet(item: $action, onDismiss: openMadeCopy) { which in
                    switch which {
                    case .duplicate: DuplicateTaskSheet(task: task) { madeCopy = $0.id }.environment(store)
                    case .template: SaveTemplateSheet(task: task).environment(store)
                    }
                }
                .navigationDestination(item: $openedCopy) { id in
                    TaskDetailView(taskId: id).environment(store)
                }
                .sensoryFeedback(.success, trigger: linkCopied)
                .taskPushHost()
                .onChange(of: focus) { old, _ in commitText(after: old, task: task) }
        } else {
            ContentUnavailableView("Task not found", systemImage: "checkmark.square",
                                   description: Text("It may have been deleted or moved somewhere you can't see."))
        }
    }

    private func form(_ task: TaskItem) -> some View {
        Form {
            Section {
                HStack(alignment: .center, spacing: 12) {
                    CompleteButton(task: task) { Task { await store.toggleComplete(task) } }
                    TextField("Task name", text: $title, axis: .vertical)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Color.nx.ink)
                        .focused($focus, equals: .title)
                        .submitLabel(.done)
                }
                if let parent = store.task(task.parentTaskId) {
                    NavigationLink(value: TaskRoute.task(parent.id)) {
                        Label("Subtask of \(parent.title)", systemImage: "arrow.turn.left.up")
                            .font(.subheadline)
                            .foregroundStyle(Color.nx.dim)
                    }
                }
            }

            if !task.sourceTicketId.isEmpty {
                Section {
                    let source = tickets?.ticket(task.sourceTicketId)
                    Button {
                        router?.open(.ticket(task.sourceTicketId))
                    } label: {
                        LabeledContent {
                            Text(source.map { $0.codeLabel.isEmpty ? $0.subject : "\($0.codeLabel) · \($0.subject)" } ?? "Ticket")
                                .foregroundStyle(Color.nx.dim)
                                .lineLimit(1)
                        } label: {
                            Label("From ticket", systemImage: "ticket")
                        }
                    }
                    .disabled(router == nil)
                }
            }

            // People and place (the web drawer's top rows).
            Section {
                fieldButton("Assignee", systemImage: "person") {
                    PeopleSummary(emails: task.assigneeIds)
                } action: { sheet = .assignees }
                fieldButton("Collaborators", systemImage: "person.2") {
                    PeopleSummary(emails: task.followerIds, placeholder: "No collaborators")
                } action: { sheet = .collaborators }
                // Each person on the task opens their page.
                let people = task.assigneeIds + task.followerIds.filter { !task.assigneeIds.contains($0) }
                if !people.isEmpty {
                    PeopleLinksRow(emails: people)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                }
                if !task.isSubtask {
                    fieldButton("Projects", systemImage: "folder") {
                        Text(projectNames(task)).foregroundStyle(task.projectId.isEmpty ? Color.nx.faint : Color.nx.ink).lineLimit(1)
                    } action: { sheet = .projects }
                }
            }

            // Dates, state and filing — "two to a line" on the web, one column here.
            Section {
                dueRow(task)
                DueAgreementBanner(task: task)
                fieldButton("Recurrence", systemImage: "repeat") {
                    Text(task.recurrence.label).foregroundStyle(task.recurrence == nil ? Color.nx.faint : Color.nx.ink).lineLimit(2)
                } action: { sheet = .recurrence }
                dateRow("Start date", systemImage: "calendar.badge.clock", value: task.startOn) { day in
                    Task { await store.update(task.id, TaskPatch(startOn: day)) { $0.startOn = day } }
                }
                Picker(selection: Binding(get: { task.status }, set: { s in Task { await store.setStatus(task, s) } })) {
                    ForEach(TaskStatus.pickable) { Text($0.label).tag($0) }
                } label: {
                    Label("Status", systemImage: "circle.dashed")
                }
                Picker(selection: Binding(get: { task.priority }, set: { p in
                    Task { await store.update(task.id, TaskPatch(priority: p)) { $0.priority = p } }
                })) {
                    ForEach(TaskPriority.allCases) { Text($0.label).tag($0) }
                } label: {
                    Label("Priority", systemImage: "flag")
                }
                // Team only where the project has teams, or the task already has one.
                let teams = store.teams(forProject: task.projectId)
                if !task.projectId.isEmpty && (!teams.isEmpty || !task.teamId.isEmpty) {
                    Picker(selection: Binding(get: { task.teamId }, set: { id in
                        Task { await store.update(task.id, TaskPatch(teamId: id)) { $0.teamId = id } }
                    })) {
                        Text("No team").tag("")
                        ForEach(teams) { Text($0.name).tag($0.id) }
                        if !task.teamId.isEmpty, !teams.contains(where: { $0.id == task.teamId }) {
                            Text(store.team(task.teamId)?.name ?? "Current team").tag(task.teamId)
                        }
                    } label: {
                        Label("Team", systemImage: "person.3")
                    }
                }
            }

            blockedBySection(task)
            blockingSection(task)

            Section("Labels") {
                LabelsField(labels: task.tags) { next in
                    Task { await store.update(task.id, TaskPatch(tags: next)) { $0.tags = next } }
                }
            }

            // The Properties tab's extra fields.
            Section("Properties") {
                fieldButton("Task owner", systemImage: "person.crop.circle.badge.checkmark") {
                    PeopleSummary(emails: task.ownerId.isEmpty ? [] : [task.ownerId], placeholder: "No owner")
                } action: { sheet = .owner }
                LabeledContent {
                    EstimateField(hours: task.estimateHours) { h in
                        Task { await store.update(task.id, TaskPatch(estimateHours: .some(h))) { $0.estimateHours = h } }
                    }
                } label: {
                    Label("Estimate", systemImage: "hourglass")
                }
                if task.actualHours != nil {
                    LabeledContent {
                        Text(TaskHours.label(task.actualHours)).foregroundStyle(Color.nx.ink)
                    } label: {
                        Label("Actual", systemImage: "stopwatch")
                    }
                }
                Toggle(isOn: Binding(get: { task.isMilestone }, set: { on in
                    Task { await store.update(task.id, TaskPatch(isMilestone: on)) { $0.isMilestone = on } }
                })) {
                    Label("Milestone", systemImage: "diamond")
                }
                approvalRow(task)
                if let created = TaskDay.timestamp(from: task.createdAt) {
                    LabeledContent { Text(created, format: .dateTime.month(.abbreviated).day().year()) } label: {
                        Label("Created", systemImage: "plus.circle")
                    }
                }
                if let modified = TaskDay.timestamp(from: task.modifiedAt) {
                    LabeledContent { Text(modified, format: .relative(presentation: .named)) } label: {
                        Label("Modified", systemImage: "pencil.circle")
                    }
                }
            }

            Section("Description") {
                RichDescriptionField(task: task)
            }

            TaskTimeSection(task: task)
            TaskAttachmentsSection(task: task)
            subtasksSection(task)
            checklistSection(task)
            TaskCommentsSection(task: task)
            TaskActivitySection(task: task)

            Section {
                Button("Delete task", systemImage: "trash", role: .destructive) { confirmDelete = true }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.nx.bg)
        .scrollDismissesKeyboard(.interactively)
        .onAppear {
            title = task.title
            notes = task.description
        }
        .sheet(item: $sheet) { which in
            fieldSheet(which, task: task).environment(store)
        }
        .confirmationDialog("Delete this task?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                Task {
                    await store.delete(task)
                    dismiss()
                }
            }
        } message: {
            Text(task.subtaskIds.isEmpty ? "It moves to the Recycle Bin." : "Its subtasks are deleted with it.")
        }
    }

    // MARK: Field sheets

    @ViewBuilder
    private func fieldSheet(_ which: FieldSheet, task: TaskItem) -> some View {
        switch which {
        case .assignees:
            PeoplePickerSheet(title: "Assignees", selected: task.assigneeIds) { list in
                Task { await store.update(task.id, TaskPatch(assigneeIds: list)) { $0.assigneeIds = list } }
            }
        case .collaborators:
            PeoplePickerSheet(title: "Collaborators", selected: task.followerIds) { list in
                Task { await store.update(task.id, TaskPatch(followerIds: list)) { $0.followerIds = list } }
            }
        case .owner:
            PeoplePickerSheet(title: "Task owner", single: true, allowNone: true, selected: task.ownerId.isEmpty ? [] : [task.ownerId]) { list in
                let owner = list.first ?? ""
                Task { await store.update(task.id, TaskPatch(ownerId: owner)) { $0.ownerId = owner } }
            }
        case .projects:
            ProjectsPickerSheet(selected: ([task.projectId] + task.projectIds).filter { !$0.isEmpty }) { list in
                let home = list.first ?? ""
                let extra = Array(list.dropFirst())
                // A team belongs to a project; moving home drops a team that isn't on it.
                let keepTeam = store.teams(forProject: home).contains { $0.id == task.teamId }
                Task {
                    await store.update(task.id, TaskPatch(projectId: home, projectIds: extra, teamId: keepTeam ? nil : "")) {
                        $0.projectId = home
                        $0.projectIds = extra
                        if !keepTeam { $0.teamId = "" }
                    }
                }
            }
        case .recurrence:
            RecurrenceEditorSheet(value: task.recurrence, seedDue: task.dueOn) { rule in
                Task {
                    await store.update(task.id, TaskPatch(recurrence: .some(rule))) {
                        $0.recurrence = rule
                        if rule != nil { $0.status = .recurring }
                    }
                }
            }
        case .blocker:
            DependencyPickerSheet(task: task) { blocker in
                let ids = task.blockedByIds + [blocker.id]
                var types = task.dependencyTypes
                types[blocker.id] = TaskDependencyType.fs.rawValue
                Task { await store.update(task.id, TaskPatch(blockedByIds: ids, dependencyTypes: types)) { $0.blockedByIds = ids; $0.dependencyTypes = types } }
            }
        }
    }

    /// A row that shows a value and opens an editor.
    private func fieldButton<V: View>(_ title: String, systemImage: String, @ViewBuilder value: () -> V, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Label(title, systemImage: systemImage).foregroundStyle(Color.nx.ink)
                Spacer(minLength: 12)
                value()
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.nx.chevron)
            }
        }
    }

    private func projectNames(_ task: TaskItem) -> String {
        let names = ([task.projectId] + task.projectIds).filter { !$0.isEmpty }.map { store.project($0)?.name ?? "Project" }
        return names.isEmpty ? "No project" : names.joined(separator: ", ")
    }

    /// A date that can be set, changed or cleared.
    @ViewBuilder
    private func dateRow(_ title: String, systemImage: String, value: String, onChange: @escaping (String) -> Void) -> some View {
        if let date = TaskDay.date(from: value) {
            HStack {
                DatePicker(selection: Binding(get: { date }, set: { onChange(TaskDay.string(from: $0)) }), displayedComponents: .date) {
                    Label(title, systemImage: systemImage)
                }
                Button("Clear \(title.lowercased())", systemImage: "xmark.circle.fill") { onChange("") }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(Color.nx.faint)
                    .buttonStyle(.borderless)
            }
        } else {
            Button {
                onChange(TaskDay.today)
            } label: {
                HStack {
                    Label(title, systemImage: systemImage).foregroundStyle(Color.nx.ink)
                    Spacer()
                    Text("Add").foregroundStyle(Color.nx.brand)
                }
            }
        }
    }

    /// Request / approve / ask for changes / reject (the drawer's approval bar).
    private func approvalRow(_ task: TaskItem) -> some View {
        Menu {
            if task.approvalStatus == .none {
                Button("Request approval", systemImage: "checkmark.shield") { setApproval(task, .pending) }
            } else {
                Button("Approve", systemImage: "hand.thumbsup") { setApproval(task, .approved) }
                Button("Request changes", systemImage: "arrow.uturn.backward") { setApproval(task, .changesRequested) }
                Button("Reject", systemImage: "hand.thumbsdown", role: .destructive) { setApproval(task, .rejected) }
                Button("Clear", systemImage: "xmark") { setApproval(task, .none) }
            }
        } label: {
            HStack {
                Label("Approval", systemImage: "checkmark.shield").foregroundStyle(Color.nx.ink)
                Spacer()
                if task.approvalStatus == .none {
                    Text("None").foregroundStyle(Color.nx.faint)
                } else {
                    DotStatus(text: task.approvalStatus.label, color: task.approvalStatus.color, font: .body)
                }
            }
        }
    }

    private func setApproval(_ task: TaskItem, _ a: TaskApproval) {
        Task { await store.update(task.id, TaskPatch(approvalStatus: a)) { $0.approvalStatus = a } }
    }

    // MARK: Blocked by

    private func blockedBySection(_ task: TaskItem) -> some View {
        Section("Blocked by") {
            ForEach(task.blockedByIds, id: \.self) { id in
                let blocker = store.task(id)
                let type = TaskDependencyType(rawValue: task.dependencyTypes[id] ?? "FS") ?? .fs
                HStack(spacing: 10) {
                    Image(systemName: blocker?.completed == true ? "checkmark.circle.fill" : "nosign")
                        .foregroundStyle(blocker?.completed == true ? Color.nx.green : Color.nx.red)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(blocker?.title ?? "A task you can't see").foregroundStyle(Color.nx.ink).lineLimit(2)
                        Menu {
                            ForEach(TaskDependencyType.allCases) { t in
                                Button {
                                    var types = task.dependencyTypes
                                    types[id] = t.rawValue
                                    Task { await store.update(task.id, TaskPatch(dependencyTypes: types)) { $0.dependencyTypes = types } }
                                } label: {
                                    if t == type { Label("\(t.label) · \(t.rawValue)", systemImage: "checkmark") } else { Text("\(t.label) · \(t.rawValue)") }
                                }
                            }
                        } label: {
                            Text("\(type.label) · \(type.rawValue)").font(NXType.caption).foregroundStyle(Color.nx.brand)
                        }
                    }
                    Spacer()
                    Button("Remove dependency", systemImage: "xmark.circle.fill") {
                        let ids = task.blockedByIds.filter { $0 != id }
                        var types = task.dependencyTypes
                        types[id] = nil
                        Task { await store.update(task.id, TaskPatch(blockedByIds: ids, dependencyTypes: types)) { $0.blockedByIds = ids; $0.dependencyTypes = types } }
                    }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(Color.nx.faint)
                    .buttonStyle(.borderless)
                }
            }
            Button("Add dependency", systemImage: "plus") { sheet = .blocker }
        }
    }

    // MARK: Blocking

    /// Tasks waiting on this one (their Blocked by names it), read-only;
    /// each opens that task.
    @ViewBuilder
    private func blockingSection(_ task: TaskItem) -> some View {
        let waiting = store.tasks.filter { $0.blockedByIds.contains(task.id) && !$0.isSection }
            .sorted { TasksStore.byDueThenPriority($0, $1) }
        if !waiting.isEmpty {
            Section("Blocking") {
                ForEach(waiting) { other in
                    let type = TaskDependencyType(rawValue: other.dependencyTypes[task.id] ?? "FS") ?? .fs
                    NavigationLink(value: TaskRoute.task(other.id)) {
                        HStack(spacing: 10) {
                            Image(systemName: other.completed ? "checkmark.circle.fill" : "hourglass")
                                .foregroundStyle(other.completed ? Color.nx.green : Color.nx.orangeInk)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(other.title).foregroundStyle(Color.nx.ink).lineLimit(2)
                                Text("\(type.label) · \(type.rawValue)").font(NXType.caption).foregroundStyle(Color.nx.dim)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Options menu

    /// The web drawer's More Actions, plus Copy link and My Day from its header.
    private func optionsMenu(_ task: TaskItem) -> some View {
        Menu {
            Button("Duplicate task", systemImage: "plus.square.on.square") { action = .duplicate }
            Button(task.projectId.isEmpty ? "Add to project" : "Move to project", systemImage: "arrow.right.square") {
                movingTask = task
            }
            Button("Save as template", systemImage: "rectangle.stack.badge.plus") { action = .template }
            Button(task.isMilestone ? "Unmark milestone" : "Mark as milestone", systemImage: task.isMilestone ? "diamond.slash" : "diamond") {
                let on = !task.isMilestone
                Task { await store.update(task.id, TaskPatch(isMilestone: on)) { $0.isMilestone = on } }
            }
            let inMyDay = store.isInMyDay(task)
            Button(inMyDay ? "Remove from My Day" : "Add to My Day", systemImage: inMyDay ? "sun.max.fill" : "sun.max") {
                setMyDay(task, !inMyDay)
            }
            Button("Copy link", systemImage: "link") {
                UIPasteboard.general.url = TaskLink.web(task.id)
                linkCopied.toggle()
            }
            Divider()
            Button(task.isSubtask ? "Delete subtask" : "Delete task", systemImage: "trash", role: .destructive) { confirmDelete = true }
        } label: {
            Label("Task options", systemImage: "ellipsis")
        }
    }

    private func openMadeCopy() {
        guard let id = madeCopy else { return }
        madeCopy = nil
        openedCopy = id
    }

    /// Adds to or takes off today's My Day (the store's shared copy).
    private func setMyDay(_ task: TaskItem, _ on: Bool) {
        Task { if on { await store.addToMyDay(task) } else { await store.removeFromMyDay(task) } }
    }

    // MARK: Fields

    private func dueRow(_ task: TaskItem) -> some View {
        dateRow("Due date", systemImage: "calendar", value: task.dueOn) { setDue(task, $0) }
    }

    private func setDue(_ task: TaskItem, _ day: String) {
        Task { await store.update(task.id, TaskPatch(dueOn: day)) { $0.dueOn = day } }
    }

    // MARK: Subtasks

    private func subtasksSection(_ task: TaskItem) -> some View {
        Section("Subtasks") {
            ForEach(store.subtasks(of: task)) { sub in
                TaskRow(task: sub, showProject: false)
                    .taskSwipeActions(sub)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
            }
            HStack {
                Image(systemName: "plus").foregroundStyle(Color.nx.faint)
                TextField("Add subtask", text: $newSubtask)
                    .focused($focus, equals: .subtask)
                    .submitLabel(.done)
                    .onSubmit { addSubtask(to: task) }
            }
        }
    }

    private func addSubtask(to task: TaskItem) {
        let name = newSubtask.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        newSubtask = ""
        Task {
            await store.create(NewTask(title: name, assigneeIds: [store.myEmail], projectId: task.projectId, parentTaskId: task.id))
        }
    }

    // MARK: Checklist

    private func checklistSection(_ task: TaskItem) -> some View {
        Section {
            ForEach(checklist) { item in
                Button {
                    toggle(item, on: task)
                } label: {
                    Label {
                        Text(item.title)
                            .foregroundStyle(item.done ? Color.nx.faint : Color.nx.ink)
                            .strikethrough(item.done, color: Color.nx.faint)
                    } icon: {
                        Image(systemName: item.done ? "checkmark.square.fill" : "square")
                            .foregroundStyle(item.done ? Color.nx.greenInk : Color.nx.faint)
                    }
                }
                .swipeActions {
                    Button("Delete", systemImage: "trash", role: .destructive) { removeItem(item, from: task) }
                    Button("Rename", systemImage: "pencil") { startRename(item) }
                }
                .swipeActions(edge: .leading) {
                    Button("Make subtask", systemImage: "arrow.turn.down.right") { convert(item, on: task) }
                        .tint(Color.nx.brand)
                }
                .contextMenu {
                    Button("Rename", systemImage: "pencil") { startRename(item) }
                    Button("Convert to subtask", systemImage: "arrow.turn.down.right") { convert(item, on: task) }
                    Button("Delete", systemImage: "trash", role: .destructive) { removeItem(item, from: task) }
                }
            }
            HStack {
                Image(systemName: "plus").foregroundStyle(Color.nx.faint)
                TextField("Add item", text: $newChecklistItem)
                    .focused($focus, equals: .checklist)
                    .submitLabel(.done)
                    .onSubmit { addItem(to: task) }
            }
            // On this one row, not the Section (a Section presents once per row).
            .alert("Rename item", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
                   presenting: renaming) { item in
                TextField("Item", text: $renameText)
                Button("Cancel", role: .cancel) {}
                Button("Save") { rename(item, on: task) }
            }
        } header: {
            HStack {
                Text("Checklist")
                if !checklist.isEmpty {
                    Spacer()
                    Text("\(checklist.filter(\.done).count)/\(checklist.count)")
                }
            }
        }
    }

    private func toggle(_ item: TaskChecklistItem, on task: TaskItem) {
        guard let i = checklist.firstIndex(of: item) else { return }
        checklist[i].done.toggle()
        let done = checklist[i].done
        Task {
            do {
                try await store.service.setChecklistItem(id: item.id, done: done)
            } catch {
                store.errorMessage = error.localizedDescription
            }
            await reloadChecklist(task)
        }
    }

    private func addItem(to task: TaskItem) {
        let name = newChecklistItem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        newChecklistItem = ""
        focus = .checklist
        Task {
            do {
                try await store.service.addChecklistItem(taskId: task.id, title: name)
            } catch {
                store.errorMessage = error.localizedDescription
            }
            await reloadChecklist(task)
        }
    }

    private func removeItem(_ item: TaskChecklistItem, from task: TaskItem) {
        checklist.removeAll { $0.id == item.id }
        Task {
            try? await store.service.deleteChecklistItem(id: item.id)
            await reloadChecklist(task)
        }
    }

    private func startRename(_ item: TaskChecklistItem) {
        renameText = item.title
        renaming = item
    }

    private func rename(_ item: TaskChecklistItem, on task: TaskItem) {
        let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != item.title, let i = checklist.firstIndex(where: { $0.id == item.id }) else { return }
        checklist[i].title = name
        Task {
            do {
                try await store.service.renameChecklistItem(id: item.id, title: name)
            } catch {
                store.errorMessage = error.localizedDescription
            }
            await reloadChecklist(task)
        }
    }

    /// The line becomes a subtask (the parent's project, team, people and
    /// priority; a ticked line a completed subtask) and leaves the checklist.
    private func convert(_ item: TaskChecklistItem, on task: TaskItem) {
        let before = checklist
        withAnimation(.snappy) { checklist.removeAll { $0.id == item.id } }
        Task {
            do {
                let reply = try await store.service.convertChecklistItem(id: item.id)
                store.put(reply.subtask)
                store.put(reply.task)
            } catch {
                checklist = before
                store.errorMessage = error.localizedDescription
            }
            await reloadChecklist(task)
        }
    }

    /// The server recounts the task's checklist totals, so the task is re-read too.
    private func reloadChecklist(_ task: TaskItem) async {
        if let items = try? await store.service.fetchChecklist(taskId: task.id) { checklist = items }
        await store.refresh(task.id)
    }

    // MARK: Loading & saving

    private func loadExtras(_ task: TaskItem) async {
        checklist = (try? await store.service.fetchChecklist(taskId: task.id)) ?? []
        // My Day isn't on the task; today's list says. Unknown hides the sun.
        await store.loadMyDay()
    }

    /// Title and description save when their field loses focus.
    private func commitText(after field: Field?, task: TaskItem) {
        switch field {
        case .title:
            let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { title = task.title; return }
            guard name != task.title else { return }
            Task { await store.update(task.id, TaskPatch(title: name)) { $0.title = name } }
        case .notes:
            guard notes != task.description else { return }
            let text = notes
            Task { await store.update(task.id, TaskPatch(description: text)) { $0.description = text } }
        default:
            break
        }
    }
}

// MARK: - Create

/// New-task sheet: the web's Create Task form (CreateTaskModal.jsx), same
/// fields in the same order. Assignee and due date are required for a new
/// top-level task, as on the web; a subtask only needs a title.
struct CreateTaskView: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let draft: TaskDraft

    @State private var title = ""
    @State private var notes = ""
    @State private var projectId = ""
    @State private var teamId = ""
    @State private var assignees: [String] = []
    @State private var collaborators: [String] = []
    @State private var hasDue = false
    @State private var due = Date.now
    @State private var hasStart = false
    @State private var start = Date.now
    @State private var priority: TaskPriority = .medium
    @State private var status: TaskStatus = .notStarted
    @State private var recurrence: TaskRecurrence?
    @State private var estimate: Double?
    @State private var owner = ""
    @State private var labels: [String] = []
    @State private var subtasks: [String] = []
    @State private var newSubtask = ""
    @State private var isSaving = false
    @State private var sheet: Picker?
    @State private var quick: QuickWay?
    @FocusState private var titleFocused: Bool

    private enum Picker: String, Identifiable {
        case assignees, collaborators, owner, recurrence
        var id: String { rawValue }
    }

    private var isSubtask: Bool { !draft.parentTaskId.isEmpty }
    private var missingAssignee: Bool { !isSubtask && assignees.isEmpty }
    private var missingDue: Bool { !isSubtask && !hasDue }
    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !missingAssignee && !missingDue && !isSaving
    }

    var body: some View {
        NavigationStack {
            Form {
                if !isSubtask {
                    Section {
                        HStack(spacing: 10) {
                            quickWay("Say it", systemImage: "mic.fill") { quick = .sayIt }
                            quickWay("Add several", systemImage: "list.bullet") { quick = .several }
                            quickWay("Template", systemImage: "doc.on.doc") { quick = .template }
                        }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    }
                }
                Section {
                    TextField("What needs to be done?", text: $title, axis: .vertical)
                        .font(.headline)
                        .focused($titleFocused)
                    // A pasted list belongs in Add several (batchPaste.js).
                    if !isSubtask, TaskListParser.isList(title) {
                        Button {
                            quick = .several
                        } label: {
                            Label("Looks like a list of \(TaskListParser.parse(title).count) tasks — add them separately",
                                  systemImage: "list.bullet.rectangle")
                                .font(.footnote.weight(.semibold))
                        }
                    }
                    TextField("Description", text: $notes, axis: .vertical)
                        .lineLimit(2...6)
                } header: { requiredLabel("Title", required: true) }

                if !isSubtask {
                    Section {
                        SwiftUI.Picker(selection: $projectId) {
                            Text("No project").tag("")
                            ForEach(store.activeProjects) { Text($0.name).tag($0.id) }
                        } label: { Label("Project", systemImage: "folder") }
                        let teams = store.teams(forProject: projectId)
                        if !teams.isEmpty {
                            SwiftUI.Picker(selection: $teamId) {
                                Text("No team").tag("")
                                ForEach(teams) { Text($0.name).tag($0.id) }
                            } label: { Label("Team", systemImage: "person.3") }
                        }
                    }
                }

                Section {
                    pickerRow("Assignee", systemImage: "person", required: !isSubtask, missing: missingAssignee) {
                        PeopleSummary(emails: assignees, placeholder: "Assign to…")
                    } action: { sheet = .assignees }
                    pickerRow("Collaborators", systemImage: "person.2") {
                        PeopleSummary(emails: collaborators, placeholder: "Add collaborators…")
                    } action: { sheet = .collaborators }
                }

                Section {
                    Toggle(isOn: $hasDue.animation()) {
                        HStack(spacing: 4) {
                            Label("Due date", systemImage: "calendar")
                            if !isSubtask { Text("*").foregroundStyle(Color.nx.red) }
                        }
                    }
                    if hasDue {
                        DatePicker("Due", selection: $due, in: Calendar.current.startOfDay(for: .now)..., displayedComponents: .date)
                    }
                    Toggle(isOn: $hasStart.animation()) { Label("Start date", systemImage: "calendar.badge.clock") }
                    if hasStart {
                        DatePicker("Start", selection: $start, displayedComponents: .date)
                    }
                    SwiftUI.Picker(selection: $priority) {
                        ForEach(TaskPriority.allCases) { Text($0.label).tag($0) }
                    } label: { Label("Priority", systemImage: "flag") }
                    SwiftUI.Picker(selection: $status) {
                        ForEach(TaskStatus.pickable.filter { $0 != .completed }) { Text($0.label).tag($0) }
                    } label: { Label("Status", systemImage: "circle.dashed") }
                    pickerRow("Recurrence", systemImage: "repeat") {
                        Text(recurrence.label).foregroundStyle(recurrence == nil ? Color.nx.faint : Color.nx.ink).lineLimit(2)
                    } action: { sheet = .recurrence }
                }

                Section {
                    LabeledContent {
                        EstimateField(hours: estimate) { estimate = $0 }
                    } label: { Label("Estimated time", systemImage: "hourglass") }
                    pickerRow("Task owner", systemImage: "person.crop.circle.badge.checkmark") {
                        PeopleSummary(emails: owner.isEmpty ? [] : [owner], placeholder: "No owner")
                    } action: { sheet = .owner }
                }

                Section("Labels") {
                    LabelsField(labels: labels) { labels = $0 }
                }

                if !isSubtask {
                    Section("Subtasks") {
                        ForEach(subtasks, id: \.self) { s in
                            Label(s, systemImage: "circle")
                        }
                        .onDelete { subtasks.remove(atOffsets: $0) }
                        HStack {
                            Image(systemName: "plus").foregroundStyle(Color.nx.faint)
                            TextField("Add subtask", text: $newSubtask)
                                .submitLabel(.done)
                                .onSubmit(addSubtask)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.nx.bg)
            .navigationTitle(isSubtask ? "New subtask" : "New task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create", role: .nxConfirm, action: save)
                        .disabled(!canSave)
                }
            }
            .sheet(item: $sheet) { which in
                Group {
                    switch which {
                    case .assignees: PeoplePickerSheet(title: "Assignees", selected: assignees) { assignees = $0 }
                    case .collaborators: PeoplePickerSheet(title: "Collaborators", selected: collaborators) { collaborators = $0 }
                    case .owner: PeoplePickerSheet(title: "Task owner", single: true, allowNone: true, selected: owner.isEmpty ? [] : [owner]) { owner = $0.first ?? "" }
                    case .recurrence:
                        RecurrenceEditorSheet(value: recurrence, seedDue: hasDue ? TaskDay.string(from: due) : TaskDay.today) { rule in
                            recurrence = rule
                            if rule != nil { status = .recurring }
                        }
                    }
                }
                .environment(store)
            }
            .onChange(of: projectId) { _, new in
                if !store.teams(forProject: new).contains(where: { $0.id == teamId }) { teamId = "" }
            }
            .onAppear {
                projectId = draft.projectId
                assignees = [store.myEmail]
                if let d = TaskDay.date(from: draft.dueOn) {
                    hasDue = true
                    due = d
                }
                titleFocused = true
            }
        }
        .presentationDetents([.large])
        .presentationCornerRadius(NXRadius.sheet)
        .tint(Color.nx.brand)
        .sheet(item: $quick) { way in
            Group {
                switch way {
                case .sayIt:
                    SayItSheet { spoken in apply(spoken) }
                case .several:
                    // Once the list is added, this form has nothing left to do.
                    AddSeveralSheet(initialText: TaskListParser.isList(title) ? title : "", projectId: projectId) { dismiss() }
                case .template:
                    TemplatePickerSheet(projectId: projectId) { _ in dismiss() }
                }
            }
            .environment(store)
        }
    }

    private enum QuickWay: String, Identifiable {
        case sayIt, several, template
        var id: String { rawValue }
    }

    private func quickWay(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: systemImage).font(.system(size: 18, weight: .semibold))
                Text(title).font(.caption.weight(.semibold))
            }
            .foregroundStyle(Color.nx.brand)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(Color.nx.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    /// Fills the form from a spoken task; anything not heard stays as it was.
    private func apply(_ spoken: SpokenTask) {
        if !spoken.title.isEmpty { title = spoken.title }
        if let day = spoken.dueOn, let date = TaskDay.date(from: day) {
            hasDue = true
            due = date
        }
        if let p = spoken.priority { priority = p }
        if !spoken.assigneeIds.isEmpty { assignees = spoken.assigneeIds }
    }

    private func requiredLabel(_ text: String, required: Bool) -> some View {
        HStack(spacing: 2) {
            Text(text)
            if required { Text("*").foregroundStyle(Color.nx.red) }
        }
    }

    private func pickerRow<V: View>(_ title: String, systemImage: String, required: Bool = false, missing: Bool = false,
                                    @ViewBuilder value: () -> V, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                HStack(spacing: 4) {
                    Label(title, systemImage: systemImage).foregroundStyle(Color.nx.ink)
                    if required { Text("*").foregroundStyle(Color.nx.red) }
                }
                Spacer(minLength: 12)
                value()
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.nx.chevron)
            }
        }
        .listRowBackground(missing ? Color.nx.redBg : nil)
    }

    private func addSubtask() {
        let name = newSubtask.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        subtasks.append(name)
        newSubtask = ""
    }

    private func save() {
        isSaving = true
        addSubtask()
        let new = NewTask(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            description: notes,
            status: status,
            priority: priority,
            assigneeIds: assignees,
            followerIds: collaborators,
            ownerId: owner,
            projectId: isSubtask ? (store.task(draft.parentTaskId)?.projectId ?? "") : projectId,
            teamId: teamId,
            parentTaskId: draft.parentTaskId,
            startOn: hasStart ? TaskDay.string(from: start) : "",
            dueOn: hasDue ? TaskDay.string(from: due) : "",
            tags: labels,
            estimateHours: estimate,
            recurrence: recurrence,
            sectionId: !isSubtask && projectId == draft.projectId ? draft.sectionId : ""
        )
        let subtaskTitles = subtasks
        Task {
            if let made = await store.create(new) {
                // Subtasks go in after the parent, as the web form does.
                for name in subtaskTitles {
                    await store.create(NewTask(title: name, assigneeIds: assignees, followerIds: collaborators,
                                               projectId: made.projectId, teamId: made.teamId, parentTaskId: made.id))
                }
                dismiss()
            }
            isSaving = false
        }
    }
}

#Preview("Task detail") {
    @Previewable @State var store = TasksStore(service: SampleTaskService())
    NavigationStack {
        TaskDetailView(taskId: "t1")
    }
    .environment(store)
    .task { await store.load() }
}

#Preview("New task") {
    @Previewable @State var store = TasksStore(service: SampleTaskService())
    CreateTaskView(draft: TaskDraft())
        .environment(store)
        .task { await store.load() }
}
