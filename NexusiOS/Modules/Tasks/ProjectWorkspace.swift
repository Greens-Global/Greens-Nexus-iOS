import SwiftUI

/// A project's views (TasksWorkspace.jsx): List with custom sections, Board,
/// Timeline, Calendar, Dashboard and Files.
enum ProjectView: String, CaseIterable, Identifiable {
    case list, board, timeline, calendar, workload, dashboard, files
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    /// The views the Filters button applies to.
    var filters: Bool { self != .dashboard && self != .files }
}

/// One project: its status and follow button on top, the view chips, and the
/// chosen view. The ⋯ menu edits, archives or deletes it.
struct ProjectTasksView: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let projectId: String
    @Binding var draft: TaskDraft?

    @State private var view: ProjectView
    @State private var editing = false
    @State private var settingStatus = false
    @State private var confirmingDelete = false
    /// Projects list finished tasks too, so Show starts at All.
    @State private var filter = TaskFilter(completion: .all)
    @State private var filtering = false
    @State private var showingFollowers = false
    @State private var duplicating = false
    /// The copy Duplicate made, opened on top.
    @State private var openedCopy: String?

    init(projectId: String, draft: Binding<TaskDraft?>, view: ProjectView = .list) {
        self.projectId = projectId
        _draft = draft
        _view = State(initialValue: view)
    }

    var body: some View {
        let project = store.project(projectId)
        let tasks = store.tasks(inProject: projectId)
        Group {
            switch view {
            case .list: ProjectListView(projectId: projectId, draft: $draft, filter: filter)
            case .board: TaskBoard(tasks: tasks.filter { filter.matches($0, completion: false, store: store) },
                                   scope: "project:\(projectId)", projectId: projectId)
            case .timeline: TaskTimeline(tasks: tasks.filter { filter.matches($0, store: store) })
            case .calendar: TaskCalendarView(tasks: tasks.filter { filter.matches($0, store: store) }, draft: $draft, projectId: projectId)
            case .workload: TaskWorkloadView(tasks: tasks.filter { filter.matches($0, store: store) })
            case .dashboard: TaskDashboardView(scope: tasks, showProjects: false)
            case .files: TaskFilesView(scope: tasks)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let project { header(project) }
        }
        .background(Color.nx.bg)
        .navigationTitle(project?.name ?? "Project")
        .navigationBarTitleDisplayMode(.inline)
        .taskPushHost()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add task", systemImage: "plus") { draft = TaskDraft(projectId: projectId) }
            }
            if let project {
                ToolbarItem(placement: .primaryAction) { menu(project) }
            }
        }
        .sheet(isPresented: $editing) {
            ProjectEditorSheet(project: project).environment(store)
        }
        .sheet(isPresented: $settingStatus) {
            if let project { ProjectStatusSheet(project: project).environment(store) }
        }
        .sheet(isPresented: $showingFollowers) {
            ProjectFollowersSheet(projectId: projectId).environment(store)
        }
        .sheet(isPresented: $duplicating) {
            if let project {
                DuplicateProjectSheet(project: project) { openedCopy = $0.id }.environment(store)
            }
        }
        .navigationDestination(item: $openedCopy) { id in
            ProjectTasksView(projectId: id, draft: $draft).environment(store)
        }
        .confirmationDialog("Delete \(project?.name ?? "this project")?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete project", role: .destructive) {
                Task {
                    await store.deleteProject(projectId)
                    dismiss()
                }
            }
        } message: {
            Text("The project and its tasks go to the Recycle Bin.")
        }
    }

    private func header(_ project: TaskProject) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button {
                    settingStatus = true
                } label: {
                    HStack(spacing: 6) {
                        Circle().fill(project.status.color).frame(width: 8, height: 8)
                        Text(project.statusSetAt.isEmpty ? "Set status" : project.status.label)
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(project.statusSetAt.isEmpty ? Color.nx.dim : project.status.color)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(project.status.color.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Status: \(project.statusSetAt.isEmpty ? "not set" : project.status.label)")

                let following = project.isFollowed(by: store.myEmail)
                Button {
                    Task { await store.setFollowing(project, !following) }
                } label: {
                    Label(following ? "Following" : "Follow", systemImage: following ? "bell.fill" : "bell")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(following ? Color.nx.brand : Color.nx.ink)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(Color.nx.cardRaised, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(project.archived)
                .accessibilityHint(following ? "Stop getting updates about this project" : "Get updates about this project")

                // Who follows: the count, and the list to add or remove people.
                Button {
                    showingFollowers = true
                } label: {
                    Label("\(project.followerIds.count)", systemImage: "person.2")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.nx.ink)
                        .padding(.horizontal, 10)
                        .frame(height: 32)
                        .background(Color.nx.cardRaised, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(project.followerIds.count) follower\(project.followerIds.count == 1 ? "" : "s")")
                .accessibilityHint("Shows who follows this project")

                // The web's star next to the name: pins the project to Home's Bookmarks.
                let starred = store.isBookmarked(project.id)
                Button {
                    Task { await store.toggleBookmark(project.id) }
                } label: {
                    Image(systemName: starred ? "star.fill" : "star")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(starred ? Color.nx.orange : Color.nx.ink)
                        .frame(width: 32, height: 32)
                        .background(Color.nx.cardRaised, in: Circle())
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .sensoryFeedback(.selection, trigger: starred)
                .accessibilityLabel(starred ? "Remove bookmark" : "Bookmark")
                .accessibilityHint("Pins this project to the Tasks Home")

                Spacer()
                if project.archived {
                    Text("Archived")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.nx.dim)
                }
            }
            .padding(.horizontal, NXSpace.gutter)

            if !project.statusNote.isEmpty && !project.statusSetAt.isEmpty {
                Text(project.statusNote)
                    .font(.system(size: 14))
                    .foregroundStyle(Color.nx.dim)
                    .lineLimit(2)
                    .padding(.horizontal, NXSpace.gutter)
            }

            HStack(spacing: 0) {
                ChipBar(items: ProjectView.allCases, selection: $view, label: \.title,
                        trailingInset: view.filters ? 40 : 0)
                if view.filters {
                    TaskFilterButton(count: filter.activeCount(lockedProject: true)) { filtering = true }
                        .padding(.leading, 6)
                        .padding(.trailing, NXSpace.gutter)
                        .transition(.opacity)
                        .sheet(isPresented: $filtering) {
                            TaskFilterSheet(filter: $filter, lockedProjectId: projectId).environment(store)
                        }
                }
            }
            .animation(.snappy(duration: 0.2), value: view.filters)
        }
        .padding(.top, 6)
        .padding(.bottom, 10)
        .background(Color.nx.bg)
    }

    private func menu(_ project: TaskProject) -> some View {
        Menu {
            Button("Edit project", systemImage: "pencil") { editing = true }
            Button("Set status", systemImage: "flag") { settingStatus = true }
            let following = project.isFollowed(by: store.myEmail)
            Button(following ? "Unfollow" : "Follow", systemImage: following ? "bell.slash" : "bell") {
                Task { await store.setFollowing(project, !following) }
            }
            .disabled(project.archived)
            Button("Followers", systemImage: "person.2") { showingFollowers = true }
            Button("Duplicate project", systemImage: "plus.square.on.square") { duplicating = true }
            Divider()
            Button(project.archived ? "Unarchive" : "Archive", systemImage: project.archived ? "tray.and.arrow.up" : "archivebox") {
                Task { await store.updateProject(project.id, ProjectBody(archived: !project.archived)) }
            }
            Button("Delete project", systemImage: "trash", role: .destructive) { confirmingDelete = true }
        } label: {
            Label("Project options", systemImage: "ellipsis")
        }
    }
}

// MARK: - List with sections

/// The project's tasks under its custom sections, then No Section. Drag a
/// task onto a section's title, or swipe it, to move it; each section's ⋯
/// renames, reorders or deletes it.
struct ProjectListView: View {
    @Environment(TasksStore.self) private var store
    let projectId: String
    @Binding var draft: TaskDraft?
    var filter = TaskFilter(completion: .all)

    @State private var naming: SectionNaming?
    @State private var nameText = ""
    @State private var moving: TaskItem?
    @State private var deleting: TaskSection?
    @State private var dropTarget: String?
    @State private var selection = TaskSelection()

    /// The add-or-rename alert's subject.
    private enum SectionNaming: Identifiable {
        case new
        case rename(TaskSection)
        var id: String {
            switch self {
            case .new: "new"
            case .rename(let s): s.id
            }
        }
    }

    var body: some View {
        let sections = store.sections(inProject: projectId)
        let known = Set(sections.map(\.id))
        let tasks = store.tasks(inProject: projectId).filter { filter.matches($0, store: store) }
            .sorted { TasksStore.byDueThenPriority($0, $1) }
        let loose = tasks.filter { !known.contains($0.sectionId) }
        // A scroll view, not a List: a List takes the hold that starts a drag
        // and swallows drops on the section titles.
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
            HStack {
                Spacer()
                Button(selection.isActive ? "Done" : "Select") {
                    withAnimation(.snappy) { if selection.isActive { selection.end() } else { selection.isActive = true } }
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.nx.brand)
                .buttonStyle(.borderless)
            }
            if store.isSample { SampleDataNotice().cardRow() }
            ForEach(Array(sections.enumerated()), id: \.element.id) { n, section in
                group(id: section.id, title: section.name, tasks: tasks.filter { $0.sectionId == section.id },
                      section: section, isFirst: n == 0, isLast: n == sections.count - 1)
            }
            group(id: "", title: sections.isEmpty ? "Tasks" : "No section", tasks: loose, section: nil, isFirst: true, isLast: true)

            Button {
                nameText = ""
                naming = .new
            } label: {
                Label("Add section", systemImage: "plus.rectangle.on.rectangle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.nx.brand)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.plain)
            .cardRow()
            }
            .padding(.horizontal, NXSpace.gutter)
            .padding(.bottom, 16)
        }
        .nxSwipeActionsContainer()
        .refreshable { await store.load() }
        .environment(\.taskSelection, selection)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if selection.isActive {
                BulkActionBar(selection: selection, visible: store.tasks(inProject: projectId),
                              sections: store.sections(inProject: projectId))
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .alert(sectionAlertTitle, isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Section name", text: $nameText)
            Button("Cancel", role: .cancel) { naming = nil }
            Button("Save") { saveName() }
        }
        .confirmationDialog("Move to section", isPresented: Binding(get: { moving != nil }, set: { if !$0 { moving = nil } }),
                            titleVisibility: .visible, presenting: moving) { task in
            ForEach(sections) { section in
                Button(section.name) { Task { await store.move(task, toSection: section.id) } }
                    .disabled(task.sectionId == section.id)
            }
            Button("No section") { Task { await store.move(task, toSection: "") } }
                .disabled(!known.contains(task.sectionId))
        }
        .confirmationDialog("Delete \(deleting?.name ?? "section")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { section in
            Button("Delete section", role: .destructive) { Task { await store.deleteSection(section) } }
        } message: { _ in
            Text("Its tasks move to No section. No task is deleted.")
        }
    }

    private var sectionAlertTitle: String {
        if case .rename = naming { return "Rename section" }
        return "New section"
    }

    private func saveName() {
        let name = nameText.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, let naming else { return }
        Task {
            switch naming {
            case .new: await store.addSection(to: projectId, name: name)
            case .rename(let section): await store.renameSection(section, to: name)
            }
        }
        self.naming = nil
    }

    @ViewBuilder
    private func group(id: String, title: String, tasks: [TaskItem], section: TaskSection?, isFirst: Bool, isLast: Bool) -> some View {
        HStack(spacing: 8) {
            GroupHeader(title: title, count: tasks.count, color: section == nil ? Color.nx.faint : Color.nx.blueInk)
            if let section {
                Menu {
                    Button("Rename", systemImage: "pencil") {
                        nameText = section.name
                        naming = .rename(section)
                    }
                    Button("Move up", systemImage: "arrow.up") { Task { await store.moveSection(section, by: -1) } }
                        .disabled(isFirst)
                    Button("Move down", systemImage: "arrow.down") { Task { await store.moveSection(section, by: 1) } }
                        .disabled(isLast)
                    Button("Delete section", systemImage: "trash", role: .destructive) { deleting = section }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Color.nx.dim)
                        .frame(width: 36, height: 36)
                        .contentShape(.rect)
                }
                .accessibilityLabel("\(title) options")
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 6)
        .background(dropTarget == id ? Color.nx.brand.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 12))
        .dropDestination(for: String.self) { tokens, _ in
            let ids = tokens.compactMap(CalendarDrag.taskId)
            for taskId in ids { if let task = store.task(taskId) { Task { await store.move(task, toSection: id) } } }
            return !ids.isEmpty
        } isTargeted: { dropTarget = $0 ? id : (dropTarget == id ? nil : dropTarget) }
        .cardRow()
        .padding(.top, 8)

        ForEach(tasks) { task in
            TaskRow(task: task, showProject: false, dragToken: CalendarDrag.token(task.id))
                .swipeActions(edge: .leading) {
                    Button(task.completed ? "Reopen" : "Complete", systemImage: task.completed ? "arrow.uturn.backward" : "checkmark") {
                        Task { await store.toggleComplete(task) }
                    }
                    .tint(task.completed ? Color.nx.dim : Color.nx.green)
                }
                .swipeActions(edge: .trailing) {
                    Button("Delete", systemImage: "trash", role: .destructive) { Task { await store.delete(task) } }
                    Button("Section", systemImage: "rectangle.stack") { moving = task }
                        .tint(Color.nx.blueInk)
                }
                .cardRow()
        }
        AddTaskRow { draft = TaskDraft(projectId: projectId, sectionId: id) }
            .cardRow()
    }
}

/// Loads the sample workspace, then shows one project in the given view.
private struct ProjectPreview: View {
    @State private var store = TasksStore(service: SampleTaskService())
    var view: ProjectView = .list

    var body: some View {
        NavigationStack {
            if store.hasLoaded {
                ProjectTasksView(projectId: "p-onboarding", draft: .constant(nil), view: view)
            }
        }
        .environment(store)
        .task { await store.load() }
    }
}

#Preview("List") { ProjectPreview() }
#Preview("Board") { ProjectPreview(view: .board) }
#Preview("Timeline") { ProjectPreview(view: .timeline) }
#Preview("Workload") { ProjectPreview(view: .workload) }
#Preview("Calendar week") {
    let _ = UserDefaults.standard.set("week", forKey: "nx.tasks.calendarMode")
    ProjectPreview(view: .calendar)
}
