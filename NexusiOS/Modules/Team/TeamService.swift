import Foundation

/// Everything the Team module reads and writes: the team schedule and live
/// board, the manager's request inbox, and the company directory.
/// `NexusTeamAPI` talks to the Nexus backend (the routes frontend/src/api.js
/// calls); `SampleTeamService` keeps sample data in memory until sign-in exists.
protocol TeamService: Sendable {
    /// Email of the signed-in person.
    var myEmail: String { get }
    /// True when the data is sample data, so screens can say so.
    var isSample: Bool { get }

    func fetchSchedule(start: String, end: String) async throws -> TeamSchedule
    func fetchLive() async throws -> TeamLiveSnapshot
    func claimOpenShift(shiftId: String) async throws

    func fetchInbox() async throws -> TeamRequestInbox
    func fetchPendingTimeOff() async throws -> [TeamTimeOffRequest]
    func decideShiftRequest(id: String, decision: TeamRequestDecision) async throws
    func decideTimeOff(id: String, decision: TeamTimeOffDecision) async throws

    func fetchDirectory() async throws -> TeamDirectoryResponse
}

// MARK: - Live API

/// Team routes over the shared `NexusAPIClient`.
struct NexusTeamAPI: TeamService {
    let client: NexusAPIClient
    let myEmail: String
    var isSample: Bool { false }

    func fetchSchedule(start: String, end: String) async throws -> TeamSchedule {
        try await client.get("/timeclock/my-schedule", query: ["start": start, "end": end])
    }
    func fetchLive() async throws -> TeamLiveSnapshot { try await client.get("/timeclock/my-schedule/live") }
    func claimOpenShift(shiftId: String) async throws {
        try await client.fire("POST", "/timeclock/shift-requests", body: TeamOpenShiftClaim(shiftId: shiftId))
    }

    func fetchInbox() async throws -> TeamRequestInbox { try await client.get("/timeclock/shift-requests") }
    func fetchPendingTimeOff() async throws -> [TeamTimeOffRequest] {
        try await client.get("/timeclock/timeoff", query: ["status": "pending"])
    }
    func decideShiftRequest(id: String, decision: TeamRequestDecision) async throws {
        try await client.fire("POST", "/timeclock/shift-requests/\(id)/decide", body: decision)
    }
    func decideTimeOff(id: String, decision: TeamTimeOffDecision) async throws {
        try await client.fire("PATCH", "/timeclock/timeoff/\(id)", body: decision)
    }

    func fetchDirectory() async throws -> TeamDirectoryResponse { try await client.get("/directory") }
}

// MARK: - Sample data

/// In-memory stand-in: two teams on a weekly rota, a live board, a manager
/// inbox with every request kind, and a small directory. Dates are relative
/// to today so the week strip always has something on it.
final class SampleTeamService: TeamService {
    let myEmail = "me@nexus.app"
    var isSample: Bool { true }

    private var inbox: TeamRequestInbox
    private var timeOff: [TeamTimeOffRequest]

    private static let today = TaskDay.today
    private static func day(_ n: Int) -> String { TaskDay.adding(n, to: today) }

    // People used across the schedule, inbox and directory.
    private static let me = "me@nexus.app"
    private static let maya = "maya.chen@nexus.app"
    private static let jordan = "jordan.okafor@nexus.app"
    private static let sofia = "sofia.reyes@nexus.app"
    private static let liam = "liam.patel@nexus.app"
    private static let ava = "ava.brooks@nexus.app"
    private static let noah = "noah.kim@nexus.app"

    private static let dayPreset = TeamShiftPreset(name: "Day", start: "08:00", end: "16:30", days: "1,2,3,4,5", color: "#2563eb")
    private static let midPreset = TeamShiftPreset(name: "Mid", start: "11:00", end: "19:30", days: "2,3,4,5,6", color: "#0d9488")
    private static let nightPreset = TeamShiftPreset(name: "Night", start: "22:00", end: "06:00", days: "1,2,3,4,5", color: "#7c3aed")

    init() {
        func shift(_ id: String, _ email: String, _ offset: Int, _ preset: TeamShiftPreset) -> TeamShift { Self.shift(id, email, offset, preset) }
        let pending = [
            TeamShiftRequest(id: "r1", kind: .swap, status: .pendingManager, summary: "Maya Chen swaps Thursday with Jordan Okafor",
                             team: "Front desk", requester: TeamRequestPerson(email: Self.maya, name: "Maya Chen"),
                             target: TeamRequestPerson(email: Self.jordan, name: "Jordan Okafor"),
                             shift: shift("s-r1", Self.maya, 3, Self.dayPreset), targetShift: shift("s-r1b", Self.jordan, 4, Self.midPreset),
                             note: "Dentist appointment I couldn't move."),
            TeamShiftRequest(id: "r2", kind: .offer, status: .pendingManager, summary: "Sofia Reyes offers Saturday to Liam Patel",
                             team: "Maintenance", requester: TeamRequestPerson(email: Self.sofia, name: "Sofia Reyes"),
                             target: TeamRequestPerson(email: Self.liam, name: "Liam Patel"),
                             shift: shift("s-r2", Self.sofia, 5, Self.dayPreset), note: "Family visiting this weekend."),
            TeamShiftRequest(id: "r3", kind: .open, status: .pendingManager, summary: "Jordan Okafor asks for the open Night shift on Friday",
                             team: "Front desk", requester: TeamRequestPerson(email: Self.jordan, name: "Jordan Okafor"),
                             shift: shift("s-open2", "", 4, Self.nightPreset)),
            TeamShiftRequest(id: "r4", kind: .release, status: .pendingManager, summary: "Liam Patel wants to release Wednesday",
                             team: "Maintenance", requester: TeamRequestPerson(email: Self.liam, name: "Liam Patel"),
                             shift: shift("s-r4", Self.liam, 2, Self.midPreset), note: "Picking up extra classes this term."),
        ]
        let waiting = [
            TeamShiftRequest(id: "r5", kind: .swap, status: .pendingPeer, summary: "Ava Brooks swaps Tuesday with Noah Kim",
                             team: "Front desk", requester: TeamRequestPerson(email: Self.ava, name: "Ava Brooks"),
                             target: TeamRequestPerson(email: Self.noah, name: "Noah Kim"),
                             shift: shift("s-r5", Self.ava, 8, Self.dayPreset), targetShift: shift("s-r5b", Self.noah, 9, Self.dayPreset)),
        ]
        var declined = TeamShiftRequest(id: "r6", kind: .offer, status: .declined, summary: "Noah Kim offered Monday to Ava Brooks",
                                        team: "Front desk", requester: TeamRequestPerson(email: Self.noah, name: "Noah Kim"),
                                        target: TeamRequestPerson(email: Self.ava, name: "Ava Brooks"), shift: shift("s-r6", Self.noah, -1, Self.dayPreset))
        declined.decisionNote = "We're short on Monday already."
        let recent = [
            TeamShiftRequest(id: "r7", kind: .swap, status: .approved, summary: "Maya Chen swapped Friday with Sofia Reyes",
                             team: "Front desk", requester: TeamRequestPerson(email: Self.maya, name: "Maya Chen"),
                             target: TeamRequestPerson(email: Self.sofia, name: "Sofia Reyes"), shift: shift("s-r7", Self.maya, -3, Self.dayPreset)),
            declined,
            TeamShiftRequest(id: "r8", kind: .open, status: .cancelled, summary: "Liam Patel asked for the open Day shift",
                             team: "Maintenance", requester: TeamRequestPerson(email: Self.liam, name: "Liam Patel"), shift: shift("s-r8", "", -5, Self.dayPreset)),
        ]
        inbox = TeamRequestInbox(pending: pending, waitingOnPeer: waiting, recent: recent,
                                 settings: TeamRequestSettings(swaps: true, offers: true, openShifts: true, releaseShifts: false))

        var t1 = TeamTimeOffRequest(id: "to1", email: Self.maya, name: "Maya Chen", type: "vacation",
                                    startDate: Self.day(10), endDate: Self.day(14), note: "Long weekend away, flights already booked.")
        t1.recommendation = TeamTimeOffRecommendation(tone: "good", label: "Recommended: approve", reasons: ["Coverage holds on every day.", "Balance has 6 days left."])
        var t2 = TeamTimeOffRequest(id: "to2", email: Self.liam, name: "Liam Patel", type: "Medical Appointment",
                                    startDate: Self.day(2), endDate: Self.day(2))
        t2.startTime = "13:00"
        t2.endTime = "16:00"
        t2.recommendation = TeamTimeOffRecommendation(tone: "check", label: "Check first", reasons: ["Sofia Reyes is also out that afternoon."])
        var t3 = TeamTimeOffRequest(id: "to3", email: Self.noah, name: "Noah Kim", type: "sick", startDate: Self.day(1), endDate: Self.day(1))
        t3.canDecide = false
        t3.reviewer = "Priya Nair (HR)"
        timeOff = [t1, t2, t3]
    }

    private static func shift(_ id: String, _ email: String, _ offset: Int, _ preset: TeamShiftPreset, openSlots: Int = 0) -> TeamShift {
        var s = TeamShift(id: id)
        s.email = email
        s.date = day(offset)
        s.start = preset.start
        s.end = preset.end
        s.shiftName = preset.name
        s.color = preset.color
        s.paidMin = preset.name == "Night" ? 450 : 480
        s.openSlots = openSlots
        return s
    }

    /// Shifts for a member on each weekday the preset covers, within the asked range.
    private static func rota(_ email: String, _ preset: TeamShiftPreset, start: String, end: String, skip: Set<String> = []) -> [TeamShift] {
        let isoDays = Set(preset.days.split(separator: ",").compactMap { Int($0) })
        var out: [TeamShift] = []
        var day = start
        while day <= end {
            if let d = TaskDay.date(from: day) {
                let weekday = Calendar.current.component(.weekday, from: d)
                let iso = weekday == 1 ? 7 : weekday - 1
                if isoDays.contains(iso), !skip.contains(day) {
                    out.append(shift("\(email)-\(day)", email, 0, preset).with(date: day))
                }
            }
            day = TaskDay.adding(1, to: day)
        }
        return out
    }

    func fetchSchedule(start: String, end: String) async throws -> TeamSchedule {
        let off = Self.day(3)
        let frontDesk = TeamGroup(id: "g-front", name: "Front desk", members: [
            TeamMember(email: Self.me, name: "You", isMe: true, shift: Self.dayPreset, scheduled: Self.rota(Self.me, Self.dayPreset, start: start, end: end)),
            TeamMember(email: Self.maya, name: "Maya Chen", shift: Self.dayPreset, scheduled: Self.rota(Self.maya, Self.dayPreset, start: start, end: end)),
            TeamMember(email: Self.jordan, name: "Jordan Okafor", shift: Self.midPreset, scheduled: Self.rota(Self.jordan, Self.midPreset, start: start, end: end)),
            TeamMember(email: Self.ava, name: "Ava Brooks", shift: Self.dayPreset,
                       scheduled: Self.rota(Self.ava, Self.dayPreset, start: start, end: end, skip: [off, TaskDay.adding(1, to: off)]),
                       timeoff: [TeamTimeOffBlock(startDate: off, endDate: TaskDay.adding(1, to: off), type: "vacation")]),
            TeamMember(email: Self.noah, name: "Noah Kim", shift: Self.nightPreset, scheduled: Self.rota(Self.noah, Self.nightPreset, start: start, end: end)),
        ])
        let maintenance = TeamGroup(id: "g-maint", name: "Maintenance", members: [
            TeamMember(email: Self.sofia, name: "Sofia Reyes", shift: Self.dayPreset, scheduled: Self.rota(Self.sofia, Self.dayPreset, start: start, end: end)),
            TeamMember(email: Self.liam, name: "Liam Patel", shift: Self.midPreset, scheduled: Self.rota(Self.liam, Self.midPreset, start: start, end: end),
                       timeoff: [TeamTimeOffBlock(startDate: Self.day(2), endDate: Self.day(2), startTime: "13:00", endTime: "16:00", allDay: false, type: "Medical Appointment")]),
            TeamMember(email: Self.jordan, name: "Jordan Okafor", shift: Self.midPreset, scheduled: Self.rota(Self.jordan, Self.midPreset, start: start, end: end)),
        ])
        var open1 = Self.shift("s-open1", "", 1, Self.midPreset, openSlots: 1)
        open1.team = "Front desk"
        var open2 = Self.shift("s-open2", "", 4, Self.nightPreset, openSlots: 2)
        open2.team = "Front desk"
        let openShifts = [open1, open2].filter { $0.date >= start && $0.date <= end }
        var schedule = TeamSchedule(teams: [frontDesk, maintenance], openShifts: openShifts, canManage: true, timeZone: TimeZone.current.identifier)
        schedule.dayNotes = [TeamDayNote(date: Self.day(1), groupId: "g-front", note: "Fire drill at 10:00, meet at the loading dock.")]
        schedule.holidays = [TeamHoliday(date: Self.day(12), name: "Company holiday")]
        return schedule
    }

    func fetchLive() async throws -> TeamLiveSnapshot {
        func live(_ state: TeamLiveState, minutesAgo: Double) -> TeamLivePerson {
            TeamLivePerson(state: state, since: ISO8601DateFormatter().string(from: .now.addingTimeInterval(-minutesAgo * 60)))
        }
        return TeamLiveSnapshot(people: [
            Self.me: live(.working, minutesAgo: 180),
            Self.maya: live(.working, minutesAgo: 150),
            Self.jordan: live(.break, minutesAgo: 12),
            Self.sofia: live(.out, minutesAgo: 40),
        ], late: [Self.liam])
    }

    /// Asking for a slot files a request the manager sees in the inbox.
    func claimOpenShift(shiftId: String) async throws {
        let request = TeamShiftRequest(id: "r-\(shiftId)", kind: .open, status: .pendingManager, summary: "You asked for an open shift",
                                       team: "Front desk", requester: TeamRequestPerson(email: myEmail, name: "You"))
        inbox.pending.append(request)
    }

    func fetchInbox() async throws -> TeamRequestInbox { inbox }
    func fetchPendingTimeOff() async throws -> [TeamTimeOffRequest] { timeOff }

    func decideShiftRequest(id: String, decision: TeamRequestDecision) async throws {
        guard let i = inbox.pending.firstIndex(where: { $0.id == id }) else { return }
        var r = inbox.pending.remove(at: i)
        // A swap onto an already-booked day conflicts, so the first approval asks.
        if decision.approve, r.kind == .swap, decision.force != true {
            inbox.pending.insert(r, at: i)
            throw NexusAPIError(status: 409, payload: Data(#"{"detail":"Jordan Okafor already works that day."}"#.utf8))
        }
        r.status = decision.approve ? .approved : .declined
        r.decisionNote = decision.note ?? ""
        inbox.recent.insert(r, at: 0)
    }

    func decideTimeOff(id: String, decision: TeamTimeOffDecision) async throws {
        timeOff.removeAll { $0.id == id }
    }

    func fetchDirectory() async throws -> TeamDirectoryResponse {
        func person(_ email: String, _ name: String, _ title: String, _ dept: String, role: String = "", manager: String = "", managerName: String = "",
                    city: String = "Austin", state: String = "TX", office: String = "Austin HQ", tz: String = "America/Chicago",
                    availability: TeamAvailability? = nil) -> TeamDirectoryPerson {
            var p = TeamDirectoryPerson(email: email, name: name, jobTitle: title, department: dept)
            p.departmentRole = role
            p.companyName = "Nexus"
            p.location = office
            p.city = city
            p.state = state
            p.mobile = "+1 (512) 555-01\(String(format: "%02d", abs(email.hashValue) % 100))"
            p.officePhone = "+1 (512) 555-0100"
            p.managerEmail = manager
            p.managerName = managerName
            p.timeZone = tz
            p.availability = availability
            return p
        }
        let people = [
            person(Self.me, "You", "Front desk associate", "Operations", manager: "priya.nair@nexus.app", managerName: "Priya Nair",
                   availability: TeamAvailability(state: .in, label: "On shift", detail: "since 8:02a")),
            person(Self.maya, "Maya Chen", "Front desk associate", "Operations", manager: "priya.nair@nexus.app", managerName: "Priya Nair",
                   availability: TeamAvailability(state: .in, label: "On shift", detail: "since 7:58a")),
            person(Self.jordan, "Jordan Okafor", "Shift supervisor", "Operations", role: "backup", manager: "priya.nair@nexus.app", managerName: "Priya Nair",
                   availability: TeamAvailability(state: .break, label: "On break", detail: "since 12 minutes ago")),
            person("priya.nair@nexus.app", "Priya Nair", "Operations manager", "Operations", role: "lead", manager: "alex.rivera@nexus.app", managerName: "Alex Rivera",
                   availability: TeamAvailability(state: .scheduled, label: "Off shift", detail: "shift 9a - 5p")),
            person(Self.ava, "Ava Brooks", "Front desk associate", "Operations", manager: "priya.nair@nexus.app", managerName: "Priya Nair",
                   availability: TeamAvailability(state: .off, label: "On leave", detail: "through \(TeamDay.shortText(Self.day(4)))")),
            person(Self.noah, "Noah Kim", "Night associate", "Operations", manager: "priya.nair@nexus.app", managerName: "Priya Nair",
                   availability: TeamAvailability(state: .out, label: "Off shift", detail: "clocked out at 6:04a")),
            person(Self.sofia, "Sofia Reyes", "Facilities technician", "Maintenance", role: "lead", manager: "alex.rivera@nexus.app", managerName: "Alex Rivera",
                   availability: TeamAvailability(state: .out, label: "Off shift", detail: "clocked out at 4:31p")),
            person(Self.liam, "Liam Patel", "Facilities technician", "Maintenance", manager: Self.sofia, managerName: "Sofia Reyes",
                   availability: TeamAvailability(state: .scheduled, label: "Off shift", detail: "shift 11a - 7:30p")),
            person("alex.rivera@nexus.app", "Alex Rivera", "General manager", "Leadership", role: "lead", city: "Denver", state: "CO", office: "Denver office", tz: "America/Denver",
                   availability: TeamAvailability(state: .holiday, label: "Company holiday")),
            person("grace.lee@nexus.app", "Grace Lee", "People partner", "People", role: "lead", manager: "alex.rivera@nexus.app", managerName: "Alex Rivera",
                   city: "Denver", state: "CO", office: "Denver office", tz: "America/Denver"),
            person("omar.haddad@nexus.app", "Omar Haddad", "Accountant", "Finance", manager: "alex.rivera@nexus.app", managerName: "Alex Rivera"),
            person("contractor@nexus.app", "Elena Costa", "Seasonal help", "", city: "Austin", state: "TX"),
        ]
        return TeamDirectoryResponse(people: people)
    }
}

private extension TeamShift {
    func with(date: String) -> TeamShift {
        var copy = self
        copy.date = date
        return copy
    }
}
