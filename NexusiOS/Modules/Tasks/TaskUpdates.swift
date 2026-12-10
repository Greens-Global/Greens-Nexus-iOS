import SwiftUI

// The Updates card on the Tasks Home and the bookmarks behind its Bookmarks
// card: models, routes (live and sample), the store's state, the wording
// (updatesText.js) and the card itself (HomeUpdates.jsx).
//
// GET /tasks/activity/mine answers UPDATES, not raw activity: one person's
// burst of edits on one task is one row whose `parts` say what happened,
// what is aimed at me is `forYou`, and `ask` says whether it still waits on
// me ("open") or how it was answered ("Replied", "Resolved", ...).

// MARK: - Models

/// One thing that happened in an update (`{kind, count, detail, left}`).
struct TaskUpdatePart: Hashable, Decodable {
    var kind: String
    var count: Int = 1
    var detail: String = ""
    /// `unblocked` only: how many blockers are still open.
    var left: Int = 0

    enum CodingKeys: String, CodingKey { case kind, count, detail, left }

    init(kind: String, count: Int = 1, detail: String = "", left: Int = 0) {
        self.kind = kind
        self.count = count
        self.detail = detail
        self.left = left
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = c.text(.kind)
        count = max(1, c.integer(.count, 1))
        detail = c.text(.detail)
        left = c.integer(.left)
    }
}

/// The comment an update's buttons act on (`comment`).
struct TaskUpdateComment: Hashable, Decodable {
    var id: String
    /// The thread a reply joins (the root comment's id).
    var threadId: String
    var liked = false
    /// A top-level comment handed to me and still open.
    var canResolve = false

    enum CodingKeys: String, CodingKey { case id, threadId, liked, canResolve }

    init(id: String, threadId: String, liked: Bool = false, canResolve: Bool = false) {
        self.id = id
        self.threadId = threadId
        self.liked = liked
        self.canResolve = canResolve
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.text(.id)
        threadId = c.text(.threadId, id)
        if threadId.isEmpty { threadId = id }
        liked = c.value(.liked, false)
        canResolve = c.value(.canResolve, false)
    }
}

/// One row of `GET /tasks/activity/mine`.
struct TaskUpdate: Identifiable, Hashable, Decodable {
    var id: String
    var type: String = ""
    var actorId: String = ""
    /// ISO timestamp of the newest event in the row.
    var at: String = ""
    var detail: String = ""
    var entityCode: String = ""
    var entityTitle: String = ""
    var taskId: String = ""
    /// "assignee" | "owner" | "collaborator" | "mentioned".
    var relation: String = ""
    var forYou = false
    /// "" (nothing asked), "open", or how it was answered.
    var ask: String = ""
    /// The comment's text as one plain line.
    var preview: String = ""
    var parts: [TaskUpdatePart] = []
    var comment: TaskUpdateComment?
    /// Several people folded into one row (client-side, foldByTask).
    var actors: [String] = []

    enum CodingKeys: String, CodingKey {
        case id, type, actorId, at, detail, entityId, entityCode, entityTitle, taskId, relation, forYou, ask, preview, parts, comment
    }

    init(id: String, actorId: String, at: String, taskId: String, title: String, parts: [TaskUpdatePart]) {
        self.id = id
        self.actorId = actorId
        self.at = at
        self.taskId = taskId
        self.entityTitle = title
        self.parts = parts
        self.type = "update"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.text(.id, UUID().uuidString)
        type = c.text(.type)
        actorId = c.text(.actorId)
        at = c.text(.at)
        detail = c.text(.detail)
        entityCode = c.text(.entityCode)
        entityTitle = c.text(.entityTitle)
        taskId = c.text(.taskId, c.text(.entityId))
        relation = c.text(.relation)
        forYou = c.value(.forYou, false)
        ask = c.text(.ask)
        preview = c.text(.preview)
        parts = c.value(.parts, [])
        comment = c.value(.comment, TaskUpdateComment?.none)
    }

    var date: Date? { NexusTime.timestamp(at) }
    /// An ask that has been dealt with.
    var isAnswered: Bool { !ask.isEmpty && ask != "open" }
    /// Still needs me: an open ask, or a task of mine that was just unblocked.
    var needsMe: Bool { forYou && !isAnswered }
    var kinds: Set<String> { Set(parts.map(\.kind)) }
    /// An extension or a proposed date still waiting on my answer.
    var dateAsk: Bool { ask == "open" && !kinds.isDisjoint(with: ["extension_ask", "date_ask"]) }
}

/// `{id, projectId, position}` from `/task-bookmarks`.
struct TaskBookmark: Identifiable, Hashable, Decodable {
    var id: String
    var projectId: String
    var position: Double = 0

    enum CodingKeys: String, CodingKey { case id, projectId, position }

    init(id: String, projectId: String, position: Double) {
        self.id = id
        self.projectId = projectId
        self.position = position
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        projectId = c.text(.projectId)
        id = c.text(.id, projectId)
        position = c.number(.position)
    }
}

/// `{seenAt}` from the seen route.
private struct UpdatesSeenReply: Decodable {
    var seenAt: String
    enum CodingKeys: String, CodingKey { case seenAt }
    init(from decoder: Decoder) throws {
        seenAt = (try? decoder.container(keyedBy: CodingKeys.self).text(.seenAt)) ?? ""
    }
}

/// `BookmarkBody`.
private struct BookmarkBody: Encodable {
    var projectId: String
    enum CodingKeys: String, CodingKey { case projectId = "project_id" }
}

// MARK: - Live routes

extension NexusTaskAPI {
    func fetchMyUpdates(limit: Int, days: Int) async throws -> [TaskUpdate] {
        try await client.get("/tasks/activity/mine", query: ["limit": String(limit), "days": String(days)])
    }
    func markUpdatesSeen() async throws -> String {
        let reply: UpdatesSeenReply = try await client.post("/tasks/activity/mine/seen")
        return reply.seenAt
    }
    func fetchBookmarks() async throws -> [TaskBookmark] { try await client.get("/task-bookmarks") }
    func addBookmark(projectId: String) async throws -> TaskBookmark {
        try await client.post("/task-bookmarks", body: BookmarkBody(projectId: projectId))
    }
    func removeBookmark(projectId: String) async throws { try await client.delete("/task-bookmarks/\(projectId)") }
}

// MARK: - Sample routes

extension SampleTaskService {
    /// A feed the way the server builds one (my_task_activity), over the
    /// sample's tasks and comment threads: other people's comments on my
    /// tasks (an ask when the comment is handed to me), Alex's extension
    /// request, an assignment, status and date moves. Whether an ask is
    /// still open is read from the live sample state, so answering on a row
    /// moves it to Answered just as the server would.
    func fetchMyUpdates(limit: Int, days: Int) async throws -> [TaskUpdate] {
        let all = try await fetchTasks(since: "").tasks
        let byId = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let me = myEmail
        let iso = ISO8601DateFormatter()
        func at(hoursAgo: Double) -> String { iso.string(from: bornAt.addingTimeInterval(-hoursAgo * 3600)) }
        let usFormat = DateFormatter()
        usFormat.locale = Locale(identifier: "en_US_POSIX")
        usFormat.dateFormat = "MM/dd/yyyy"
        /// The server writes due details with US dates.
        func us(_ iso: String) -> String { TaskDay.date(from: iso).map(usFormat.string(from:)) ?? iso }
        func relation(_ t: TaskItem) -> String {
            if t.assigneeIds.contains(me) { return "assignee" }
            if t.ownerId == me { return "owner" }
            if t.followerIds.contains(me) { return "collaborator" }
            return "mentioned"
        }
        func make(_ id: String, _ actor: String, _ when: String, _ taskId: String, _ parts: [TaskUpdatePart]) -> TaskUpdate? {
            guard let t = byId[taskId] else { return nil }
            var u = TaskUpdate(id: id, actorId: actor, at: when, taskId: taskId, title: t.title, parts: parts)
            u.entityCode = t.code
            u.relation = relation(t)
            return u
        }
        /// I commented on the task after `when` (an ask is then Replied).
        func iReplied(_ taskId: String, after when: String) -> Bool {
            let since = NexusTime.timestamp(when) ?? .distantPast
            return (comments[taskId] ?? []).contains { $0.authorId == me && (NexusTime.timestamp($0.createdAt) ?? .distantPast) > since }
        }

        var out: [TaskUpdate] = []

        // Comments by other people on my tasks.
        for (taskId, list) in comments {
            guard let t = byId[taskId], relation(t) != "mentioned" else { continue }
            for c in list where c.authorId != me && c.parentId.isEmpty {
                let handed = c.assigneeId == me
                let mentioned = c.body.contains(me)
                var parts: [TaskUpdatePart] = []
                if mentioned { parts.append(TaskUpdatePart(kind: "mentioned_you")) }
                if handed { parts.append(TaskUpdatePart(kind: "comment_for_you")) }
                parts.append(TaskUpdatePart(kind: "commented"))
                guard var u = make("c-\(c.id)", c.authorId, c.createdAt, taskId, parts) else { continue }
                u.preview = c.body
                u.comment = TaskUpdateComment(id: c.id, threadId: c.id,
                                              liked: (c.reactions["👍"] ?? []).contains(me),
                                              canResolve: handed && !c.isResolved)
                if handed || mentioned {
                    u.forYou = true
                    u.ask = c.isResolved ? "Resolved" : iReplied(taskId, after: c.createdAt) ? "Replied"
                        : t.completed ? "Completed" : "open"
                }
                out.append(u)
            }
        }

        // Alex asks me to approve an extension on Book photographer.
        if var u = make("x-t9", "alex.rivera@nexus.app", at(hoursAgo: 3), "t9",
                        [TaskUpdatePart(kind: "extension_ask",
                                        detail: "asked to extend the due date from \(us(TaskDay.adding(3, to: TaskDay.today))) to \(us(TaskDay.adding(10, to: TaskDay.today)))")]) {
            u.forYou = true
            u.ask = byId["t9"]?.dueProposal?.kind == "extension" ? "open" : "Answered"
            u.relation = "mentioned"
            out.append(u)
        }

        // Alex handed me Collect site photos yesterday.
        if var u = make("a-t4", "alex.rivera@nexus.app", at(hoursAgo: 27), "t4", [TaskUpdatePart(kind: "assigned_you")]),
           let t = byId["t4"] {
            u.forYou = true
            u.ask = t.completed ? "Completed" : t.status != .notStarted ? "Started" : "open"
            out.append(u)
        }

        // Headline changes on my tasks.
        let alex = "alex.rivera@nexus.app", priya = "priya.nair@nexus.app"
        let today = TaskDay.today
        let more: [TaskUpdate?] = [
            make("s-t5", alex, at(hoursAgo: 50), "t5", [TaskUpdatePart(kind: "status", detail: "changed status to in_progress")]),
            make("d-t6", priya, at(hoursAgo: 74), "t6",
                 [TaskUpdatePart(kind: "due", detail: "changed the due date from \(us(TaskDay.adding(3, to: today))) to \(us(TaskDay.adding(6, to: today))) - extension #2")]),
            make("r-t1", priya, at(hoursAgo: 98), "t1", [TaskUpdatePart(kind: "resolved"), TaskUpdatePart(kind: "attached", count: 2)]),
            make("k-t2", alex, at(hoursAgo: 122), "t2",
                 [TaskUpdatePart(kind: "status", detail: "changed status to in_progress"),
                  TaskUpdatePart(kind: "checklist", detail: "checked off \"Laptop and accounts\"")]),
            make("m-t1", priya, at(hoursAgo: 220), "t1",
                 [TaskUpdatePart(kind: "due", detail: "changed the due date from \(us(TaskDay.adding(1, to: today))) to \(us(TaskDay.adding(-2, to: today)))")]),
            make("a-t8", priya, at(hoursAgo: 260), "t8", [TaskUpdatePart(kind: "assigned_you")]),
        ]
        for case var u? in more {
            if u.kinds.contains("assigned_you") {
                u.forYou = true
                u.ask = byId[u.taskId].map { $0.completed ? "Completed" : $0.status != .notStarted ? "Started" : "open" } ?? "open"
            }
            out.append(u)
        }

        let since = Date.now.addingTimeInterval(-Double(max(1, min(days, 90))) * 86_400)
        return out
            .filter { ($0.date ?? .distantPast) >= since }
            .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
            .prefix(max(1, min(limit, 100)))
            .map { $0 }
    }

    func markUpdatesSeen() async throws -> String {
        let before = updatesSeenAt
        updatesSeenAt = ISO8601DateFormatter().string(from: .now)
        return before
    }

    func fetchBookmarks() async throws -> [TaskBookmark] {
        bookmarkList.filter { b in projects.contains { $0.id == b.projectId } }.sorted { $0.position < $1.position }
    }

    func addBookmark(projectId: String) async throws -> TaskBookmark {
        guard projects.contains(where: { $0.id == projectId }) else {
            throw NexusAPIError(status: 404, payload: Data(#"{"detail":"Project not found"}"#.utf8))
        }
        if let existing = bookmarkList.first(where: { $0.projectId == projectId }) { return existing }
        let b = TaskBookmark(id: UUID().uuidString, projectId: projectId, position: (bookmarkList.map(\.position).max() ?? -1) + 1)
        bookmarkList.append(b)
        return b
    }

    func removeBookmark(projectId: String) async throws {
        bookmarkList.removeAll { $0.projectId == projectId }
    }
}

// MARK: - Store

/// Home's Updates feed as last read.
struct TaskUpdatesState {
    /// nil until the first read lands.
    var items: [TaskUpdate]?
    var failed = false
    /// How many rows to ask for; Load more adds 30, up to the server's 100.
    var limit = 30
    /// The seen stamp this visit replaced: newer rows are New. nil = not
    /// known yet, "" = never looked.
    var seenAt: String?

    /// More may be there: the last read filled its limit.
    var canLoadMore: Bool { (items?.count ?? 0) >= limit && limit < 100 }

    func isNew(_ u: TaskUpdate) -> Bool {
        guard let seenAt, let seen = NexusTime.timestamp(seenAt), let d = u.date else { return false }
        return d > seen
    }
}

extension TasksStore {
    static let updatesDays = 14

    func loadUpdates() async {
        do {
            let rows = try await service.fetchMyUpdates(limit: updates.limit, days: Self.updatesDays)
            updates.items = rows
            updates.failed = false
        } catch {
            updates.failed = true
        }
    }

    /// A Home visit: read the feed, then stamp it seen; the stamp it
    /// replaces marks what is New for the rest of the visit.
    func visitUpdates() async {
        await loadUpdates()
        guard updates.items != nil, let before = try? await service.markUpdatesSeen() else { return }
        updates.seenAt = before
    }

    func loadMoreUpdates() async {
        updates.limit = min(100, updates.limit + 30)
        await loadUpdates()
    }

    // Row answers. Each writes, then re-reads the feed (the server decides
    // what is answered); a failure is thrown to the row, which says so.

    func replyToUpdate(_ u: TaskUpdate, text: String) async throws {
        guard let c = u.comment else { return }
        let escaped = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\n", with: "<br>")
        _ = try await service.addComment(taskId: u.taskId, body: "<p>\(escaped)</p>", parentId: c.threadId)
        await refresh(u.taskId)
        await loadUpdates()
    }

    func likeUpdate(_ u: TaskUpdate) async throws {
        guard let c = u.comment else { return }
        _ = try await service.reactToComment(id: c.id, emoji: "👍")
        await loadUpdates()
    }

    func resolveUpdate(_ u: TaskUpdate) async throws {
        guard let c = u.comment else { return }
        _ = try await service.editComment(id: c.id, CommentPatch(resolved: true))
        await loadUpdates()
    }

    /// Approve / Accept (true) or Decline / Keep current date (false).
    func answerDateAsk(_ u: TaskUpdate, accept: Bool) async throws {
        let saved = try await service.respondDue(taskId: u.taskId, accept: accept, note: "", counterOn: nil)
        put(saved)
        await loadUpdates()
    }

    // MARK: Bookmarks

    func isBookmarked(_ projectId: String) -> Bool { bookmarks.contains { $0.projectId == projectId } }

    /// Starred projects in the person's order (gone ones skipped).
    var bookmarkedProjects: [TaskProject] {
        bookmarks.sorted { $0.position < $1.position }.compactMap { project($0.projectId) }
    }

    /// The project header's star: optimistic, back on failure.
    func toggleBookmark(_ projectId: String) async {
        let before = bookmarks
        do {
            if isBookmarked(projectId) {
                withAnimation(.snappy) { bookmarks.removeAll { $0.projectId == projectId } }
                try await service.removeBookmark(projectId: projectId)
            } else {
                let next = (bookmarks.map(\.position).max() ?? -1) + 1
                withAnimation(.snappy) { bookmarks.append(TaskBookmark(id: "pending-\(projectId)", projectId: projectId, position: next)) }
                let saved = try await service.addBookmark(projectId: projectId)
                if let i = bookmarks.firstIndex(where: { $0.projectId == projectId }) { bookmarks[i] = saved }
            }
        } catch {
            bookmarks = before
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Wording (updatesText.js)

/// One phrase of an update's sentence.
struct UpdatePhrase: Hashable {
    var text: String
    var forYou = false
    /// A due date pushed later.
    var slip = false
}

enum UpdatesText {
    /// "Just now" / "5m ago" / "3h ago" / "2d ago"; a week or older is the date.
    static func ago(_ date: Date?, now: Date = .now) -> String {
        guard let date else { return "" }
        let s = now.timeIntervalSince(date)
        if s < 60 { return "Just now" }
        let m = Int(s / 60); if m < 60 { return "\(m)m ago" }
        let h = m / 60; if h < 24 { return "\(h)h ago" }
        let d = h / 24; if d < 7 { return "\(d)d ago" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    /// Today / Yesterday / the date, by the local calendar day.
    static func dayLabel(_ date: Date?) -> String {
        guard let date else { return "Earlier" }
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "Today" }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        let sameYear = cal.component(.year, from: date) == cal.component(.year, from: .now)
        return sameYear ? date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
            : date.formatted(.dateTime.month(.abbreviated).day().year())
    }

    /// A row from a server that predates `parts`: its own sentence, by type.
    private static let verbs: [String: String] = [
        "commented": "commented", "created": "created this task", "completed": "completed this task",
        "task_completed": "completed this task", "status_changed": "changed the status", "assignee_changed": "reassigned this task",
        "attached": "attached a file", "checklist_done": "checked off a checklist item", "comment_resolved": "resolved a comment",
        "comment_assigned": "assigned a comment", "restored": "restored this task",
    ]

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }

    static func statusPhrase(_ detail: String) -> String {
        guard let key = firstMatch(#"^changed status to (\S+)$"#, in: detail) else {
            return detail.isEmpty ? "changed the status" : detail
        }
        let label = TaskStatus(rawValue: key)?.label ?? key.replacingOccurrences(of: "_", with: " ")
        return "changed the status to \(label)"
    }

    /// MM/DD/YYYY as YYYYMMDD, for comparing.
    private static func sortable(_ us: String) -> String {
        let p = us.split(separator: "/")
        return p.count == 3 ? "\(p[2])\(p[0])\(p[1])" : ""
    }

    private static func ordinal(_ n: Int) -> String {
        let tens = n % 100
        let suffix = (11...13).contains(tens) ? "th" : [1: "st", 2: "nd", 3: "rd"][n % 10] ?? "th"
        return "\(n)\(suffix)"
    }

    /// A due change: where the date is now; pushed later reads as a slip.
    static func duePhrase(_ detail: String) -> UpdatePhrase {
        let date = #"(\d{2}/\d{2}/\d{4})"#
        let from = firstMatch(" from \(date)", in: detail)
        let to = firstMatch(" to \(date)", in: detail)
        if detail.hasPrefix("removed the due date") { return UpdatePhrase(text: "removed the due date") }
        if detail.hasPrefix("set the due date"), let to { return UpdatePhrase(text: "set the due date to \(to)") }
        if let from, let to, sortable(to) > sortable(from) {
            let n = Int(firstMatch(#"extension #(\d+)"#, in: detail) ?? "") ?? 0
            return UpdatePhrase(text: "pushed the due date to \(to)\(n >= 2 ? " for the \(ordinal(n)) time" : "")", slip: true)
        }
        if from != nil, let to { return UpdatePhrase(text: "moved the due date up to \(to)") }
        if let to { return UpdatePhrase(text: "moved the due date to \(to)") }
        return UpdatePhrase(text: detail.isEmpty ? "changed the due date" : detail)
    }

    /// The date a request or proposal asks for: the last " to MM/DD/YYYY".
    private static func askedDate(_ detail: String) -> String {
        guard let re = try? NSRegularExpression(pattern: #" to (\d{2}/\d{2}/\d{4})"#) else { return "" }
        let ms = re.matches(in: detail, range: NSRange(detail.startIndex..., in: detail))
        guard let m = ms.last, let r = Range(m.range(at: 1), in: detail) else { return "" }
        return String(detail[r])
    }

    /// An update as phrases, in the order the server ranked its parts.
    static func phrases(_ u: TaskUpdate) -> [UpdatePhrase] {
        guard !u.parts.isEmpty else {
            if u.relation == "mentioned" { return [UpdatePhrase(text: "mentioned you", forYou: true)] }
            if u.detail.hasPrefix("changed status to ") { return [UpdatePhrase(text: statusPhrase(u.detail))] }
            return [UpdatePhrase(text: u.detail.isEmpty ? (verbs[u.type] ?? "updated this task") : u.detail)]
        }
        let has = u.kinds
        var out: [UpdatePhrase] = []
        for p in u.parts {
            let n = p.count
            switch p.kind {
            case "assigned_you": out.append(UpdatePhrase(text: "assigned you this task", forYou: true))
            case "mentioned_you": out.append(UpdatePhrase(text: "mentioned you in a comment", forYou: true))
            case "comment_for_you": out.append(UpdatePhrase(text: "asked you to act on a comment", forYou: true))
            case "completed": out.append(UpdatePhrase(text: "completed this task"))
            case "restored": out.append(UpdatePhrase(text: "restored this task"))
            case "status": out.append(UpdatePhrase(text: statusPhrase(p.detail)))
            case "due": out.append(duePhrase(p.detail))
            case "unblocked":
                let what = p.detail.isEmpty ? "a task blocking this one" : p.detail
                out.append(UpdatePhrase(text: p.left > 0 ? "finished \(what) (\(p.left) more blocker\(p.left == 1 ? "" : "s") to go)"
                                        : "finished \(what), so this can start", forYou: true))
            case "extension_ask":
                let to = askedDate(p.detail)
                out.append(UpdatePhrase(text: to.isEmpty ? "asked you to approve an extension" : "asked you to approve an extension to \(to)", forYou: true))
            case "date_ask":
                let to = askedDate(p.detail)
                out.append(UpdatePhrase(text: to.isEmpty ? "proposed a new due date" : "proposed a new due date of \(to)", forYou: true))
            case "date_request":
                let to = askedDate(p.detail)
                out.append(UpdatePhrase(text: to.isEmpty ? "asked to move the due date" : "asked to move the due date to \(to)"))
            case "assignees": out.append(UpdatePhrase(text: "changed who it is assigned to"))
            case "commented":
                if !has.contains("mentioned_you") && !has.contains("comment_for_you") {
                    out.append(UpdatePhrase(text: n > 1 ? "left \(n) comments" : "commented"))
                }
            case "resolved": out.append(UpdatePhrase(text: n > 1 ? "resolved \(n) comments" : "resolved a comment"))
            case "attached": out.append(UpdatePhrase(text: n > 1 ? "attached \(n) files" : "attached a file"))
            case "linked": out.append(UpdatePhrase(text: n > 1 ? "added \(n) links" : "added a link"))
            case "checklist": out.append(UpdatePhrase(text: n > 1 ? "checked off \(n) checklist items" : (p.detail.isEmpty ? "checked off a checklist item" : p.detail)))
            default: break
            }
        }
        return out.isEmpty ? [UpdatePhrase(text: "updated this task")] : out
    }

    /// "Visesh", "Visesh and Sagar", "Visesh and 2 others".
    static func actorsLabel(_ u: TaskUpdate) -> String {
        let ids = u.actors.isEmpty ? [u.actorId] : u.actors
        let names = ids.map { $0.isEmpty ? "Someone" : TaskPeople.displayName(for: $0) }
        switch names.count {
        case 0: return "Someone"
        case 1: return names[0]
        case 2: return "\(names[0]) and \(names[1])"
        default: return "\(names[0]) and \(names.count - 1) others"
        }
    }

    /// Several people's updates to one task on one day are one row. Asks and
    /// unblocks stay their own rows (each is answered on its own).
    static func foldByTask(_ rows: [TaskUpdate]) -> [TaskUpdate] {
        var out: [TaskUpdate] = []
        var open: [String: Int] = [:]
        for u in rows {
            if u.forYou || u.type == "unblocked" || u.taskId.isEmpty || u.parts.isEmpty { out.append(u); continue }
            let key = "\(dayLabel(u.date))|\(u.taskId)"
            guard let i = open[key] else {
                var row = u
                row.actors = [u.actorId]
                open[key] = out.count
                out.append(row)
                continue
            }
            var f = out[i]
            if !f.actors.contains(u.actorId) { f.actors.append(u.actorId) }
            for p in u.parts {
                if let j = f.parts.firstIndex(where: { $0.kind == p.kind }) { f.parts[j].count += p.count } else { f.parts.append(p) }
            }
            if f.parts.contains(where: { $0.kind == "completed" }) { f.parts.removeAll { $0.kind == "status" } }
            if f.preview.isEmpty { f.preview = u.preview }
            out[i] = f
        }
        return out
    }

    /// The sentence after the name, with asks in blue and slips in orange.
    static func sentence(_ u: TaskUpdate, answered: Bool) -> AttributedString {
        let list = phrases(u)
        var out = AttributedString()
        for (i, p) in list.enumerated() {
            if i > 0 { out += AttributedString(i == list.count - 1 ? " and " : ", ") }
            var piece = AttributedString(p.text)
            if p.forYou && !answered {
                piece.foregroundColor = Color.nx.blueInk
                piece.inlinePresentationIntent = .stronglyEmphasized
            } else if p.slip {
                piece.foregroundColor = Color.nx.orangeInk
                piece.inlinePresentationIntent = .stronglyEmphasized
            }
            out += piece
        }
        return out
    }
}

// MARK: - Card

/// Home's Updates card: All by day, or For you (what still waits on me,
/// then what I answered). New dots, inline answers, Load more.
struct TaskUpdatesCard: View {
    @Environment(TasksStore.self) private var store
    @State private var forYou = false
    @State private var expanded = false

    private static let shownRows = 8

    var body: some View {
        let state = store.updates
        let rows = state.items ?? []
        let waiting = rows.filter(\.needsMe)
        let answered = rows.filter { $0.forYou && $0.isAnswered }
        let list = forYou ? waiting + answered : UpdatesText.foldByTask(rows)
        let shown = expanded ? list : Array(list.prefix(Self.shownRows))
        let newCount = rows.filter(state.isNew).count

        VStack(alignment: .leading, spacing: 12) {
            HomeCardHeader(title: "Updates", systemImage: "waveform.path.ecg", tint: Color.nx.blueInk) {
                Text(newCount > 0 ? "\(newCount) new · last 14 days" : "Last 14 days")
                    .font(NXType.meta)
                    .foregroundStyle(newCount > 0 ? Color.nx.blueInk : Color.nx.faint)
            }

            if !rows.isEmpty {
                Picker("Which updates", selection: $forYou.animation(.snappy)) {
                    Text("All").tag(false)
                    Text(waiting.isEmpty ? "For you" : "For you (\(waiting.count))").tag(true)
                }
                .pickerStyle(.segmented)
            }

            if state.items == nil {
                if state.failed {
                    note("Updates could not be loaded. Pull to try again.")
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 20)
                }
            } else if rows.isEmpty {
                note("Nothing new on your tasks in the last 14 days.")
            } else if list.isEmpty {
                note("Nothing waiting on you. Assignments, mentions, comments and date requests for you show here.")
            } else {
                ForEach(sections(shown)) { section in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(section.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.nx.faint)
                            .padding(.bottom, 4)
                        ForEach(Array(section.rows.enumerated()), id: \.element.id) { i, u in
                            if i > 0 { Divider().overlay(Color.nx.line) }
                            TaskUpdateRow(update: u, isNew: state.isNew(u))
                        }
                    }
                }
                HStack(spacing: 18) {
                    if list.count > Self.shownRows {
                        Button(expanded ? "Show fewer" : "Show all \(list.count)") {
                            withAnimation(.snappy) { expanded.toggle() }
                        }
                    }
                    if !forYou && state.canLoadMore && (expanded || list.count <= Self.shownRows) {
                        Button("Load more") { Task { await store.loadMoreUpdates() } }
                    }
                }
                .font(.system(size: 15, weight: .semibold))
                .tint(Color.nx.brand)
            }
        }
        .padding(NXSpace.cardPad)
        .nexusCard()
    }

    private struct UpdateSection: Identifiable {
        let title: String
        var rows: [TaskUpdate]
        var id: String { title }
    }

    private func sections(_ rows: [TaskUpdate]) -> [UpdateSection] {
        var out: [UpdateSection] = []
        for u in rows {
            let title = forYou ? (u.isAnswered ? "Answered" : "Waiting on you") : UpdatesText.dayLabel(u.date)
            if out.last?.title == title { out[out.count - 1].rows.append(u) } else { out.append(UpdateSection(title: title, rows: [u])) }
        }
        return out
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 14))
            .foregroundStyle(Color.nx.faint)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
    }
}

/// One update: who, what, on which task, when; the comment it's about; and
/// the answers that can be given right here.
struct TaskUpdateRow: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.openTask) private var openTask
    let update: TaskUpdate
    var isNew = false

    @State private var replying = false
    @State private var reply = ""
    @State private var busy = false
    @State private var error = ""
    @State private var liked: Bool?
    @FocusState private var replyFocused: Bool

    var body: some View {
        let u = update
        let task = store.task(u.taskId)
        let done = u.isAnswered
        VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .top, spacing: 10) {
            PersonAvatar(email: u.actorId, size: 30)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(task?.title ?? (u.entityTitle.isEmpty ? (u.entityCode.isEmpty ? "A task" : u.entityCode) : u.entityTitle))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(task?.completed == true ? Color.nx.faint : Color.nx.ink)
                        .strikethrough(task?.completed == true)
                        .lineLimit(1)
                        .layoutPriority(1)
                    if let name = projectName(task) {
                        Text(name).font(NXType.meta).foregroundStyle(Color.nx.faint).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if isNew {
                        Circle().fill(Color.nx.blueInk).frame(width: 7, height: 7)
                            .accessibilityLabel("New")
                    }
                    Text(UpdatesText.ago(u.date))
                        .font(NXType.meta)
                        .monospacedDigit()
                        .foregroundStyle(Color.nx.faint)
                        .fixedSize()
                }
                Text(line(u, answered: done))
                    .font(.system(size: 14))
                    .foregroundStyle(Color.nx.dim)
                    .fixedSize(horizontal: false, vertical: true)
                if done {
                    Pill(text: u.ask, color: Color.nx.greenInk)
                }
                if !u.preview.isEmpty {
                    Text(CommentHTML.display(u.preview))
                        .font(.system(size: 14))
                        .foregroundStyle(Color.nx.dim)
                        .lineLimit(2)
                        .padding(.leading, 9)
                        .overlay(alignment: .leading) { Rectangle().fill(Color.nx.line).frame(width: 2) }
                }
            }
            .opacity(done ? 0.75 : 1)
        }
        .padding(.vertical, 10)
        .overlay(alignment: .leading) {
            // Still waiting on me: a thin rule down the left edge.
            if u.needsMe {
                Capsule().fill(Color.nx.blueInk).frame(width: 3).padding(.vertical, 8).offset(x: -NXSpace.cardPad + 2)
            }
        }
        .contentShape(.rect)
        .onTapGesture { if task != nil { openTask(u.taskId) } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(task != nil ? .isButton : [])
        .accessibilityHint(task != nil ? "Opens the task" : "")

        actions(u, done: done)
        }
    }

    private func projectName(_ task: TaskItem?) -> String? {
        guard let task else { return nil }
        let pid = task.projectId.isEmpty ? (store.task(task.parentTaskId)?.projectId ?? "") : task.projectId
        return store.project(pid)?.name
    }

    /// "Alex Rivera asked you to act on a comment · Following".
    private func line(_ u: TaskUpdate, answered: Bool) -> AttributedString {
        var who = AttributedString(UpdatesText.actorsLabel(u) + " ")
        who.foregroundColor = Color.nx.ink
        who.inlinePresentationIntent = .stronglyEmphasized
        var note = AttributedString(relationNote(u))
        note.foregroundColor = Color.nx.faint
        return who + UpdatesText.sentence(u, answered: answered) + note
    }

    private func relationNote(_ u: TaskUpdate) -> String {
        switch u.relation {
        case "collaborator": " · Following"
        case "owner": " · You own this"
        default: ""
        }
    }

    @ViewBuilder
    private func actions(_ u: TaskUpdate, done: Bool) -> some View {
        let kinds = u.kinds
        let isLiked = liked ?? u.comment?.liked ?? false
        if u.dateAsk || u.comment != nil {
            VStack(alignment: .leading, spacing: 6) {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        if u.dateAsk && kinds.contains("extension_ask") {
                            action("Approve", "checkmark", tint: Color.nx.greenInk) { try await store.answerDateAsk(u, accept: true) }
                            action("Decline", nil) { try await store.answerDateAsk(u, accept: false) }
                        }
                        if u.dateAsk && kinds.contains("date_ask") {
                            action("Accept date", "checkmark", tint: Color.nx.greenInk) { try await store.answerDateAsk(u, accept: true) }
                            action("Keep current date", nil) { try await store.answerDateAsk(u, accept: false) }
                        }
                        if u.comment != nil {
                            if !replying {
                                Button {
                                    replying = true
                                    replyFocused = true
                                } label: { chip("Reply", "arrowshape.turn.up.left", tint: Color.nx.ink) }
                                .buttonStyle(.plain)
                            }
                            action(isLiked ? "Liked" : "Like", isLiked ? "hand.thumbsup.fill" : "hand.thumbsup",
                                   tint: isLiked ? Color.nx.blueInk : Color.nx.dim) {
                                try await store.likeUpdate(u)
                                liked = !isLiked
                            }
                            .accessibilityLabel(isLiked ? "Remove thumbs up" : "Thumbs up")
                            if u.comment?.canResolve == true && !done {
                                action("Resolve", "checkmark.circle", tint: Color.nx.greenInk) { try await store.resolveUpdate(u) }
                            }
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .disabled(busy)

                if replying {
                    TextField("Write a reply", text: $reply, axis: .vertical)
                        .lineLimit(1...5)
                        .font(.system(size: 15))
                        .focused($replyFocused)
                        .padding(10)
                        .background(Color.nx.bg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    HStack {
                        Spacer()
                        Button("Cancel") {
                            replying = false
                            reply = ""
                        }
                        .foregroundStyle(Color.nx.dim)
                        Button("Send") {
                            let text = reply
                            run { try await store.replyToUpdate(u, text: text); reply = ""; replying = false }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.nx.brand)
                        .disabled(busy || reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .font(.system(size: 15, weight: .semibold))
                }
                if !error.isEmpty {
                    Text(error).font(NXType.meta).foregroundStyle(Color.nx.red)
                }
            }
            .padding(.leading, 40)
            .padding(.bottom, 8)
        }
    }

    private func action(_ title: String, _ symbol: String?, tint: Color = Color.nx.ink,
                        perform: @escaping () async throws -> Void) -> some View {
        Button { run(perform) } label: { chip(title, symbol, tint: tint) }
            .buttonStyle(.plain)
    }

    private func chip(_ title: String, _ symbol: String?, tint: Color) -> some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol) }
            Text(title)
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(tint)
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(Color.nx.cardRaised, in: Capsule())
    }

    private func run(_ work: @escaping () async throws -> Void) {
        busy = true
        error = ""
        Task {
            do { try await work() } catch { self.error = "That did not save. Try again, or open the task." }
            busy = false
        }
    }
}

#Preview("Updates card") {
    @Previewable @State var store = TasksStore(service: SampleTaskService())
    ScrollView {
        VStack(spacing: 16) {
            TaskUpdatesCard()
            HomeBookmarksCard {}
        }
        .padding()
    }
    .environment(store)
    .task {
        await store.load()
        await store.visitUpdates()
    }
}
