import SwiftUI

/// The Task module's shared state, like the web's TasksContext: one task list
/// and one project list that every screen reads, with optimistic writes.
@Observable
final class TasksStore {
    private(set) var tasks: [TaskItem] = []
    private(set) var projects: [TaskProject] = []
    private(set) var teams: [TaskTeam] = []
    private(set) var portfolios: [TaskPortfolio] = []
    private(set) var sections: [TaskSection] = []
    /// The caller's running timer, if any.
    private(set) var runningTimer: TimerReply?
    private(set) var isLoading = false
    private(set) var hasLoaded = false
    var errorMessage: String?
    /// Today's My Day as the server last answered it (MyDay.swift).
    var myDay = MyDayState()
    /// The caller's saved views (TaskFilters.swift); nil until first read.
    var savedViews: [TaskSavedView]?
    /// Home's Updates feed (TaskUpdates.swift).
    var updates = TaskUpdatesState()
    /// The caller's starred projects, in their order (TaskUpdates.swift).
    var bookmarks: [TaskBookmark] = []
    /// A day the Calendar should open on (Home's Week ahead sets it).
    var calendarFocusDay: String?

    let service: any TaskService
    var myEmail: String { service.myEmail }
    var isSample: Bool { service.isSample }

    init(service: any TaskService) {
        self.service = service
    }

    // MARK: Loading

    /// Next `since` for the delta route; blank until the first load lands.
    fileprivate var since = ""

    /// First call loads everything; later calls merge only what changed.
    /// `quiet` (the background refresh) skips a load already running and
    /// keeps a failure to itself rather than raising the error alert.
    func load(quiet: Bool = false) async {
        if quiet && isLoading { return }
        isLoading = true
        defer { isLoading = false }
        do {
            async let d = service.fetchTasks(since: since)
            async let p = service.fetchProjects()
            let (delta, fetchedProjects) = try await (d, p)
            merge(delta)
            projects = fetchedProjects
            // Teams only decorate tasks; a failure there shouldn't block the list.
            if let fetched = try? await service.fetchTeams() { teams = fetched }
            if let fetched = try? await service.fetchPortfolios() { portfolios = fetched }
            if let fetched = try? await service.fetchSections() { sections = fetched }
            if let fetched = try? await service.fetchRunningTimer() { runningTimer = fetched } else { runningTimer = nil }
            if let fetched = try? await service.fetchBookmarks() { bookmarks = fetched }
            hasLoaded = true
            // A refresh re-reads My Day too (other devices, the date rolling over).
            await loadMyDay(force: true)
        } catch {
            if !quiet { errorMessage = error.localizedDescription }
        }
    }

    /// Seconds between background refreshes (TasksContext.jsx polls every 45s).
    static let pollInterval: Duration = .seconds(45)

    /// Re-reads the workspace (a delta) every 45 seconds while the app is in
    /// front, as the web does. Live data only: the sample has nothing new to
    /// say. Ends when the calling task is cancelled.
    func pollWhileActive() async {
        guard !isSample else { return }
        // Coming back to the app is a refresh too.
        if hasLoaded { await load(quiet: true) }
        while !Task.isCancelled {
            try? await Task.sleep(for: Self.pollInterval)
            guard !Task.isCancelled else { return }
            if hasLoaded { await load(quiet: true) }
        }
    }

    /// Applies a delta: changed rows replace or append, deleted ids drop.
    /// With a blank `since` the reply is the whole workspace, so the list is
    /// rebuilt rather than merged (anything not in it no longer exists).
    fileprivate func merge(_ delta: TaskDelta) {
        if since.isEmpty {
            tasks = delta.tasks
        } else {
            var byId = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
            for t in delta.tasks { byId[t.id] = t }
            for id in delta.deletedIds { byId[id] = nil }
            tasks = Array(byId.values)
        }
        if !delta.serverTime.isEmpty { since = delta.serverTime }
    }

    // MARK: Lookups

    func task(_ id: String) -> TaskItem? { tasks.first { $0.id == id } }
    func team(_ id: String) -> TaskTeam? { teams.first { $0.id == id } }
    /// Teams on a project (the web offers Team only when there are some).
    func teams(forProject id: String) -> [TaskTeam] { teams.filter { $0.projectIds.contains(id) } }

    /// Every label in use, for the label picker (labels.labelsInUse).
    var labelsInUse: [String] {
        Array(Set(tasks.flatMap(\.tags))).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
    func project(_ id: String) -> TaskProject? { projects.first { $0.id == id } }
    func subtasks(of task: TaskItem) -> [TaskItem] {
        tasks.filter { $0.parentTaskId == task.id && !$0.isSection }
    }

    /// The person's own tasks: assigned to them, sections excluded.
    var myTasks: [TaskItem] {
        tasks.filter { !$0.isSection && $0.assigneeIds.contains(myEmail) }
    }

    func tasks(inProject id: String) -> [TaskItem] {
        tasks.filter { !$0.isSection && !$0.isSubtask && $0.projectId == id }
    }

    var activeProjects: [TaskProject] {
        projects.filter { !$0.archived }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: Writes

    /// Completing waits a beat so the check animation reads before the row
    /// moves, as on the web (toggleComplete's 550ms hold).
    func toggleComplete(_ task: TaskItem) async {
        if !task.completed { try? await Task.sleep(for: .milliseconds(450)) }
        await update(task.id, TaskPatch(completed: !task.completed)) {
            $0.completed.toggle()
            if $0.completed { $0.status = .completed } else if $0.status == .completed { $0.status = .notStarted }
        }
    }

    func setStatus(_ task: TaskItem, _ status: TaskStatus) async {
        await update(task.id, TaskPatch(status: status)) {
            $0.status = status
            $0.completed = status == .completed
        }
    }

    /// Applies `local` right away, then replaces it with the server's answer;
    /// on failure the task goes back to how it was.
    func update(_ id: String, _ patch: TaskPatch, local: (inout TaskItem) -> Void) async {
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        let before = tasks[i]
        withAnimation(.snappy) { local(&tasks[i]) }
        do {
            let saved = try await service.updateTask(id: id, patch: patch)
            replace(saved)
        } catch {
            replace(before)
            errorMessage = error.localizedDescription
        }
    }

    @discardableResult
    func create(_ new: NewTask) async -> TaskItem? {
        do {
            let made = try await service.createTask(new)
            withAnimation(.snappy) {
                tasks.append(made)
                if let p = tasks.firstIndex(where: { $0.id == made.parentTaskId }) { tasks[p].subtaskIds.append(made.id) }
            }
            return made
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func delete(_ task: TaskItem) async {
        let snapshot = tasks
        withAnimation(.snappy) { tasks.removeAll { $0.id == task.id || $0.parentTaskId == task.id } }
        do {
            try await service.deleteTask(id: task.id)
        } catch {
            tasks = snapshot
            errorMessage = error.localizedDescription
        }
    }

    /// Puts a task the server answered with (a converted line's subtask, a
    /// parent with fresh counters) into the list, adding it when it's new.
    func put(_ task: TaskItem) {
        if tasks.contains(where: { $0.id == task.id }) { replace(task) } else { withAnimation(.snappy) { tasks.append(task) } }
    }

    /// Re-reads what changed (checklist and comment counters move server-side).
    func refresh(_ id: String) async {
        guard let delta = try? await service.fetchTasks(since: since) else { return }
        merge(delta)
    }

    fileprivate func replace(_ task: TaskItem) {
        guard let i = tasks.firstIndex(where: { $0.id == task.id }) else { return }
        withAnimation(.snappy) { tasks[i] = task }
    }
}

// MARK: - Projects, sections, portfolios, teams

extension TasksStore {
    /// A project's custom sections in order (customSections.js: custom only,
    /// by position then creation).
    func sections(inProject id: String) -> [TaskSection] {
        sections.filter { $0.projectId == id && $0.custom }
            .sorted { ($0.position, $0.createdAt) < ($1.position, $1.createdAt) }
    }

    /// Runs a write; on failure shows the error and answers nil.
    private func attempt<T>(_ work: () async throws -> T) async -> T? {
        do { return try await work() } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    private func put(_ project: TaskProject) {
        withAnimation(.snappy) {
            if let i = projects.firstIndex(where: { $0.id == project.id }) { projects[i] = project } else { projects.append(project) }
        }
    }

    /// A project the server answered with (followers, a duplicate) into the list.
    func putProject(_ project: TaskProject) { put(project) }

    /// A team the server answered with (an approval step) into the list.
    func putTeam(_ team: TaskTeam) {
        withAnimation(.snappy) {
            if let i = teams.firstIndex(where: { $0.id == team.id }) { teams[i] = team } else { teams.append(team) }
        }
    }

    @discardableResult
    func createProject(_ body: ProjectBody) async -> TaskProject? {
        guard let made = await attempt({ try await service.createProject(body) }) else { return nil }
        put(made)
        return made
    }

    func updateProject(_ id: String, _ body: ProjectBody) async {
        if let saved = await attempt({ try await service.updateProject(id: id, body) }) { put(saved) }
    }

    func deleteProject(_ id: String) async {
        guard await attempt({ try await service.deleteProject(id: id) }) != nil else { return }
        withAnimation(.snappy) {
            projects.removeAll { $0.id == id }
            tasks.removeAll { $0.projectId == id }
        }
    }

    func setFollowing(_ project: TaskProject, _ follow: Bool) async {
        if let saved = await attempt({ try await service.setFollowing(projectId: project.id, follow) }) { put(saved) }
    }

    /// The project's one status and its note (projectStatus.jsx).
    func setStatus(_ project: TaskProject, _ status: ProjectHealth, note: String) async {
        await updateProject(project.id, ProjectBody(status: status.rawValue, statusNote: note))
    }

    func addSection(to projectId: String, name: String) async {
        let next = (sections(inProject: projectId).last?.position ?? 0) + 1
        let body = SectionBody(projectId: projectId, name: name, position: next, custom: true)
        if let made = await attempt({ try await service.createSection(body) }) {
            withAnimation(.snappy) { sections.append(made) }
        }
    }

    func renameSection(_ section: TaskSection, to name: String) async {
        guard let i = sections.firstIndex(where: { $0.id == section.id }) else { return }
        let before = sections[i]
        sections[i].name = name
        if await attempt({ try await service.updateSection(id: section.id, SectionBody(name: name)) }) == nil { sections[i] = before }
    }

    /// Swaps a section with its neighbour (`offset` -1 up, +1 down).
    func moveSection(_ section: TaskSection, by offset: Int) async {
        var ordered = sections(inProject: section.projectId)
        guard let from = ordered.firstIndex(of: section), ordered.indices.contains(from + offset) else { return }
        ordered.swapAt(from, from + offset)
        for (n, s) in ordered.enumerated() where s.position != n + 1 {
            if let i = sections.firstIndex(where: { $0.id == s.id }) { withAnimation(.snappy) { sections[i].position = n + 1 } }
            _ = await attempt({ try await service.updateSection(id: s.id, SectionBody(position: n + 1)) })
        }
    }

    func deleteSection(_ section: TaskSection) async {
        guard await attempt({ try await service.deleteSection(id: section.id) }) != nil else { return }
        withAnimation(.snappy) {
            sections.removeAll { $0.id == section.id }
            for i in tasks.indices where tasks[i].sectionId == section.id { tasks[i].sectionId = "" }
        }
    }

    /// Files a task under a section ("" = No Section).
    func move(_ task: TaskItem, toSection sectionId: String) async {
        await update(task.id, TaskPatch(sectionId: sectionId)) { $0.sectionId = sectionId }
    }

    @discardableResult
    func createPortfolio(_ body: PortfolioBody) async -> TaskPortfolio? {
        guard let made = await attempt({ try await service.createPortfolio(body) }) else { return nil }
        withAnimation(.snappy) { portfolios.append(made) }
        return made
    }

    func updatePortfolio(_ id: String, _ body: PortfolioBody) async {
        guard let saved = await attempt({ try await service.updatePortfolio(id: id, body) }),
              let i = portfolios.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(.snappy) { portfolios[i] = saved }
    }

    func deletePortfolio(_ id: String) async {
        guard await attempt({ try await service.deletePortfolio(id: id) }) != nil else { return }
        withAnimation(.snappy) { portfolios.removeAll { $0.id == id } }
    }

    @discardableResult
    func createTeam(_ body: TeamBody) async -> TaskTeam? {
        guard let made = await attempt({ try await service.createTeam(body) }) else { return nil }
        withAnimation(.snappy) { teams.append(made) }
        return made
    }

    func updateTeam(_ id: String, _ body: TeamBody) async {
        guard let saved = await attempt({ try await service.updateTeam(id: id, body) }),
              let i = teams.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(.snappy) { teams[i] = saved }
    }

    func deleteTeam(_ id: String) async {
        guard await attempt({ try await service.deleteTeam(id: id) }) != nil else { return }
        withAnimation(.snappy) { teams.removeAll { $0.id == id } }
    }

    // MARK: Dates

    /// Moves a task to another day the way the web calendar does
    /// (calendarMove.js): the due date takes the day and a start date shifts
    /// by the same amount, so the task keeps its length. An undated task just
    /// gets the due date, pulling a later start back to it.
    func moveToDay(_ task: TaskItem, _ day: String) async {
        guard task.dueOn != day else { return }
        var start = task.startOn
        if !task.dueOn.isEmpty, !start.isEmpty,
           let from = TaskDay.date(from: task.dueOn), let to = TaskDay.date(from: day),
           let shift = Calendar.current.dateComponents([.day], from: from, to: to).day {
            start = TaskDay.adding(shift, to: start)
        } else if !start.isEmpty, start > day {
            start = day
        }
        let newStart = start
        await update(task.id, TaskPatch(startOn: newStart == task.startOn ? nil : newStart, dueOn: day)) {
            $0.dueOn = day
            $0.startOn = newStart
        }
    }

    /// Back to Unscheduled: the due date clears, the start stays. A live
    /// repeating task needs its date (SERIES_NEEDS_DUE).
    func unschedule(_ task: TaskItem) async {
        guard task.recurrence == nil else {
            errorMessage = "A repeating task needs a due date. Stop it repeating first."
            return
        }
        await update(task.id, TaskPatch(dueOn: "")) { $0.dueOn = "" }
    }

    /// The Timeline's drag: new dates, with tasks that depend on this one
    /// pushed along by the server, so the whole list is re-read after.
    func reschedule(_ task: TaskItem, startOn: String, dueOn: String) async {
        guard let i = tasks.firstIndex(where: { $0.id == task.id }) else { return }
        let before = tasks[i]
        withAnimation(.snappy) {
            tasks[i].startOn = startOn
            tasks[i].dueOn = dueOn
        }
        do {
            replace(try await service.reschedule(taskId: task.id, startOn: startOn, dueOn: dueOn))
            if let delta = try? await service.fetchTasks(since: since) { merge(delta) }
        } catch {
            replace(before)
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Local edits

extension TasksStore {
    /// Changes a task in place (bulk edits apply their change here first).
    func patchLocally(_ id: String, _ change: (inout TaskItem) -> Void) {
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        change(&tasks[i])
    }
}

// MARK: - Time tracking

extension TasksStore {
    func timeEntries(for taskId: String) async -> [TaskTimeEntry] {
        (try? await service.fetchTimeEntries(taskId: taskId)) ?? []
    }

    func startTimer(_ task: TaskItem) async {
        do {
            let reply = try await service.startTimer(taskId: task.id)
            if let stopped = runningTimer?.entry.taskId, stopped != task.id { await refresh(stopped) }
            withAnimation(.snappy) { runningTimer = reply }
            if let t = reply.task { replace(t) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func stopTimer(note: String = "", billable: Bool? = nil) async {
        do {
            let reply = try await service.stopTimer(note: note, billable: billable)
            withAnimation(.snappy) { runningTimer = nil }
            if let t = reply?.task { replace(t) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func addTime(_ task: TaskItem, _ body: TimeEntryBody) async {
        do {
            if let t = try await service.addTime(taskId: task.id, body).task { replace(t) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Changes an entry's minutes, note or billable; the task's hours are recounted.
    @discardableResult
    func updateTime(_ entry: TaskTimeEntry, _ patch: TimeEntryPatch) async -> Bool {
        do {
            if let t = try await service.updateTime(entryId: entry.id, patch).task { replace(t) }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func deleteTime(_ entry: TaskTimeEntry) async {
        do {
            if let t = try await service.deleteTime(entryId: entry.id) { replace(t) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Grouping rules (ported from tasks/lib.js and tasks/homeRules.js)

/// A titled run of tasks.
struct TaskGroup: Identifiable {
    let id: String
    let title: String
    var tasks: [TaskItem]
}

extension TasksStore {
    /// "Due, then priority, then title" (homeRules.js byDueThenPriority).
    static func byDueThenPriority(_ a: TaskItem, _ b: TaskItem) -> Bool {
        let da = a.dueOn.isEmpty ? "9999" : a.dueOn
        let db = b.dueOn.isEmpty ? "9999" : b.dueOn
        if da != db { return da < db }
        if a.priority.rank != b.priority.rank { return a.priority.rank < b.priority.rank }
        return a.title.localizedStandardCompare(b.title) == .orderedAscending
    }

    /// The four due-date buckets of the Tasks list (lib.js groupTasks 'date'),
    /// always all shown so each can take an inline add.
    static func dueBuckets(_ list: [TaskItem], today: String = TaskDay.today) -> [TaskGroup] {
        let weekEnd = TaskDay.adding(7, to: today)
        var recent: [TaskItem] = [], todayList: [TaskItem] = [], week: [TaskItem] = [], later: [TaskItem] = []
        for t in list.sorted(by: { byDueThenPriority($0, $1) }) {
            if t.dueOn.isEmpty { recent.append(t) }
            else if t.dueOn <= today { todayList.append(t) }
            else if t.dueOn <= weekEnd { week.append(t) }
            else { later.append(t) }
        }
        return [
            TaskGroup(id: "recent", title: "Recently assigned", tasks: recent),
            TaskGroup(id: "today", title: "Do today", tasks: todayList),
            TaskGroup(id: "week", title: "Do next week", tasks: week),
            TaskGroup(id: "later", title: "Do later", tasks: later),
        ]
    }

    /// Grouped by status in STATUS_ORDER, Completed last (project task lists).
    static func statusGroups(_ list: [TaskItem]) -> [TaskGroup] {
        TaskStatus.pickable.compactMap { status in
            let rows = list.filter { $0.status == status || (status == .completed && $0.status == .missed) }
            return rows.isEmpty ? nil : TaskGroup(id: status.rawValue, title: status.label, tasks: rows.sorted { byDueThenPriority($0, $1) })
        }
    }

    /// Home's Tasks card, Upcoming (homeRules.js upcomingGroups): open tasks
    /// due today through `days` ahead, grouped Today / Tomorrow / This week
    /// (to today+6) / Later, then the undated ones under No due date.
    /// Overdue work has its own tab, so it isn't here.
    static func upcomingGroups(_ list: [TaskItem], days: Int = 30, today: String = TaskDay.today) -> [TaskGroup] {
        let tomorrow = TaskDay.adding(1, to: today)
        let weekEnd = TaskDay.adding(6, to: today)
        let end = TaskDay.adding(days, to: today)
        let keys: [(String, String)] = [("today", "Today"), ("tomorrow", "Tomorrow"), ("week", "This week"), ("later", "Later"), ("undated", "No due date")]
        var buckets: [String: [TaskItem]] = [:]
        for t in list where t.isOpen {
            let due = String(t.dueOn.prefix(10))
            let key: String
            if due.isEmpty { key = "undated" }
            else if due < today || due > end { continue }
            else if due == today { key = "today" }
            else if due == tomorrow { key = "tomorrow" }
            else if due <= weekEnd { key = "week" }
            else { key = "later" }
            buckets[key, default: []].append(t)
        }
        return keys.compactMap { key, title in
            guard let rows = buckets[key], !rows.isEmpty else { return nil }
            return TaskGroup(id: key, title: title, tasks: rows.sorted { byDueThenPriority($0, $1) })
        }
    }

    /// Home's four tiles (homeRules.js tileCounts).
    struct TileCounts {
        var overdue = 0, today = 0, week = 0, inProgress = 0
    }

    /// "This week" is today through today+6 (homeRules.js WEEK_LAST).
    static func tileCounts(_ list: [TaskItem], today: String = TaskDay.today) -> TileCounts {
        let weekEnd = TaskDay.adding(6, to: today)
        let open = list.filter(\.isOpen)
        return TileCounts(
            overdue: open.filter { !$0.dueOn.isEmpty && $0.dueOn < today }.count,
            today: open.filter { $0.dueOn == today }.count,
            week: open.filter { !$0.dueOn.isEmpty && $0.dueOn >= today && $0.dueOn <= weekEnd }.count,
            inProgress: open.filter { $0.status == .inProgress }.count
        )
    }
}
