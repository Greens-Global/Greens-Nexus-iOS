import Foundation

/// Everything the Task module reads and writes. Two implementations:
/// `NexusTaskAPI` talks to the Nexus backend (same endpoints as the web's
/// frontend/src/api.js), `SampleTaskService` keeps sample data in memory
/// until the app has Microsoft sign-in.
protocol TaskService: Sendable {
    /// Email of the signed-in person.
    var myEmail: String { get }
    /// True when the data is sample data, so screens can say so.
    var isSample: Bool { get }

    /// Tasks changed since `since` (blank = everything), plus ids to drop.
    func fetchTasks(since: String) async throws -> TaskDelta
    func fetchProjects() async throws -> [TaskProject]
    /// `GET /task-teams`; a task's Team is chosen from its project's teams.
    func fetchTeams() async throws -> [TaskTeam]
    /// `GET /task-portfolios`
    func fetchPortfolios() async throws -> [TaskPortfolio]
    /// `GET /tasks/time/mine?from&to`: the caller's closed entries, days inclusive.
    func fetchMyTime(from: String, to: String) async throws -> [TaskTimeEntry]
    /// `GET /tasks/{id}/attachments`
    func fetchAttachments(taskId: String) async throws -> [TaskAttachment]

    // Projects, sections, portfolios, teams (ProjectModels.swift)
    func createProject(_ body: ProjectBody) async throws -> TaskProject
    func updateProject(id: String, _ body: ProjectBody) async throws -> TaskProject
    /// Soft delete to the Recycle Bin, with the project's tasks.
    func deleteProject(id: String) async throws
    /// `POST` (follow) / `DELETE` (unfollow) `/task-projects/{id}/follow`.
    func setFollowing(projectId: String, _ follow: Bool) async throws -> TaskProject
    func fetchSections() async throws -> [TaskSection]
    func createSection(_ body: SectionBody) async throws -> TaskSection
    func updateSection(id: String, _ body: SectionBody) async throws
    /// The section's tasks fall back to No Section; none are deleted.
    func deleteSection(id: String) async throws
    func createPortfolio(_ body: PortfolioBody) async throws -> TaskPortfolio
    func updatePortfolio(id: String, _ body: PortfolioBody) async throws -> TaskPortfolio
    func deletePortfolio(id: String) async throws
    func createTeam(_ body: TeamBody) async throws -> TaskTeam
    func updateTeam(id: String, _ body: TeamBody) async throws -> TaskTeam
    func deleteTeam(id: String) async throws
    /// The Timeline's move: new dates, with dependent tasks pushed along.
    func reschedule(taskId: String, startOn: String, dueOn: String) async throws -> TaskItem

    // Time tracking (TaskTime.swift)
    /// `GET /tasks/time/running`: the caller's running timer, or nil.
    func fetchRunningTimer() async throws -> TimerReply?
    /// Starts a timer on the task, stopping any other first.
    func startTimer(taskId: String) async throws -> TimerReply
    func stopTimer(note: String, billable: Bool?) async throws -> TimerReply?
    func fetchTimeEntries(taskId: String) async throws -> [TaskTimeEntry]
    func addTime(taskId: String, _ body: TimeEntryBody) async throws -> TimerReply
    func updateTime(entryId: String, _ patch: TimeEntryPatch) async throws -> TimerReply
    func deleteTime(entryId: String) async throws -> TaskItem?

    // Attachments (TaskAttachments.swift)
    /// A file sent inline as a `data:` URL; the server moves it to storage.
    func uploadAttachment(taskId: String, _ file: AttachmentUpload) async throws -> TaskAttachment
    func addWebLink(taskId: String, url: String, name: String) async throws -> TaskAttachment
    func addEgnyteLink(taskId: String, url: String, name: String) async throws -> TaskAttachment
    func deleteAttachment(id: String) async throws
    /// Every version of a file, newest first.
    func fetchVersions(attachmentId: String) async throws -> [TaskAttachment]
    func uploadVersion(attachmentId: String, _ file: AttachmentUpload) async throws -> TaskAttachment

    /// `POST /tasks/bulk`: one change to many tasks (BulkActions.swift).
    func bulkUpdate(ids: [String], _ patch: BulkPatch) async throws -> [TaskItem]

    // Quick create (QuickCreate.swift)
    func importTasks(_ body: TaskImportBody) async throws -> TaskImportReply
    func fetchTemplates() async throws -> [TaskTemplate]
    func useTemplate(id: String, title: String, dueOn: String, projectId: String?) async throws -> TaskItem

    // History and due-date agreement (TaskHistory.swift)
    func fetchActivity(taskId: String) async throws -> [TaskActivity]
    func fetchHistory(taskId: String) async throws -> [FieldChange]
    func confirmDue(taskId: String) async throws -> TaskItem
    func proposeDue(taskId: String, dueOn: String, note: String) async throws -> TaskItem
    func respondDue(taskId: String, accept: Bool, note: String, counterOn: String?) async throws -> TaskItem
    func withdrawDue(taskId: String) async throws -> TaskItem

    func createTask(_ task: NewTask) async throws -> TaskItem
    func updateTask(id: String, patch: TaskPatch) async throws -> TaskItem
    func deleteTask(id: String) async throws

    func fetchComments(taskId: String) async throws -> [TaskComment]
    /// `parentId` replies in that comment's thread ("" = a new comment).
    func addComment(taskId: String, body: String, parentId: String) async throws -> TaskComment

    func fetchChecklist(taskId: String) async throws -> [TaskChecklistItem]
    func addChecklistItem(taskId: String, title: String) async throws
    func setChecklistItem(id: String, done: Bool) async throws
    func deleteChecklistItem(id: String) async throws

    // Task detail parity (TaskDetailExtras.swift)
    /// `PATCH /tasks/comments/{id}`: text (author only), pin, resolve, assignee.
    func editComment(id: String, _ patch: CommentPatch) async throws -> TaskComment
    /// `DELETE /tasks/comments/{id}`: the author's own (a manager's on the web).
    func deleteComment(id: String) async throws
    /// `POST /tasks/comments/{id}/reactions`: toggles the caller's emoji.
    func reactToComment(id: String, emoji: String) async throws -> TaskComment
    /// `PATCH /tasks/checklist/{id}` with a new title.
    func renameChecklistItem(id: String, title: String) async throws
    /// `POST /tasks/checklist/{id}/convert`: the line becomes a subtask.
    func convertChecklistItem(id: String) async throws -> ChecklistConversion
    /// `POST /tasks/{id}/as-template`.
    func saveAsTemplate(taskId: String, _ body: SaveTemplateBody) async throws -> TaskTemplate

    // My Day (MyDay.swift, routers/task_my_day.py). Every route answers the
    // whole list again.
    /// `GET /tasks/my-day?day=`: today's list, suggestions and the carry-over offer.
    func fetchMyDay(day: String) async throws -> MyDayPayload
    /// `POST /tasks/my-day/add` `{day, task_id, pick}`; `pick: false` only un-dismisses.
    func addToMyDay(day: String, taskId: String, pick: Bool) async throws -> MyDayPayload
    /// `POST /tasks/my-day/remove` `{day, task_id}`.
    func removeFromMyDay(day: String, taskId: String) async throws -> MyDayPayload
    /// `PUT /tasks/my-day/order` `{day, task_ids}`: order only.
    func reorderMyDay(day: String, taskIds: [String]) async throws -> MyDayPayload
    /// `POST /tasks/my-day/carry` `{day, accept}`: answers Left From Last Time.
    func carryMyDay(day: String, accept: Bool) async throws -> MyDayPayload

    // Saved views (TaskFilters.swift, routers/task_config.py)
    /// `GET /task-saved-views`: the caller's own task views.
    func fetchSavedViews() async throws -> [TaskSavedView]
    /// `POST /task-saved-views` (SavedViewBody).
    func createSavedView(_ body: SavedViewBody) async throws -> TaskSavedView
    /// `DELETE /task-saved-views/{id}`.
    func deleteSavedView(id: String) async throws

    // Home: Updates feed and bookmarks (TaskUpdates.swift, routers/tasks.py
    // my_task_activity, routers/task_projects.py bookmarks)
    /// `GET /tasks/activity/mine?limit&days`: other people's updates on my
    /// tasks, newest first, already grouped by the server. No cursor: "Load
    /// more" asks again with a bigger `limit` (the server caps it at 100).
    func fetchMyUpdates(limit: Int, days: Int) async throws -> [TaskUpdate]
    /// `POST /tasks/activity/mine/seen`: stamps now and answers the stamp it
    /// replaced (`{seenAt}`, "" = never looked).
    func markUpdatesSeen() async throws -> String
    /// `GET /task-bookmarks`: the caller's starred projects, in order.
    func fetchBookmarks() async throws -> [TaskBookmark]
    /// `POST /task-bookmarks` `{project_id}`; idempotent.
    func addBookmark(projectId: String) async throws -> TaskBookmark
    /// `DELETE /task-bookmarks/{project_id}` (keyed by project, not bookmark).
    func removeBookmark(projectId: String) async throws

    // Batch D: projects, Recycle Bin, people, team approval, email settings
    /// `POST /task-projects/{id}/duplicate` (DuplicateProjectBody).
    func duplicateProject(id: String, _ body: DuplicateProjectBody) async throws -> TaskProject
    /// `POST /task-projects/{id}/followers` `{email}`: an owner or editor adds someone.
    func addProjectFollower(projectId: String, email: String) async throws -> TaskProject
    /// `DELETE /task-projects/{id}/followers/{email}`.
    func removeProjectFollower(projectId: String, email: String) async throws -> TaskProject
    /// `GET /task-recycle?scope=mine`: what the caller binned, plus tasks assigned to them.
    func fetchRecycleBin() async throws -> [RecycleItem]
    /// `POST /task-recycle/{kind}/{id}/restore`; answers how many rows came back.
    func restoreRecycled(kind: String, id: String) async throws -> Int
    /// `DELETE /task-recycle/{kind}/{id}`: gone for good.
    func purgeRecycled(kind: String, id: String) async throws
    /// `GET /tasks/people/{email}`: one person's page.
    func fetchPerson(email: String) async throws -> PersonProfile
    /// `POST /task-teams/{id}/request-approval` (the creator).
    func requestTeamApproval(teamId: String) async throws -> TaskTeam
    /// `POST /task-teams/{id}/approval` `{decision: approved|rejected}` (a manager).
    func decideTeamApproval(teamId: String, approve: Bool) async throws -> TaskTeam
    /// `GET /tasks/notify/me`.
    func fetchMyNotifySettings() async throws -> NotifySettings
    /// `PUT /tasks/notify/me` with the whole prefs object.
    func saveMyNotifyPrefs(_ prefs: NotifyPrefs) async throws -> NotifySettings
    /// `POST /tasks/bulk` `{ids, dates}`: shift / set due / set start / clear due.
    func bulkDates(ids: [String], _ change: BulkDates) async throws -> BulkDatesReply
    /// `POST /tasks/bulk` `{ids, tags_add, tags_remove}`: merged into each task's labels.
    func bulkLabels(ids: [String], add: [String], remove: [String]) async throws -> [TaskItem]
}

/// `GET /tasks/delta` — the incremental load the web store uses instead of
/// shipping the whole workspace on every refresh. `serverTime` is the next
/// call's `since`; `deletedIds` are tasks the caller must drop (trashed, or
/// no longer visible to them).
struct TaskDelta: Decodable {
    var tasks: [TaskItem] = []
    var deletedIds: [String] = []
    var serverTime: String = ""

    enum CodingKeys: String, CodingKey { case tasks, deletedIds, serverTime }

    init(tasks: [TaskItem], deletedIds: [String] = [], serverTime: String = "") {
        self.tasks = tasks
        self.deletedIds = deletedIds
        self.serverTime = serverTime
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tasks = c.value(.tasks, [])
        deletedIds = c.value(.deletedIds, [])
        serverTime = c.text(.serverTime)
    }
}

// MARK: - Live API

/// Task routes over the shared `NexusAPIClient`.
struct NexusTaskAPI: TaskService {
    let client: NexusAPIClient
    let myEmail: String
    var isSample: Bool { false }

    func fetchTasks(since: String) async throws -> TaskDelta {
        try await client.get("/tasks/delta", query: since.isEmpty ? [:] : ["since": since])
    }
    func fetchProjects() async throws -> [TaskProject] { try await client.get("/task-projects") }
    func fetchTeams() async throws -> [TaskTeam] { try await client.get("/task-teams") }
    func createTask(_ task: NewTask) async throws -> TaskItem { try await client.post("/tasks", body: task) }
    func updateTask(id: String, patch: TaskPatch) async throws -> TaskItem { try await client.patch("/tasks/\(id)", body: patch) }
    func deleteTask(id: String) async throws { try await client.delete("/tasks/\(id)") }

    func fetchComments(taskId: String) async throws -> [TaskComment] { try await client.get("/tasks/\(taskId)/comments") }
    func addComment(taskId: String, body: String, parentId: String) async throws -> TaskComment {
        try await client.post("/tasks/\(taskId)/comments", body: ["body": JSONValue.string(body), "parent_id": JSONValue.string(parentId)])
    }

    func fetchChecklist(taskId: String) async throws -> [TaskChecklistItem] { try await client.get("/tasks/\(taskId)/checklist") }
    func addChecklistItem(taskId: String, title: String) async throws {
        try await client.fire("POST", "/tasks/\(taskId)/checklist", body: ["title": JSONValue.string(title)])
    }
    func setChecklistItem(id: String, done: Bool) async throws {
        try await client.fire("PATCH", "/tasks/checklist/\(id)", body: ["done": JSONValue.bool(done)])
    }
    func deleteChecklistItem(id: String) async throws { try await client.delete("/tasks/checklist/\(id)") }
}

// MARK: - Sample data

/// In-memory stand-in with sample tasks so the module is usable before
/// sign-in exists. Screens label it as sample data. Always answers the full
/// list, so the store's merge is exercised the same way as with the API.
final class SampleTaskService: TaskService {
    let myEmail = "me@nexus.app"
    var isSample: Bool { true }

    // Internal so the Recycle Bin and person routes (other files) can read it.
    var tasks: [TaskItem]
    // Internal so the routes in other files (projects, sections, portfolios,
    // teams) can keep their sample state here too.
    var projects: [TaskProject]
    var sections: [TaskSection] = [
        TaskSection(id: "s-prep", projectId: "p-onboarding", name: "Before day one", position: 1),
        TaskSection(id: "s-site", projectId: "p-onboarding", name: "On site", position: 2),
    ]
    /// Logged time, and at most one running timer per person.
    var timeEntries: [TaskTimeEntry] = {
        let today = TaskDay.today
        func at(_ days: Int, _ hour: Int) -> String { "\(TaskDay.adding(days, to: today))T\(String(format: "%02d", hour)):00:00" }
        func entry(_ id: String, _ task: String, _ title: String, _ start: String, _ minutes: Int, note: String = "", billable: Bool = false) -> TaskTimeEntry {
            var e = TaskTimeEntry(id: id, taskId: task, taskTitle: title, startedAt: start, minutes: minutes, note: note, billable: billable)
            e.personId = "me@nexus.app"
            e.endedAt = start
            return e
        }
        return [
            entry("te1", "t2", "Prepare onboarding checklist", at(0, 9), 45),
            entry("te2", "t1", "Review vendor contracts", at(-1, 14), 90, note: "First pass", billable: true),
            entry("te3", "t5", "Draft campaign brief", at(-2, 10), 120),
            entry("te4", "t2", "Prepare onboarding checklist", at(-3, 11), 30),
        ]
    }()
    var activityLog: [LoggedActivity] = []
    var attachments: [TaskAttachment] = {
        let earlier = ISO8601DateFormatter().string(from: .now.addingTimeInterval(-86_400))
        return [
            TaskAttachment(id: "a1", taskId: "t1", name: "Vendor contracts 2026.pdf", kind: "doc", size: "1.2 MB", addedAt: earlier, addedBy: "priya.nair@nexus.app"),
            TaskAttachment(id: "a2", taskId: "t4", name: "Entrance.jpg", kind: "image", size: "3.4 MB", addedAt: earlier, addedBy: "me@nexus.app"),
            TaskAttachment(id: "a3", taskId: "t4", name: "Site map", kind: "link", url: "https://maps.apple.com", addedAt: earlier, addedBy: "me@nexus.app"),
        ]
    }()
    var portfolioList: [TaskPortfolio] = [
        TaskPortfolio(id: "pf-ops", name: "Operations", color: "#5856D6", ownerId: "me@nexus.app", projectIds: ["p-onboarding", "p-audit"]),
        TaskPortfolio(id: "pf-growth", name: "Growth", color: "#00a25b", ownerId: "alex.rivera@nexus.app", projectIds: ["p-marketing"]),
    ]
    var teamList: [TaskTeam] = [
        TaskTeam(id: "tm-field", name: "Field crew", color: "#0F9D8A", projectIds: ["p-onboarding"],
                 memberIds: ["me@nexus.app", "alex.rivera@nexus.app"]),
        TaskTeam(id: "tm-office", name: "Office", color: "#5856D6", projectIds: ["p-onboarding", "p-audit"],
                 memberIds: ["me@nexus.app", "priya.nair@nexus.app"]),
        {
            var t = TaskTeam(id: "tm-photo", name: "Photo walk", color: "#E8930C", projectIds: ["p-marketing"],
                             memberIds: ["me@nexus.app", "alex.rivera@nexus.app"])
            t.approvalStatus = "personal"
            t.createdById = "me@nexus.app"
            return t
        }(),
        {
            var t = TaskTeam(id: "tm-audit", name: "Audit helpers", color: "#DB2777", projectIds: ["p-audit"],
                             memberIds: ["priya.nair@nexus.app", "me@nexus.app"])
            t.approvalStatus = "pending"
            t.createdById = "priya.nair@nexus.app"
            t.requestedAt = ISO8601DateFormatter().string(from: .now.addingTimeInterval(-7200))
            return t
        }(),
    ]
    // Internal so the Updates feed (TaskUpdates.swift) can read the threads.
    var comments: [String: [TaskComment]] = [:]
    private var checklists: [String: [TaskChecklistItem]] = [:]
    /// Templates saved from tasks, with their subtask titles.
    var savedTemplates: [TaskTemplate] = []
    var savedTemplateSubtasks: [String: [String]] = [:]
    /// My Day, one document per day (MyDay.swift): picks, dismissals, order.
    /// Yesterday's picks are seeded so the carry-over offer shows.
    var myDayDocs: [String: SampleMyDayDoc] = [
        TaskDay.adding(-1, to: TaskDay.today): SampleMyDayDoc(added: ["t5", "t6"]),
    ]
    /// Saved views (TaskFilters.swift).
    var savedViewList: [TaskSavedView] = []
    /// Home (TaskUpdates.swift): when the sample was made (the feed's times
    /// count back from it), the Updates seen stamp, and starred projects.
    let bornAt = Date.now
    var updatesSeenAt = ISO8601DateFormatter().string(from: .now.addingTimeInterval(-4 * 3600))
    var bookmarkList: [TaskBookmark] = [TaskBookmark(id: "bm-1", projectId: "p-onboarding", position: 0)]
    /// The Recycle Bin (RecycleBin.swift): binned rows, newest last.
    var recycleBin: [SampleBinned] = SampleBinned.seed
    /// My task email settings (TaskEmailSettings.swift).
    var notifyPrefs = NotifyPrefs()

    init() {
        let me = "me@nexus.app"
        let alex = "alex.rivera@nexus.app"
        let priya = "priya.nair@nexus.app"
        let today = TaskDay.today
        func day(_ n: Int) -> String { TaskDay.adding(n, to: today) }

        projects = [
            {
                var p = TaskProject(id: "p-onboarding", name: "Site onboarding", color: "#579bfc", ownerId: me, memberIds: [me, alex], dueOn: day(21))
                p.status = .onTrack
                p.statusNote = "Keys and accounts are sorted; photos next."
                p.statusSetBy = alex
                p.statusSetAt = ISO8601DateFormatter().string(from: .now.addingTimeInterval(-86_400))
                p.followerIds = [me]
                p.startOn = day(-7)
                return p
            }(),
            TaskProject(id: "p-audit", name: "Quarterly audit", color: "#fdab3d", ownerId: priya, memberIds: [me, priya], dueOn: day(9)),
            TaskProject(id: "p-marketing", name: "Spring campaign", color: "#00a25b", ownerId: alex, memberIds: [alex, me]),
        ]

        func task(_ id: String, _ title: String, due: String = "", status: TaskStatus = .notStarted,
                  priority: TaskPriority = .medium, assignees: [String] = [me], project: String = "",
                  parent: String = "", done: Bool = false, description: String = "") -> TaskItem {
            var t = TaskItem(id: id, title: title)
            t.dueOn = due
            t.status = done ? .completed : status
            t.priority = priority
            t.assigneeIds = assignees
            t.projectId = project
            t.parentTaskId = parent
            t.completed = done
            t.description = description
            t.createdBy = me
            t.ownerId = me
            return t
        }

        tasks = [
            task("t1", "Review vendor contracts", due: day(-2), priority: .urgent, project: "p-audit",
                 description: "Check renewal dates and flag anything auto-renewing this quarter."),
            task("t2", "Prepare onboarding checklist", due: day(0), status: .inProgress, priority: .high, project: "p-onboarding"),
            task("t3", "Send weekly status update", due: day(0), status: .recurring),
            task("t4", "Collect site photos", due: day(1), project: "p-onboarding"),
            task("t5", "Draft campaign brief", due: day(4), status: .inProgress, project: "p-marketing"),
            task("t6", "Reconcile expense reports", due: day(6), priority: .high, project: "p-audit"),
            task("t7", "Plan team offsite", due: day(18), priority: .low),
            task("t8", "Update emergency contacts", assignees: [me]),
            task("t9", "Book photographer", due: day(3), assignees: [alex], project: "p-marketing"),
            task("t10", "Share audit findings", due: day(8), assignees: [priya], project: "p-audit"),
            task("t11", "Order safety signage", due: day(-5), project: "p-onboarding", done: true),
            task("t12", "Confirm venue", due: day(2), parent: "t7"),
        ]
        if let i = tasks.firstIndex(where: { $0.id == "t7" }) { tasks[i].subtaskIds = ["t12"] }
        func edit(_ id: String, _ change: (inout TaskItem) -> Void) {
            if let i = tasks.firstIndex(where: { $0.id == id }) { change(&tasks[i]) }
        }
        edit("t1") {
            $0.tags = ["Finance", "Contracts"]
            $0.followerIds = [priya]
            $0.estimateHours = 3
            $0.approvalStatus = .pending
            $0.teamId = "tm-office"
        }
        edit("t2") {
            $0.teamId = "tm-field"
            $0.startOn = TaskDay.adding(-2, to: today)
            $0.estimateHours = 1.5
            $0.actualHours = 0.75
            $0.followerIds = [alex]
        }
        edit("t3") {
            var r = TaskRecurrence(freq: .weekly)
            r.daysOfWeek = [Calendar.current.component(.weekday, from: .now) - 1]
            $0.recurrence = r
            $0.tags = ["Reporting"]
        }
        edit("t4") {
            $0.blockedByIds = ["t2"]
            $0.dependencyTypes = ["t2": "FS"]
        }
        edit("t6") { $0.isMilestone = true }
        edit("t1") { $0.attachmentIds = ["a1"] }
        edit("t4") { $0.attachmentIds = ["a2", "a3"]; $0.sectionId = "s-site"; $0.startOn = day(0) }
        edit("t2") { $0.sectionId = "s-prep" }
        // Due-date agreement examples: someone set my date (confirm or
        // propose), and Alex asks me to approve an extension.
        edit("t6") { $0.dueAgreement = "pending"; $0.requesterId = priya }
        edit("t9") {
            $0.dueAgreement = "extension_requested"
            $0.dueProposal = DueProposal(dueOn: day(10), by: alex, note: "Photographer is booked until next week", kind: "extension", approvers: [me])
            $0.followerIds = [me]
        }
        edit("t1") { $0.startOn = day(-6) }
        edit("t5") { $0.startOn = day(-1) }

        checklists["t2"] = [
            TaskChecklistItem(id: "c1", taskId: "t2", title: "Laptop and accounts", done: true, position: 1),
            TaskChecklistItem(id: "c2", taskId: "t2", title: "Site keys and access codes", done: false, position: 2),
            TaskChecklistItem(id: "c3", taskId: "t2", title: "Safety walkthrough", done: false, position: 3),
        ]
        comments["t1"] = [
            {
                var c = TaskComment(id: "m1", taskId: "t1", authorId: priya, body: "Two of these renew on the 1st, worth starting there.",
                                    createdAt: ISO8601DateFormatter().string(from: .now.addingTimeInterval(-7200)))
                c.reactions = ["👍": [me, alex]]
                c.assigneeId = me
                return c
            }(),
            {
                var c = TaskComment(id: "m2", taskId: "t1", authorId: me, body: "Legal has the signed copies.",
                                    createdAt: ISO8601DateFormatter().string(from: .now.addingTimeInterval(-3600)))
                c.pinned = true
                return c
            }(),
            {
                var c = TaskComment(id: "m3", taskId: "t1", authorId: alex, body: "Can someone confirm the insurance rider?",
                                    createdAt: ISO8601DateFormatter().string(from: .now.addingTimeInterval(-86_400)))
                c.assigneeId = priya
                c.resolvedAt = ISO8601DateFormatter().string(from: .now.addingTimeInterval(-40_000))
                c.resolvedBy = priya
                return c
            }(),
        ]
        for id in checklists.keys { recount(id) }
        for (id, list) in comments { setTask(id) { $0.commentIds = list.map(\.id) } }
    }

    func fetchTasks(since: String) async throws -> TaskDelta { TaskDelta(tasks: tasks) }

    /// Activity and field history the server would write.
    struct LoggedActivity {
        var taskId: String
        var activity: TaskActivity
        var change: FieldChange?
    }

    func log(_ taskId: String, type: String, detail: String, change: FieldChange? = nil) {
        let id = UUID().uuidString
        activityLog.append(LoggedActivity(taskId: taskId,
                                          activity: TaskActivity(id: id, type: type, actorId: myEmail,
                                                                 at: ISO8601DateFormatter().string(from: .now), detail: detail),
                                          change: change))
    }

    /// One activity line (and field change) per field the update touched.
    private func logChanges(from old: TaskItem, to new: TaskItem) {
        func record(_ field: String, _ label: String, _ from: String, _ to: String, detail: String, type: String = "field_changed") {
            guard from != to else { return }
            log(new.id, type: type, detail: detail,
                change: FieldChange(id: UUID().uuidString, actorId: myEmail, field: field, label: label,
                                    from: from.isEmpty ? .null : .string(from), to: to.isEmpty ? .null : .string(to)))
        }
        record("title", "Title", old.title, new.title, detail: "renamed the task to “\(new.title)”")
        record("status", "Status", old.status.rawValue, new.status.rawValue,
               detail: "changed the status to \(new.status.label)", type: new.completed && !old.completed ? "completed" : "status_changed")
        record("priority", "Priority", old.priority.rawValue, new.priority.rawValue, detail: "changed the priority to \(new.priority.label)")
        record("dueOn", "Due Date", old.dueOn, new.dueOn,
               detail: new.dueOn.isEmpty ? "removed the due date" : "changed the due date to \(TaskDay.label(for: new.dueOn))", type: "due_changed")
        record("startOn", "Start Date", old.startOn, new.startOn,
               detail: new.startOn.isEmpty ? "removed the start date" : "changed the start date to \(TaskDay.label(for: new.startOn))")
        record("assigneeIds", "Assignee", old.assigneeIds.joined(separator: ","), new.assigneeIds.joined(separator: ","),
               detail: new.assigneeIds.isEmpty ? "unassigned the task" : "assigned it to \(new.assigneeIds.map { TaskPeople.displayName(for: $0) }.joined(separator: ", "))",
               type: "assignee_changed")
        record("projectId", "Project", old.projectId, new.projectId, detail: "moved the task to another project", type: "moved")
        record("sectionId", "Section", old.sectionId, new.sectionId, detail: "moved the task to another section")
    }

    func setDueAgreement(_ id: String, agreement: String, proposal: DueProposal?) {
        setTask(id) {
            $0.dueAgreement = agreement
            $0.dueProposal = proposal
        }
    }

    /// The server keeps a task's list of attachment ids.
    func setAttachmentIds(_ id: String, _ ids: [String]) {
        setTask(id) { $0.attachmentIds = ids }
    }

    /// The server recounts a task's hours from its time entries.
    func setActualHours(_ id: String, _ hours: Double?) {
        setTask(id) { $0.actualHours = hours }
    }
    func fetchProjects() async throws -> [TaskProject] { projects }

    func fetchTeams() async throws -> [TaskTeam] { teamList }

    func createTask(_ new: NewTask) async throws -> TaskItem {
        var t = TaskItem(id: UUID().uuidString, title: new.title)
        t.description = new.description
        t.status = new.status
        t.priority = new.priority
        t.assigneeIds = new.assigneeIds
        t.projectId = new.projectId
        t.parentTaskId = new.parentTaskId
        t.dueOn = new.dueOn
        t.startOn = new.startOn
        t.followerIds = new.followerIds
        t.teamId = new.teamId
        t.tags = new.tags
        t.estimateHours = new.estimateHours
        t.recurrence = new.recurrence
        t.sectionId = new.sectionId
        t.createdBy = myEmail
        t.ownerId = new.ownerId.isEmpty ? myEmail : new.ownerId
        t.createdAt = ISO8601DateFormatter().string(from: .now)
        tasks.append(t)
        if !new.parentTaskId.isEmpty { setTask(new.parentTaskId) { $0.subtaskIds.append(t.id) } }
        return t
    }

    func updateTask(id: String, patch: TaskPatch) async throws -> TaskItem {
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { throw NexusAPIError(status: 404, payload: Data(#"{"detail":"Task not found"}"#.utf8)) }
        var t = tasks[i]
        if let v = patch.title { t.title = v }
        if let v = patch.description { t.description = v }
        if let v = patch.priority { t.priority = v }
        if let v = patch.assigneeIds { t.assigneeIds = v }
        if let v = patch.projectId { t.projectId = v }
        if let v = patch.startOn { t.startOn = v }
        if let v = patch.dueOn { t.dueOn = v }
        if let v = patch.followerIds { t.followerIds = v }
        if let v = patch.ownerId { t.ownerId = v }
        if let v = patch.projectIds { t.projectIds = v }
        if let v = patch.teamId { t.teamId = v }
        if let v = patch.tags { t.tags = v }
        if let v = patch.estimateHours { t.estimateHours = v }
        if let v = patch.recurrence { t.recurrence = v }
        if let v = patch.isMilestone { t.isMilestone = v }
        if let v = patch.approvalStatus { t.approvalStatus = v }
        if let v = patch.blockedByIds { t.blockedByIds = v }
        if let v = patch.dependencyTypes { t.dependencyTypes = v }
        if let v = patch.sectionId { t.sectionId = v }
        // Starting work fills the start date, as the server does.
        if let v = patch.status, v != .notStarted, t.startOn.isEmpty { t.startOn = TaskDay.today }
        // Status and completion move together, as the server keeps them.
        if let v = patch.status {
            t.status = v
            t.completed = v == .completed
        }
        if let v = patch.completed {
            t.completed = v
            if v { t.status = .completed } else if t.status == .completed { t.status = .notStarted }
        }
        t.completedAt = t.completed ? ISO8601DateFormatter().string(from: .now) : ""
        logChanges(from: tasks[i], to: t)
        tasks[i] = t
        return t
    }

    /// To the Recycle Bin, with its subtasks (restored together).
    func deleteTask(id: String) async throws {
        guard let task = tasks.first(where: { $0.id == id }) else { return }
        let parent = task.parentTaskId
        let subtasks = tasks.filter { $0.parentTaskId == id }
        tasks.removeAll { $0.id == id || $0.parentTaskId == id }
        if !parent.isEmpty { setTask(parent) { $0.subtaskIds.removeAll { $0 == id } } }
        bin(.task(task), name: task.title, detail: projects.first { $0.id == task.projectId }?.name ?? "", with: subtasks)
    }

    func fetchComments(taskId: String) async throws -> [TaskComment] { comments[taskId] ?? [] }

    func addComment(taskId: String, body: String, parentId: String) async throws -> TaskComment {
        var c = TaskComment(id: UUID().uuidString, taskId: taskId, authorId: myEmail, body: body,
                            createdAt: ISO8601DateFormatter().string(from: .now))
        // A reply to a reply joins the root's thread, as the server does.
        let parent = comments[taskId, default: []].first { $0.id == parentId }
        c.parentId = parent.map { $0.parentId.isEmpty ? $0.id : $0.parentId } ?? ""
        log(taskId, type: "commented", detail: c.parentId.isEmpty ? "commented" : "replied to a comment")
        comments[taskId, default: []].append(c)
        setTask(taskId) { $0.commentIds.append(c.id) }
        return c
    }

    func fetchChecklist(taskId: String) async throws -> [TaskChecklistItem] {
        (checklists[taskId] ?? []).sorted { $0.position < $1.position }
    }

    func addChecklistItem(taskId: String, title: String) async throws {
        let next = (checklists[taskId]?.map(\.position).max() ?? 0) + 1
        checklists[taskId, default: []].append(TaskChecklistItem(id: UUID().uuidString, taskId: taskId, title: title, done: false, position: next))
        recount(taskId)
    }

    func setChecklistItem(id: String, done: Bool) async throws {
        for (taskId, items) in checklists {
            if let i = items.firstIndex(where: { $0.id == id }) {
                checklists[taskId]?[i].done = done
                recount(taskId)
            }
        }
    }

    func deleteChecklistItem(id: String) async throws {
        for taskId in checklists.keys {
            checklists[taskId]?.removeAll { $0.id == id }
            recount(taskId)
        }
    }

    // MARK: Comment and checklist actions (TaskDetailExtras.swift)

    private func commentIndex(_ id: String) throws -> (String, Int) {
        for (taskId, list) in comments {
            if let i = list.firstIndex(where: { $0.id == id }) { return (taskId, i) }
        }
        throw NexusAPIError(status: 404, payload: Data(#"{"detail":"Comment not found"}"#.utf8))
    }

    func editComment(id: String, _ patch: CommentPatch) async throws -> TaskComment {
        let (taskId, i) = try commentIndex(id)
        var c = comments[taskId]![i]
        if let body = patch.body {
            guard c.authorId == myEmail else {
                throw NexusAPIError(status: 403, payload: Data(#"{"detail":"Only the author can edit a comment."}"#.utf8))
            }
            c.body = body
            c.editedAt = ISO8601DateFormatter().string(from: .now)
        }
        if let v = patch.pinned { c.pinned = v }
        if let who = patch.assigneeEmail, who != c.assigneeId {
            // A hand-off reopens the item, as the server does.
            c.assigneeId = who
            c.resolvedAt = ""
            c.resolvedBy = ""
            log(taskId, type: "comment_assigned", detail: who.isEmpty ? "cleared a comment's assignee" : "assigned a comment to \(who)")
        }
        if let v = patch.resolved, v != c.isResolved {
            c.resolvedAt = v ? ISO8601DateFormatter().string(from: .now) : ""
            c.resolvedBy = v ? myEmail : ""
            log(taskId, type: v ? "comment_resolved" : "comment_reopened", detail: v ? "resolved a comment" : "reopened a comment")
        }
        comments[taskId]![i] = c
        return c
    }

    func deleteComment(id: String) async throws {
        let (taskId, i) = try commentIndex(id)
        guard comments[taskId]![i].authorId == myEmail else {
            throw NexusAPIError(status: 403, payload: Data(#"{"detail":"Only the author or a manager can delete a comment."}"#.utf8))
        }
        guard !comments[taskId]!.contains(where: { $0.parentId == id }) else {
            throw NexusAPIError(status: 409, payload: Data(#"{"detail":"This comment has replies. Delete the replies first, or ask a manager."}"#.utf8))
        }
        comments[taskId]!.remove(at: i)
        setTask(taskId) { $0.commentIds.removeAll { $0 == id } }
    }

    func reactToComment(id: String, emoji: String) async throws -> TaskComment {
        guard TaskComment.reactionChoices.contains(emoji) else {
            throw NexusAPIError(status: 422, payload: Data(#"{"detail":"That reaction is not offered here"}"#.utf8))
        }
        let (taskId, i) = try commentIndex(id)
        var people = comments[taskId]![i].reactions[emoji] ?? []
        if people.contains(myEmail) { people.removeAll { $0 == myEmail } } else { people.append(myEmail) }
        comments[taskId]![i].reactions[emoji] = people.isEmpty ? nil : people
        return comments[taskId]![i]
    }

    func renameChecklistItem(id: String, title: String) async throws {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw NexusAPIError(status: 422, payload: Data(#"{"detail":"A checklist item needs a title"}"#.utf8))
        }
        for (taskId, items) in checklists {
            if let i = items.firstIndex(where: { $0.id == id }) { checklists[taskId]?[i].title = String(name.prefix(500)) }
        }
    }

    func convertChecklistItem(id: String) async throws -> ChecklistConversion {
        let found = checklists.first { $0.value.contains { $0.id == id } }
        guard let taskId = found?.key, let item = found?.value.first(where: { $0.id == id }),
              let parent = tasks.first(where: { $0.id == taskId }) else {
            throw NexusAPIError(status: 409, payload: Data(#"{"detail":"That checklist item is no longer there - someone removed it or already made it a subtask."}"#.utf8))
        }
        // Started the way Add Subtask starts one: the parent's project, team,
        // collaborators, priority and assignees; a ticked line is born done.
        var sub = try await createTask(NewTask(title: item.title, status: item.done ? .completed : .notStarted,
                                               priority: parent.priority, assigneeIds: parent.assigneeIds,
                                               followerIds: parent.followerIds, projectId: parent.projectId,
                                               teamId: parent.teamId, parentTaskId: parent.id))
        if item.done {
            setTask(sub.id) { $0.completed = true; $0.completedAt = ISO8601DateFormatter().string(from: .now) }
            sub.completed = true
        }
        checklists[taskId]?.removeAll { $0.id == id }
        recount(taskId)
        log(taskId, type: "checklist_converted", detail: "made checklist item \"\(item.title)\" a subtask")
        return ChecklistConversion(subtask: sub, task: tasks.first { $0.id == taskId } ?? parent)
    }

    private func recount(_ taskId: String) {
        let items = checklists[taskId] ?? []
        setTask(taskId) {
            $0.checklistTotal = items.count
            $0.checklistDone = items.filter(\.done).count
        }
    }

    private func setTask(_ id: String, _ change: (inout TaskItem) -> Void) {
        if let i = tasks.firstIndex(where: { $0.id == id }) { change(&tasks[i]) }
    }
}
