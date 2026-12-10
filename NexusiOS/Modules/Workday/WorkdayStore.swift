import SwiftUI
import CoreLocation

/// The Workday module's shared state: the clock status every card reads,
/// plus profile, time off and schedule, each loaded on first use. Writes
/// are optimistic where the web is (cancelling a request); punches wait for
/// the server because the reply decides what the card offers next.
@Observable
final class WorkdayStore {
    let service: any WorkdayService
    var myEmail: String { service.myEmail }
    var isSample: Bool { service.isSample }

    var errorMessage: String?

    // Time clock
    private(set) var status: ClockStatus?
    private(set) var statusError: String?
    private(set) var isPunching = false
    /// True while waiting on a location fix; the button reads "Getting location…".
    private(set) var isLocating = false
    /// Set when the server answered 409 bod_required/eod_required; the view shows the note sheet.
    var pendingGate: TeamMessageGate?
    /// Set when the server would like a location for the punch it just took.
    var locationAsk = false
    private(set) var timecard: TimecardPeriod?
    private(set) var timecardLoaded = false

    // Profile
    private(set) var profile: WorkdayProfile?
    private(set) var profileLoaded = false

    // Time off
    private(set) var balances: WorkdayLeaveBalances?
    private(set) var timeOffTypes: MyTimeOffTypes?
    private(set) var timeOff: [MyTimeOffRequest] = []
    private(set) var timeOffLoaded = false

    // Shifts
    private(set) var schedule: MySchedule?
    private(set) var scheduleLoaded = false
    /// First day of the week the Shifts tab shows.
    private(set) var weekStart: String = WorkdayStore.startOfWeek(TaskDay.today)

    private let locator = OneShotLocator()

    init(service: any WorkdayService) {
        self.service = service
    }

    // MARK: - Clock status

    func refreshStatus() async {
        do {
            status = try await service.fetchStatus()
            statusError = nil
        } catch {
            statusError = error.localizedDescription
        }
    }

    /// Hours for a local day with the open session added, since the server
    /// only totals closed segments. `now` is a parameter so a timeline view
    /// can re-run it every second.
    func hours(on day: String, now: Date = .now) -> (worked: Int, breaks: Int) {
        guard let status else { return (0, 0) }
        let summary = status.days[day] ?? ClockDay()
        var worked = summary.workedMin
        var breaks = summary.breakMin
        if status.isClockedIn, let last = status.lastPunch, last.localDate == day || (last.localDate.isEmpty && day == TaskDay.today),
           let at = last.date {
            let since = max(Int(now.timeIntervalSince(at) / 60), 0)
            if status.isOnBreak { breaks += since } else { worked += since }
        }
        return (worked, breaks)
    }

    /// Monday through Sunday of the current week, for the hours bars. Days
    /// after today are simply empty.
    var weekDays: [String] {
        let monday = Self.startOfWeek(TaskDay.today)
        return (0..<7).map { TaskDay.adding($0, to: monday) }
    }

    // MARK: - Punching

    /// Punches `kind`, waiting briefly for a location first. Clock-in waits
    /// longer because that's the punch geofences care about; nothing ever
    /// blocks on location, which is why the press time is captured up front.
    func punch(_ kind: ClockPunchKind) async {
        guard !isPunching else { return }
        isPunching = true
        defer { isPunching = false }
        var request = ClockPunchRequest(kind: kind, clickedAt: NexusTime.naiveUTC(.now))
        isLocating = true
        let fix = await locator.fix(timeout: kind == .clockIn ? .seconds(9) : .milliseconds(2500))
        isLocating = false
        switch fix {
        case .location(let l):
            request.lat = String(l.coordinate.latitude)
            request.lng = String(l.coordinate.longitude)
            request.accuracyM = Int(l.horizontalAccuracy.rounded())
        case .denied:
            request.locationOff = true
        case .unavailable:
            break
        }
        await send(request, allowGate: true)
    }

    private func send(_ request: ClockPunchRequest, allowGate: Bool) async {
        do {
            let reply = try await service.punch(request)
            locationAsk = reply.locationAsk && !request.locationOff
            await refreshStatus()
            timecardLoaded = false
        } catch let error as NexusAPIError where allowGate && (error.code == "bod_required" || error.code == "eod_required") {
            pendingGate = TeamMessageGate(kind: error.code == "bod_required" ? "bod" : "eod", punch: request)
        } catch {
            errorMessage = error.localizedDescription
            await refreshStatus()
        }
    }

    /// Posts the day note (or the skip marker) and then retries the punch.
    /// Takes the gate as an argument: the sheet that calls this is being
    /// dismissed at the same time, which clears `pendingGate`, so reading it
    /// back here would race the dismissal and sometimes find nothing.
    func completeGate(_ gate: TeamMessageGate, message: String?) async {
        pendingGate = nil
        isPunching = true
        defer { isPunching = false }
        let text = message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let note = ClockTeamMessage(kind: gate.kind, message: text.isEmpty ? ClockTeamMessage.skippedMessage : text)
        do {
            try await service.sendTeamMessage(note)
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        await send(gate.punch, allowGate: false)
    }

    /// "Turn on location" after a punch recorded without one. The server
    /// accepts a fix for 15 minutes after the punch.
    func attachLocation() async {
        isLocating = true
        let fix = await locator.fix(timeout: .seconds(9))
        isLocating = false
        guard case .location(let l) = fix else {
            errorMessage = fix == .denied ? "Location is off for this app. You can turn it on in Settings." : "Couldn't get a location fix."
            return
        }
        do {
            try await service.attachPunchLocation(ClockPunchLocation(lat: String(l.coordinate.latitude), lng: String(l.coordinate.longitude),
                                                                     accuracyM: Int(l.horizontalAccuracy.rounded())))
            locationAsk = false
            await refreshStatus()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func skipLocation() async {
        locationAsk = false
        try? await service.skipPunchLocation()
    }

    // MARK: - Timecard

    func loadTimecard() async {
        do {
            timecard = try await service.fetchPayroll()
            timecardLoaded = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Profile

    func loadProfile() async {
        do {
            profile = try await service.fetchProfile()
            profileLoaded = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveProfile(_ update: WorkdayProfileUpdate) async -> Bool {
        do {
            profile = try await service.updateProfile(update)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    // MARK: - Time off

    func loadTimeOff() async {
        do {
            async let list = service.fetchMyTimeOff()
            async let types = service.fetchTimeOffTypes()
            async let bal = service.fetchLeaveBalances()
            timeOff = try await list
            timeOffLoaded = true
            // Types and balances are extras: a failure there shouldn't hide the list.
            timeOffTypes = try? await types
            balances = try? await bal
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func requestTimeOff(_ body: MyTimeOffBody) async -> Bool {
        do {
            let made = try await service.requestTimeOff(body)
            withAnimation(.snappy) { timeOff.insert(made, at: 0) }
            scheduleLoaded = false
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func cancelTimeOff(_ request: MyTimeOffRequest) async {
        guard let i = timeOff.firstIndex(where: { $0.id == request.id }) else { return }
        let before = timeOff[i]
        withAnimation(.snappy) { timeOff[i].status = .cancelled }
        do {
            try await service.cancelTimeOff(id: request.id)
            scheduleLoaded = false
        } catch {
            if let j = timeOff.firstIndex(where: { $0.id == request.id }) { timeOff[j] = before }
            errorMessage = error.localizedDescription
        }
    }

    /// Requests sorted newest first, with open ones ahead of decided ones.
    var sortedTimeOff: [MyTimeOffRequest] {
        timeOff.sorted {
            let a = $0.status == .pending, b = $1.status == .pending
            if a != b { return a }
            return $0.startDate > $1.startDate
        }
    }

    // MARK: - Shifts

    func loadSchedule() async {
        let end = TaskDay.adding(6, to: weekStart)
        do {
            schedule = try await service.fetchSchedule(start: weekStart, end: end)
            scheduleLoaded = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func showWeek(offset: Int) async {
        weekStart = offset == 0 ? Self.startOfWeek(TaskDay.today) : TaskDay.adding(offset * 7, to: weekStart)
        scheduleLoaded = false
        await loadSchedule()
    }

    var isCurrentWeek: Bool { weekStart == Self.startOfWeek(TaskDay.today) }

    /// The week resolved day by day, the way MyShifts.jsx builds its cells.
    var scheduleDays: [MyScheduleDay] {
        let s = schedule
        let holidays = Dictionary((s?.holidays ?? []).map { ($0.date, $0.name) }, uniquingKeysWith: { a, _ in a })
        let notes = Dictionary((s?.dayNotes ?? []).map { ($0.date, $0.note) }, uniquingKeysWith: { a, _ in a })
        return (0..<7).map { i in
            let day = TaskDay.adding(i, to: weekStart)
            let shifts = (s?.scheduled ?? []).filter { $0.date == day }.sorted { $0.start < $1.start }
            let off = (s?.timeoff ?? []).filter { $0.covers(day) && $0.status != .cancelled && $0.status != .rejected }
            var usual: (String, String)?
            if shifts.isEmpty, let preset = s?.shift, let date = TaskDay.date(from: day) {
                // Calendar weekdays are 1 = Sun … 7 = Sat; the preset uses ISO 1 = Mon … 7 = Sun.
                let iso = (Calendar.current.component(.weekday, from: date) + 5) % 7 + 1
                if preset.days.contains(iso) { usual = (preset.start, preset.end) }
            }
            return MyScheduleDay(date: day, shifts: shifts, timeOff: off, holiday: holidays[day] ?? "", note: notes[day] ?? "", usual: usual)
        }
    }

    /// "This week: 4 shifts · 36 Hrs", cancelled shifts excluded.
    var scheduleSummary: String {
        let live = (schedule?.scheduled ?? []).filter { !$0.isCancelled }
        let minutes = live.reduce(0) { $0 + $1.minutes }
        let label = isCurrentWeek ? "This week" : "Week of \(TaskDay.date(from: weekStart)?.formatted(.dateTime.month(.abbreviated).day()) ?? weekStart)"
        return "\(label): \(live.count) \(live.count == 1 ? "shift" : "shifts") · \(NexusTime.hours(minutes: minutes))"
    }

    /// Monday of the week containing `day`.
    static func startOfWeek(_ day: String) -> String {
        guard let date = TaskDay.date(from: day) else { return day }
        let back = (Calendar.current.component(.weekday, from: date) + 5) % 7
        return TaskDay.adding(-back, to: day)
    }
}

/// A punch the server refused until the day note is posted.
struct TeamMessageGate: Identifiable {
    let id = UUID()
    /// "bod" or "eod".
    let kind: String
    let punch: ClockPunchRequest

    var title: String { kind == "bod" ? "Start-of-day message" : "End-of-day message" }
    var prompt: String {
        kind == "bod" ? "Tell your team what you're working on today, then your punch in goes through."
                      : "Wrap up the day for your team, then your punch out goes through."
    }
}

// MARK: - Location

/// One-shot location fix with a timeout. The time clock only needs a
/// position at the moment of the punch, so there's no tracking: ask, wait
/// at most `timeout`, and answer whatever came back.
final class OneShotLocator: NSObject, CLLocationManagerDelegate {
    enum Fix: Equatable {
        case location(CLLocation)
        case denied
        case unavailable
    }

    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<Fix, Never>?
    private var timeoutTask: Task<Void, Never>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func fix(timeout: Duration) async -> Fix {
        // One request at a time; a second caller gets no fix rather than a hang.
        guard continuation == nil else { return .unavailable }
        switch manager.authorizationStatus {
        case .denied, .restricted:
            return .denied
        default:
            break
        }
        return await withCheckedContinuation { c in
            continuation = c
            if manager.authorizationStatus == .notDetermined {
                // The fix request happens in locationManagerDidChangeAuthorization.
                manager.requestWhenInUseAuthorization()
            } else {
                manager.requestLocation()
            }
            timeoutTask = Task { [weak self] in
                try? await Task.sleep(for: timeout)
                guard !Task.isCancelled else { return }
                self?.finish(.unavailable)
            }
        }
    }

    private func finish(_ fix: Fix) {
        timeoutTask?.cancel()
        timeoutTask = nil
        guard let c = continuation else { return }
        continuation = nil
        c.resume(returning: fix)
    }

    // CLLocationManager calls back on the main thread when created there, so
    // hopping back onto the main actor is an assertion, not a dispatch.

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            guard continuation != nil else { return }
            switch manager.authorizationStatus {
            case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
            case .denied, .restricted: finish(.denied)
            default: break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated {
            if let last = locations.last { finish(.location(last)) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated {
            let denied = (error as? CLError)?.code == .denied
            finish(denied ? .denied : .unavailable)
        }
    }
}
