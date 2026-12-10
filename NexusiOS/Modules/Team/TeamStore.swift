import SwiftUI

/// Who is in right now, as the live strip groups people: the live state
/// first, then the server's `late` list, else "Not in".
enum TeamLiveGroup: String, CaseIterable, Identifiable {
    case working, onBreak, late, notIn
    var id: String { rawValue }

    var label: String {
        switch self {
        case .working: "In"
        case .onBreak: "On break"
        case .late: "Late"
        case .notIn: "Not in"
        }
    }

    var color: Color {
        switch self {
        case .working: Color.nx.greenInk
        case .onBreak: Color.nx.orangeInk
        case .late: Color.nx.redInk
        case .notIn: Color.nx.dim
        }
    }
}

/// The Team module's shared state: one week of the team schedule with its
/// live board, the manager's inbox, and the directory. Writes are optimistic
/// and roll back on failure with the reason in `errorMessage`.
@Observable
final class TeamStore {
    let service: any TeamService
    var myEmail: String { service.myEmail }
    var isSample: Bool { service.isSample }
    var errorMessage: String?

    init(service: any TeamService) {
        self.service = service
    }

    // MARK: Schedule

    private(set) var schedule: TeamSchedule?
    private(set) var scheduleError: String?
    private(set) var isLoadingSchedule = false
    private(set) var live: TeamLiveSnapshot?
    /// 0 is this week; negative is the past.
    private(set) var weekOffset = 0
    var selectedDay = TaskDay.today
    /// A team id, or "" for every team the person can see.
    var selectedTeamId = ""
    var liveFilter: TeamLiveGroup?
    /// The company's week start, learned from the first reply.
    private var weekStartsOn = "monday"

    var isCurrentWeek: Bool { weekOffset == 0 }
    var weekStart: String { TeamDay.weekStart(containing: TaskDay.adding(weekOffset * 7, to: TaskDay.today), startsOn: weekStartsOn) }
    var weekEnd: String { TaskDay.adding(6, to: weekStart) }
    var weekDays: [String] { (0..<7).map { TaskDay.adding($0, to: weekStart) } }

    func loadSchedule() async {
        isLoadingSchedule = true
        defer { isLoadingSchedule = false }
        do {
            let fetched = try await service.fetchSchedule(start: weekStart, end: weekEnd)
            scheduleError = nil
            // A Sunday-start company shifts the window; fetch once more so the
            // strip and the data line up. The second pass always matches.
            if fetched.weekStart != weekStartsOn {
                let before = weekStart
                weekStartsOn = fetched.weekStart
                if weekStart != before {
                    await loadSchedule()
                    return
                }
            }
            schedule = fetched
            if !fetched.teams.contains(where: { $0.id == selectedTeamId }) { selectedTeamId = "" }
            if !weekDays.contains(selectedDay) { selectedDay = isCurrentWeek ? TaskDay.today : weekStart }
        } catch {
            scheduleError = "Your shifts could not be loaded right now."
        }
    }

    func moveWeek(by delta: Int) async {
        weekOffset += delta
        selectedDay = isCurrentWeek ? TaskDay.today : weekStart
        liveFilter = nil
        await loadSchedule()
    }

    func goToThisWeek() async {
        guard !isCurrentWeek else { return }
        await moveWeek(by: -weekOffset)
    }

    /// Live punches only matter for the week that holds today.
    func loadLive() async {
        guard isCurrentWeek else { return }
        if let snapshot = try? await service.fetchLive() { live = snapshot }
    }

    /// Open shifts asked for this session. Asking only files a request; the
    /// slot stays open until a manager approves, so the row reads "Requested".
    private(set) var requestedOpenShiftIds: Set<String> = []

    func claimOpenShift(_ shift: TeamShift) async {
        withAnimation(.snappy) { _ = requestedOpenShiftIds.insert(shift.id) }
        do {
            try await service.claimOpenShift(shiftId: shift.id)
        } catch {
            requestedOpenShiftIds.remove(shift.id)
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Schedule lookups

    var teams: [TeamGroup] { schedule?.teams ?? [] }
    var selectedTeam: TeamGroup? { teams.first { $0.id == selectedTeamId } }

    /// Members of the chosen team, or everyone across teams with duplicates
    /// folded (a person on two teams appears once, with the first team's data).
    var visibleMembers: [TeamMember] {
        if let selectedTeam { return selectedTeam.members }
        var seen: Set<String> = []
        return teams.flatMap(\.members).filter { seen.insert($0.email).inserted }
    }

    /// Open shifts on `day` for the chosen team (or every team).
    func openShifts(on day: String) -> [TeamShift] {
        (schedule?.openShifts ?? []).filter { shift in
            shift.date == day && (selectedTeam.map { shift.groupId == $0.id || shift.team == $0.name || shift.groupId.isEmpty } ?? true)
        }
    }

    func shifts(for member: TeamMember, on day: String) -> [TeamShift] {
        member.scheduled.filter { $0.date == day }.sorted { $0.start < $1.start }
    }

    func timeOff(for member: TeamMember, on day: String) -> TeamTimeOffBlock? {
        member.timeoff.first { $0.covers(day) }
    }

    /// Shared shifts on a day across the visible members, plus open slots.
    func shiftCount(on day: String) -> Int {
        var ids: Set<String> = []
        for m in visibleMembers { for s in m.scheduled where s.date == day { ids.insert(s.id) } }
        return ids.count + openShifts(on: day).count
    }

    func paidMinutes(on day: String) -> Int {
        var seen: Set<String> = []
        var total = 0
        for m in visibleMembers {
            for s in m.scheduled where s.date == day && !s.isCancelled && seen.insert(s.id).inserted { total += s.paidMin }
        }
        return total
    }

    func dayNote(on day: String) -> String? {
        let notes = (schedule?.dayNotes ?? []).filter { $0.date == day && (selectedTeamId.isEmpty || $0.groupId == selectedTeamId || $0.groupId.isEmpty) }
        return notes.isEmpty ? nil : notes.map(\.note).joined(separator: " ")
    }

    func holiday(on day: String) -> String? {
        schedule?.holidays.first { $0.date == day }?.name
    }

    func livePerson(_ email: String) -> TeamLivePerson? { live?.people[email] }

    func liveGroup(_ email: String) -> TeamLiveGroup {
        switch live?.people[email]?.state {
        case .working: return .working
        case .break: return .onBreak
        default: return live?.late.contains(email) == true ? .late : .notIn
        }
    }

    /// Counts for the live strip, over the rows on screen so the filter matches.
    func liveCounts() -> [TeamLiveGroup: Int] {
        var counts: [TeamLiveGroup: Int] = [:]
        for m in visibleMembers { counts[liveGroup(m.email), default: 0] += 1 }
        return counts
    }

    /// Rows for the selected day after the live filter, me first then by name.
    var filteredMembers: [TeamMember] {
        let rows = liveFilter.map { f in visibleMembers.filter { liveGroup($0.email) == f } } ?? visibleMembers
        return rows.sorted {
            if $0.isMe != $1.isMe { return $0.isMe }
            return $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
        }
    }

    // MARK: Requests inbox

    private(set) var inbox: TeamRequestInbox?
    private(set) var pendingTimeOff: [TeamTimeOffRequest] = []
    private(set) var inboxError: String?
    private(set) var inboxLoaded = false

    /// The Requests tab shows for managers: my-schedule says so, or the inbox
    /// route answered (a 403 there means "not a manager").
    var canSeeRequests: Bool { schedule?.canManage == true || inbox != nil }

    func loadInbox() async {
        do {
            async let i = service.fetchInbox()
            async let t = service.fetchPendingTimeOff()
            let (fetchedInbox, fetchedTimeOff) = try await (i, t)
            inbox = fetchedInbox
            pendingTimeOff = fetchedTimeOff.filter { $0.status == "pending" }
            inboxError = nil
        } catch {
            if let api = error as? NexusAPIError, api.isForbidden {
                inbox = nil
            } else {
                inboxError = "Could not load the requests."
            }
        }
        inboxLoaded = true
    }

    /// Request kinds worth a tab: the company switch is on, or one exists.
    var requestKinds: [TeamRequestKind] {
        guard let inbox else { return [] }
        return TeamRequestKind.allCases.filter { kind in inbox.settings.allows(kind) || inbox.all.contains { $0.kind == kind } }
    }

    var pendingCount: Int { (inbox?.pending.count ?? 0) + pendingTimeOff.filter { $0.canDecide }.count }

    /// Throws only the 409 conflict so the screen can offer "Approve anyway?";
    /// every other failure lands in `errorMessage`.
    func decideShiftRequest(_ request: TeamShiftRequest, approve: Bool, note: String, force: Bool = false) async throws {
        let before = inbox
        withAnimation(.snappy) { inbox?.pending.removeAll { $0.id == request.id } }
        do {
            let decision = TeamRequestDecision(approve: approve, note: note.isEmpty ? nil : note, force: force ? true : nil)
            try await service.decideShiftRequest(id: request.id, decision: decision)
            await loadInbox()
        } catch {
            inbox = before
            if approve, !force, let api = error as? NexusAPIError, api.isConflict { throw error }
            errorMessage = error.localizedDescription
        }
    }

    func decideTimeOff(_ request: TeamTimeOffRequest, approve: Bool, note: String) async {
        let before = pendingTimeOff
        withAnimation(.snappy) { pendingTimeOff.removeAll { $0.id == request.id } }
        do {
            let decision = TeamTimeOffDecision(status: approve ? "approved" : "rejected", note: note.isEmpty ? nil : note)
            try await service.decideTimeOff(id: request.id, decision: decision)
            await loadInbox()
        } catch {
            pendingTimeOff = before
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Directory

    private(set) var directory: TeamDirectoryResponse?
    private(set) var directoryError: String?
    private(set) var directoryForbidden = false
    private(set) var directoryLoaded = false

    func loadDirectory() async {
        do {
            directory = try await service.fetchDirectory()
            directoryError = nil
            directoryForbidden = false
        } catch {
            if let api = error as? NexusAPIError, api.isForbidden {
                directoryForbidden = true
            } else if directory == nil {
                directoryError = "Could not load the directory."
            }
        }
        directoryLoaded = true
    }

    var people: [TeamDirectoryPerson] { directory?.people ?? [] }
    var me: TeamDirectoryPerson? { people.first { $0.email == myEmail.lowercased() } }

    /// First load of everything the tab bar needs: the schedule and the inbox
    /// probe that decides whether Requests shows at all.
    func bootstrap() async {
        async let s: Void = loadSchedule()
        async let i: Void = loadInbox()
        _ = await (s, i)
        await loadLive()
    }
}
