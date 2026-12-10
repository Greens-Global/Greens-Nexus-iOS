import SwiftUI

extension EnvironmentValues {
    /// Opens a task's detail. Set by the Tasks module; rows call it from a
    /// tap on the card so their own buttons keep working (a row wrapped in a
    /// NavigationLink swallows every tap inside it).
    @Entry var openTask = OpenTaskAction { _ in }
}

/// A callable wrapper so the environment holds a value, not a bare closure.
struct OpenTaskAction {
    let handler: (String) -> Void
    init(_ handler: @escaping (String) -> Void) { self.handler = handler }
    func callAsFunction(_ id: String) { handler(id) }
}

/// 44pt complete circle: a thin grey ring, or a filled brand check when done.
struct CompleteButton: View {
    let task: TaskItem
    var size: CGFloat = 44
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if task.completed {
                    Circle().fill(Color.nx.brand)
                    Image(systemName: "checkmark")
                        .font(.system(size: size * 0.4, weight: .bold))
                        .foregroundStyle(.white)
                } else {
                    Circle().stroke(Color.nx.gray4, lineWidth: 2)
                }
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
        }
        .buttonStyle(.borderless)
        .sensoryFeedback(.success, trigger: task.completed) { _, done in done }
        .accessibilityLabel(task.completed ? "Mark incomplete" : "Mark complete")
    }
}

/// Status as a dot and its word (the canvas shows state as colour + text).
struct StatusPill: View {
    let status: TaskStatus

    var body: some View {
        DotStatus(text: status.label, color: status.color)
    }
}

/// Priority as a quiet signal; only urgent and high get colour.
struct PriorityLabel: View {
    let priority: TaskPriority

    var body: some View {
        DotStatus(text: priority.label, color: Color.nx.priority(priority), font: NXType.caption)
    }
}

/// Initials in a coloured circle, colour stable per person (theme.js colorForKey).
struct PersonAvatar: View {
    let email: String
    var size: CGFloat = 24

    private static let palette: [Color] = [
        Color(hex: "#2F6FE4"), Color(hex: "#AF52DE"), Color(hex: "#0F9D8A"), Color(hex: "#E8930C"),
        Color(hex: "#DB2777"), Color(hex: "#1F8A4C"), Color(hex: "#E5484D"), Color(hex: "#5856D6"),
    ]

    private var color: Color {
        let sum = email.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xffff }
        return Self.palette[sum % Self.palette.count]
    }

    var body: some View {
        Text(TaskPeople.initials(for: email))
            .font(.system(size: size * 0.4, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color, in: .circle)
            .accessibilityLabel(TaskPeople.displayName(for: email))
    }
}

/// Due date coloured like the web's DueBadge: red when overdue, orange today.
struct DueLabel: View {
    let task: TaskItem

    var color: Color {
        guard task.isOpen, !task.dueOn.isEmpty else { return Color.nx.dim }
        let today = TaskDay.today
        if task.dueOn < today { return Color.nx.red }
        if task.dueOn == today { return Color.nx.orange }
        return Color.nx.dim
    }

    var text: String {
        guard !task.dueOn.isEmpty else { return "" }
        var label = TaskDay.label(for: task.dueOn)
        if ["Today", "Tomorrow", "Yesterday"].contains(label) { label = label.lowercased() }
        return task.isOpen && task.dueOn < TaskDay.today ? "Overdue · \(label)" : "Due \(label)"
    }

    var body: some View {
        if !task.dueOn.isEmpty {
            HStack(spacing: 4) {
                if task.isRecurring { Image(systemName: "repeat") }
                Text(text)
            }
            .font(.system(size: 15))
            .foregroundStyle(color)
        }
    }
}

/// One task as a card: complete circle, title, "Project · due", priority dot
/// and the other assignees. `showProject` is off inside a project.
struct TaskRow: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.openTask) private var openTask
    @Environment(\.taskSelection) private var selection
    @Environment(\.myDayMove) private var myDayMove
    let task: TaskItem
    var showProject = true
    /// Makes the whole card draggable (Board, Calendar, project sections).
    /// Those cards drop the long-press menu, which would take the hold; their
    /// actions stay on the ⋯ button.
    var dragToken: String?
    /// Tighter layout for narrow places (Board columns): a smaller circle
    /// and less spacing, so titles keep their room.
    var compact = false

    var body: some View {
        content
            .padding(compact ? 12 : NXSpace.cardPad)
            .frame(maxWidth: .infinity, alignment: .leading)
            .nexusCard()
            .contentShape(.rect)
            // The card opens the task (or ticks it while selecting); the
            // complete circle and ⋯ handle their own taps.
            .onTapGesture {
                if let selection, selection.isActive {
                    withAnimation(.snappy(duration: 0.15)) { selection.toggle(task.id) }
                } else {
                    openTask(task.id)
                }
            }
            .modifier(CardHold(dragToken: selection?.isActive == true ? nil : dragToken, title: task.title) { menuItems })
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: "Open task") { openTask(task.id) }
    }

    private var content: some View {
        HStack(alignment: .center, spacing: compact ? 10 : 14) {
            if let selection, selection.isActive {
                SelectionMark(selected: selection.contains(task.id))
            } else {
                CompleteButton(task: task, size: compact ? 32 : 44) {
                    Task { await store.toggleComplete(task) }
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(task.title.isEmpty ? "Untitled task" : task.title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(task.completed ? Color.nx.faint : Color.nx.ink)
                    .strikethrough(task.completed, color: Color.nx.faint)
                    .lineLimit(2)
                meta
            }
            // The text takes the free width (a Spacer here took half of it),
            // and is sized before the buttons beside it.
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            HStack(spacing: -8) {
                ForEach(task.assigneeIds.filter { $0 != store.myEmail }.prefix(2), id: \.self) { email in
                    PersonAvatar(email: email, size: 26)
                        .overlay(Circle().stroke(Color.nx.card, lineWidth: 2))
                }
            }
            // No per-task actions while selecting: the bulk bar acts instead.
            if selection?.isActive != true {
                Menu {
                    menuItems
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Color.nx.dim)
                        .frame(width: compact ? 30 : 34, height: compact ? 30 : 34)
                        .background(Color.nx.bg, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.borderless)
                // Exactly its circle: a Menu is otherwise flexible and took a
                // share of the row, squeezing the title.
                .fixedSize()
                .accessibilityLabel("Task actions")
            }
            if !task.completed {
                Circle()
                    .fill(Color.nx.priority(task.priority))
                    .frame(width: 12, height: 12)
                    .accessibilityLabel("\(task.priority.label) priority")
            }
        }
        .background(Color.nx.card)
    }

    // MARK: Quick actions

    /// Status, assignment, priority and due date, changed from the list.
    @ViewBuilder
    private var menuItems: some View {
        Button(task.completed ? "Mark incomplete" : "Mark complete", systemImage: task.completed ? "arrow.uturn.backward" : "checkmark.circle") {
            Task { await store.toggleComplete(task) }
        }
        Menu("Status: \(task.status.label)", systemImage: "circle.dashed") {
            ForEach(TaskStatus.pickable) { status in
                Button {
                    Task { await store.setStatus(task, status) }
                } label: {
                    if status == task.status { Label(status.label, systemImage: "checkmark") } else { Text(status.label) }
                }
            }
        }
        Menu(assigneeTitle, systemImage: "person") {
            let mine = task.assigneeIds.contains(store.myEmail)
            Button(mine ? "Remove me" : "Assign to me", systemImage: mine ? "person.badge.minus" : "person.badge.plus") {
                toggleAssignee(store.myEmail)
            }
            Section("People") {
                ForEach(store.knownPeople.filter { $0 != store.myEmail }, id: \.self) { email in
                    Button {
                        toggleAssignee(email)
                    } label: {
                        if task.assigneeIds.contains(email) {
                            Label(TaskPeople.displayName(for: email), systemImage: "checkmark")
                        } else {
                            Text(TaskPeople.displayName(for: email))
                        }
                    }
                }
            }
            if !task.assigneeIds.isEmpty {
                Button("Unassign everyone", systemImage: "person.slash", role: .destructive) { setAssignees([]) }
            }
        }
        Menu("Priority: \(task.priority.label)", systemImage: "flag") {
            ForEach(TaskPriority.allCases) { p in
                Button {
                    Task { await store.update(task.id, TaskPatch(priority: p)) { $0.priority = p } }
                } label: {
                    if p == task.priority { Label(p.label, systemImage: "checkmark") } else { Text(p.label) }
                }
            }
        }
        Menu(task.dueOn.isEmpty ? "Due date" : "Due \(TaskDay.label(for: task.dueOn))", systemImage: "calendar") {
            Button("Today") { setDue(TaskDay.today) }
            Button("Tomorrow") { setDue(TaskDay.adding(1, to: TaskDay.today)) }
            Button("Next week") { setDue(TaskDay.adding(7, to: TaskDay.today)) }
            if !task.dueOn.isEmpty { Button("No due date", role: .destructive) { setDue("") } }
        }
        let inMyDay = store.isInMyDay(task)
        Button(inMyDay ? "Remove from My Day" : "Add to My Day", systemImage: inMyDay ? "sun.max.fill" : "sun.max") {
            Task { if inMyDay { await store.removeFromMyDay(task) } else { await store.addToMyDay(task) } }
        }
        if let move = myDayMove {
            if let up = move.up { Button("Move up", systemImage: "arrow.up", action: up) }
            if let down = move.down { Button("Move down", systemImage: "arrow.down", action: down) }
        }
        Divider()
        Button("Open", systemImage: "arrow.up.forward") { openTask(task.id) }
        Button("Delete", systemImage: "trash", role: .destructive) { Task { await store.delete(task) } }
    }

    private var assigneeTitle: String {
        switch task.assigneeIds.count {
        case 0: "Assign"
        case 1: "Assigned: \(task.assigneeIds[0] == store.myEmail ? "You" : TaskPeople.displayName(for: task.assigneeIds[0]))"
        default: "Assigned: \(task.assigneeIds.count) people"
        }
    }

    private func toggleAssignee(_ email: String) {
        var next = task.assigneeIds
        if let i = next.firstIndex(of: email) { next.remove(at: i) } else { next.append(email) }
        setAssignees(next)
    }

    private func setAssignees(_ next: [String]) {
        Task { await store.update(task.id, TaskPatch(assigneeIds: next)) { $0.assigneeIds = next } }
    }

    private func setDue(_ day: String) {
        Task { await store.update(task.id, TaskPatch(dueOn: day)) { $0.dueOn = day } }
    }

    private var metaParts: [String] {
        var parts: [String] = []
        if !task.completed && task.status != .notStarted { parts.append(task.status.label) }
        if let parent = task.isSubtask ? store.task(task.parentTaskId) : nil {
            parts.append("↳ \(parent.title)")
        } else if showProject, let project = store.project(task.projectId) {
            parts.append(project.name)
        }
        if task.checklistTotal > 0 { parts.append("\(task.checklistDone)/\(task.checklistTotal) checklist") }
        if !task.subtaskIds.isEmpty { parts.append(task.subtaskIds.count == 1 ? "1 subtask" : "\(task.subtaskIds.count) subtasks") }
        return parts
    }

    /// "Overdue · 3 Nov · In progress · Project", wrapping onto a second line
    /// instead of truncating, with the due part in its own colour.
    @ViewBuilder
    private var meta: some View {
        let parts = metaParts
        let due = DueLabel(task: task)
        if !parts.isEmpty || !task.dueOn.isEmpty {
            let lead = parts.joined(separator: " · ")
            let sep = parts.isEmpty || task.dueOn.isEmpty ? "" : " · "
            let dueText = task.dueOn.isEmpty ? Text("") :
                (task.isRecurring ? Text("\(Image(systemName: "repeat")) \(due.text)") : Text(due.text)).foregroundStyle(due.color)
            Text("\(dueText)\(sep)\(lead)")
                .font(.system(size: 15))
                .foregroundStyle(Color.nx.dim)
                .lineLimit(2)
        }
    }
}

/// Swipe actions shared by every task list.
struct TaskSwipeActions: ViewModifier {
    @Environment(TasksStore.self) private var store
    let task: TaskItem

    func body(content: Content) -> some View {
        content
            .swipeActions(edge: .leading) {
                Button(task.completed ? "Reopen" : "Complete", systemImage: task.completed ? "arrow.uturn.backward" : "checkmark") {
                    Task { await store.toggleComplete(task) }
                }
                .tint(task.completed ? Color.nx.dim : Color.nx.green)
            }
            .swipeActions(edge: .trailing) {
                Button("Delete", systemImage: "trash", role: .destructive) {
                    Task { await store.delete(task) }
                }
            }
    }
}

extension View {
    func taskSwipeActions(_ task: TaskItem) -> some View {
        modifier(TaskSwipeActions(task: task))
    }

    /// A List row that is a free-standing card on the ground colour.
    func cardRow() -> some View {
        self
            .listRowInsets(EdgeInsets(top: 5, leading: NXSpace.gutter, bottom: 5, trailing: NXSpace.gutter))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

/// Lets the task rows inside a pushed screen (a project, a task's subtasks)
/// open a task on top of that screen, rather than replacing it.
struct TaskPushHost: ViewModifier {
    @Environment(TasksStore.self) private var store
    @State private var openedId: String?
    /// A person's page opened from a row inside (PersonPage.swift).
    @State private var openedPerson: String?

    func body(content: Content) -> some View {
        content
            .environment(\.openTask, OpenTaskAction { openedId = $0 })
            .environment(\.openPerson, OpenPersonAction { openedPerson = $0 })
            .navigationDestination(item: $openedId) { id in
                TaskDetailView(taskId: id).environment(store)
            }
            .navigationDestination(item: $openedPerson) { email in
                PersonPageView(email: email).environment(store)
            }
    }
}

extension View {
    func taskPushHost() -> some View { modifier(TaskPushHost()) }
}

extension TasksStore {
    /// Everyone who appears on a task or a project, for the assign menu
    /// (the app has no directory picker yet), A–Z by name.
    var knownPeople: [String] {
        var seen = Set<String>()
        for t in tasks { seen.formUnion(t.assigneeIds) }
        for p in projects { seen.formUnion(p.memberIds); if !p.ownerId.isEmpty { seen.insert(p.ownerId) } }
        seen.insert(myEmail)
        return seen.filter { !$0.isEmpty }.sorted {
            TaskPeople.displayName(for: $0).localizedStandardCompare(TaskPeople.displayName(for: $1)) == .orderedAscending
        }
    }
}

/// Press and hold on a card: drag it when it's draggable, otherwise open its
/// menu. Both on one card fight over the hold, and the menu wins.
private struct CardHold<Menu: View>: ViewModifier {
    let dragToken: String?
    let title: String
    @ViewBuilder let menu: () -> Menu

    func body(content: Content) -> some View {
        if let dragToken {
            content.draggable(dragToken) {
                Text(title.isEmpty ? "Untitled task" : title)
                    .font(.system(size: 15, weight: .semibold))
                    .padding(12)
                    .background(Color.nx.card, in: RoundedRectangle(cornerRadius: 14))
            }
        } else {
            content.contextMenu { menu() }
        }
    }
}
