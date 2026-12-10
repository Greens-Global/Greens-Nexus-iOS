import SwiftUI

// Mirrors the web Task module's data shapes: `task_to_dict`, `project_to_dict`,
// `comment_to_dict` and `checklist_item_to_dict` in backend/routers/tasks.py and
// task_projects.py. Replies are camelCase; people are identified by email.

// MARK: - Status & priority

/// Status values and their order match `STATUS_ORDER` / `STATUS_META` in
/// frontend/src/tasks/theme.js. `missed` is shown but never picked by hand.
enum TaskStatus: String, Codable, CaseIterable, Identifiable {
    case notStarted = "not_started"
    case inProgress = "in_progress"
    case recurring
    case completed
    case missed

    var id: String { rawValue }

    /// The statuses a person can choose (the server refuses `missed`).
    static let pickable: [TaskStatus] = [.notStarted, .inProgress, .recurring, .completed]

    var label: String {
        switch self {
        case .notStarted: "Not started"
        case .inProgress: "In progress"
        case .recurring: "Recurring"
        case .completed: "Completed"
        case .missed: "Missed"
        }
    }

    var color: Color {
        switch self {
        case .notStarted: Color.nx.faint
        case .inProgress: Color.nx.orangeInk
        case .recurring: Color(red: 13 / 255, green: 148 / 255, blue: 136 / 255)
        case .completed: Color.nx.greenInk
        case .missed: Color.nx.faint
        }
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TaskStatus(rawValue: raw) ?? .notStarted
    }
}

/// Priority is a signal, not a color block: only urgent and high carry color.
enum TaskPriority: String, Codable, CaseIterable, Identifiable {
    case urgent, high, medium, low

    var id: String { rawValue }

    var label: String { rawValue.capitalized }

    var color: Color {
        switch self {
        case .urgent: Color.nx.redInk
        case .high: Color.nx.orangeInk
        case .medium, .low: Color.nx.dim
        }
    }

    /// Sort rank used by "due, then priority" ordering (homeRules.js PRIO_RANK).
    var rank: Int {
        switch self {
        case .urgent: 0
        case .high: 1
        case .medium: 2
        case .low: 3
        }
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TaskPriority(rawValue: raw) ?? .medium
    }
}

// MARK: - Task

struct TaskItem: Identifiable, Hashable, Decodable {
    var id: String
    var code: String = ""
    var title: String
    var description: String = ""
    var type: String = "task"
    var status: TaskStatus = .notStarted
    var priority: TaskPriority = .medium
    var assigneeIds: [String] = []
    var ownerId: String = ""
    var followerIds: [String] = []
    var projectId: String = ""
    var sectionId: String = ""
    var parentTaskId: String = ""
    var subtaskIds: [String] = []
    var tags: [String] = []
    /// Local calendar day, `YYYY-MM-DD`, or empty.
    var startOn: String = ""
    var dueOn: String = ""
    var completed: Bool = false
    var completedAt: String = ""
    var checklistTotal: Int = 0
    var checklistDone: Int = 0
    var commentIds: [String] = []
    var attachmentIds: [String] = []
    var createdAt: String = ""
    var modifiedAt: String = ""
    var createdBy: String = ""
    /// Extra projects beyond `projectId` (the web's single "Projects" field).
    var projectIds: [String] = []
    var teamId: String = ""
    var estimateHours: Double?
    var actualHours: Double?
    var isMilestone: Bool = false
    var approvalStatus: TaskApproval = .none
    var recurrence: TaskRecurrence?
    var blockedByIds: [String] = []
    /// Blocker id → "FS" | "SS" | "FF" | "SF".
    var dependencyTypes: [String: String] = [:]
    var sourceTicketId: String = ""
    /// Due-date agreement (task_due.py): "", pending, accepted, proposed,
    /// extension_requested.
    var dueAgreement: String = ""
    var dueProposal: DueProposal?
    /// Who set the date the assignee has to confirm.
    var requesterId: String = ""
    var hasRecurrence: Bool { recurrence != nil }

    /// Sections are list dividers, not tasks.
    var isSection: Bool { type == "section" }
    var isSubtask: Bool { !parentTaskId.isEmpty }
    var isOpen: Bool { !completed && status != .missed }
    var isRecurring: Bool { status == .recurring || hasRecurrence }

    var dueDate: Date? { TaskDay.date(from: dueOn) }

    enum CodingKeys: String, CodingKey {
        case id, code, title, description, type, status, priority, assigneeId, assigneeIds, ownerId,
             followerIds, projectId, sectionId, parentTaskId, subtaskIds, tags, startOn, dueOn,
             completed, completedAt, checklistTotal, checklistDone, commentIds, attachmentIds,
             createdAt, modifiedAt, createdBy, recurrence, projectIds, teamId, estimateHours, actualHours,
             isMilestone, approvalStatus, blockedByIds, dependencyTypes, sourceTicketId,
             dueAgreement, dueProposal, requesterId
    }

    init(id: String, title: String) {
        self.id = id
        self.title = title
    }

    // Lenient decoding: every field but id and title has a server-side default,
    // so a missing or null key falls back instead of failing the whole list.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
        }
        id = try c.decode(String.self, forKey: .id)
        title = value(.title, "")
        code = value(.code, "")
        description = value(.description, "")
        type = value(.type, "task")
        status = value(.status, .notStarted)
        priority = value(.priority, .medium)
        // assigneeId is the primary; assigneeIds is the full list.
        let primary: String = value(.assigneeId, "")
        let all: [String] = value(.assigneeIds, [])
        assigneeIds = all.isEmpty && !primary.isEmpty ? [primary] : all
        ownerId = value(.ownerId, "")
        followerIds = value(.followerIds, [])
        projectId = value(.projectId, "")
        sectionId = value(.sectionId, "")
        parentTaskId = value(.parentTaskId, "")
        subtaskIds = value(.subtaskIds, [])
        tags = value(.tags, [])
        startOn = String(value(.startOn, "").prefix(10))
        dueOn = String(value(.dueOn, "").prefix(10))
        completed = value(.completed, false)
        completedAt = value(.completedAt, "")
        checklistTotal = value(.checklistTotal, 0)
        checklistDone = value(.checklistDone, 0)
        commentIds = value(.commentIds, [])
        attachmentIds = value(.attachmentIds, [])
        createdAt = value(.createdAt, "")
        modifiedAt = value(.modifiedAt, "")
        createdBy = value(.createdBy, "")
        recurrence = (try? c.decodeIfPresent(TaskRecurrence.self, forKey: .recurrence)) ?? nil
        projectIds = value(.projectIds, [])
        teamId = value(.teamId, "")
        let est = c.number(.estimateHours, .nan)
        estimateHours = est.isNaN ? nil : est
        let act = c.number(.actualHours, .nan)
        actualHours = act.isNaN ? nil : act
        isMilestone = value(.isMilestone, false)
        approvalStatus = value(.approvalStatus, .none)
        blockedByIds = value(.blockedByIds, [])
        dependencyTypes = value(.dependencyTypes, [:])
        sourceTicketId = value(.sourceTicketId, "")
        dueAgreement = value(.dueAgreement, "")
        dueProposal = (try? c.decodeIfPresent(DueProposal.self, forKey: .dueProposal)) ?? nil
        requesterId = value(.requesterId, "")
    }
}

/// A partial update. Field names follow the API's snake_case request bodies
/// (the web store's camel → snake map in TasksContext.jsx). An empty string
/// clears a text or date field, as on the web; `recurrence` and
/// `estimateHours` are double optionals so they can be sent as null to clear.
struct TaskPatch: Encodable {
    var title: String?
    var description: String?
    var status: TaskStatus?
    var priority: TaskPriority?
    var assigneeIds: [String]?
    var followerIds: [String]?
    var ownerId: String?
    var projectId: String?
    var projectIds: [String]?
    var teamId: String?
    var parentTaskId: String?
    var startOn: String?
    var dueOn: String?
    var completed: Bool?
    var tags: [String]?
    var estimateHours: Double??
    var recurrence: TaskRecurrence??
    var isMilestone: Bool?
    var approvalStatus: TaskApproval?
    var blockedByIds: [String]?
    var dependencyTypes: [String: String]?
    /// `""` files the task under No Section.
    var sectionId: String?

    enum CodingKeys: String, CodingKey {
        case title, description, status, priority, completed, tags, recurrence
        case sectionId = "section_id"
        case assigneeIds = "assignee_emails"
        case followerIds = "follower_emails"
        case ownerId = "owner_email"
        case projectId = "project_id"
        case projectIds = "project_ids"
        case teamId = "team_id"
        case parentTaskId = "parent_task_id"
        case startOn = "start_on"
        case dueOn = "due_on"
        case estimateHours = "estimate_hours"
        case isMilestone = "is_milestone"
        case approvalStatus = "approval_status"
        case blockedByIds = "blocked_by_ids"
        case dependencyTypes = "dependency_types"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(title, forKey: .title)
        try c.encodeIfPresent(description, forKey: .description)
        try c.encodeIfPresent(status, forKey: .status)
        try c.encodeIfPresent(priority, forKey: .priority)
        try c.encodeIfPresent(assigneeIds, forKey: .assigneeIds)
        try c.encodeIfPresent(followerIds, forKey: .followerIds)
        try c.encodeIfPresent(ownerId, forKey: .ownerId)
        try c.encodeIfPresent(projectId, forKey: .projectId)
        try c.encodeIfPresent(projectIds, forKey: .projectIds)
        try c.encodeIfPresent(teamId, forKey: .teamId)
        try c.encodeIfPresent(parentTaskId, forKey: .parentTaskId)
        try c.encodeIfPresent(startOn, forKey: .startOn)
        try c.encodeIfPresent(dueOn, forKey: .dueOn)
        try c.encodeIfPresent(completed, forKey: .completed)
        try c.encodeIfPresent(tags, forKey: .tags)
        if let estimateHours { try c.encode(estimateHours, forKey: .estimateHours) }
        if let recurrence { try c.encode(recurrence, forKey: .recurrence) }
        try c.encodeIfPresent(isMilestone, forKey: .isMilestone)
        try c.encodeIfPresent(sectionId, forKey: .sectionId)
        try c.encodeIfPresent(approvalStatus?.rawValue, forKey: .approvalStatus)
        try c.encodeIfPresent(blockedByIds, forKey: .blockedByIds)
        try c.encodeIfPresent(dependencyTypes, forKey: .dependencyTypes)
    }
}

/// Body for `POST /tasks` — the web Create Task form's fields.
struct NewTask: Encodable {
    var title: String
    var description: String = ""
    var status: TaskStatus = .notStarted
    var priority: TaskPriority = .medium
    var assigneeIds: [String] = []
    var followerIds: [String] = []
    var ownerId: String = ""
    var projectId: String = ""
    var teamId: String = ""
    var parentTaskId: String = ""
    var startOn: String = ""
    var dueOn: String = ""
    var tags: [String] = []
    var estimateHours: Double?
    var recurrence: TaskRecurrence?
    /// The project section it's filed under ("" = No Section).
    var sectionId: String = ""

    enum CodingKeys: String, CodingKey {
        case title, description, status, priority, tags, recurrence
        case sectionId = "section_id"
        case assigneeIds = "assignee_emails"
        case followerIds = "follower_emails"
        case ownerId = "owner_email"
        case projectId = "project_id"
        case teamId = "team_id"
        case parentTaskId = "parent_task_id"
        case startOn = "start_on"
        case dueOn = "due_on"
        case estimateHours = "estimate_hours"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(title, forKey: .title)
        try c.encode(description, forKey: .description)
        try c.encode(status, forKey: .status)
        try c.encode(priority, forKey: .priority)
        try c.encode(assigneeIds, forKey: .assigneeIds)
        try c.encode(followerIds, forKey: .followerIds)
        try c.encode(ownerId, forKey: .ownerId)
        try c.encode(projectId, forKey: .projectId)
        try c.encode(teamId, forKey: .teamId)
        try c.encode(parentTaskId, forKey: .parentTaskId)
        try c.encode(startOn, forKey: .startOn)
        try c.encode(dueOn, forKey: .dueOn)
        try c.encode(tags, forKey: .tags)
        try c.encodeIfPresent(estimateHours, forKey: .estimateHours)
        try c.encodeIfPresent(recurrence, forKey: .recurrence)
        try c.encode(sectionId, forKey: .sectionId)
    }
}

// MARK: - Project

struct TaskProject: Identifiable, Hashable, Decodable {
    var id: String
    var name: String
    var description: String = ""
    /// Hex color such as `#579bfc`, or empty.
    var color: String = ""
    var ownerId: String = ""
    var memberIds: [String] = []
    /// The project's one current status (projectStatus.jsx); there is no history.
    var status: ProjectHealth = .notStarted
    var statusNote: String = ""
    var statusSetBy: String = ""
    var statusSetAt: String = ""
    var startOn: String = ""
    var dueOn: String = ""
    var archived: Bool = false
    var portfolioId: String = ""
    var accessLevel: String = "restricted"
    var followerIds: [String] = []

    enum CodingKeys: String, CodingKey {
        case id, name, description, color, ownerId, memberIds, status, statusNote, statusSetBy, statusSetAt
        case startOn, dueOn, archived, portfolioId, accessLevel, followerIds
    }

    init(id: String, name: String, color: String = "", ownerId: String = "", memberIds: [String] = [], dueOn: String = "") {
        self.id = id
        self.name = name
        self.color = color
        self.ownerId = ownerId
        self.memberIds = memberIds
        self.dueOn = dueOn
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.text(.name, "Untitled project")
        description = c.text(.description)
        color = c.text(.color)
        ownerId = c.text(.ownerId)
        memberIds = c.value(.memberIds, [])
        status = ProjectHealth(rawValue: c.text(.status)) ?? .notStarted
        statusNote = c.text(.statusNote)
        statusSetBy = c.text(.statusSetBy)
        statusSetAt = c.text(.statusSetAt)
        startOn = String(c.text(.startOn).prefix(10))
        dueOn = String(c.text(.dueOn).prefix(10))
        archived = c.value(.archived, false)
        portfolioId = c.text(.portfolioId)
        accessLevel = c.text(.accessLevel, "restricted")
        followerIds = c.value(.followerIds, [])
    }

    func isFollowed(by email: String) -> Bool { followerIds.contains(email.lowercased()) }

    var tint: Color { Color(cssHex: color) ?? Color.nx.blueInk }
}

// MARK: - Checklist & comments

struct TaskChecklistItem: Identifiable, Hashable, Decodable {
    var id: String
    var taskId: String
    var title: String
    var done: Bool
    var position: Double = 0
}

struct TaskComment: Identifiable, Hashable, Decodable {
    var id: String
    var taskId: String
    var authorId: String
    var body: String
    var createdAt: String
    var parentId: String = ""
    /// Set when the author changed the text; shown as "(edited)".
    var editedAt: String = ""
    /// Pinned comments sort to the top of the thread list.
    var pinned: Bool = false
    /// Emoji → the emails of the people who reacted with it.
    var reactions: [String: [String]] = [:]
    /// Who the comment is an action item for ("" = nobody).
    var assigneeId: String = ""
    /// When (and by whom) the action item was resolved; "" while open.
    var resolvedAt: String = ""
    var resolvedBy: String = ""

    enum CodingKeys: String, CodingKey {
        case id, taskId, authorId, body, createdAt, parentId, editedAt, pinned, reactions, assigneeId, resolvedAt, resolvedBy
    }

    init(id: String, taskId: String, authorId: String, body: String, createdAt: String) {
        self.id = id
        self.taskId = taskId
        self.authorId = authorId
        self.body = body
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        taskId = c.text(.taskId)
        authorId = c.text(.authorId)
        body = c.text(.body)
        createdAt = c.text(.createdAt)
        parentId = c.text(.parentId)
        editedAt = c.text(.editedAt)
        pinned = c.value(.pinned, false)
        reactions = c.value(.reactions, [:])
        assigneeId = c.text(.assigneeId)
        resolvedAt = c.text(.resolvedAt)
        resolvedBy = c.text(.resolvedBy)
    }

    var isResolved: Bool { !resolvedAt.isEmpty }
    var isEdited: Bool { !editedAt.isEmpty }
    var createdDate: Date? { TaskDay.timestamp(from: createdAt) }
}

// MARK: - People

enum TaskPeople {
    /// A readable name from an email when the directory has none:
    /// `jane.doe@company.com` → "Jane Doe".
    static func displayName(for email: String) -> String {
        guard !email.isEmpty else { return "Unassigned" }
        if let name = SamplePersona.sampleNames[email.lowercased()] { return name }
        let local = email.split(separator: "@").first.map(String.init) ?? email
        return local
            .split(whereSeparator: { $0 == "." || $0 == "_" || $0 == "-" })
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }

    static func initials(for email: String) -> String {
        let parts = displayName(for: email).split(separator: " ")
        return parts.prefix(2).compactMap(\.first).map(String.init).joined()
    }
}

// MARK: - Days

/// Task dates are local calendar days (`YYYY-MM-DD`), like `localISO` in tasks/lib.js.
enum TaskDay {
    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func string(from date: Date) -> String { dayFormatter.string(from: date) }
    static func date(from iso: String) -> Date? { iso.isEmpty ? nil : dayFormatter.date(from: String(iso.prefix(10))) }
    static var today: String { string(from: .now) }

    static func adding(_ days: Int, to iso: String) -> String {
        guard let d = date(from: iso), let next = Calendar.current.date(byAdding: .day, value: days, to: d) else { return iso }
        return string(from: next)
    }

    static func timestamp(from iso: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: iso) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: iso)
    }

    /// "Today", "Tomorrow", "Yesterday", weekday within a week, else "Mar 4".
    static func label(for iso: String) -> String {
        guard let d = date(from: iso) else { return "" }
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "Today" }
        if cal.isDateInTomorrow(d) { return "Tomorrow" }
        if cal.isDateInYesterday(d) { return "Yesterday" }
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: .now), to: d).day ?? 0
        if (2...6).contains(days) { return d.formatted(.dateTime.weekday(.wide)) }
        let sameYear = cal.component(.year, from: d) == cal.component(.year, from: .now)
        return sameYear ? d.formatted(.dateTime.month(.abbreviated).day()) : d.formatted(.dateTime.month(.abbreviated).day().year())
    }
}

extension Color {
    /// `#rrggbb` from the server → Color; nil for blank or malformed strings.
    /// (`Color(hex:)` in DesignTokens.swift is the non-failable one for literals.)
    init?(cssHex hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}
