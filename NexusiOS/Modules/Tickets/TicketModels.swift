import SwiftUI

// Mirrors the web Tickets module's data shapes: `ticket_to_dict` in
// backend/routers/tickets.py and the policy tables in
// frontend/src/tickets/ticketMeta.js. Replies are camelCase, people are
// emails, and blank strings arrive as null.

// MARK: - Status

/// Lifecycle states in `TICKET_STATUS_ORDER`. Legacy values the server still
/// sends (`new`, `waiting`) fold into their modern equivalents.
enum TicketStatus: String, CaseIterable, Identifiable, Hashable, Encodable {
    case open
    case inProgress = "in_progress"
    case waitingUser = "waiting_user"
    case waitingVendor = "waiting_vendor"
    case onHold = "on_hold"
    case resolved
    case closed
    case reopened

    var id: String { rawValue }

    init(raw: String?) {
        switch raw ?? "" {
        case "new": self = .open
        case "waiting": self = .waitingUser
        default: self = TicketStatus(rawValue: raw ?? "") ?? .open
        }
    }

    var label: String {
        switch self {
        case .open: "Open"
        case .inProgress: "In progress"
        case .waitingUser: "Waiting for user"
        case .waitingVendor: "Waiting for vendor"
        case .onHold: "On hold"
        case .resolved: "Resolved"
        case .closed: "Closed"
        case .reopened: "Reopened"
        }
    }

    /// Short form for a compact card, next to the SLA.
    var shortLabel: String {
        switch self {
        case .waitingUser: "Awaiting reply"
        case .waitingVendor: "With vendor"
        default: label
        }
    }

    /// The `TICKET_STATUS_META` families on the canvas palette: grey at rest,
    /// orange while worked, purple while parked, green when done, red when it
    /// comes back. Shown as a small dot; the label carries the meaning.
    var color: Color {
        switch self {
        case .open: Color.nx.faint
        case .inProgress: Color.nx.orange
        case .waitingUser, .waitingVendor, .onHold: Color.nx.modDocs
        case .resolved, .closed: Color.nx.green
        case .reopened: Color.nx.red
        }
    }

    /// Resolved and closed: the ticket is finished (`CLOSED_STATES`).
    var isClosed: Bool { self == .resolved || self == .closed }

    /// The ball is in someone else's court (the Waiting queue).
    var isWaiting: Bool { self == .waitingUser || self == .waitingVendor || self == .onHold }
}

// MARK: - Type, resolution, approval

/// Issue types (`TICKET_TYPE_META`). Kept as plain strings on the ticket so a
/// retired or admin-added type still renders; this table supplies the words.
enum TicketTypeMeta {
    /// The five intake choices, in the order a requester sees them.
    static let intake: [(key: String, label: String)] = [
        ("incident", "Incident"), ("bug", "Bug report"), ("feature_request", "Feature request"),
        ("access_request", "Access request"), ("other", "Other"),
    ]
    static let defaultIntake = "incident"

    /// Label, SF Symbol, three-letter code and tile fill per type. Retired
    /// types stay so old tickets render. The four intake types get a module
    /// colour each; everything else sits on the neutral grey tile.
    private static let table: [String: (label: String, symbol: String, code: String, tile: Color)] = [
        "bug": ("Bug report", "ladybug", "BUG", Color.nx.modTickets),
        "incident": ("Incident", "exclamationmark.triangle", "INC", Color.nx.modItems),
        "service_request": ("Service request", "wrench.and.screwdriver", "SRV", Color.nx.faint),
        "feature_request": ("Feature request", "lightbulb", "FEA", Color.nx.modPeople),
        "task": ("Task", "list.clipboard", "TSK", Color.nx.faint),
        "question": ("Question", "questionmark.circle", "QUE", Color.nx.faint),
        "change_request": ("Change / enhancement", "arrow.triangle.2.circlepath", "CHG", Color.nx.faint),
        "access_request": ("Access request", "key", "ACC", Color.nx.modWorkflows),
        "request": ("Request", "tray", "REQ", Color.nx.faint),
        "other": ("Other", "tray", "OTH", Color.nx.faint),
    ]

    static func label(for key: String) -> String {
        if let row = table[key] { return row.label }
        return key.isEmpty ? "Request" : key.replacingOccurrences(of: "_", with: " ").capitalized
    }

    static func symbol(for key: String) -> String { table[key]?.symbol ?? "tray" }

    /// Solid tile colour for the type (the row's 56pt tile and the detail header).
    static func tileColor(for key: String) -> Color { table[key]?.tile ?? Color.nx.faint }

    /// Same colour, for callers that still think of it as a tint.
    static func tint(for key: String) -> Color { tileColor(for: key) }

    /// "INC", "BUG", "ACC"…: the code printed on the type tile. An unknown
    /// type shows its first three letters so an admin-added type still reads.
    static func code(for key: String) -> String {
        if let row = table[key] { return row.code }
        let letters = key.filter(\.isLetter).prefix(3).uppercased()
        return letters.isEmpty ? "REQ" : letters
    }
}

/// How a ticket was closed out (the Resolve dialog's picker).
enum TicketResolution: String, CaseIterable, Identifiable {
    case fixed, done
    case wontFix = "wont_fix"
    case duplicate
    case cannotReproduce = "cannot_reproduce"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .fixed: "Fixed"
        case .done: "Done"
        case .wontFix: "Won't fix"
        case .duplicate: "Duplicate"
        case .cannotReproduce: "Cannot reproduce"
        }
    }
}

enum TicketApproval {
    static func label(for status: String) -> String {
        switch status {
        case "pending": "Awaiting approval"
        case "approved": "Approved"
        case "rejected": "Rejected"
        default: ""
        }
    }
}

// MARK: - Access

/// `GET /task-tickets/my-access`: what the server will let this person do,
/// so screens show exactly that instead of guessing from roles.
struct TicketAccess: Decodable, Hashable {
    var onDesk = false
    var canAct = false
    var privileged = false
    var role = ""
    var canWorkQueue = false
    var canReadInternal = false
    var canAssign = false
    var canDelete = false
    var canManageDesk = false

    /// Any status is theirs to set; a requester only resolves, confirms or reopens.
    var canEditStatus: Bool { onDesk || canAct || privileged || canWorkQueue }

    enum CodingKeys: String, CodingKey {
        case onDesk, canAct, privileged, role, canWorkQueue, canReadInternal, canAssign, canDelete, canManageDesk
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        onDesk = c.value(.onDesk, false)
        canAct = c.value(.canAct, false)
        privileged = c.value(.privileged, false)
        role = c.text(.role)
        canWorkQueue = c.value(.canWorkQueue, false)
        canReadInternal = c.value(.canReadInternal, false)
        canAssign = c.value(.canAssign, false)
        canDelete = c.value(.canDelete, false)
        canManageDesk = c.value(.canManageDesk, false)
    }
}

// MARK: - Ticket

/// The newest comment on a list row, so the queue reads like an inbox.
struct TicketLatestComment: Decodable, Hashable {
    var authorId = ""
    var body = ""
    var createdAt = ""
    var internalNote = false

    enum CodingKeys: String, CodingKey { case authorId, body, createdAt, internalNote = "internal" }

    init(authorId: String, body: String, createdAt: String, internalNote: Bool = false) {
        self.authorId = authorId
        self.body = body
        self.createdAt = createdAt
        self.internalNote = internalNote
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        authorId = c.text(.authorId)
        body = c.text(.body)
        createdAt = c.text(.createdAt)
        internalNote = c.value(.internalNote, false)
    }
}

struct Ticket: Identifiable, Hashable, Decodable {
    var id: String
    var code = ""
    var subject = ""
    /// HTML, as the web editor stores it.
    var description = ""
    var type = "request"
    var status: TicketStatus = .open
    var priority: TaskPriority = .medium
    var requesterId = ""
    var assigneeId = ""
    var createdById = ""
    var departmentId = ""
    var companyId = ""
    var hrDepartmentId = ""
    var tags: [String] = []
    var watcherIds: [String] = []
    var resolution = ""
    var resolutionNote = ""
    var csatRating = 0
    var csatComment = ""
    var approvalStatus = "none"
    var approverId = ""
    var approvalNote = ""
    var approvalDecidedAt = ""
    var slaDueOn = ""
    var slaDueAt = ""
    var firstResponseDueAt = ""
    var firstResponseAt = ""
    var slaPaused = false
    var slaPausedAt = ""
    var slaPausedMin = 0
    var resolvedAt = ""
    var lastCommentAt = ""
    var requesterUpdateAt = ""
    var requesterSeenAt = ""
    var propertyName = ""
    var propertyUnit = ""
    var source = ""
    var confidentialDesk = ""
    var createdAt = ""
    var modifiedAt = ""
    var latestComment: TicketLatestComment?
    var needsReply = false
    /// Related tickets; the server writes the inverse on the other ticket.
    var links: [TicketLink] = []
    /// Tasks made from this ticket (Create Task from Ticket).
    var taskIds: [String] = []

    var isClosed: Bool { status.isClosed }
    var isPendingApproval: Bool { approvalStatus == "pending" }
    var isFromEmail: Bool { source == "email" }

    /// "#123": the code without its padding zeros.
    var codeLabel: String {
        let digits = code.drop { !$0.isNumber }
        let trimmed = digits.drop { $0 == "0" }
        if trimmed.isEmpty { return code.isEmpty ? "" : "#\(code)" }
        return "#\(trimmed)"
    }

    var createdDate: Date? { NexusTime.timestamp(createdAt) }
    var modifiedDate: Date? { NexusTime.timestamp(modifiedAt) }

    /// The requester has something new to look at (the unread dot).
    var hasUnreadUpdate: Bool {
        guard let update = NexusTime.timestamp(requesterUpdateAt) else { return false }
        guard let seen = NexusTime.timestamp(requesterSeenAt) else { return true }
        return update > seen
    }

    enum CodingKeys: String, CodingKey {
        case id, code, subject, description, type, status, priority, requesterId, assigneeId, createdById,
             departmentId, companyId, hrDepartmentId, tags, watcherIds, resolution, resolutionNote, csatRating,
             csatComment, approvalStatus, approverId, approvalNote, approvalDecidedAt, slaDueOn, slaDueAt, firstResponseDueAt, firstResponseAt,
             slaPaused, slaPausedAt, slaPausedMin, resolvedAt, lastCommentAt, requesterUpdateAt, requesterSeenAt,
             propertyName, propertyUnit, source, confidentialDesk, createdAt, modifiedAt, latestComment, needsReply,
             links, taskIds
    }

    init(id: String, subject: String) {
        self.id = id
        self.subject = subject
    }

    // Lenient: every key but id has a server default, and blanks come as null.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        code = c.text(.code)
        subject = c.text(.subject)
        description = c.text(.description)
        type = c.text(.type, "request")
        status = TicketStatus(raw: c.text(.status, "open"))
        priority = c.value(.priority, .medium)
        requesterId = c.text(.requesterId)
        assigneeId = c.text(.assigneeId)
        createdById = c.text(.createdById)
        departmentId = c.text(.departmentId)
        companyId = c.text(.companyId)
        hrDepartmentId = c.text(.hrDepartmentId)
        tags = c.value(.tags, [])
        watcherIds = c.value(.watcherIds, [])
        resolution = c.text(.resolution)
        resolutionNote = c.text(.resolutionNote)
        csatRating = c.integer(.csatRating)
        csatComment = c.text(.csatComment)
        approvalStatus = c.text(.approvalStatus, "none")
        approverId = c.text(.approverId)
        approvalNote = c.text(.approvalNote)
        approvalDecidedAt = c.text(.approvalDecidedAt)
        slaDueOn = c.day(.slaDueOn)
        slaDueAt = c.text(.slaDueAt)
        firstResponseDueAt = c.text(.firstResponseDueAt)
        firstResponseAt = c.text(.firstResponseAt)
        slaPaused = c.value(.slaPaused, false)
        slaPausedAt = c.text(.slaPausedAt)
        slaPausedMin = c.integer(.slaPausedMin)
        resolvedAt = c.text(.resolvedAt)
        lastCommentAt = c.text(.lastCommentAt)
        requesterUpdateAt = c.text(.requesterUpdateAt)
        requesterSeenAt = c.text(.requesterSeenAt)
        propertyName = c.text(.propertyName)
        propertyUnit = c.text(.propertyUnit)
        source = c.text(.source)
        confidentialDesk = c.text(.confidentialDesk)
        createdAt = c.text(.createdAt)
        modifiedAt = c.text(.modifiedAt)
        latestComment = c.value(.latestComment, nil)
        needsReply = c.value(.needsReply, false)
        links = c.value(.links, [])
        taskIds = c.value(.taskIds, [])
    }
}

// MARK: - Links

/// One related ticket (`{ticketId, type}` on the ticket row).
struct TicketLink: Hashable, Decodable, Identifiable {
    var ticketId: String
    var type: String = "relates"

    var id: String { ticketId }

    enum CodingKeys: String, CodingKey { case ticketId, type }

    init(ticketId: String, type: String) {
        self.ticketId = ticketId
        self.type = type
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ticketId = c.text(.ticketId)
        type = c.text(.type, "relates")
    }
}

/// The four link kinds (`_LINK_INVERSE` in routers/tickets.py).
enum TicketLinkType: String, CaseIterable, Identifiable {
    case relates, duplicate, blocks
    case blockedBy = "blocked_by"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .relates: "Relates to"
        case .duplicate: "Duplicate of"
        case .blocks: "Blocks"
        case .blockedBy: "Blocked by"
        }
    }

    var inverse: TicketLinkType {
        switch self {
        case .relates: .relates
        case .duplicate: .duplicate
        case .blocks: .blockedBy
        case .blockedBy: .blocks
        }
    }

    static func label(for raw: String) -> String { (TicketLinkType(rawValue: raw) ?? .relates).label }
}

// MARK: - Saved replies

/// A canned answer (routers/ticket_saved_replies.py): the agent's own, or
/// shared by the desk of a company. The body is HTML with `{placeholders}`.
struct TicketSavedReply: Identifiable, Hashable, Decodable {
    var id: String
    var title = ""
    var body = ""
    var shared = false
    var useCount = 0

    enum CodingKeys: String, CodingKey { case id, title, body, shared, useCount }

    init(id: String, title: String, body: String, shared: Bool = false) {
        self.id = id
        self.title = title
        self.body = body
        self.shared = shared
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.text(.id)
        title = c.text(.title)
        body = c.text(.body)
        shared = c.value(.shared, false)
        useCount = c.integer(.useCount)
    }

    /// The body as plain text with the known placeholders filled for this
    /// ticket and agent (savedReplies.js). Unknown or empty ones stay as typed.
    func filled(for ticket: Ticket, agent: String) -> String {
        let requester = TaskPeople.displayName(for: ticket.requesterId)
        let me = TaskPeople.displayName(for: agent)
        let values: [String: String] = [
            "requester_first_name": requester.split(separator: " ").first.map(String.init) ?? "",
            "requester_name": requester,
            "ticket_number": ticket.codeLabel.isEmpty ? "" : "Ticket \(ticket.codeLabel)",
            "ticket_subject": ticket.subject,
            "agent_first_name": me.split(separator: " ").first.map(String.init) ?? "",
            "agent_name": me,
        ]
        var text = TicketHTML.plainText(body)
        for (key, value) in values where !value.isEmpty && !(ticket.requesterId.isEmpty && key.hasPrefix("requester")) {
            text = text.replacingOccurrences(of: "{\(key)}", with: value)
        }
        return text
    }
}

/// `POST /task-tickets/{id}/tasks`: the new task and the ticket that now lists it.
struct TicketTaskResult: Decodable {
    var task: TaskItem
    var ticket: Ticket
}

/// `POST /task-tickets/{id}/links`.
struct TicketLinkBody: Encodable {
    var ticketId: String
    var type: String

    enum CodingKeys: String, CodingKey {
        case type
        case ticketId = "ticket_id"
    }
}

// MARK: - SLA clock (ticketMeta.js nextClock / slaState)

/// Default targets per priority, hours. The server is authoritative and
/// sends each ticket's deadlines; these size the at-risk window.
enum TicketSLA {
    static func resolutionHours(_ p: TaskPriority) -> Double {
        switch p {
        case .urgent: 24
        case .high: 48
        case .medium: 72
        case .low: 168
        }
    }

    static func firstResponseHours(_ p: TaskPriority) -> Double {
        switch p {
        case .urgent: 4
        case .high: 8
        case .medium: 24
        case .low: 48
        }
    }

    /// The clock stops while the ticket waits on the requester or for
    /// approval, or when the desk pauses it; it never runs once finished.
    static func isPaused(_ t: Ticket) -> Bool {
        !t.isClosed && (t.slaPaused || t.status == .waitingUser || t.isPendingApproval)
    }

    /// "30m" / "5h" / "3d": days past a week too, never months.
    static func spanWords(_ seconds: TimeInterval) -> String {
        let abs = Swift.abs(seconds)
        if abs < 3600 { return "\(max(1, Int(abs / 60)))m" }
        if abs < 86_400 { return "\(Int(abs / 3600))h" }
        return "\(Int(abs / 86_400))d"
    }

    /// Two units for the SLA bar: "45m", "1h 10m", "5h", "1d 6h", "2d".
    static func spanWordsDetailed(_ seconds: TimeInterval) -> String {
        let abs = Swift.abs(seconds)
        let minutes = Int(abs / 60)
        if minutes < 60 { return "\(max(1, minutes))m" }
        let hours = minutes / 60
        if hours < 24 {
            let rest = minutes % 60
            return rest == 0 ? "\(hours)h" : "\(hours)h \(rest)m"
        }
        let days = hours / 24
        let rest = hours % 24
        return rest == 0 ? "\(days)d" : "\(days)d \(rest)h"
    }

    /// Default window, seconds, for the clock kind the row is showing.
    static func windowSeconds(_ t: Ticket, reply: Bool) -> TimeInterval {
        (reply ? firstResponseHours(t.priority) : resolutionHours(t.priority)) * 3600
    }

    /// Resolution clock: `.breached` / `.atRisk` / `.ok` / `.paused` / `.none`.
    enum State { case none, paused, ok, atRisk, breached }

    static func state(_ t: Ticket, now: Date = .now) -> State {
        if t.isClosed { return .none }
        if let due = NexusTime.timestamp(t.slaDueAt) {
            if isPaused(t) { return .paused }
            let left = due.timeIntervalSince(now)
            if left < 0 { return .breached }
            return left <= max(1, resolutionHours(t.priority) / 4) * 3600 ? .atRisk : .ok
        }
        // A row from before deadlines were moments: compare days.
        guard let dueDay = TaskDay.date(from: t.slaDueOn) else { return .none }
        let endOfDay = Calendar.current.date(byAdding: .day, value: 1, to: dueDay) ?? dueDay
        if endOfDay < now { return .breached }
        return endOfDay.timeIntervalSince(now) <= 86_400 ? .atRisk : .ok
    }

    /// The first-response clock is overdue or inside its own at-risk window.
    static func replyClockBites(_ t: Ticket, now: Date = .now) -> Bool {
        guard t.firstResponseAt.isEmpty, let due = NexusTime.timestamp(t.firstResponseDueAt) else { return false }
        if !t.requesterId.isEmpty && t.requesterId.lowercased() == t.assigneeId.lowercased() { return false }
        return due.timeIntervalSince(now) <= max(1, firstResponseHours(t.priority) / 4) * 3600
    }
}

/// Whichever SLA clock bites next, in words, for a list row or the detail.
struct TicketClock: Hashable {
    enum Kind { case none, paused, reply, resolve }
    enum Tone { case none, slate, orange, red }

    var kind: Kind = .none
    var tone: Tone = .none
    var label = ""
    /// Sort key: live clocks by deadline, paused after them, none last.
    var sortAt: Date = .distantFuture
    /// Share of the clock's window already used, 0…1, for the row's bar.
    var fraction: Double = 0

    /// Red when overdue, orange when at risk, green while fine, grey when paused.
    var color: Color {
        switch tone {
        case .red: Color.nx.red
        case .orange: Color.nx.orange
        case .slate: kind == .paused ? Color.nx.faint : Color.nx.green
        case .none: Color.nx.faint
        }
    }

    static let pausedSortAt = Date(timeIntervalSince1970: 4_000_000_000)

    init() {}

    init(_ t: Ticket, now: Date = .now) {
        if t.isClosed { return }
        if TicketSLA.isPaused(t) {
            kind = .paused
            tone = .slate
            sortAt = Self.pausedSortAt
            if let since = NexusTime.timestamp(t.slaPausedAt) {
                label = "Paused · \(TicketSLA.spanWords(now.timeIntervalSince(since)))"
            } else if t.slaPausedMin > 0 {
                label = "Paused · \(TicketSLA.spanWords(Double(t.slaPausedMin) * 60))"
            } else {
                label = "Paused"
            }
            fraction = 0.3
            return
        }
        let selfServed = !t.requesterId.isEmpty && t.requesterId.lowercased() == t.assigneeId.lowercased()
        let at: Date
        let riskSeconds: TimeInterval
        if t.firstResponseAt.isEmpty, !selfServed, let due = NexusTime.timestamp(t.firstResponseDueAt) {
            kind = .reply
            at = due
            riskSeconds = max(1, TicketSLA.firstResponseHours(t.priority) / 4) * 3600
        } else if let due = NexusTime.timestamp(t.slaDueAt) {
            kind = .resolve
            at = due
            riskSeconds = max(1, TicketSLA.resolutionHours(t.priority) / 4) * 3600
        } else if let day = TaskDay.date(from: t.slaDueOn), let end = Calendar.current.date(byAdding: .day, value: 1, to: day) {
            kind = .resolve
            at = end
            riskSeconds = 86_400
        } else {
            return
        }
        sortAt = at
        let left = at.timeIntervalSince(now)
        let span = TicketSLA.spanWords(left)
        // Elapsed share of the window, measured from when the ticket was raised.
        if let opened = NexusTime.timestamp(t.createdAt), at > opened {
            fraction = min(max(now.timeIntervalSince(opened) / at.timeIntervalSince(opened), 0), 1)
        } else {
            fraction = left < 0 ? 1 : 0.5
        }
        if left < 0 {
            tone = .red
            label = kind == .reply ? "Reply overdue \(span)" : "Overdue \(span)"
        } else {
            tone = left <= riskSeconds ? .orange : .slate
            label = kind == .reply ? "Reply in \(span)" : "\(span) left"
        }
    }
}

// MARK: - Comments & attachments

struct TicketComment: Identifiable, Hashable, Decodable {
    var id: String
    var ticketId = ""
    var authorId = ""
    var body = ""
    var internalNote = false
    var createdAt = ""
    var editedAt = ""

    var createdDate: Date? { NexusTime.timestamp(createdAt) }

    enum CodingKeys: String, CodingKey { case id, ticketId, authorId, body, internalNote = "internal", createdAt, editedAt }

    init(id: String, ticketId: String, authorId: String, body: String, internalNote: Bool = false, createdAt: String) {
        self.id = id
        self.ticketId = ticketId
        self.authorId = authorId
        self.body = body
        self.internalNote = internalNote
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.text(.id)
        ticketId = c.text(.ticketId)
        authorId = c.text(.authorId)
        body = c.text(.body)
        internalNote = c.value(.internalNote, false)
        createdAt = c.text(.createdAt)
        editedAt = c.text(.editedAt)
    }
}

struct TicketAttachment: Identifiable, Hashable, Decodable {
    var id: String
    var name = ""
    /// Bytes when the server has a number; most rows carry a readable size
    /// string instead ("1.8 MB"), kept in `sizeText`.
    var size = 0
    var sizeText = ""
    var kind = ""
    /// The canonical stored URL (a private bucket, opened through `/files/view`)
    /// or an inline `data:` URL from an older row.
    var url = ""
    var addedAt = ""
    var addedBy = ""

    var isImage: Bool { kind == "image" }

    enum CodingKeys: String, CodingKey { case id, name, size, kind, url, addedAt, addedBy }

    init(id: String, name: String, size: Int = 0, kind: String = "", url: String = "", addedBy: String = "") {
        self.id = id
        self.name = name
        self.size = size
        self.kind = kind
        self.url = url
        self.addedBy = addedBy
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.text(.id)
        name = c.text(.name, "Attachment")
        size = c.integer(.size)
        sizeText = size > 0 ? "" : c.text(.size)
        kind = c.text(.kind)
        url = c.text(.url)
        addedAt = c.text(.addedAt)
        addedBy = c.text(.addedBy)
    }
}

/// One line of `GET /task-tickets/{id}/activity`, newest first. `detail` is
/// a sentence fragment written by the server ("attached \"x.pdf\""), read
/// after the actor's name.
struct TicketActivityEntry: Identifiable, Hashable, Decodable {
    var id: String
    var type = ""
    var actorId = ""
    var at = ""
    var detail = ""

    var date: Date? { NexusTime.timestamp(at) }

    enum CodingKeys: String, CodingKey { case id, type, actorId, at, detail }

    init(id: String, type: String, actorId: String, at: String, detail: String) {
        self.id = id
        self.type = type
        self.actorId = actorId
        self.at = at
        self.detail = detail
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.text(.id)
        type = c.text(.type)
        actorId = c.text(.actorId)
        at = c.text(.at)
        detail = c.text(.detail)
    }

    /// An SF Symbol per family of server activity types.
    var symbol: String {
        switch type {
        case "created": "plus.circle"
        case "commented", "comment_deleted": "text.bubble"
        case "status_changed", "auto_closed", "restored": "arrow.triangle.swap"
        case "assigned", "auto_assigned", "auto_assign_gap": "person.crop.circle"
        case "priority_changed": "flag"
        case "attached", "attachment_removed": "paperclip"
        case "watcher_added", "watcher_removed": "person.2"
        case "approval_requested", "approved", "rejected", "approval_reset", "approval_cleared": "checkmark.seal"
        case "escalated", "sla_breach_alert", "overdue_reminder": "exclamationmark.triangle"
        case "sla_changed": "clock"
        case "linked", "unlinked": "link"
        case "task_created", "task_linked", "task_unlinked": "checklist"
        case "deleted": "trash"
        default: "pencil"
        }
    }

    var tint: Color {
        switch type {
        case "escalated", "sla_breach_alert", "rejected", "deleted": Color.nx.red
        case "approved", "auto_closed": Color.nx.green
        case "approval_requested", "overdue_reminder": Color.nx.orange
        default: Color.nx.dim
        }
    }
}

// MARK: - Request bodies (snake_case)

/// `POST /task-tickets`. Only `subject` is required by the server. Status and
/// assignee are deliberately absent: a non-desk caller gets a 403 for them.
struct NewTicket: Encodable {
    var subject: String
    var description = ""
    var type = TicketTypeMeta.defaultIntake
    var priority: TaskPriority = .medium
    var requesterEmail: String?

    enum CodingKeys: String, CodingKey {
        case subject, description, type, priority
        case requesterEmail = "requester_email"
    }
}

/// `PATCH /task-tickets/{id}`: only the keys that are set are sent.
struct TicketPatch: Encodable {
    var status: TicketStatus?
    var priority: TaskPriority?
    var assigneeEmail: String?
    var resolution: String?
    var resolutionNote: String?
    var csatRating: Int?
    var csatComment: String?
    var reopenReason: String?
    var comment: String?
    var commentInternal: Bool?
    /// The whole collaborator list (the web's "Collaborators"), lower-case emails.
    var watcherEmails: [String]?

    enum CodingKeys: String, CodingKey {
        case status, priority, resolution, comment
        case watcherEmails = "watcher_emails"
        case assigneeEmail = "assignee_email"
        case resolutionNote = "resolution_note"
        case csatRating = "csat_rating"
        case csatComment = "csat_comment"
        case reopenReason = "reopen_reason"
        case commentInternal = "comment_internal"
    }
}

/// `POST /task-tickets/{id}/attachments`: the file is already in storage.
struct TicketAttachmentBody: Encodable {
    var name: String
    var size: String
    var kind: String
    var url: String
}

/// `POST /task-tickets/{id}/approval`.
struct TicketApprovalDecision: Encodable {
    var decision: String
    var note: String
}

/// `POST /task-tickets/{id}/request-approval`.
struct TicketApprovalRequest: Encodable {
    var approverEmail: String
    var note: String

    enum CodingKeys: String, CodingKey {
        case note
        case approverEmail = "approver_email"
    }
}

// MARK: - HTML

/// The web stores descriptions and comments as HTML. These are the two
/// directions the phone needs: rough plain text out, simple paragraphs in.
enum TicketHTML {
    /// Strips tags, turning block breaks into newlines and decoding the
    /// common entities. Good enough for a description written in a toolbar editor.
    static func plainText(_ html: String) -> String {
        guard html.contains("<") || html.contains("&") else { return html }
        var text = html
        for pattern in ["<br\\s*/?>", "</p>", "</div>", "</li>", "</h[1-6]>", "</tr>"] {
            text = text.replacingOccurrences(of: pattern, with: "\n", options: [.regularExpression, .caseInsensitive])
        }
        text = text.replacingOccurrences(of: "<li[^>]*>", with: "• ", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let entities: [(String, String)] = [
            ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"),
        ]
        for (entity, char) in entities { text = text.replacingOccurrences(of: entity, with: char) }
        text = text.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Each line becomes an escaped `<p>`, what the web editor would have saved.
    static func paragraphs(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                return trimmed.isEmpty ? "<p><br></p>" : "<p>\(escape(trimmed))</p>"
            }
            .joined()
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
