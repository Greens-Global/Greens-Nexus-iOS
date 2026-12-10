import Foundation

/// Everything the Workday module reads and writes. `NexusWorkdayAPI` talks to
/// the Nexus backend (the same routes as frontend/src/api.js);
/// `SampleWorkdayService` keeps a realistic day in memory until sign-in exists.
protocol WorkdayService: Sendable {
    /// Email of the signed-in person.
    var myEmail: String { get }
    /// True when the data is sample data, so screens can say so.
    var isSample: Bool { get }

    // Time clock
    func fetchStatus() async throws -> ClockStatus
    func punch(_ request: ClockPunchRequest) async throws -> ClockPunchResponse
    func sendTeamMessage(_ message: ClockTeamMessage) async throws
    func attachPunchLocation(_ body: ClockPunchLocation) async throws
    func skipPunchLocation() async throws
    func fetchPayroll() async throws -> TimecardPeriod

    // Profile
    func fetchProfile() async throws -> WorkdayProfile
    func updateProfile(_ update: WorkdayProfileUpdate) async throws -> WorkdayProfile

    // Time off
    func fetchLeaveBalances() async throws -> WorkdayLeaveBalances
    func fetchTimeOffTypes() async throws -> MyTimeOffTypes
    func fetchMyTimeOff() async throws -> [MyTimeOffRequest]
    func requestTimeOff(_ request: MyTimeOffBody) async throws -> MyTimeOffRequest
    func cancelTimeOff(id: String) async throws

    // Shifts
    func fetchSchedule(start: String, end: String) async throws -> MySchedule
}

// MARK: - Live API

/// Workday routes over the shared `NexusAPIClient`.
struct NexusWorkdayAPI: WorkdayService {
    let client: NexusAPIClient
    let myEmail: String
    var isSample: Bool { false }

    private var tz: [String: String] { ["tz_offset_min": String(NexusTime.tzOffsetMinutes)] }

    func fetchStatus() async throws -> ClockStatus {
        try await client.get("/timeclock/status", query: tz)
    }

    func punch(_ request: ClockPunchRequest) async throws -> ClockPunchResponse {
        try await client.post("/timeclock/punch", body: request)
    }

    func sendTeamMessage(_ message: ClockTeamMessage) async throws {
        try await client.fire("POST", "/timeclock/bod", body: message)
    }

    func attachPunchLocation(_ body: ClockPunchLocation) async throws {
        try await client.fire("POST", "/timeclock/punch-location", body: body)
    }

    func skipPunchLocation() async throws {
        try await client.fire("POST", "/timeclock/punch-location/skip")
    }

    func fetchPayroll() async throws -> TimecardPeriod {
        try await client.get("/timeclock/my-payroll", query: ["start": ""])
    }

    func fetchProfile() async throws -> WorkdayProfile { try await client.get("/myhr/profile") }

    func updateProfile(_ update: WorkdayProfileUpdate) async throws -> WorkdayProfile {
        try await client.put("/myhr/profile", body: update)
    }

    func fetchLeaveBalances() async throws -> WorkdayLeaveBalances { try await client.get("/leave-balances/me") }
    func fetchTimeOffTypes() async throws -> MyTimeOffTypes { try await client.get("/timeclock/timeoff/types") }
    func fetchMyTimeOff() async throws -> [MyTimeOffRequest] { try await client.get("/timeclock/timeoff/mine") }

    func requestTimeOff(_ request: MyTimeOffBody) async throws -> MyTimeOffRequest {
        try await client.post("/timeclock/timeoff", body: request)
    }

    func cancelTimeOff(id: String) async throws {
        try await client.fire("POST", "/timeclock/timeoff/\(id)/cancel")
    }

    func fetchSchedule(start: String, end: String) async throws -> MySchedule {
        try await client.get("/timeclock/my-schedule", query: ["start": start, "end": end])
    }
}

// MARK: - Sample data

/// In-memory stand-in: a person clocked in a couple of hours ago, a week of
/// hours, a few time-off requests and a Monday-to-Friday schedule. Punches
/// follow the server's state machine, including the BOD/EOD note gate, so
/// every flow in the clock card can be exercised without a backend.
final class SampleWorkdayService: WorkdayService {
    let myEmail = "me@nexus.app"
    var isSample: Bool { true }

    private var punches: [ClockPunch]
    /// "bod"/"eod" notes already sent today, keyed by kind + day.
    private var notesSent: Set<String> = []
    private var timeOff: [MyTimeOffRequest]
    private var profile = WorkdayProfile()
    private var pastDays: [String: ClockDay] = [:]

    init() {
        let now = Date.now
        let today = TaskDay.today
        func day(_ n: Int) -> String { TaskDay.adding(n, to: today) }

        // Clocked in 2h13m ago with a 20-minute break already taken.
        let clockIn = now.addingTimeInterval(-133 * 60)
        punches = [
            ClockPunch(id: "p1", kind: .clockIn, at: clockIn),
            ClockPunch(id: "p2", kind: .breakStart, at: clockIn.addingTimeInterval(75 * 60)),
            ClockPunch(id: "p3", kind: .breakEnd, at: clockIn.addingTimeInterval(95 * 60)),
        ]
        punches[0].geoStatus = "in_fence"
        punches[0].workSiteName = "Main office"
        notesSent.insert("bod:\(today)")

        // Last six days: a normal week, weekend off.
        for offset in 1...6 {
            let key = day(-offset)
            guard let date = TaskDay.date(from: key) else { continue }
            let weekday = Calendar.current.component(.weekday, from: date)
            guard weekday != 1 && weekday != 7 else { continue }
            let worked = [462, 488, 505, 471, 493][offset % 5]
            pastDays[key] = ClockDay(workedMin: worked, breakMin: 45, firstIn: "\(key)T13:58:00", lastOut: "\(key)T22:50:00")
        }

        profile.firstName = "Jordan"
        profile.lastName = "Avery"
        profile.workEmail = myEmail
        profile.personalEmail = "jordan.avery@example.com"
        profile.phone = "(555) 014-2290"
        profile.jobTitle = "Site coordinator"
        profile.department = "Operations"
        profile.employmentType = "Full time"
        profile.startDate = TaskDay.adding(-611, to: today)
        profile.manager = "Priya Nair"
        profile.location = "Main office"
        profile.emergency = WorkdayEmergencyContact(name: "Sam Avery", relationship: "Partner", phone: "(555) 014-7781")

        timeOff = [
            MyTimeOffRequest(id: "to1", type: "vacation", startDate: day(12), endDate: day(16), status: .pending, note: "Family trip"),
            MyTimeOffRequest(id: "to2", type: "personal", startDate: day(4), endDate: day(4), status: .approved),
            MyTimeOffRequest(id: "to3", type: "sick", startDate: day(-9), endDate: day(-9), status: .approved),
            MyTimeOffRequest(id: "to4", type: "personal", startDate: day(-20), endDate: day(-20), status: .rejected, note: "Moving day"),
        ]
        timeOff[1].approverName = "Priya Nair"
        timeOff[1].awaitingHr = false
        timeOff[0].awaitingHr = false
        timeOff[3].decideNote = "Two people are already out that day."
    }

    // MARK: Time clock

    private var lastPunch: ClockPunch? { punches.last }

    private var allowedNow: [ClockPunchKind] {
        switch lastPunch?.kind {
        case .clockIn, .breakEnd: [.clockOut, .breakStart]
        case .breakStart: [.breakEnd, .clockOut]
        default: [.clockIn]
        }
    }

    /// Today's closed segments; the open one is added by the store.
    private var todaySummary: ClockDay {
        var worked = 0, breaks = 0
        var openIn: Date?, openBreak: Date?
        for p in punches {
            guard let at = p.date else { continue }
            switch p.kind {
            case .clockIn: openIn = at
            case .breakStart: openBreak = at
            case .breakEnd:
                if let b = openBreak { breaks += Int(at.timeIntervalSince(b) / 60); openBreak = nil }
            case .clockOut:
                if let i = openIn { worked += Int(at.timeIntervalSince(i) / 60) - breaks; openIn = nil }
            case .none: break
            }
        }
        let firstIn = punches.first { $0.kind == .clockIn }?.at ?? ""
        let lastOut = punches.last { $0.kind == .clockOut }?.at ?? ""
        return ClockDay(workedMin: max(worked, 0), breakMin: breaks, firstIn: firstIn, lastOut: lastOut, punches: punches)
    }

    func fetchStatus() async throws -> ClockStatus {
        var s = ClockStatus()
        s.lastPunch = lastPunch
        s.allowed = allowedNow
        s.days = pastDays
        s.days[TaskDay.today] = todaySummary
        s.todayUtc = TaskDay.today
        s.geofencedSites = []
        s.breakCountdown = true
        s.bodRequired = !notesSent.contains("bod:\(TaskDay.today)")
        s.eodRequired = !notesSent.contains("eod:\(TaskDay.today)")
        return s
    }

    func punch(_ request: ClockPunchRequest) async throws -> ClockPunchResponse {
        try await Task.sleep(for: .milliseconds(350))
        guard allowedNow.contains(request.kind) else { throw Self.conflict("That punch isn't allowed right now.") }
        let today = TaskDay.today
        if request.kind == .clockIn, !notesSent.contains("bod:\(today)") { throw Self.conflict("", code: "bod_required") }
        if request.kind == .clockOut, !notesSent.contains("eod:\(today)") { throw Self.conflict("", code: "eod_required") }
        var p = ClockPunch(id: UUID().uuidString, kind: request.kind, at: .now)
        if request.locationOff { p.geoStatus = "location_off" }
        else if request.lat == nil { p.geoStatus = "no_location" }
        else { p.geoStatus = "in_fence"; p.workSiteName = "Main office" }
        punches.append(p)
        // Ask for location once, the way the server does after a fix-less clock-in.
        return ClockPunchResponse(punch: p, allowed: allowedNow, locationAsk: request.kind == .clockIn && request.lat == nil && !request.locationOff)
    }

    func sendTeamMessage(_ message: ClockTeamMessage) async throws {
        notesSent.insert("\(message.kind):\(TaskDay.today)")
    }

    func attachPunchLocation(_ body: ClockPunchLocation) async throws {
        if let i = punches.indices.last {
            punches[i].geoStatus = "in_fence"
            punches[i].workSiteName = "Main office"
        }
    }

    func skipPunchLocation() async throws {}

    func fetchPayroll() async throws -> TimecardPeriod {
        // A two-week period starting on the most recent Monday at least 7 days back.
        let today = TaskDay.today
        guard let todayDate = TaskDay.date(from: today) else { return TimecardPeriod(periodStart: today, periodEnd: today, days: [], totals: TimecardTotals()) }
        let weekday = (Calendar.current.component(.weekday, from: todayDate) + 5) % 7 // 0 = Monday
        let start = TaskDay.adding(-(weekday + 7), to: today)
        var days: [TimecardDay] = []
        var totals = TimecardTotals()
        for i in 0..<14 {
            let key = TaskDay.adding(i, to: start)
            guard key < today else { break }
            let worked = pastDays[key]?.workedMin ?? (Self.isWeekend(key) ? 0 : [480, 452, 497, 510, 468][i % 5])
            let d = TimecardDay(date: key, workedMin: worked, breakMin: worked > 0 ? 45 : 0)
            days.append(d)
            totals.workedMin += d.workedMin
            totals.regMin += d.regMin
            totals.otMin += d.otMin
            totals.breakMin += d.breakMin
        }
        return TimecardPeriod(periodStart: start, periodEnd: TaskDay.adding(13, to: start), days: days, totals: totals)
    }

    // MARK: Profile

    func fetchProfile() async throws -> WorkdayProfile { profile }

    func updateProfile(_ update: WorkdayProfileUpdate) async throws -> WorkdayProfile {
        if let v = update.personalEmail { profile.personalEmail = v }
        if let v = update.phone { profile.phone = v }
        if let v = update.emergencyName { profile.emergency.name = v }
        if let v = update.emergencyRelationship { profile.emergency.relationship = v }
        if let v = update.emergencyPhone { profile.emergency.phone = v }
        return profile
    }

    // MARK: Time off

    func fetchLeaveBalances() async throws -> WorkdayLeaveBalances {
        WorkdayLeaveBalances(live: true, policyName: "Standard PTO", unit: "hours",
                      vacation: WorkdayLeaveBucket(available: 62, upcoming: 8, pending: 40),
                      sick: WorkdayLeaveBucket(available: 24, upcoming: 0, pending: 0))
    }

    func fetchTimeOffTypes() async throws -> MyTimeOffTypes {
        MyTimeOffTypes(builtIn: ["vacation", "sick", "personal", "other"], custom: ["Medical appointment"], requestsOn: true)
    }

    func fetchMyTimeOff() async throws -> [MyTimeOffRequest] {
        timeOff.sorted { $0.startDate > $1.startDate }
    }

    func requestTimeOff(_ request: MyTimeOffBody) async throws -> MyTimeOffRequest {
        var r = MyTimeOffRequest(id: UUID().uuidString, type: request.type, startDate: request.startDate,
                               endDate: request.endDate, status: .pending, note: request.note)
        r.startTime = request.startTime
        r.endTime = request.endTime
        r.confidential = request.confidential
        r.createdAt = ISO8601DateFormatter().string(from: .now)
        timeOff.append(r)
        return r
    }

    func cancelTimeOff(id: String) async throws {
        guard let i = timeOff.firstIndex(where: { $0.id == id }) else { throw Self.conflict("Request not found.") }
        guard timeOff[i].canCancel else { throw Self.conflict("Only pending or approved requests can be cancelled.") }
        timeOff[i].status = .cancelled
    }

    // MARK: Shifts

    func fetchSchedule(start: String, end: String) async throws -> MySchedule {
        let preset = MyShiftPreset(id: "s-day", name: "Day shift", start: "08:30", end: "17:30", days: [1, 2, 3, 4, 5], color: "#2563eb")
        var scheduled: [MyShift] = []
        var key = start
        var i = 0
        // Shared shifts on weekdays this week and next; the week after shows usual hours.
        let sharedUntil = TaskDay.adding(13, to: TaskDay.today)
        while key <= end, i < 14 {
            if !Self.isWeekend(key), key <= sharedUntil {
                let early = i % 3 == 1
                scheduled.append(MyShift(id: "sch-\(key)", date: key, start: early ? "07:00" : "08:30", end: early ? "16:00" : "17:30",
                                                shiftName: early ? "Early shift" : "Day shift", color: early ? "#0d9488" : "#2563eb",
                                                label: i % 5 == 3 ? "Site walk" : "", weatherStatus: i % 7 == 4 ? "cancelled" : ""))
            }
            key = TaskDay.adding(1, to: key)
            i += 1
        }
        let off = timeOff.filter { $0.status == .approved || $0.status == .pending }.map {
            MyScheduleTimeOff(id: $0.id, startDate: $0.startDate, endDate: $0.endDate, type: $0.type, status: $0.status)
        }
        // Time off takes the day: drop shared shifts it covers.
        scheduled.removeAll { s in off.contains { $0.status == .approved && $0.covers(s.date) } }
        let holidays = [MyScheduleHoliday(date: TaskDay.adding(9, to: TaskDay.today), name: "Company holiday")]
        let notes = [MyScheduleNote(date: TaskDay.adding(2, to: TaskDay.today), note: "Fire drill at 10 AM")]
        return MySchedule(shift: preset, scheduled: scheduled, timeoff: off, holidays: holidays, dayNotes: notes)
    }

    // MARK: Helpers

    private static func isWeekend(_ day: String) -> Bool {
        guard let d = TaskDay.date(from: day) else { return false }
        let w = Calendar.current.component(.weekday, from: d)
        return w == 1 || w == 7
    }

    /// A 409 shaped like the server's `{detail: {code, message}}`.
    private static func conflict(_ message: String, code: String = "") -> NexusAPIError {
        let detail: [String: String] = code.isEmpty ? ["message": message] : ["code": code, "message": message]
        let payload = (try? JSONSerialization.data(withJSONObject: ["detail": detail])) ?? Data()
        return NexusAPIError(status: 409, payload: payload)
    }
}
