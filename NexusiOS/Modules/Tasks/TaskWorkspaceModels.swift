import SwiftUI

// Data behind the Tasks module's other screens: Portfolios, the Time view and
// the Files view. Shapes follow the backend's portfolio_to_dict,
// time_entry_to_dict and attachment_to_dict.

/// `GET /task-portfolios`: a named group of projects, optionally nested.
struct TaskPortfolio: Identifiable, Hashable, Decodable {
    var id: String
    var name: String
    var description: String = ""
    var color: String = ""
    var ownerId: String = ""
    var parentId: String = ""
    var projectIds: [String] = []
    var archived: Bool = false

    enum CodingKeys: String, CodingKey { case id, name, description, color, ownerId, parentId, projectIds, archived }

    init(id: String, name: String, color: String = "", ownerId: String = "", parentId: String = "", projectIds: [String] = []) {
        self.id = id
        self.name = name
        self.color = color
        self.ownerId = ownerId
        self.parentId = parentId
        self.projectIds = projectIds
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.text(.name)
        description = c.text(.description)
        color = c.text(.color)
        ownerId = c.text(.ownerId)
        parentId = c.text(.parentId)
        projectIds = c.value(.projectIds, [])
        archived = c.value(.archived, false)
    }

    var tint: Color { Color(cssHex: color) ?? Color.nx.modWorkflows }
}

/// `GET /tasks/time/mine`: one closed time entry on a task.
struct TaskTimeEntry: Identifiable, Hashable, Decodable {
    var id: String
    var taskId: String = ""
    var taskTitle: String = ""
    var startedAt: String = ""
    var minutes: Int = 0
    var note: String = ""
    var billable: Bool = false
    var personId: String = ""
    var endedAt: String = ""
    /// A timer still counting (no end yet).
    var running: Bool = false
    /// timer · manual
    var source: String = "timer"

    enum CodingKeys: String, CodingKey { case id, taskId, taskTitle, startedAt, minutes, note, billable, personId, endedAt, running, source }

    init(id: String, taskId: String, taskTitle: String, startedAt: String, minutes: Int, note: String = "", billable: Bool = false) {
        self.id = id
        self.taskId = taskId
        self.taskTitle = taskTitle
        self.startedAt = startedAt
        self.minutes = minutes
        self.note = note
        self.billable = billable
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        taskId = c.text(.taskId)
        taskTitle = c.text(.taskTitle)
        startedAt = c.text(.startedAt)
        minutes = c.integer(.minutes)
        note = c.text(.note)
        billable = c.value(.billable, false)
        personId = c.text(.personId)
        endedAt = c.text(.endedAt)
        running = c.value(.running, false)
        source = c.text(.source, "timer")
    }

    /// `YYYY-MM-DD` the entry falls on, in this device's time zone. The
    /// server stores UTC (a timer's real start; noon UTC for time added by
    /// hand), so the date part alone put evening entries on the wrong day.
    var day: String {
        NexusTime.timestamp(startedAt).map { TaskDay.string(from: $0) } ?? String(startedAt.prefix(10))
    }
}

/// `GET /tasks/{id}/attachments`: a file, web link or Egnyte link on a task.
struct TaskAttachment: Identifiable, Hashable, Decodable {
    var id: String
    var taskId: String = ""
    var name: String = ""
    var size: String = ""
    /// image · doc · link · egnyte · other
    var kind: String = "other"
    var url: String = ""
    var addedAt: String = ""
    var addedBy: String = ""
    /// File versions (Oct 22 2026): every version shares a group.
    var version: Int = 1
    var versionGroup: String = ""
    var commentId: String = ""

    enum CodingKeys: String, CodingKey { case id, taskId, name, size, kind, url, dataUrl, addedAt, addedBy, version, versionGroup, commentId }

    init(id: String, taskId: String, name: String, kind: String, url: String = "", size: String = "", addedAt: String = "", addedBy: String = "") {
        self.id = id
        self.taskId = taskId
        self.name = name
        self.kind = kind
        self.url = url
        self.size = size
        self.addedAt = addedAt
        self.addedBy = addedBy
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        taskId = c.text(.taskId)
        name = c.text(.name)
        size = c.text(.size)
        kind = c.text(.kind, "other")
        url = c.text(.url).isEmpty ? c.text(.dataUrl) : c.text(.url)
        addedAt = c.text(.addedAt)
        addedBy = c.text(.addedBy)
        version = max(1, c.integer(.version, 1))
        versionGroup = c.text(.versionGroup, id)
        commentId = c.text(.commentId)
    }

    var systemImage: String {
        switch kind {
        case "image": "photo"
        case "doc": "doc.text"
        case "link": "link"
        case "egnyte": "externaldrive"
        default: "doc"
        }
    }

    var tint: Color {
        switch kind {
        case "image": Color.nx.modFiles
        case "link", "egnyte", "doc": Color.nx.blueInk
        default: Color.nx.dim
        }
    }

    /// Something that can be opened: an http(s) address. Inline `data:` files
    /// have no address to hand to the system.
    var openURL: URL? {
        guard url.hasPrefix("http"), let u = URL(string: url) else { return nil }
        return u
    }
}

// MARK: - Routes

extension NexusTaskAPI {
    func fetchPortfolios() async throws -> [TaskPortfolio] { try await client.get("/task-portfolios") }
    func fetchMyTime(from: String, to: String) async throws -> [TaskTimeEntry] {
        try await client.get("/tasks/time/mine", query: ["from": from, "to": to])
    }
    func fetchAttachments(taskId: String) async throws -> [TaskAttachment] {
        try await client.get("/tasks/\(taskId)/attachments")
    }
}

extension SampleTaskService {
    func fetchPortfolios() async throws -> [TaskPortfolio] { portfolioList }

    func fetchMyTime(from: String, to: String) async throws -> [TaskTimeEntry] {
        timeEntries.filter { !$0.running && $0.personId == myEmail && $0.day >= from && $0.day <= to }
            .sorted { $0.startedAt > $1.startedAt }
    }

    func fetchAttachments(taskId: String) async throws -> [TaskAttachment] {
        // Only the newest version of each file is listed, as the server does.
        let rows = attachments.filter { $0.taskId == taskId }
        let newest = Dictionary(grouping: rows, by: { $0.versionGroup.isEmpty ? $0.id : $0.versionGroup })
            .compactMap { $0.value.max { $0.version < $1.version } }
        return newest.sorted { $0.addedAt > $1.addedAt }
    }
}
