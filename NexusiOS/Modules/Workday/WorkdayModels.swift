import SwiftUI

// Mirrors the web Workday module's shapes (frontend/src/views/TimeClock.jsx,
// components/MyShifts.jsx) as served by backend/routers/timeclock.py, myhr.py
// and leave_balances.py. Replies are camelCase; request bodies are snake_case.
// ClockPunch timestamps are naive UTC (`YYYY-MM-DDTHH:MM:SS`, no `Z`).

// MARK: - Time clock

/// A punch's kind. `none` is the fallback for an unknown value, never sent.
enum ClockPunchKind: String, LenientEnum, Encodable, CaseIterable {
    case clockIn = "in"
    case clockOut = "out"
    case breakStart = "break_start"
    case breakEnd = "break_end"
    case none = ""

    static let fallback: ClockPunchKind = .none

    var buttonTitle: String {
        switch self {
        case .clockIn: "Punch in"
        case .clockOut: "Punch out"
        case .breakStart: "Start break"
        case .breakEnd: "End break"
        case .none: ""
        }
    }

    /// Status line verb, "Punched in at 9:02 AM".
    var pastTense: String {
        switch self {
        case .clockIn: "Punched in"
        case .clockOut: "Punched out"
        case .breakStart: "Break started"
        case .breakEnd: "Break ended"
        case .none: "Last punch"
        }
    }

    var tint: Color {
        switch self {
        case .clockIn, .breakEnd: .brand
        case .clockOut: .statusRed
        case .breakStart: .statusOrange
        case .none: .inkDim
        }
    }
}

struct ClockPunch: Identifiable, Hashable, Decodable {
    var id: String
    var kind: ClockPunchKind = .none
    /// Naive UTC stamp.
    var at: String = ""
    var localDate: String = ""
    var geoStatus: String = ""
    var workSiteName: String = ""
    var note: String = ""
    var voided: Bool = false

    var date: Date? { NexusTime.timestamp(at) }

    enum CodingKeys: String, CodingKey { case id, kind, at, localDate, geoStatus, workSiteName, note, voided }

    init(id: String, kind: ClockPunchKind, at: Date) {
        self.id = id
        self.kind = kind
        self.at = NexusTime.naiveUTC(at)
        self.localDate = TaskDay.string(from: at)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.text(.id, UUID().uuidString)
        kind = c.value(.kind, .none)
        at = c.text(.at)
        localDate = c.day(.localDate)
        geoStatus = c.text(.geoStatus)
        workSiteName = c.text(.workSiteName)
        note = c.text(.note)
        voided = c.value(.voided, false)
    }

    /// The web's geo chip: where the punch was recorded, or how it was flagged.
    var geoLabel: (text: String, color: Color)? {
        switch geoStatus {
        case "in_fence": (workSiteName.isEmpty ? "At a work site" : "At \(workSiteName)", .statusGreen)
        case "out_of_fence": ("Out of location - flagged", .statusOrange)
        case "remote": ("Remote", .inkDim)
        case "low_accuracy": ("Approximate location", .inkDim)
        case "no_location", "location_off": ("Location recorded", .inkDim)
        default: nil
        }
    }
}

/// One local day of punches, as `/timeclock/status` and `/timeclock/me` summarize them.
struct ClockDay: Decodable, Hashable {
    var workedMin: Int = 0
    var breakMin: Int = 0
    var paidBreakMin: Int = 0
    var firstIn: String = ""
    var lastOut: String = ""
    var flags: [String] = []
    var punches: [ClockPunch] = []

    enum CodingKeys: String, CodingKey { case workedMin, breakMin, paidBreakMin, firstIn, lastOut, flags, punches }

    init(workedMin: Int = 0, breakMin: Int = 0, firstIn: String = "", lastOut: String = "", punches: [ClockPunch] = []) {
        self.workedMin = workedMin
        self.breakMin = breakMin
        self.firstIn = firstIn
        self.lastOut = lastOut
        self.punches = punches
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        workedMin = c.integer(.workedMin)
        breakMin = c.integer(.breakMin)
        paidBreakMin = c.integer(.paidBreakMin)
        firstIn = c.text(.firstIn)
        lastOut = c.text(.lastOut)
        flags = c.value(.flags, [])
        punches = c.value(.punches, [])
    }
}

struct ClockGeofencedSite: Identifiable, Hashable, Decodable {
    var id: String
    var name: String

    enum CodingKeys: String, CodingKey { case id, name }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.text(.id)
        name = c.text(.name)
    }
}

/// `GET /timeclock/status`: where the person stands right now plus the last 7 days.
struct ClockStatus: Decodable {
    var lastPunch: ClockPunch?
    var allowed: [ClockPunchKind] = []
    var staleOpenShift: Bool = false
    var staleOpenSince: String = ""
    var days: [String: ClockDay] = [:]
    var todayUtc: String = ""
    var geofencedSites: [ClockGeofencedSite] = []
    var bodRequired: Bool = false
    var eodRequired: Bool = false
    var bodExempt: Bool = false
    var timeTrackingExempt: Bool = false
    var breakCountdown: Bool = false

    enum CodingKeys: String, CodingKey {
        case lastPunch, allowed, staleOpenShift, staleOpenSince, days, todayUtc, geofencedSites,
             bodRequired, eodRequired, bodExempt, timeTrackingExempt, breakCountdown
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lastPunch = c.value(.lastPunch, ClockPunch?.none)
        // Unknown kinds decode to `.none`; never offer a button for them.
        allowed = c.value(.allowed, [ClockPunchKind]()).filter { $0 != .none }
        staleOpenShift = c.value(.staleOpenShift, false)
        staleOpenSince = c.text(.staleOpenSince)
        days = c.value(.days, [:])
        todayUtc = c.day(.todayUtc)
        geofencedSites = c.value(.geofencedSites, [])
        bodRequired = c.value(.bodRequired, false)
        eodRequired = c.value(.eodRequired, false)
        bodExempt = c.value(.bodExempt, false)
        timeTrackingExempt = c.value(.timeTrackingExempt, false)
        breakCountdown = c.value(.breakCountdown, false)
    }

    /// Same rule as the web: a shift open more than 16h counts as out.
    var isClockedIn: Bool {
        guard let lastPunch else { return false }
        return lastPunch.kind != .clockOut && lastPunch.kind != .none && !staleOpenShift
    }

    var isOnBreak: Bool { isClockedIn && lastPunch?.kind == .breakStart }

    /// The punch that opened the current session (the day's last "in"), so the
    /// stopwatch and the 12-hour banner measure the whole shift, not the last break.
    var sessionStart: Date? {
        guard isClockedIn, let lastPunch else { return nil }
        let dayPunches = days[lastPunch.localDate]?.punches ?? []
        let opener = dayPunches.last { $0.kind == .clockIn && !$0.voided }
        return (opener ?? lastPunch).date
    }
}

/// `POST /timeclock/punch`. Coordinates travel as strings, as on the web.
struct ClockPunchRequest: Encodable {
    var kind: ClockPunchKind
    var lat: String?
    var lng: String?
    var accuracyM: Int?
    var tzOffsetMin: Int = NexusTime.tzOffsetMinutes
    var note: String = ""
    /// UTC stamp of the button press, so a slow location fix doesn't shift the punch.
    var clickedAt: String
    /// Only for pairing a shared office PC to a person; the phone sends it empty.
    var pairNonce: String = ""
    var locationOff: Bool = false

    enum CodingKeys: String, CodingKey {
        case kind, lat, lng, note
        case accuracyM = "accuracy_m"
        case tzOffsetMin = "tz_offset_min"
        case clickedAt = "clicked_at"
        case pairNonce = "pair_nonce"
        case locationOff = "location_off"
    }
}

struct ClockPunchResponse: Decodable {
    var punch: ClockPunch?
    var allowed: [ClockPunchKind] = []
    var firstInToday: Bool = false
    var promptEod: Bool = false
    var locationAsk: Bool = false

    enum CodingKeys: String, CodingKey { case punch, allowed, firstInToday, promptEod, locationAsk }

    init(punch: ClockPunch?, allowed: [ClockPunchKind], locationAsk: Bool = false) {
        self.punch = punch
        self.allowed = allowed
        self.locationAsk = locationAsk
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        punch = c.value(.punch, ClockPunch?.none)
        allowed = c.value(.allowed, [ClockPunchKind]()).filter { $0 != .none }
        firstInToday = c.value(.firstInToday, false)
        promptEod = c.value(.promptEod, false)
        locationAsk = c.value(.locationAsk, false)
    }
}

/// `POST /timeclock/bod`: the beginning/end-of-day note the clock asks for
/// before the first punch in and the punch out. `id` is a client uuid so a
/// retried request doesn't post twice.
struct ClockTeamMessage: Encodable {
    var id: String = UUID().uuidString.lowercased()
    /// "bod" or "eod".
    var kind: String
    var message: String
    var sent: Bool = false
    var tzOffsetMin: Int = NexusTime.tzOffsetMinutes

    /// What the web posts when the person wrote the note somewhere else.
    static let skippedMessage = "(sent outside Nexus)"

    enum CodingKeys: String, CodingKey {
        case id, kind, message, sent
        case tzOffsetMin = "tz_offset_min"
    }
}

/// `POST /timeclock/punch-location`: a fix attached to the last punch after the fact.
struct ClockPunchLocation: Encodable {
    var lat: String
    var lng: String
    var accuracyM: Int

    enum CodingKeys: String, CodingKey {
        case lat, lng
        case accuracyM = "accuracy_m"
    }
}

// MARK: - Timecard

struct TimecardDay: Identifiable, Hashable, Decodable {
    var date: String
    var workedMin: Int = 0
    var regMin: Int = 0
    var otMin: Int = 0
    var breakMin: Int = 0

    var id: String { date }

    enum CodingKeys: String, CodingKey { case date, workedMin, regMin, otMin, breakMin }

    init(date: String, workedMin: Int, breakMin: Int = 0) {
        self.date = date
        self.workedMin = workedMin
        self.regMin = min(workedMin, 480)
        self.otMin = max(workedMin - 480, 0)
        self.breakMin = breakMin
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = c.day(.date)
        workedMin = c.integer(.workedMin)
        regMin = c.integer(.regMin)
        otMin = c.integer(.otMin)
        breakMin = c.integer(.breakMin)
    }
}

struct TimecardTotals: Decodable, Hashable {
    var regMin: Int = 0
    var otMin: Int = 0
    var workedMin: Int = 0
    var breakMin: Int = 0
    var missingPunches: Int = 0
    var pendingEdits: Int = 0

    enum CodingKeys: String, CodingKey { case regMin, otMin, workedMin, breakMin, missingPunches, pendingEdits }

    init(regMin: Int = 0, otMin: Int = 0, workedMin: Int = 0, breakMin: Int = 0) {
        self.regMin = regMin
        self.otMin = otMin
        self.workedMin = workedMin
        self.breakMin = breakMin
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        regMin = c.integer(.regMin)
        otMin = c.integer(.otMin)
        workedMin = c.integer(.workedMin)
        breakMin = c.integer(.breakMin)
        missingPunches = c.integer(.missingPunches)
        pendingEdits = c.integer(.pendingEdits)
    }
}

/// `GET /timeclock/my-payroll`: the current pay period's timecard.
struct TimecardPeriod: Decodable {
    var periodStart: String = ""
    var periodEnd: String = ""
    var days: [TimecardDay] = []
    var totals = TimecardTotals()

    enum CodingKeys: String, CodingKey { case periodStart, periodEnd, days, totals }

    init(periodStart: String, periodEnd: String, days: [TimecardDay], totals: TimecardTotals) {
        self.periodStart = periodStart
        self.periodEnd = periodEnd
        self.days = days
        self.totals = totals
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        periodStart = c.day(.periodStart)
        periodEnd = c.day(.periodEnd)
        days = c.value(.days, [])
        totals = c.value(.totals, TimecardTotals())
    }
}

// MARK: - Profile

struct WorkdayEmergencyContact: Hashable, Decodable {
    var name: String = ""
    var relationship: String = ""
    var phone: String = ""

    enum CodingKeys: String, CodingKey { case name, relationship, phone }

    init(name: String = "", relationship: String = "", phone: String = "") {
        self.name = name
        self.relationship = relationship
        self.phone = phone
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.text(.name)
        relationship = c.text(.relationship)
        phone = c.text(.phone)
    }
}

/// `GET /myhr/profile`: the person's own record, minus HR-only fields.
struct WorkdayProfile: Hashable, Decodable {
    var firstName: String = ""
    var lastName: String = ""
    var workEmail: String = ""
    var personalEmail: String = ""
    var phone: String = ""
    var jobTitle: String = ""
    var department: String = ""
    var employmentType: String = ""
    var startDate: String = ""
    /// The manager's display name (the server resolves the email).
    var manager: String = ""
    var location: String = ""
    var emergency = WorkdayEmergencyContact()

    var fullName: String {
        let name = "\(firstName) \(lastName)".trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? TaskPeople.displayName(for: workEmail) : name
    }

    enum CodingKeys: String, CodingKey {
        case firstName, lastName, workEmail, personalEmail, phone, jobTitle, department, employmentType,
             startDate, manager, location, personal
    }

    private enum PersonalKeys: String, CodingKey { case emergency }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        firstName = c.text(.firstName)
        lastName = c.text(.lastName)
        workEmail = c.text(.workEmail)
        personalEmail = c.text(.personalEmail)
        phone = c.text(.phone)
        jobTitle = c.text(.jobTitle)
        department = c.text(.department)
        employmentType = c.text(.employmentType)
        startDate = c.day(.startDate)
        manager = c.text(.manager)
        location = c.text(.location)
        // Emergency contact lives under the free-form `personal` blob.
        if let personal = try? c.nestedContainer(keyedBy: PersonalKeys.self, forKey: .personal) {
            emergency = personal.value(.emergency, WorkdayEmergencyContact())
        }
    }
}

/// `PUT /myhr/profile`: the self-service fields. Only the keys set are changed.
struct WorkdayProfileUpdate: Encodable {
    var personalEmail: String?
    var phone: String?
    var emergencyName: String?
    var emergencyRelationship: String?
    var emergencyPhone: String?

    enum CodingKeys: String, CodingKey {
        case phone
        case personalEmail = "personal_email"
        case emergencyName = "emergency_name"
        case emergencyRelationship = "emergency_relationship"
        case emergencyPhone = "emergency_phone"
    }
}

// MARK: - Time off

enum MyTimeOffStatus: String, LenientEnum {
    case pending, approved, rejected, cancelled

    static let fallback: MyTimeOffStatus = .pending

    var label: String {
        switch self {
        case .pending: "Pending"
        case .approved: "Approved"
        case .rejected: "Rejected"
        case .cancelled: "Cancelled"
        }
    }

    var color: Color {
        switch self {
        case .pending: .statusOrange
        case .approved: .statusGreen
        case .rejected: .statusRed
        case .cancelled: .inkFaint
        }
    }
}

struct MyTimeOffRequest: Identifiable, Hashable, Decodable {
    var id: String
    var type: String = "personal"
    var startDate: String = ""
    var endDate: String = ""
    var startTime: String = ""
    var endTime: String = ""
    var note: String = ""
    var status: MyTimeOffStatus = .pending
    var approverName: String = ""
    var decidedAt: String = ""
    var decideNote: String = ""
    var createdAt: String = ""
    var confidential: Bool = false
    /// Manager approved; HR's approval is next.
    var awaitingHr: Bool = false

    var canCancel: Bool { status == .pending || status == .approved }
    var isPartialDay: Bool { !startTime.isEmpty && !endTime.isEmpty }

    /// Status pill text, with the HR step called out as on the web.
    var statusLabel: String { awaitingHr && status == .pending ? "Awaiting HR approval" : status.label }

    /// "Mar 4" / "Mar 4 - Mar 8" / "Mar 4, 9a - 1p".
    var dateLabel: String {
        let start = TaskDay.date(from: startDate)?.formatted(.dateTime.month(.abbreviated).day()) ?? startDate
        if isPartialDay { return "\(start), \(NexusTime.range(startTime, endTime))" }
        guard endDate != startDate, !endDate.isEmpty else { return start }
        let end = TaskDay.date(from: endDate)?.formatted(.dateTime.month(.abbreviated).day()) ?? endDate
        return "\(start) - \(end)"
    }

    /// Whole days covered, inclusive.
    var dayCount: Int {
        guard let a = TaskDay.date(from: startDate), let b = TaskDay.date(from: endDate) else { return 1 }
        return max((Calendar.current.dateComponents([.day], from: a, to: b).day ?? 0) + 1, 1)
    }

    enum CodingKeys: String, CodingKey {
        case id, type, startDate, endDate, startTime, endTime, note, status, approverName, decidedAt, decideNote,
             createdAt, confidential, awaitingHr
    }

    init(id: String, type: String, startDate: String, endDate: String, status: MyTimeOffStatus, note: String = "") {
        self.id = id
        self.type = type
        self.startDate = startDate
        self.endDate = endDate
        self.status = status
        self.note = note
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.text(.id)
        type = c.text(.type, "personal")
        startDate = c.day(.startDate)
        endDate = c.day(.endDate)
        startTime = c.text(.startTime)
        endTime = c.text(.endTime)
        note = c.text(.note)
        status = c.value(.status, .pending)
        approverName = c.text(.approverName)
        decidedAt = c.text(.decidedAt)
        decideNote = c.text(.decideNote)
        createdAt = c.text(.createdAt)
        confidential = c.value(.confidential, false)
        awaitingHr = c.value(.awaitingHr, false)
    }
}

/// `POST /timeclock/timeoff`. Times are blank for whole-day requests.
struct MyTimeOffBody: Encodable {
    var type: String
    var startDate: String
    var endDate: String
    var startTime: String = ""
    var endTime: String = ""
    var note: String = ""
    var confidential: Bool = false

    enum CodingKeys: String, CodingKey {
        case type, note, confidential
        case startDate = "start_date"
        case endDate = "end_date"
        case startTime = "start_time"
        case endTime = "end_time"
    }
}

/// `GET /timeclock/timeoff/types`. Items arrive as strings or `{id, name}`.
struct MyTimeOffTypes: Decodable {
    var builtIn: [String] = ["vacation", "sick", "personal", "other"]
    var custom: [String] = []
    var requestsOn: Bool = true

    var all: [String] {
        var seen: Set<String> = []
        return (builtIn + custom).filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    enum CodingKeys: String, CodingKey { case builtIn, custom, requestsOn }

    /// A reason as a plain string or a `{id, name}` object.
    private struct Reason: Decodable {
        let name: String
        private enum Keys: String, CodingKey { case id, name, label }

        init(from decoder: Decoder) throws {
            if let s = try? decoder.singleValueContainer().decode(String.self) {
                name = s
            } else {
                let c = try decoder.container(keyedBy: Keys.self)
                let label = c.text(.name, c.text(.label))
                name = label.isEmpty ? c.text(.id) : label
            }
        }
    }

    init(builtIn: [String], custom: [String], requestsOn: Bool) {
        self.builtIn = builtIn
        self.custom = custom
        self.requestsOn = requestsOn
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let built: [Reason] = c.value(.builtIn, [])
        if !built.isEmpty { builtIn = built.map(\.name) }
        custom = c.value(.custom, [Reason]()).map(\.name)
        requestsOn = c.value(.requestsOn, true)
    }
}

/// Display name for a time-off reason: "sick" → "Sick", custom ones as entered.
enum MyTimeOffReason {
    static func label(_ raw: String) -> String {
        switch raw.lowercased() {
        case "vacation": "Vacation"
        case "sick": "Sick"
        case "personal": "Personal"
        case "other": "Other"
        default: raw
        }
    }
}

struct WorkdayLeaveBucket: Hashable, Decodable {
    var available: Double = 0
    var upcoming: Double = 0
    var pending: Double = 0
    var eligible: Bool = true

    enum CodingKeys: String, CodingKey { case available, upcoming, pending, eligible }

    init(available: Double, upcoming: Double = 0, pending: Double = 0, eligible: Bool = true) {
        self.available = available
        self.upcoming = upcoming
        self.pending = pending
        self.eligible = eligible
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        available = c.number(.available)
        upcoming = c.number(.upcoming)
        pending = c.number(.pending)
        eligible = c.value(.eligible, true)
    }
}

/// `GET /leave-balances/me`. `live` false means no policy covers the person.
struct WorkdayLeaveBalances: Decodable {
    var live: Bool = false
    var policyName: String = ""
    /// "hours" or "days".
    var unit: String = "hours"
    var vacation = WorkdayLeaveBucket(available: 0)
    var sick = WorkdayLeaveBucket(available: 0)

    enum CodingKeys: String, CodingKey { case live, policy, vacation, sick }
    private enum PolicyKeys: String, CodingKey { case name, unit }

    init(live: Bool, policyName: String, unit: String, vacation: WorkdayLeaveBucket, sick: WorkdayLeaveBucket) {
        self.live = live
        self.policyName = policyName
        self.unit = unit
        self.vacation = vacation
        self.sick = sick
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        live = c.value(.live, false)
        if let p = try? c.nestedContainer(keyedBy: PolicyKeys.self, forKey: .policy) {
            policyName = p.text(.name)
            unit = p.text(.unit, "hours")
        }
        vacation = c.value(.vacation, WorkdayLeaveBucket(available: 0))
        sick = c.value(.sick, WorkdayLeaveBucket(available: 0))
    }

    /// "12 h" / "1.5 days".
    func format(_ amount: Double) -> String {
        let n = amount == amount.rounded() ? String(Int(amount)) : String(format: "%.1f", amount)
        return unit.hasPrefix("day") ? "\(n) \(amount == 1 ? "day" : "days")" : "\(n) h"
    }
}

// MARK: - Shifts

/// The person's default shift preset; `days` are ISO weekdays (1 = Mon … 7 = Sun).
struct MyShiftPreset: Hashable, Decodable {
    var id: String = ""
    var name: String = ""
    var start: String = ""
    var end: String = ""
    var days: Set<Int> = []
    var color: String = ""

    enum CodingKeys: String, CodingKey { case id, name, start, end, days, color }

    init(id: String, name: String, start: String, end: String, days: Set<Int>, color: String) {
        self.id = id
        self.name = name
        self.start = start
        self.end = end
        self.days = days
        self.color = color
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.text(.id)
        name = c.text(.name)
        start = c.text(.start)
        end = c.text(.end)
        days = Set(c.text(.days).split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) })
        color = c.text(.color)
    }
}

struct MyShift: Identifiable, Hashable, Decodable {
    var id: String
    var date: String = ""
    var start: String = ""
    var end: String = ""
    var label: String = ""
    var note: String = ""
    /// "" | cancelled | delayed | shortened | moved | kept.
    var weatherStatus: String = ""
    var breakMin: Int = 0
    var paidMin: Int = 0
    var shiftName: String = ""
    var color: String = ""

    var isCancelled: Bool { weatherStatus == "cancelled" }
    var tint: Color { Color(cssHex: color) ?? .brand }

    /// Paid minutes, or the span minus the break when the server didn't total it.
    var minutes: Int {
        if paidMin > 0 { return paidMin }
        func mins(_ hhmm: String) -> Int? {
            let p = hhmm.split(separator: ":")
            guard p.count >= 2, let h = Int(p[0]), let m = Int(p[1]) else { return nil }
            return h * 60 + m
        }
        guard let s = mins(start), let e = mins(end) else { return 0 }
        let span = e >= s ? e - s : e + 24 * 60 - s
        return max(span - breakMin, 0)
    }

    enum CodingKeys: String, CodingKey { case id, date, start, end, label, note, weatherStatus, breakMin, paidMin, shiftName, color }

    init(id: String, date: String, start: String, end: String, shiftName: String, color: String, label: String = "", weatherStatus: String = "") {
        self.id = id
        self.date = date
        self.start = start
        self.end = end
        self.shiftName = shiftName
        self.color = color
        self.label = label
        self.weatherStatus = weatherStatus
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.text(.id)
        date = c.day(.date)
        start = c.text(.start)
        end = c.text(.end)
        label = c.text(.label)
        note = c.text(.note)
        weatherStatus = c.text(.weatherStatus)
        breakMin = c.integer(.breakMin)
        paidMin = c.integer(.paidMin)
        shiftName = c.text(.shiftName)
        color = c.text(.color)
    }
}

struct MyScheduleTimeOff: Identifiable, Hashable, Decodable {
    var id: String
    var startDate: String = ""
    var endDate: String = ""
    var type: String = ""
    var status: MyTimeOffStatus = .approved
    var allDay: Bool = true
    var startTime: String = ""
    var endTime: String = ""

    enum CodingKeys: String, CodingKey { case id, startDate, endDate, type, status, allDay, startTime, endTime }

    init(id: String, startDate: String, endDate: String, type: String, status: MyTimeOffStatus) {
        self.id = id
        self.startDate = startDate
        self.endDate = endDate
        self.type = type
        self.status = status
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.text(.id)
        startDate = c.day(.startDate)
        endDate = c.day(.endDate)
        type = c.text(.type)
        status = c.value(.status, .approved)
        allDay = c.value(.allDay, true)
        startTime = c.text(.startTime)
        endTime = c.text(.endTime)
    }

    func covers(_ day: String) -> Bool { startDate <= day && endDate >= day }
}

struct MyScheduleHoliday: Hashable, Decodable {
    var date: String
    var name: String

    enum CodingKeys: String, CodingKey { case date, name }

    init(date: String, name: String) {
        self.date = date
        self.name = name
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = c.day(.date)
        name = c.text(.name)
    }
}

struct MyScheduleNote: Hashable, Decodable {
    var date: String
    var note: String

    enum CodingKeys: String, CodingKey { case date, note }

    init(date: String, note: String) {
        self.date = date
        self.note = note
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = c.day(.date)
        note = c.text(.note)
    }
}

/// `GET /timeclock/my-schedule?start&end`.
struct MySchedule: Decodable {
    var shift: MyShiftPreset?
    var scheduled: [MyShift] = []
    var timeoff: [MyScheduleTimeOff] = []
    var holidays: [MyScheduleHoliday] = []
    var dayNotes: [MyScheduleNote] = []
    /// "monday" or "sunday".
    var weekStart: String = "monday"

    enum CodingKeys: String, CodingKey { case shift, scheduled, timeoff, holidays, dayNotes, weekStart }

    init(shift: MyShiftPreset?, scheduled: [MyShift], timeoff: [MyScheduleTimeOff], holidays: [MyScheduleHoliday], dayNotes: [MyScheduleNote]) {
        self.shift = shift
        self.scheduled = scheduled
        self.timeoff = timeoff
        self.holidays = holidays
        self.dayNotes = dayNotes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        shift = c.value(.shift, MyShiftPreset?.none)
        scheduled = c.value(.scheduled, [])
        timeoff = c.value(.timeoff, [])
        holidays = c.value(.holidays, [])
        dayNotes = c.value(.dayNotes, [])
        weekStart = c.text(.weekStart, "monday")
    }
}

/// One day of the Shifts strip, resolved from the schedule reply (MyShifts.jsx dayCells).
struct MyScheduleDay: Identifiable {
    let date: String
    let shifts: [MyShift]
    let timeOff: [MyScheduleTimeOff]
    let holiday: String
    let note: String
    /// The default preset's hours, when nothing is scheduled that weekday.
    let usual: (start: String, end: String)?

    var id: String { date }
    var isToday: Bool { date == TaskDay.today }
}
