import SwiftUI

// Mirrors the web Team module's data shapes: `GET /timeclock/my-schedule`,
// `/timeclock/my-schedule/live`, `/timeclock/shift-requests`,
// `/timeclock/timeoff` and `/directory`. Replies are camelCase; ids may
// arrive as numbers, so every id is read as text. Each `init(from:)` lives
// in an extension so the memberwise initializer stays for sample data.

// MARK: - Schedule

/// One shared shift on the schedule (`Shift` in the web's my-schedule reply).
struct TeamShift: Identifiable, Hashable {
    var id: String
    var email = ""
    /// Local calendar day, `YYYY-MM-DD`.
    var date = ""
    /// `HH:MM`; an end before the start means the shift runs overnight.
    var start = ""
    var end = ""
    var label = ""
    var note = ""
    var openSlots = 0
    var weatherStatus = ""
    var paidMin = 0
    var groupId = ""
    var shiftName = ""
    var color = ""
    /// Only on open shifts: the team the slot belongs to.
    var team = ""

    var tint: Color { Color(cssHex: color) ?? Color.nx.brand }
    var isCancelled: Bool { weatherStatus == "cancelled" }
    var timeText: String { NexusTime.range(start, end) }
}

extension TeamShift: Decodable {
    enum CodingKeys: String, CodingKey {
        case id, email, date, start, end, label, note, openSlots, weatherStatus, paidMin, groupId, shiftName, color, team
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.text(.id)
        email = c.text(.email).lowercased()
        date = c.day(.date)
        start = String(c.text(.start).prefix(5))
        end = String(c.text(.end).prefix(5))
        label = c.text(.label)
        note = c.text(.note)
        openSlots = c.integer(.openSlots)
        weatherStatus = c.text(.weatherStatus)
        paidMin = c.integer(.paidMin)
        groupId = c.text(.groupId)
        shiftName = c.text(.shiftName)
        color = c.text(.color)
        team = c.text(.team)
    }
}

/// A person's usual hours (`Preset`), shown on days with no shared shift.
struct TeamShiftPreset: Hashable {
    var name = ""
    var start = ""
    var end = ""
    /// ISO weekdays the preset covers, e.g. "1,2,3,4,5" (7 = Sunday).
    var days = ""
    var color = ""

    var timeText: String { NexusTime.range(start, end) }
}

extension TeamShiftPreset: Decodable {
    enum CodingKeys: String, CodingKey { case name, start, end, days, color }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.text(.name)
        start = String(c.text(.start).prefix(5))
        end = String(c.text(.end).prefix(5))
        days = c.text(.days)
        color = c.text(.color)
    }
}

/// A block of time off on the schedule (own or a teammate's).
struct TeamTimeOffBlock: Hashable {
    var startDate = ""
    var endDate = ""
    var startTime = ""
    var endTime = ""
    var allDay = true
    var type = ""

    func covers(_ day: String) -> Bool {
        !startDate.isEmpty && startDate <= day && day <= (endDate.isEmpty ? startDate : endDate)
    }
}

extension TeamTimeOffBlock: Decodable {
    enum CodingKeys: String, CodingKey { case startDate, endDate, startTime, endTime, allDay, type }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        startDate = c.day(.startDate)
        endDate = c.day(.endDate)
        startTime = String(c.text(.startTime).prefix(5))
        endTime = String(c.text(.endTime).prefix(5))
        allDay = c.value(.allDay, startTime.isEmpty)
        type = c.text(.type)
    }
}

struct TeamMember: Identifiable, Hashable {
    var email: String
    var name = ""
    var isMe = false
    var photoUrl = ""
    var shift: TeamShiftPreset?
    var scheduled: [TeamShift] = []
    var timeoff: [TeamTimeOffBlock] = []

    var id: String { email }
    var displayName: String { name.isEmpty ? TaskPeople.displayName(for: email) : name }
}

extension TeamMember: Decodable {
    enum CodingKeys: String, CodingKey { case email, name, isMe, photoUrl, shift, scheduled, timeoff }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        email = c.text(.email).lowercased()
        name = c.text(.name)
        isMe = c.value(.isMe, false)
        photoUrl = c.text(.photoUrl)
        shift = c.value(.shift, TeamShiftPreset?.none)
        scheduled = c.value(.scheduled, [])
        timeoff = c.value(.timeoff, [])
    }
}

struct TeamGroup: Identifiable, Hashable {
    var id: String
    var name = ""
    var members: [TeamMember] = []
}

extension TeamGroup: Decodable {
    enum CodingKeys: String, CodingKey { case id, name, members }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.text(.id)
        name = c.text(.name, "Team")
        members = c.value(.members, [])
    }
}

struct TeamDayNote: Hashable {
    var date = ""
    var groupId = ""
    var note = ""
}

extension TeamDayNote: Decodable {
    enum CodingKeys: String, CodingKey { case date, groupId, note }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = c.day(.date)
        groupId = c.text(.groupId)
        note = c.text(.note)
    }
}

struct TeamHoliday: Hashable {
    var date = ""
    var name = ""
}

extension TeamHoliday: Decodable {
    enum CodingKeys: String, CodingKey { case date, name }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = c.day(.date)
        name = c.text(.name)
    }
}

/// `GET /timeclock/my-schedule` for one week.
struct TeamSchedule {
    var holidays: [TeamHoliday] = []
    var dayNotes: [TeamDayNote] = []
    var teams: [TeamGroup] = []
    var openShifts: [TeamShift] = []
    var canManage = false
    var timeZone = ""
    /// "monday" or "sunday".
    var weekStart = "monday"
}

extension TeamSchedule: Decodable {
    enum CodingKeys: String, CodingKey { case holidays, dayNotes, teams, openShifts, canManage, timeZone, weekStart }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        holidays = c.value(.holidays, [])
        dayNotes = c.value(.dayNotes, [])
        teams = c.value(.teams, [])
        openShifts = c.value(.openShifts, [])
        canManage = c.value(.canManage, false)
        timeZone = c.text(.timeZone)
        weekStart = c.text(.weekStart, "monday").lowercased() == "sunday" ? "sunday" : "monday"
    }
}

// MARK: - Live

enum TeamLiveState: String, LenientEnum {
    case working, `break`, out
    static var fallback: TeamLiveState { .out }
}

struct TeamLivePerson: Hashable {
    var state: TeamLiveState = .out
    var since = ""

    var sinceDate: Date? { NexusTime.timestamp(since) }
}

extension TeamLivePerson: Decodable {
    enum CodingKeys: String, CodingKey { case state, since }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        state = c.value(.state, .out)
        since = c.text(.since)
    }
}

/// `GET /timeclock/my-schedule/live`: who is punched in right now.
struct TeamLiveSnapshot {
    var people: [String: TeamLivePerson] = [:]
    var late: [String] = []
}

extension TeamLiveSnapshot: Decodable {
    enum CodingKeys: String, CodingKey { case people, late }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw: [String: TeamLivePerson] = c.value(.people, [:])
        people = Dictionary(raw.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { a, _ in a })
        late = c.value(.late, [String]()).map { $0.lowercased() }
    }
}

// MARK: - Shift requests (manager inbox)

enum TeamRequestKind: String, LenientEnum, CaseIterable, Identifiable {
    case swap, offer, open, release
    static var fallback: TeamRequestKind { .open }
    var id: String { rawValue }

    var label: String {
        switch self {
        case .open: "Open shift"
        case .swap: "Swap"
        case .offer: "Offer"
        case .release: "Release"
        }
    }

    var tabTitle: String {
        switch self {
        case .open: "Open shifts"
        case .swap: "Swaps"
        case .offer: "Offers"
        case .release: "Releases"
        }
    }

    var systemImage: String {
        switch self {
        case .open: "hand.raised"
        case .swap: "arrow.left.arrow.right"
        case .offer: "paperplane"
        case .release: "arrow.uturn.backward"
        }
    }
}

enum TeamRequestStatus: String, LenientEnum {
    case pendingPeer = "pending_peer"
    case pendingManager = "pending_manager"
    case approved, declined, rejected, cancelled
    static var fallback: TeamRequestStatus { .pendingManager }

    var label: String {
        switch self {
        case .pendingPeer: "Waiting on teammate"
        case .pendingManager: "Waiting on manager"
        case .approved: "Approved"
        case .declined, .rejected: "Declined"
        case .cancelled: "Cancelled"
        }
    }

    var color: Color {
        switch self {
        case .approved: Color.nx.greenInk
        case .declined, .rejected: Color.nx.redInk
        case .cancelled: Color.nx.faint
        case .pendingPeer, .pendingManager: Color.nx.orangeInk
        }
    }
}

struct TeamRequestPerson: Hashable {
    var email = ""
    var name = ""

    var displayName: String { name.isEmpty ? TaskPeople.displayName(for: email) : name }
}

extension TeamRequestPerson: Decodable {
    enum CodingKeys: String, CodingKey { case email, name }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        email = c.text(.email).lowercased()
        name = c.text(.name)
    }
}

struct TeamShiftRequest: Identifiable, Hashable {
    var id: String
    var kind: TeamRequestKind = .open
    var status: TeamRequestStatus = .pendingManager
    var summary = ""
    var team = ""
    var requester = TeamRequestPerson()
    var target: TeamRequestPerson?
    var shift: TeamShift?
    var targetShift: TeamShift?
    var note = ""
    var peerNote = ""
    var decisionNote = ""
    var createdAt = ""
    var decidedAt = ""

    /// The day the request is about, for "soonest first" ordering.
    var shiftDate: String { shift?.date ?? targetShift?.date ?? "9999" }
}

extension TeamShiftRequest: Decodable {
    enum CodingKeys: String, CodingKey {
        case id, kind, status, summary, team, requester, target, shift, targetShift, note, peerNote, decisionNote, createdAt, decidedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.text(.id)
        kind = c.value(.kind, .open)
        status = c.value(.status, .pendingManager)
        summary = c.text(.summary)
        team = c.text(.team)
        requester = c.value(.requester, TeamRequestPerson())
        target = c.value(.target, TeamRequestPerson?.none)
        shift = c.value(.shift, TeamShift?.none)
        targetShift = c.value(.targetShift, TeamShift?.none)
        note = c.text(.note)
        peerNote = c.text(.peerNote)
        decisionNote = c.text(.decisionNote)
        createdAt = c.text(.createdAt)
        decidedAt = c.text(.decidedAt)
    }
}

/// Company switches behind each request kind (`settings` in the inbox reply).
struct TeamRequestSettings: Hashable {
    var swaps = false
    var offers = false
    var openShifts = false
    var releaseShifts = false

    func allows(_ kind: TeamRequestKind) -> Bool {
        switch kind {
        case .swap: swaps
        case .offer: offers
        case .open: openShifts
        case .release: releaseShifts
        }
    }
}

extension TeamRequestSettings: Decodable {
    enum CodingKeys: String, CodingKey { case swaps, offers, openShifts, releaseShifts }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        swaps = c.value(.swaps, false)
        offers = c.value(.offers, false)
        openShifts = c.value(.openShifts, false)
        releaseShifts = c.value(.releaseShifts, false)
    }
}

/// `GET /timeclock/shift-requests`.
struct TeamRequestInbox {
    var pending: [TeamShiftRequest] = []
    var waitingOnPeer: [TeamShiftRequest] = []
    var recent: [TeamShiftRequest] = []
    var photos: [String: String] = [:]
    var settings = TeamRequestSettings()

    var all: [TeamShiftRequest] { pending + waitingOnPeer + recent }
}

extension TeamRequestInbox: Decodable {
    enum CodingKeys: String, CodingKey { case pending, waitingOnPeer, recent, photos, settings }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pending = c.value(.pending, [])
        waitingOnPeer = c.value(.waitingOnPeer, [])
        recent = c.value(.recent, [])
        photos = c.value(.photos, [:])
        settings = c.value(.settings, TeamRequestSettings())
    }
}

// MARK: - Time off (manager inbox)

/// A soft hint for the decider ("Recommended: approve" / "Check first"); never a decision.
struct TeamTimeOffRecommendation: Hashable {
    var tone = ""
    var label = ""
    var reasons: [String] = []

    var color: Color { tone == "good" ? Color.nx.greenInk : tone == "check" ? Color.nx.orangeInk : Color.nx.dim }
}

extension TeamTimeOffRecommendation: Decodable {
    enum CodingKeys: String, CodingKey { case tone, label, text, reasons }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tone = c.text(.tone)
        // The serializer says `label`; the inbox row hint says `text`.
        let named = c.text(.label)
        label = named.isEmpty ? c.text(.text) : named
        reasons = c.value(.reasons, [String]()).filter { !$0.isEmpty }
    }
}

struct TeamTimeOffRequest: Identifiable, Hashable {
    var id: String
    var email = ""
    var name = ""
    var type = ""
    var startDate = ""
    var endDate = ""
    var startTime = ""
    var endTime = ""
    var note = ""
    var status = "pending"
    var confidential = false
    var awaitingHr = false
    /// False when someone else must decide (then `reviewer` says who).
    var canDecide = true
    var recommendation: TeamTimeOffRecommendation?
    var reviewer = ""

    var displayName: String { name.isEmpty ? TaskPeople.displayName(for: email) : name }
    var isPartialDay: Bool { !startTime.isEmpty && !endTime.isEmpty }
    /// "sick" → "Sick"; "Medical Appointment" stays as sent.
    var typeLabel: String {
        let t = type.replacingOccurrences(of: "_", with: " ")
        return t.isEmpty ? "Time off" : t.prefix(1).uppercased() + t.dropFirst()
    }
}

extension TeamTimeOffRequest: Decodable {
    enum CodingKeys: String, CodingKey {
        case id, email, name, type, startDate, endDate, startTime, endTime, note, status, confidential, awaitingHr,
             canDecide, recommendation, reviewer
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.text(.id)
        email = c.text(.email).lowercased()
        name = c.text(.name)
        type = c.text(.type)
        startDate = c.day(.startDate)
        endDate = c.day(.endDate)
        startTime = String(c.text(.startTime).prefix(5))
        endTime = String(c.text(.endTime).prefix(5))
        note = c.text(.note)
        status = c.text(.status, "pending")
        confidential = c.value(.confidential, false)
        awaitingHr = c.value(.awaitingHr, false)
        canDecide = c.value(.canDecide, true)
        recommendation = c.value(.recommendation, TeamTimeOffRecommendation?.none)
        reviewer = c.text(.reviewer)
    }
}

// MARK: - Request bodies (snake_case, as the API expects)

/// `POST /timeclock/shift-requests` claiming an open shift.
struct TeamOpenShiftClaim: Encodable {
    var kind = "open"
    var shiftId: String

    enum CodingKeys: String, CodingKey {
        case kind
        case shiftId = "shift_id"
    }
}

/// `POST /timeclock/shift-requests/{id}/decide`.
struct TeamRequestDecision: Encodable {
    var approve: Bool
    var note: String?
    /// Approve despite a schedule conflict (after the 409 prompt).
    var force: Bool?

    enum CodingKeys: String, CodingKey { case approve, note, force }
}

/// `PATCH /timeclock/timeoff/{id}`.
struct TeamTimeOffDecision: Encodable {
    /// "approved" or "rejected".
    var status: String
    var note: String?

    enum CodingKeys: String, CodingKey { case status, note }
}

// MARK: - Directory

enum TeamAvailabilityState: String, LenientEnum {
    case `in`, `break`, out, scheduled, partial, off, holiday
    static var fallback: TeamAvailabilityState { .out }

    /// Dot colors match the web directory's AVAILABILITY_META.
    var color: Color {
        switch self {
        case .in: Color(hex: "#16a34a")
        case .break, .partial: Color(hex: "#d97706")
        case .out: Color(hex: "#9ca3af")
        case .scheduled: Color(hex: "#2563eb")
        case .off: Color(hex: "#dc2626")
        case .holiday: Color(hex: "#7c3aed")
        }
    }

    var defaultLabel: String {
        switch self {
        case .in: "On shift"
        case .break: "On break"
        case .out, .scheduled: "Off shift"
        case .partial: "Partly out"
        case .off: "Off today"
        case .holiday: "Company holiday"
        }
    }
}

struct TeamAvailability: Hashable {
    var state: TeamAvailabilityState = .out
    var label = ""
    var detail = ""

    /// Sentence case; the server sends Title Case ("On Shift").
    var text: String { label.isEmpty ? state.defaultLabel : label.prefix(1).uppercased() + label.dropFirst().lowercased() }
}

extension TeamAvailability: Decodable {
    enum CodingKeys: String, CodingKey { case state, label, detail }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        state = c.value(.state, .out)
        label = c.text(.label)
        detail = c.text(.detail)
    }
}

struct TeamDirectoryPerson: Identifiable, Hashable {
    var email: String
    var name = ""
    var jobTitle = ""
    var department = ""
    /// "lead", "backup" or "".
    var departmentRole = ""
    var companyName = ""
    var location = ""
    var city = ""
    var state = ""
    var officePhone = ""
    var mobile = ""
    var managerEmail = ""
    var managerName = ""
    var photoUrl = ""
    var timeZone = ""
    var availability: TeamAvailability?

    var id: String { email }
    var displayName: String { name.isEmpty ? TaskPeople.displayName(for: email) : name }
    var isLead: Bool { departmentRole == "lead" }
    var isOffToday: Bool { availability.map { $0.state == .off || $0.state == .holiday } ?? false }
    var place: String { [city, state].filter { !$0.isEmpty }.joined(separator: ", ") }
}

extension TeamDirectoryPerson: Decodable {
    enum CodingKeys: String, CodingKey {
        case email, name, jobTitle, department, departmentRole, companyName, location, city, state,
             officePhone, mobile, managerEmail, managerName, photoUrl, timeZone, availability
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        email = c.text(.email).lowercased()
        name = c.text(.name)
        jobTitle = c.text(.jobTitle)
        department = c.text(.department)
        departmentRole = c.text(.departmentRole)
        companyName = c.text(.companyName)
        location = c.text(.location)
        city = c.text(.city)
        state = c.text(.state)
        officePhone = c.text(.officePhone)
        mobile = c.text(.mobile)
        managerEmail = c.text(.managerEmail).lowercased()
        managerName = c.text(.managerName)
        photoUrl = c.text(.photoUrl)
        timeZone = c.text(.timeZone)
        availability = c.value(.availability, TeamAvailability?.none)
    }
}

/// `GET /directory`.
struct TeamDirectoryResponse {
    var people: [TeamDirectoryPerson] = []
}

extension TeamDirectoryResponse: Decodable {
    enum CodingKeys: String, CodingKey { case people }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        people = c.value(.people, [])
    }
}

// MARK: - Days & formatting

enum TeamDay {
    /// First day of the week holding `day`, per the company's `weekStart`.
    static func weekStart(containing day: String, startsOn weekStart: String) -> String {
        guard let d = TaskDay.date(from: day) else { return day }
        let weekday = Calendar.current.component(.weekday, from: d) // 1 = Sunday
        let first = weekStart == "sunday" ? 1 : 2
        return TaskDay.adding(-((weekday - first + 7) % 7), to: day)
    }

    /// "Nov 3 - Nov 9" for a week or a leave; a single day reads "Wed, Nov 5".
    static func rangeText(_ start: String, _ end: String) -> String {
        guard let s = TaskDay.date(from: start) else { return start }
        let e = TaskDay.date(from: end) ?? s
        if start == end || end.isEmpty { return shortText(start) }
        return "\(s.formatted(.dateTime.month(.abbreviated).day())) - \(e.formatted(.dateTime.month(.abbreviated).day()))"
    }

    /// "Wed, Nov 5".
    static func shortText(_ day: String) -> String {
        guard let d = TaskDay.date(from: day) else { return day }
        return d.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    /// Minutes since a punch, for "On break · 12m".
    static func minutesSince(_ date: Date?) -> Int {
        guard let date else { return 0 }
        return max(0, Int(Date.now.timeIntervalSince(date) / 60))
    }
}
