import SwiftUI

// The task fields the web drawer and Create Task form carry beyond the basics
// (frontend/src/tasks/TaskDetailDrawer.jsx, CreateTaskModal.jsx, recurrence.js;
// backend/routers/tasks.py TaskCreate/TaskUpdate). Same names, same values.

// MARK: - Recurrence

/// A repeat rule, stored on the task as-is (`recurrence` is a JSON object with
/// camelCase keys inside, unlike the snake_case top-level body). The server
/// computes the real next dates; `label` mirrors recurrence.js recurrenceLabel.
struct TaskRecurrence: Hashable, Codable {
    enum Freq: String, CaseIterable, Identifiable, Codable {
        case daily, weekly, monthly, yearly, periodic, custom
        var id: String { rawValue }
        var label: String {
            switch self {
            case .daily: "Daily"
            case .weekly: "Weekly"
            case .monthly: "Monthly"
            case .yearly: "Yearly"
            case .periodic: "Periodically"
            case .custom: "Custom"
            }
        }
    }

    enum Unit: String, CaseIterable, Identifiable, Codable {
        case day, week, month, year
        var id: String { rawValue }
    }

    var freq: Freq
    var interval: Int?
    /// 0 = Sunday … 6 = Saturday.
    var daysOfWeek: [Int]?
    /// 1–31, or -1 for the last day of the month.
    var dayOfMonth: Int?
    /// 1–5, or -1 for "the last"; goes with `weekday`.
    var weekOfMonth: Int?
    var weekday: Int?
    /// 1–12, for a yearly weekday rule.
    var monthOfYear: Int?
    var unit: Unit?
    var daysAfterCompletion: Int?
    /// `YYYY-MM-DD` end date, or nil.
    var until: String?
    var count: Int?

    init(freq: Freq) { self.freq = freq }

    enum CodingKeys: String, CodingKey {
        case freq, interval, daysOfWeek, dayOfWeek, dayOfMonth, weekOfMonth, weekday, monthOfYear, unit,
             daysAfterCompletion, until, count
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let f = Freq(rawValue: c.text(.freq)) else {
            throw DecodingError.dataCorruptedError(forKey: .freq, in: c, debugDescription: "No repeat")
        }
        freq = f
        func int(_ k: CodingKeys) -> Int? {
            let n = c.number(k, .nan)
            return n.isNaN ? nil : Int(n)
        }
        interval = int(.interval)
        // daysOfWeek is the real field; dayOfWeek is the pre-multi-day fallback.
        daysOfWeek = c.value(.daysOfWeek, [Int]?.none) ?? int(.dayOfWeek).map { [$0] }
        dayOfMonth = int(.dayOfMonth)
        weekOfMonth = int(.weekOfMonth)
        weekday = int(.weekday)
        monthOfYear = int(.monthOfYear)
        unit = Unit(rawValue: c.text(.unit))
        daysAfterCompletion = int(.daysAfterCompletion)
        let u = c.day(.until)
        until = u.isEmpty ? nil : u
        count = int(.count)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(freq, forKey: .freq)
        try c.encodeIfPresent(interval, forKey: .interval)
        try c.encodeIfPresent(daysOfWeek, forKey: .daysOfWeek)
        try c.encodeIfPresent(dayOfMonth, forKey: .dayOfMonth)
        try c.encodeIfPresent(weekOfMonth, forKey: .weekOfMonth)
        try c.encodeIfPresent(weekday, forKey: .weekday)
        try c.encodeIfPresent(monthOfYear, forKey: .monthOfYear)
        try c.encodeIfPresent(unit, forKey: .unit)
        try c.encodeIfPresent(daysAfterCompletion, forKey: .daysAfterCompletion)
        try c.encodeIfPresent(until, forKey: .until)
        try c.encodeIfPresent(count, forKey: .count)
    }

    static let days = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    static let dayAbbr = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    static let months = ["January", "February", "March", "April", "May", "June", "July",
                         "August", "September", "October", "November", "December"]
    static let weeksOfMonth: [(value: Int, label: String)] = [(1, "First"), (2, "Second"), (3, "Third"), (4, "Fourth"), (5, "Fifth"), (-1, "Last")]
    /// Periodically: the web's one-tap presets; any whole number up to 3650 is allowed.
    static let periodicPresets = [1, 2, 3, 4, 5, 6, 7, 10, 14, 21, 30, 45, 60, 90, 120, 150, 180, 210, 240]

    private var hasWeekdayRule: Bool { weekOfMonth != nil && weekday != nil }

    private var monthDayLabel: String {
        if hasWeekdayRule, let w = weekOfMonth, let d = weekday {
            let ord = [1: "1st", 2: "2nd", 3: "3rd", 4: "4th", 5: "5th"]
            let which = w == -1 ? "last" : ord[w] ?? "\(w)th"
            return "on the \(which) \(Self.days[safe: d] ?? "")"
        }
        if let d = dayOfMonth { return d == -1 ? "on the last day" : "on day \(d)" }
        return ""
    }

    private var yearDayLabel: String {
        guard hasWeekdayRule else { return "" }
        let month = monthOfYear.flatMap { Self.months[safe: $0 - 1] }.map { " of \($0)" } ?? ""
        return monthDayLabel + month
    }

    private func dayList(_ days: [Int]?) -> String { (days ?? [1]).compactMap { Self.dayAbbr[safe: $0] }.joined(separator: ", ") }

    /// "Every week on Mon, Thu until Dec 31" — recurrence.js recurrenceLabel.
    var label: String {
        var base: String
        switch freq {
        case .daily: base = "Every day"
        case .weekly: base = "Every week on \(dayList(daysOfWeek))"
        case .monthly: base = "Every month \(monthDayLabel.isEmpty ? "on day \(dayOfMonth ?? 1)" : monthDayLabel)"
        case .yearly: base = "Every year\(yearDayLabel.isEmpty ? "" : " \(yearDayLabel)")"
        case .periodic:
            let n = daysAfterCompletion ?? 1
            base = "\(n) day\(n == 1 ? "" : "s") after completion"
        case .custom:
            let n = interval ?? 1
            let u = (unit ?? .week).rawValue
            base = "Every \(n == 1 ? "" : "\(n) ")\(u)\(n == 1 ? "" : "s")"
            if unit == .week, let d = daysOfWeek, !d.isEmpty { base += " on \(dayList(d))" }
            if unit == .month, !monthDayLabel.isEmpty { base += " \(monthDayLabel)" }
            if unit == .year, !yearDayLabel.isEmpty { base += " \(yearDayLabel)" }
        }
        if let until, let d = TaskDay.date(from: until) {
            base += " until \(d.formatted(.dateTime.month(.abbreviated).day().year()))"
        } else if let count {
            base += " × \(count)"
        }
        return base
    }

    /// The web's default rule for a frequency, seeded from the due date.
    static func starting(_ freq: Freq, due: String) -> TaskRecurrence {
        var r = TaskRecurrence(freq: freq)
        let date = TaskDay.date(from: due) ?? .now
        let cal = Calendar.current
        switch freq {
        case .daily: break
        case .weekly: r.daysOfWeek = [cal.component(.weekday, from: date) - 1]
        case .monthly: r.dayOfMonth = cal.component(.day, from: date)
        case .yearly: break
        case .periodic: r.daysAfterCompletion = 7
        case .custom:
            r.interval = 2
            r.unit = .week
            r.daysOfWeek = [cal.component(.weekday, from: date) - 1]
        }
        return r
    }
}

extension Optional where Wrapped == TaskRecurrence {
    var label: String { self?.label ?? "Does not repeat" }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

// MARK: - Approval, dependency

/// `approvalStatus` (TaskDetailDrawer.jsx APPROVAL_LABELS).
enum TaskApproval: String, CaseIterable, Identifiable, LenientEnum {
    case none, pending, approved
    case changesRequested = "changes_requested"
    case rejected

    static let fallback = TaskApproval.none
    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: "None"
        case .pending: "Pending"
        case .approved: "Approved"
        case .changesRequested: "Changes requested"
        case .rejected: "Rejected"
        }
    }

    var color: Color {
        switch self {
        case .none: Color.nx.faint
        case .pending: Color.nx.orange
        case .approved: Color.nx.green
        case .changesRequested: Color.nx.orangeInk
        case .rejected: Color.nx.red
        }
    }
}

/// How a blocker gates the task (DEP_TYPES). Finish → Start is the default.
enum TaskDependencyType: String, CaseIterable, Identifiable {
    case fs = "FS", ss = "SS", ff = "FF", sf = "SF"
    var id: String { rawValue }
    var label: String {
        switch self {
        case .fs: "Finish → Start"
        case .ss: "Start → Start"
        case .ff: "Finish → Finish"
        case .sf: "Start → Finish"
        }
    }
}

// MARK: - Teams

/// A task team (`team_to_dict` in task_projects.py). A task's Team row is
/// offered only when its project has teams.
struct TaskTeam: Identifiable, Hashable, Decodable {
    var id: String
    var name: String
    var color: String = ""
    var projectIds: [String] = []
    var memberIds: [String] = []
    /// `personal` (its creator's own), `pending` (a manager was asked) or
    /// `approved` (a workspace team). Blank reads as approved, as on the server.
    var approvalStatus = "approved"
    var createdById = ""
    var requestedAt = ""
    var decidedById = ""

    enum CodingKeys: String, CodingKey {
        case id, name, color, projectId, projectIds, memberIds, approvalStatus, createdById, requestedAt, decidedById
    }

    init(id: String, name: String, color: String = "", projectIds: [String] = [], memberIds: [String] = []) {
        self.id = id
        self.name = name
        self.color = color
        self.projectIds = projectIds
        self.memberIds = memberIds
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.text(.id)
        name = c.text(.name, "Team")
        color = c.text(.color)
        let ids: [String] = c.value(.projectIds, [])
        let first = c.text(.projectId)
        projectIds = ids.isEmpty && !first.isEmpty ? [first] : ids
        memberIds = c.value(.memberIds, [])
        approvalStatus = c.text(.approvalStatus, "approved")
        if approvalStatus.isEmpty { approvalStatus = "approved" }
        createdById = c.text(.createdById)
        requestedAt = c.text(.requestedAt)
        decidedById = c.text(.decidedById)
    }

    var tint: Color { Color(cssHex: color) ?? Color.nx.blueInk }
}

// MARK: - Time

enum TaskHours {
    /// 1.5 → "1h 30m"; nil → "–".
    static func label(_ hours: Double?) -> String {
        guard let hours else { return "–" }
        let minutes = Int((hours * 60).rounded())
        return NexusTime.duration(minutes: minutes)
    }
}
