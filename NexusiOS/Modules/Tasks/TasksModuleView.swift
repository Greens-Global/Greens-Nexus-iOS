import SwiftUI

/// The module's sections (the web's MODULE_TABS: Home · Tasks · Projects ·
/// Portfolios · Teams). Picked from the menu on the screen title.
enum TasksArea: String, CaseIterable, Identifiable {
    case home, tasks, projects, portfolios, teams

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: "Home"
        case .tasks: "My Tasks"
        case .projects: "Projects"
        case .portfolios: "Portfolios"
        case .teams: "Teams"
        }
    }

    var systemImage: String {
        switch self {
        case .home: "house"
        case .tasks: "checkmark.circle"
        case .projects: "folder"
        case .portfolios: "briefcase"
        case .teams: "person.3"
        }
    }
}

/// The views of My Tasks (MyTasksView.jsx VIEW_TABS), as chips under the title.
enum TasksSection: String, CaseIterable, Identifiable {
    case myDay, list, board, calendar, dashboard, files, time

    var id: String { rawValue }

    var title: String {
        switch self {
        case .myDay: "My Day"
        case .list: "List"
        case .board: "Board"
        case .calendar: "Calendar"
        case .dashboard: "Dashboard"
        case .files: "Files"
        case .time: "Time"
        }
    }

    /// The views a filter applies to; the rest show no filter button (the
    /// web hides it on My Day the same way).
    var filters: Bool { self == .list || self == .board || self == .calendar }
}

/// Where a tap inside the module navigates.
enum TaskRoute: Hashable {
    case task(String)
    case project(String)
    case portfolio(String)
    case team(String)
    /// A person's page (PersonPage.swift), by email.
    case person(String)
    case recycleBin
}

/// Defaults for the create sheet, set by where "Add task" was tapped.
struct TaskDraft: Identifiable {
    let id = UUID()
    var projectId = ""
    var parentTaskId = ""
    var dueOn = ""
    var sectionId = ""
}

/// Root of the Tasks tab. Shown inside a NavigationStack titled "Tasks" by the
/// parent (bar hidden; the screen draws its own header: the section menu on
/// the title, then the view chips and filter).
struct TasksModuleView: View {
    @Environment(AppRouter.self) private var router
    @State private var store: TasksStore
    /// A task another tab asked for (`TasksDestination.task`).
    @State private var routedTaskId: String?
    @State private var area: TasksArea = .tasks
    @State private var section: TasksSection = .myDay
    @State private var draft: TaskDraft?
    @State private var filter = TaskFilter()
    @State private var filtering = false
    @State private var creating: Creating?
    @State private var newProjectId: String?
    @State private var showingRecycleBin = false

    /// What the + opens outside the task lists.
    private enum Creating: String, Identifiable {
        case project, portfolio, team
        var id: String { rawValue }
    }

    init(service: any TaskService, area: TasksArea = .tasks) {
        _store = State(initialValue: TasksStore(service: service))
        _area = State(initialValue: area)
    }

    /// Shares a store owned higher up (the Home tab reads the same one).
    init(store: TasksStore, area: TasksArea = .tasks) {
        _store = State(initialValue: store)
        _area = State(initialValue: area)
    }

    var body: some View {
        Group {
            switch area {
            case .home: TasksHomeView(area: $area, section: $section)
            case .tasks:
                switch section {
                case .myDay: MyDayView()
                case .list: MyTasksView(draft: $draft, filter: filter)
                case .board: TaskBoard(tasks: store.myTasks.filter { filter.matches($0, completion: false, store: store) }, scope: "mine")
                case .calendar: TaskCalendarView(tasks: store.myTasks.filter { filter.matches($0, store: store) }, draft: $draft)
                case .dashboard: TaskDashboardView()
                case .files: TaskFilesView()
                case .time: TaskTimeView()
                }
            case .projects: ProjectsView(draft: $draft)
            case .portfolios: PortfoliosView()
            case .teams: TeamsView()
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .background(Color.nx.bg)
        .toolbarVisibility(.hidden, for: .navigationBar)
        .onChange(of: router.createRequest) { _, request in
            guard request == .tasks else { return }
            router.createRequest = nil
            // The + makes whatever the section lists.
            switch area {
            case .projects: creating = .project
            case .portfolios: creating = .portfolio
            case .teams: creating = .team
            case .home, .tasks: draft = TaskDraft()
            }
        }
        .navigationDestination(for: TaskRoute.self) { route in
            Group {
                switch route {
                case .task(let id): TaskDetailView(taskId: id)
                case .project(let id): ProjectTasksView(projectId: id, draft: $draft)
                case .portfolio(let id): PortfolioDetailView(portfolioId: id)
                case .team(let id): TeamDetailView(teamId: id)
                case .person(let email): PersonPageView(email: email)
                case .recycleBin: RecycleBinView()
                }
            }
            .environment(store)
            .environment(\.openTask, OpenTaskAction(openTask))
        }
        .navigationDestination(item: $routedTaskId) { id in
            TaskDetailView(taskId: id)
                .environment(store)
                .environment(\.openTask, OpenTaskAction(openTask))
        }
        .sheet(item: $draft) { draft in
            CreateTaskView(draft: draft)
                .environment(store)
        }
        .sheet(item: $creating) { kind in
            Group {
                switch kind {
                case .project: ProjectEditorSheet(project: nil) { newProjectId = $0.id }
                case .portfolio: PortfolioEditorSheet(portfolio: nil)
                case .team: TeamEditorSheet(team: nil)
                }
            }
            .environment(store)
        }
        .navigationDestination(isPresented: $showingRecycleBin) {
            RecycleBinView()
                .environment(store)
        }
        .navigationDestination(item: $newProjectId) { id in
            ProjectTasksView(projectId: id, draft: $draft)
                .environment(store)
                .environment(\.openTask, OpenTaskAction(openTask))
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { store.errorMessage != nil },
            set: { if !$0 { store.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.errorMessage ?? "")
        }
        .task {
            if !store.hasLoaded { await store.load() }
        }
        .onChange(of: router.pendingTasks, initial: true) { _, destination in
            guard let destination else { return }
            router.pendingTasks = nil
            switch destination {
            case .home: area = .tasks; section = .myDay
            case .mine: area = .tasks; section = .list
            case .task(let id): routedTaskId = id
            }
        }
        .environment(store)
        .environment(\.openTask, OpenTaskAction(openTask))
    }

    /// Title (a menu of the module's sections), then on My Tasks the view
    /// chips with the filter button at their end: everything that changes
    /// what's listed sits together at the top.
    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Menu {
                        Picker("Section", selection: $area) {
                            ForEach(TasksArea.allCases) { Label($0.title, systemImage: $0.systemImage).tag($0) }
                        }
                        Divider()
                        Button("Recycle Bin", systemImage: "trash") { showingRecycleBin = true }
                    } label: {
                        HStack(spacing: 6) {
                            Text(area.title)
                                .font(NXType.largeTitle)
                                .tracking(-1)
                                .foregroundStyle(Color.nx.ink)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(Color.nx.faint)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Section: \(area.title)")
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 16))
                            .foregroundStyle(Color.nx.dim)
                            .lineLimit(1)
                    }
                }
                Spacer()
                Button {
                    if AppFeatures.isVisible(.more) { router.selectedModule = .more }
                } label: {
                    Text(TaskPeople.initials(for: store.myEmail))
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Color.nx.brand, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Profile")
            }
            .padding(.horizontal, NXSpace.gutter)

            RunningTimerBar()
                .padding(.horizontal, NXSpace.gutter)

            if area == .tasks {
                HStack(spacing: 0) {
                    ChipBar(items: TasksSection.allCases, selection: $section, label: \.title,
                            trailingInset: section.filters ? 40 : 0)
                    if section.filters {
                        // Beside the chips, not over them: the chip row is
                        // clipped at its edge and scrolls on its own.
                        filterMenu
                            .padding(.leading, 6)
                            .padding(.trailing, NXSpace.gutter)
                            .transition(.opacity)
                    }
                }
                .animation(.snappy(duration: 0.2), value: section.filters)
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background(Color.nx.bg)
    }

    /// The Filters sheet; a saved view may switch to the view it was saved on.
    private var filterMenu: some View {
        TaskFilterButton(count: filter.activeCount(hideAssignee: true)) { filtering = true }
            .sheet(isPresented: $filtering) {
                TaskFilterSheet(filter: $filter, hideAssignee: true, view: section.rawValue) { view in
                    switch view {
                    case "board": section = .board
                    case "calendar": section = .calendar
                    case "list": section = .list
                    default: break
                    }
                }
                .environment(store)
            }
    }

    /// Pushes a task's detail on top of whatever is showing.
    private func openTask(_ id: String) {
        routedTaskId = id
    }

    /// "2 of 8 done · 6 left" on My Day; a count elsewhere.
    private var subtitle: String {
        guard store.hasLoaded else { return "" }
        func count(_ n: Int, _ one: String, _ many: String) -> String { n == 1 ? "1 \(one)" : "\(n) \(many)" }
        switch area {
        case .home:
            return "Your work at a glance"
        case .projects:
            return count(store.activeProjects.count, "project", "projects")
        case .portfolios:
            return count(store.portfolios.filter { !$0.archived }.count, "portfolio", "portfolios")
        case .teams:
            return count(store.teams.count, "team", "teams")
        case .tasks:
            switch section {
            case .myDay:
                let day = store.myDayList()
                return "My Day · \(day.done.count) of \(day.total) done"
            default:
                // With a filter on (List, Board, Calendar), count what's shown.
                if section.filters, filter.activeCount(hideAssignee: true) > 0 || filter.completion != .incomplete {
                    let shown = store.myTasks.filter { filter.matches($0, store: store) }.count
                    return "\(count(shown, "task", "tasks")) shown · filtered"
                }
                return count(store.myTasks.filter(\.isOpen).count, "open task", "open tasks")
            }
        }
    }
}

// MARK: - Shared rows

/// "● Overdue 1": dot, 20pt bold title, faint count.
struct GroupHeader: View {
    let title: String
    let count: Int
    var color: Color = Color.nx.faint

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(color).frame(width: 10, height: 10)
            Text(title).font(NXType.title).tracking(-0.4).foregroundStyle(Color.nx.ink)
            Text(count, format: .number).font(.system(size: 17, weight: .medium)).foregroundStyle(Color.nx.faint)
            Spacer()
        }
        .accessibilityElement(children: .combine)
    }
}

/// Dashed "Add task" row at the end of a group.
struct AddTaskRow: View {
    @Environment(\.taskSelection) private var selection
    let action: () -> Void

    var body: some View {
        // Hidden while selecting tasks for a bulk change.
        if selection?.isActive != true { row }
    }

    private var row: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.nx.faint)
                    .frame(width: 44, height: 44)
                    .overlay(Circle().stroke(Color.nx.gray4, style: StrokeStyle(lineWidth: 2, dash: [4, 4])))
                Text("Add task").font(.system(size: 16, weight: .medium)).foregroundStyle(Color.nx.dim)
                Spacer()
            }
            .padding(.horizontal, NXSpace.cardPad)
            .padding(.vertical, 6)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - List

/// Which tasks the list shows (the web filter's completion choice).
enum CompletionFilter: String, CaseIterable, Identifiable {
    case incomplete, completed, all
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// The person's own list in the four due-date buckets (MyTasksView.jsx).
struct MyTasksView: View {
    @Environment(TasksStore.self) private var store
    @Binding var draft: TaskDraft?
    let filter: TaskFilter
    @State private var search = ""
    @State private var selection = TaskSelection()
    @State private var collapsed: Set<String> = []
    @AppStorage(TaskListPrefs.group) private var groupBy: TaskGroupBy = .date
    @AppStorage(TaskListPrefs.sort) private var sortKey: TaskSortKey = .manual
    @AppStorage(TaskListPrefs.descending) private var descending = false

    private var visible: [TaskItem] {
        store.myTasks.filter { task in
            filter.matches(task, store: store) && (search.isEmpty || task.title.localizedStandardContains(search))
        }
    }

    var body: some View {
        List {
            HStack(spacing: 10) {
                SearchField(text: $search, prompt: "Search my tasks")
                groupSortMenu
                selectButton
            }
            .cardRow()

            if store.isSample { SampleDataNotice().cardRow() }

            if filter.completion == .completed && groupBy == .date && sortKey == .manual {
                // Completed tasks read best newest first, not in due buckets.
                ForEach(visible.sorted { $0.completedAt > $1.completedAt }) { row($0) }
            } else {
                ForEach(store.listGroups(visible, by: groupBy)) { group in
                    let rows = TasksStore.sorted(group.tasks, by: sortKey, descending: descending)
                    if groupBy == .none {
                        ForEach(rows) { row($0) }
                        AddTaskRow { draft = TaskDraft() }
                            .cardRow()
                    } else {
                        let open = !collapsed.contains(group.id)
                        Button {
                            withAnimation(.snappy) { if open { collapsed.insert(group.id) } else { collapsed.remove(group.id) } }
                        } label: {
                            HStack {
                                GroupHeader(title: group.title, count: group.tasks.count, color: group.color)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(Color.nx.faint)
                                    .rotationEffect(.degrees(open ? 0 : -90))
                            }
                        }
                        .buttonStyle(.plain)
                        .cardRow()
                        .padding(.top, 8)
                        if open {
                            ForEach(rows) { row($0) }
                            AddTaskRow { draft = group.draft }
                                .cardRow()
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .contentMargins(.bottom, 16, for: .scrollContent)
        .overlay {
            if store.hasLoaded && visible.isEmpty && !search.isEmpty {
                ContentUnavailableView.search(text: search)
            } else if !store.hasLoaded {
                ProgressView()
            }
        }
        .refreshable { await store.load() }
        .environment(\.taskSelection, selection)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if selection.isActive {
                BulkActionBar(selection: selection, visible: visible)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    /// Group by and Sort, persisted (also in the Filters sheet).
    private var groupSortMenu: some View {
        Menu {
            Picker("Group by", selection: $groupBy) {
                ForEach(TaskGroupBy.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
            Picker("Sort", selection: $sortKey) {
                ForEach(TaskSortKey.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
            if sortKey != .manual {
                Toggle("Reverse order", isOn: $descending)
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(groupBy != .date || sortKey != .manual ? Color.nx.brand : Color.nx.dim)
                .frame(width: 34, height: 34)
                .background(Color.nx.cardRaised, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.borderless)
        .fixedSize()
        .accessibilityLabel("Group by \(groupBy.title), sort by \(sortKey.title)")
    }

    /// Select / Done: tick several tasks and change them together.
    private var selectButton: some View {
        Button(selection.isActive ? "Done" : "Select") {
            withAnimation(.snappy) { if selection.isActive { selection.end() } else { selection.isActive = true } }
        }
        .font(.system(size: 15, weight: .semibold))
        .foregroundStyle(Color.nx.brand)
        .buttonStyle(.borderless)
    }

    private func row(_ task: TaskItem) -> some View {
        TaskRow(task: task)
                .taskSwipeActions(task)
        .cardRow()
    }

    static func dotColor(_ bucket: String) -> Color {
        switch bucket {
        case "today": Color.nx.orange
        case "week": Color.nx.blueInk
        case "later": Color.nx.faint
        default: Color.nx.modDocs
        }
    }

    /// "Add task" under a bucket dates it into that bucket (lib.js groupAddDefaults).
    static func defaultDue(for bucket: String) -> String {
        let today = TaskDay.today
        return switch bucket {
        case "today": today
        case "week": TaskDay.adding(7, to: today)
        case "later": TaskDay.adding(14, to: today)
        default: ""
        }
    }
}

// MARK: - Projects

struct ProjectsView: View {
    @Environment(TasksStore.self) private var store
    @Binding var draft: TaskDraft?
    @State private var search = ""
    @AppStorage("nx.tasks.projectFilter") private var filter: ProjectListFilter = .active
    @State private var duplicating: TaskProject?
    @State private var openedCopy: String?

    private var visible: [TaskProject] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return store.projects
            .filter { filter.admits($0, me: store.myEmail) && (q.isEmpty || $0.name.localizedStandardContains(q)) }
            // Archived last whatever the filter, as on the web.
            .sorted { ($0.archived ? 1 : 0, $0.name.lowercased()) < ($1.archived ? 1 : 0, $1.name.lowercased()) }
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                HStack(spacing: 10) {
                    SearchField(text: $search, prompt: "Search projects")
                    filterMenu
                }
                if store.isSample { SampleDataNotice() }
                if !store.hasLoaded {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                } else if visible.isEmpty {
                    emptyState
                        .frame(maxWidth: .infinity)
                        .nexusCard()
                }
                ForEach(visible) { project in
                    NavigationLink(value: TaskRoute.project(project.id)) {
                        ProjectRow(project: project, tasks: store.tasks(inProject: project.id))
                    }
                    .buttonStyle(.plain)
                    .contextMenu { rowMenu(project) }
                }
            }
            .padding(.horizontal, NXSpace.gutter)
            .padding(.bottom, 16)
        }
        .refreshable { await store.load() }
        .sheet(item: $duplicating) { project in
            DuplicateProjectSheet(project: project) { openedCopy = $0.id }
                .environment(store)
        }
        .navigationDestination(item: $openedCopy) { id in
            ProjectTasksView(projectId: id, draft: $draft)
                .environment(store)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if !search.isEmpty {
            EmptyStateView(systemImage: "magnifyingglass", tint: Color.nx.blueInk, headline: "No matches",
                           message: "No \(filter == .all ? "" : filter.title.lowercased() + " ")projects match “\(search)”.")
        } else {
            switch filter {
            case .active, .all:
                EmptyStateView(systemImage: "folder", tint: Color.nx.blueInk, headline: "No projects yet",
                               message: "Tap + to start one, or ask to join a project.")
            case .archived:
                EmptyStateView(systemImage: "archivebox", tint: Color.nx.faint, headline: "Nothing archived",
                               message: "Archived projects show up here.")
            case .following:
                EmptyStateView(systemImage: "bell", tint: Color.nx.brand, headline: "Not following any projects",
                               message: "Follow a project to hear about its new tasks, completions and comments.")
            }
        }
    }

    private var filterMenu: some View {
        Menu {
            Picker("Show", selection: $filter) {
                ForEach(ProjectListFilter.allCases) { Text($0.title).tag($0) }
            }
        } label: {
            HStack(spacing: 4) {
                Text(filter.title)
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(filter == .active ? Color.nx.ink : Color.nx.brand)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(Color.nx.cardRaised, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.borderless)
        .fixedSize()
        .accessibilityLabel("Show \(filter.title) projects")
    }

    @ViewBuilder
    private func rowMenu(_ project: TaskProject) -> some View {
        Button("Duplicate", systemImage: "plus.square.on.square") { duplicating = project }
        if !project.archived {
            let following = project.isFollowed(by: store.myEmail)
            Button(following ? "Unfollow" : "Follow", systemImage: following ? "bell.slash" : "bell") {
                Task { await store.setFollowing(project, !following) }
            }
        }
        let starred = store.isBookmarked(project.id)
        Button(starred ? "Remove bookmark" : "Bookmark", systemImage: starred ? "star.slash" : "star") {
            Task { await store.toggleBookmark(project.id) }
        }
        Button(project.archived ? "Unarchive" : "Archive", systemImage: project.archived ? "tray.and.arrow.up" : "archivebox") {
            Task { await store.updateProject(project.id, ProjectBody(archived: !project.archived)) }
        }
    }
}

struct ProjectRow: View {
    let project: TaskProject
    let tasks: [TaskItem]

    var body: some View {
        let done = tasks.filter(\.completed).count
        HStack(spacing: 14) {
            IconChip(systemImage: "folder.fill", tint: project.tint, size: 52, filled: true)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(project.name)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.nx.ink)
                        .lineLimit(1)
                    if project.archived {
                        Label("Archived", systemImage: "archivebox")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.nx.dim)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.nx.cardRaised, in: Capsule())
                    } else if !project.statusSetAt.isEmpty {
                        Text(project.status.label)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(project.status.color)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(project.status.color.opacity(0.12), in: Capsule())
                    }
                }
                ProgressBar(value: Double(done), total: Double(max(tasks.count, 1)), color: project.tint)
                HStack {
                    Text("\(done) of \(tasks.count) done")
                    if !project.dueOn.isEmpty {
                        Spacer()
                        Text("Due \(TaskDay.label(for: project.dueOn))")
                    }
                }
                .font(.system(size: 15))
                .foregroundStyle(Color.nx.dim)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color.nx.chevron)
        }
        .padding(NXSpace.cardPad)
        .nexusCard()
        .contentShape(.rect)
    }
}

#Preview {
    NavigationStack {
        TasksModuleView(service: SampleTaskService())
            .navigationTitle("Tasks")
    }
    .environment(AppRouter())
}

#Preview("Home") {
    NavigationStack {
        TasksModuleView(service: SampleTaskService(), area: .home)
            .navigationTitle("Tasks")
    }
    .environment(AppRouter())
}
