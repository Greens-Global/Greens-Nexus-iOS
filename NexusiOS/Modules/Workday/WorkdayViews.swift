import SwiftUI

/// Chips under the Workday title (Design/Screens/Workday.png).
enum WorkdaySection: String, CaseIterable, Identifiable {
    case today, timeSheet, timeOff, documents

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: "Today"
        case .timeSheet: "Time sheet"
        case .timeOff: "Time off"
        case .documents: "Documents"
        }
    }
}

/// Root of the Workday tab. Shown by the parent inside a NavigationStack
/// titled "Workday" (the bar is hidden here; the screen draws its own title);
/// picks up cross-module destinations from `AppRouter`.
struct WorkdayModuleView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.scenePhase) private var scenePhase
    @State private var store: WorkdayStore
    @State private var section: WorkdaySection = .today
    @State private var showNewTimeOff = false
    @State private var showProfile = false

    init(service: any WorkdayService) {
        _store = State(initialValue: WorkdayStore(service: service))
    }

    /// Shares a store owned higher up (the Home tab reads the same one).
    init(store: WorkdayStore) {
        _store = State(initialValue: store)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ScreenHeader(title: "Workday", initials: initials) { showProfile = true }
                    .padding(.horizontal, NXSpace.gutter)
                ChipBar(items: WorkdaySection.allCases, selection: $section, label: \.title,
                        badge: { $0 == .timeOff ? store.timeOff.filter { $0.status == .pending }.count : 0 })
                if store.isSample {
                    SampleDataNotice().padding(.horizontal, NXSpace.gutter)
                }
                Group {
                    switch section {
                    case .today: WorkdayTodayView(showProfile: $showProfile)
                    case .timeSheet: TimesheetView()
                    case .timeOff: TimeOffTabView(showNewRequest: $showNewTimeOff)
                    case .documents: DocumentsTabView()
                    }
                }
                .padding(.horizontal, NXSpace.gutter)
            }
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(Color.nx.bg)
        .toolbarVisibility(.hidden, for: .navigationBar)
        .refreshable { await refresh() }
        .sheet(item: Binding(get: { store.pendingGate }, set: { store.pendingGate = $0 })) { gate in
            TeamMessageSheet(gate: gate).environment(store)
        }
        .sheet(isPresented: $showProfile) {
            ProfileSheet().environment(store)
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { store.errorMessage != nil },
            set: { if !$0 { store.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.errorMessage ?? "")
        }
        .onChange(of: router.pendingWorkday, initial: true) { _, destination in
            guard let destination else { return }
            switch destination {
            case .overview, .shifts: section = .today
            case .timeOff: section = .timeOff
            case .newTimeOff:
                section = .timeOff
                showNewTimeOff = true
            case .timesheet: section = .timeSheet
            }
            router.pendingWorkday = nil
        }
        .onChange(of: scenePhase) { _, phase in
            // Coming back to the foreground: the clock may have moved elsewhere.
            if phase == .active { Task { await store.refreshStatus() } }
        }
        .task {
            if !store.profileLoaded { await store.loadProfile() }
            if !store.timeOffLoaded { await store.loadTimeOff() }
        }
        .task {
            // Status polls every 20s for as long as the module is on screen.
            while !Task.isCancelled {
                await store.refreshStatus()
                try? await Task.sleep(for: .seconds(20))
            }
        }
        .environment(store)
    }

    private var initials: String {
        if let p = store.profile, !p.firstName.isEmpty {
            return (p.firstName.prefix(1) + p.lastName.prefix(1)).uppercased()
        }
        return TaskPeople.initials(for: store.myEmail)
    }

    private func refresh() async {
        await store.refreshStatus()
        switch section {
        case .today: await store.loadSchedule()
        case .timeSheet: await store.loadTimecard()
        case .timeOff: await store.loadTimeOff()
        case .documents: break
        }
    }
}

// MARK: - Today

struct WorkdayTodayView: View {
    @Environment(WorkdayStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Binding var showProfile: Bool

    var body: some View {
        let status = store.status
        VStack(alignment: .leading, spacing: NXSpace.section) {
            if status == nil, let error = store.statusError {
                LoadErrorView(message: error) { await store.refreshStatus() }
            } else if status?.timeTrackingExempt != true {
                VStack(spacing: 24) {
                    RingClock()
                    SlideToPunch()
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 6)

                if let status, status.staleOpenShift, let since = NexusTime.timestamp(status.staleOpenSince) {
                    AttentionCard(systemImage: "exclamationmark.triangle", title: "A shift was never punched out",
                                  meta: "Open since \(since.formatted(.dateTime.weekday(.wide).hour().minute())). Ask your manager to fix it.",
                                  action: "Time sheet", tint: Color.nx.orangeInk, background: Color.nx.orangeBg) {
                        router.open(WorkdayDestination.timesheet)
                    }
                }
                if store.locationAsk { LocationAskBar() }
                longSessionBanner
            }

            statsRow

            attentionCard

            HStack(spacing: 12) {
                QuickCard(systemImage: "bubble.left", tint: Color.nx.blueInk, title: "Ask HR", subtitle: "Letters, changes") {
                    router.open(TicketsDestination.create(subject: "", description: "", type: "other"))
                }
                QuickCard(systemImage: "person.text.rectangle", tint: Color.nx.modPeople, title: "Profile", subtitle: profileSubtitle) {
                    showProfile = true
                }
            }

            ShiftsCard()
        }
        .task {
            if !store.scheduleLoaded { await store.loadSchedule() }
        }
    }

    private var profileSubtitle: String {
        guard let p = store.profile else { return "Contact details" }
        return p.jobTitle.isEmpty ? "Contact details" : p.jobTitle
    }

    // "You've been clocked in for 12 hours" — the web's forgot-to-punch nudge.
    @ViewBuilder
    private var longSessionBanner: some View {
        if let status = store.status, status.isClockedIn, let start = status.sessionStart,
           Date.now.timeIntervalSince(start) >= 12 * 3600 {
            AttentionCard(systemImage: "moon.zzz", title: "Still working?",
                          meta: "You've been clocked in \(Int(Date.now.timeIntervalSince(start) / 3600)) hours. If you forgot, ask for a punch fix.",
                          action: "Time sheet", tint: Color.nx.orangeInk, background: Color.nx.orangeBg) {
                router.open(WorkdayDestination.timesheet)
            }
        }
    }

    private var statsRow: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let week = store.weekDays.reduce(0) { $0 + store.hours(on: $1, now: context.date).worked }
            HStack(spacing: 12) {
                StatTile(value: String(week / 60), unit: "h", label: "This week")
                StatTile(value: timeOffUsed, unit: "d", label: "Time off used")
                StatTile(value: tenure.value, unit: tenure.unit, label: "With us")
            }
        }
    }

    /// Approved whole days off this calendar year.
    private var timeOffUsed: String {
        let year = String(Calendar.current.component(.year, from: .now))
        let days = store.timeOff
            .filter { $0.status == .approved && $0.startDate.hasPrefix(year) }
            .reduce(0.0) { $0 + ($1.isPartialDay ? 0.5 : Double($1.dayCount)) }
        return days == days.rounded() ? String(Int(days)) : String(format: "%.1f", days)
    }

    /// "2.5 y" / "8 m" since the start date on record.
    private var tenure: (value: String, unit: String) {
        guard let start = TaskDay.date(from: store.profile?.startDate ?? "") else { return ("–", "") }
        let months = Calendar.current.dateComponents([.month], from: start, to: .now).month ?? 0
        if months < 12 { return (String(max(months, 0)), "m") }
        let years = Double(months) / 12
        return (years == years.rounded() ? String(Int(years)) : String(format: "%.1f", years), "y")
    }

    /// The oldest pending time-off request, if any, as the green card.
    @ViewBuilder
    private var attentionCard: some View {
        if let pending = store.timeOff.filter({ $0.status == .pending }).sorted(by: { $0.startDate < $1.startDate }).first {
            AttentionCard(systemImage: "sun.max", title: "\(MyTimeOffReason.label(pending.type)) · \(pending.dateLabel)",
                          meta: pending.awaitingHr ? "Awaiting HR approval" : "Awaiting your manager's approval",
                          action: "View") {
                router.open(WorkdayDestination.timeOff)
            }
        }
    }
}

// MARK: - Profile

/// Who you are on record, with the self-service fields editable.
struct ProfileSheet: View {
    @Environment(WorkdayStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let p = store.profile {
                        HStack(spacing: 14) {
                            AvatarBadge(initials: (p.firstName.prefix(1) + p.lastName.prefix(1)).uppercased(), size: 64)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(p.fullName).font(NXType.title).foregroundStyle(Color.nx.ink)
                                Text([p.jobTitle, p.department, p.location].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.system(size: 15))
                                    .foregroundStyle(Color.nx.dim)
                            }
                        }
                        VStack(spacing: 0) {
                            row("Manager", p.manager)
                            row("Start date", TaskDay.date(from: p.startDate)?.formatted(.dateTime.month(.abbreviated).day().year()) ?? "")
                            row("Employment", p.employmentType)
                            row("Phone", p.phone)
                            row("Email", p.workEmail)
                            row("Personal email", p.personalEmail)
                            if !p.emergency.name.isEmpty {
                                row("Emergency contact", [p.emergency.name, p.emergency.relationship, p.emergency.phone].filter { !$0.isEmpty }.joined(separator: " · "))
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 4)
                        .nexusCard()
                        Button("Edit contact details") { editing = true }
                            .buttonStyle(.nxSecondary)
                        Text("Job title, department and manager are set by HR.")
                            .font(NXType.meta)
                            .foregroundStyle(Color.nx.faint)
                    } else if store.profileLoaded {
                        EmptyStateView(systemImage: "person.text.rectangle", tint: Color.nx.brand, headline: "No profile on record",
                                       message: "Ask HR to add you to the employee directory.")
                            .frame(maxWidth: .infinity)
                    } else {
                        ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
                    }
                }
                .padding(NXSpace.gutter)
            }
            .background(Color.nx.bg)
            .navigationTitle("Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(isPresented: $editing) {
                if let p = store.profile {
                    EditProfileSheet(profile: p).environment(store)
                }
            }
        }
        .presentationCornerRadius(NXRadius.sheet)
        .tint(Color.nx.brand)
    }

    @ViewBuilder
    private func row(_ title: String, _ value: String) -> some View {
        if !value.isEmpty {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 15)).foregroundStyle(Color.nx.dim)
                Spacer()
                Text(value).font(.system(size: 15, weight: .medium)).foregroundStyle(Color.nx.ink).multilineTextAlignment(.trailing)
            }
            .padding(.vertical, 12)
            .accessibilityElement(children: .combine)
        }
    }
}

struct EditProfileSheet: View {
    @Environment(WorkdayStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let profile: WorkdayProfile
    @State private var phone: String
    @State private var personalEmail: String
    @State private var emergencyName: String
    @State private var emergencyRelationship: String
    @State private var emergencyPhone: String
    @State private var saving = false

    init(profile: WorkdayProfile) {
        self.profile = profile
        _phone = State(initialValue: profile.phone)
        _personalEmail = State(initialValue: profile.personalEmail)
        _emergencyName = State(initialValue: profile.emergency.name)
        _emergencyRelationship = State(initialValue: profile.emergency.relationship)
        _emergencyPhone = State(initialValue: profile.emergency.phone)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Contact") {
                    TextField("Phone", text: $phone).keyboardType(.phonePad)
                    TextField("Personal email", text: $personalEmail)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                }
                Section("Emergency contact") {
                    TextField("Name", text: $emergencyName)
                    TextField("Relationship", text: $emergencyRelationship)
                    TextField("Phone", text: $emergencyPhone).keyboardType(.phonePad)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.nx.bg)
            .navigationTitle("Edit profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }.disabled(saving)
                }
            }
        }
        .presentationCornerRadius(NXRadius.sheet)
        .tint(Color.nx.brand)
    }

    private func save() async {
        saving = true
        defer { saving = false }
        let update = WorkdayProfileUpdate(personalEmail: personalEmail, phone: phone, emergencyName: emergencyName,
                                          emergencyRelationship: emergencyRelationship, emergencyPhone: emergencyPhone)
        if await store.saveProfile(update) { dismiss() }
    }
}

// MARK: - Time off

struct TimeOffTabView: View {
    @Environment(WorkdayStore.self) private var store
    @Binding var showNewRequest: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: NXSpace.section) {
            if let b = store.balances, b.live {
                HStack(spacing: 12) {
                    balance("Vacation", b.vacation, b)
                    balance("Sick", b.sick, b)
                }
            }

            if store.timeOffTypes?.requestsOn == false {
                Label("Time-off requests are turned off. Ask your manager to add your time off.", systemImage: "info.circle")
                    .font(NXType.meta)
                    .foregroundStyle(Color.nx.dim)
                    .padding(NXSpace.cardPad)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .nexusCard()
            } else {
                Button("Request time off") { showNewRequest = true }
                    .buttonStyle(.nxPrimary)
            }

            VStack(alignment: .leading, spacing: NXSpace.gap) {
                CardHeader("My requests", count: store.timeOff.isEmpty ? nil : store.timeOff.count)
                if !store.timeOffLoaded {
                    ProgressView().frame(maxWidth: .infinity).padding(24)
                } else if store.timeOff.isEmpty {
                    EmptyStateView(systemImage: "sun.max", tint: Color.nx.orangeInk, headline: "No time-off requests yet",
                                   message: "Requests you make show up here with their approval status.")
                        .frame(maxWidth: .infinity)
                        .nexusCard()
                } else {
                    ForEach(store.sortedTimeOff) { request in
                        TimeOffRow(request: request) {
                            Task { await store.cancelTimeOff(request) }
                        }
                    }
                }
            }
        }
        .task {
            if !store.timeOffLoaded { await store.loadTimeOff() }
        }
        .sheet(isPresented: $showNewRequest) {
            NewTimeOffSheet().environment(store)
        }
    }

    private func balance(_ title: String, _ bucket: WorkdayLeaveBucket, _ balances: WorkdayLeaveBalances) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if bucket.eligible {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(balances.format(bucket.available).split(separator: " ").first.map(String.init) ?? "0")
                        .font(.system(size: 28, weight: .heavy))
                        .tracking(-0.8)
                        .foregroundStyle(Color.nx.ink)
                    Text(balances.unit.hasPrefix("day") ? "d" : "h")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.nx.dim)
                }
                Text("\(title) available").font(.system(size: 15)).foregroundStyle(Color.nx.dim)
                if bucket.pending > 0 {
                    Text("\(balances.format(bucket.pending)) pending").font(NXType.caption).foregroundStyle(Color.nx.orangeInk)
                }
            } else {
                Text("–").font(.system(size: 28, weight: .heavy)).foregroundStyle(Color.nx.faint)
                Text("\(title) · not eligible").font(.system(size: 15)).foregroundStyle(Color.nx.dim)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(NXSpace.cardPad)
        .nexusCard()
        .accessibilityElement(children: .combine)
    }
}

struct TimeOffRow: View {
    let request: MyTimeOffRequest
    var onCancel: (() -> Void)? = nil

    private var color: Color {
        switch request.status {
        case .pending: Color.nx.orange
        case .approved: Color.nx.green
        case .rejected: Color.nx.red
        case .cancelled: Color.nx.gray4
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            IconChip(systemImage: request.type.lowercased() == "sick" ? "cross.case" : "sun.max",
                     tint: request.status == .cancelled ? Color.nx.faint : color, size: 44, circular: true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(MyTimeOffReason.label(request.type))
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.nx.ink)
                    if request.confidential {
                        Image(systemName: "lock.fill").font(.caption2).foregroundStyle(Color.nx.faint)
                            .accessibilityLabel("Confidential")
                    }
                }
                Text(request.dateLabel + (request.isPartialDay || request.dayCount == 1 ? "" : " · \(request.dayCount) days"))
                    .font(.system(size: 15))
                    .foregroundStyle(Color.nx.dim)
                DotStatus(text: request.statusLabel, color: color)
                if !request.note.isEmpty {
                    Text(request.note).font(NXType.meta).foregroundStyle(Color.nx.dim).lineLimit(2)
                }
                if request.status == .rejected, !request.decideNote.isEmpty {
                    Text(request.decideNote).font(NXType.meta).foregroundStyle(Color.nx.redInk).lineLimit(2)
                }
            }
            Spacer(minLength: 4)
            if request.canCancel, let onCancel {
                Menu {
                    Button("Cancel request", systemImage: "xmark.circle", role: .destructive, action: onCancel)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Color.nx.dim)
                        .frame(width: 32, height: 32)
                        .background(Color.nx.cardRaised, in: Circle())
                }
                .accessibilityLabel("More")
            }
        }
        .padding(NXSpace.cardPad)
        .nexusCard()
    }
}

/// "Request time off": reason, dates, optional hours for a single day, note.
struct NewTimeOffSheet: View {
    @Environment(WorkdayStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var type = "personal"
    @State private var start = Calendar.current.startOfDay(for: .now)
    @State private var end = Calendar.current.startOfDay(for: .now)
    @State private var allDay = true
    @State private var startTime = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: .now) ?? .now
    @State private var endTime = Calendar.current.date(bySettingHour: 13, minute: 0, second: 0, of: .now) ?? .now
    @State private var note = ""
    @State private var confidential = false
    @State private var saving = false

    private var types: [String] { store.timeOffTypes?.all ?? ["vacation", "sick", "personal", "other"] }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Reason", selection: $type) {
                        ForEach(types, id: \.self) { Text(MyTimeOffReason.label($0)).tag($0) }
                    }
                }
                Section {
                    DatePicker("Start", selection: $start, displayedComponents: .date)
                    if allDay {
                        DatePicker("End", selection: $end, in: start..., displayedComponents: .date)
                    }
                    Toggle("All day", isOn: $allDay)
                    if !allDay {
                        DatePicker("From", selection: $startTime, displayedComponents: .hourAndMinute)
                        DatePicker("To", selection: $endTime, displayedComponents: .hourAndMinute)
                    }
                } footer: {
                    if !allDay { Text("Specific hours apply to a single day.") }
                }
                Section {
                    TextField("Note for your manager (optional)", text: $note, axis: .vertical).lineLimit(2...5)
                    Toggle("Confidential", isOn: $confidential)
                } footer: {
                    Text("Confidential requests hide the reason from teammates; your manager and HR still see it.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.nx.bg)
            .navigationTitle("Request time off")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: start) { _, new in if end < new { end = new } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Submit") { Task { await submit() } }
                        .disabled(saving || (!allDay && endTime <= startTime))
                }
            }
        }
        .presentationCornerRadius(NXRadius.sheet)
        .tint(Color.nx.brand)
        .onAppear {
            if let first = types.first, !types.contains(type) { type = first }
        }
    }

    private func submit() async {
        saving = true
        defer { saving = false }
        var body = MyTimeOffBody(type: type, startDate: TaskDay.string(from: start),
                                 endDate: TaskDay.string(from: allDay ? end : start), note: note, confidential: confidential)
        if !allDay {
            body.startTime = Self.hhmm(startTime)
            body.endTime = Self.hhmm(endTime)
        }
        if await store.requestTimeOff(body) { dismiss() }
    }

    /// 24-hour "HH:mm" regardless of the device locale, what the API expects.
    private static func hhmm(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }
}

// MARK: - Shifts (card on Today)

/// The week's shifts: Prev / This week / Next, then one row per day.
struct ShiftsCard: View {
    @Environment(WorkdayStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(store.isCurrentWeek ? "This week" : "Week of \(TaskDay.date(from: store.weekStart)?.formatted(.dateTime.month(.abbreviated).day()) ?? "")")
                    .font(NXType.title)
                    .tracking(-0.4)
                    .foregroundStyle(Color.nx.ink)
                Spacer()
                HStack(spacing: 4) {
                    weekButton("chevron.left", "Previous week") { await store.showWeek(offset: -1) }
                    if !store.isCurrentWeek {
                        Button("Today") { Task { await store.showWeek(offset: 0) } }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.nx.brand)
                            .padding(.horizontal, 8)
                    }
                    weekButton("chevron.right", "Next week") { await store.showWeek(offset: 1) }
                }
            }
            VStack(spacing: 0) {
                if !store.scheduleLoaded && store.schedule == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(32)
                } else {
                    Text(store.scheduleSummary)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.nx.dim)
                        .padding(.horizontal, 16)
                        .padding(.top, 14)
                        .padding(.bottom, 6)
                    ForEach(store.scheduleDays) { day in
                        ScheduleDayRow(day: day)
                    }
                }
            }
            .padding(.bottom, 6)
            .nexusCard()
            Text("Shifts are set by your manager. Only shifts they have shared appear here.")
                .font(NXType.caption)
                .foregroundStyle(Color.nx.faint)
        }
    }

    private func weekButton(_ symbol: String, _ label: String, _ action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color.nx.ink)
                .frame(width: 32, height: 32)
                .background(Color.nx.card, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

struct ScheduleDayRow: View {
    let day: MyScheduleDay

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                Text(TaskDay.date(from: day.date)?.formatted(.dateTime.weekday(.abbreviated)) ?? "")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(day.isToday ? Color.nx.brand : Color.nx.dim)
                Text(TaskDay.date(from: day.date)?.formatted(.dateTime.day()) ?? "")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(day.isToday ? Color.nx.brand : Color.nx.ink)
            }
            .frame(width: 40)
            VStack(alignment: .leading, spacing: 6) {
                if !day.holiday.isEmpty {
                    Label(day.holiday, systemImage: "star").font(.system(size: 15)).foregroundStyle(Color.nx.orangeInk)
                }
                if !day.note.isEmpty {
                    Text(day.note).font(NXType.meta).foregroundStyle(Color.nx.dim)
                }
                ForEach(day.timeOff) { off in
                    HStack(spacing: 6) {
                        Circle().fill(Color.nx.red).frame(width: 8, height: 8)
                        Text(MyTimeOffReason.label(off.type.isEmpty ? "Time off" : off.type))
                        if off.status == .pending { Text("(pending)").foregroundStyle(Color.nx.dim) }
                        if !off.allDay, !off.startTime.isEmpty { Text(NexusTime.range(off.startTime, off.endTime)).foregroundStyle(Color.nx.dim) }
                    }
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.nx.ink)
                }
                ForEach(day.shifts) { shift in
                    ShiftBlock(shift: shift)
                }
                if day.shifts.isEmpty, day.timeOff.isEmpty, day.holiday.isEmpty, let usual = day.usual {
                    HStack(spacing: 6) {
                        Circle().strokeBorder(Color.nx.gray4, style: StrokeStyle(lineWidth: 1.5, dash: [2, 2])).frame(width: 8, height: 8)
                        Text("Usual hours · \(NexusTime.range(usual.start, usual.end))")
                            .font(.system(size: 15))
                            .foregroundStyle(Color.nx.dim)
                    }
                } else if day.shifts.isEmpty, day.timeOff.isEmpty, day.holiday.isEmpty {
                    Text("Off").font(.system(size: 15)).foregroundStyle(Color.nx.faint)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(day.isToday ? Color.nx.brandTint : Color.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, day.isToday ? 6 : 0)
    }
}

struct ShiftBlock: View {
    let shift: MyShift

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(shift.tint).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 8) {
                    Text(NexusTime.range(shift.start, shift.end))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(shift.isCancelled ? Color.nx.faint : Color.nx.ink)
                        .strikethrough(shift.isCancelled, color: Color.nx.faint)
                    if !shift.shiftName.isEmpty {
                        Text(shift.shiftName).font(NXType.meta).foregroundStyle(shift.tint)
                    }
                }
                HStack(spacing: 6) {
                    if !shift.label.isEmpty, shift.label != shift.shiftName { Text(shift.label) }
                    if shift.isCancelled {
                        Text("Weather · unpaid").strikethrough(true, color: Color.nx.faint)
                    } else if !shift.weatherStatus.isEmpty, shift.weatherStatus != "kept" {
                        Text("Weather · \(shift.weatherStatus)").foregroundStyle(Color.nx.orangeInk)
                    }
                    if !shift.note.isEmpty { Text(shift.note).lineLimit(1) }
                }
                .font(NXType.meta)
                .foregroundStyle(Color.nx.dim)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Time sheet

/// Read-only timecard for the current pay period.
struct TimesheetView: View {
    @Environment(WorkdayStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: NXSpace.section) {
            if let card = store.timecard {
                VStack(alignment: .leading, spacing: 12) {
                    Text(periodTitle(card))
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.nx.dim)
                    HStack(spacing: 12) {
                        StatTile(value: String(card.totals.workedMin / 60), unit: "h", label: "Worked")
                        StatTile(value: String(card.totals.regMin / 60), unit: "h", label: "Regular")
                        StatTile(value: String(card.totals.otMin / 60), unit: "h", label: "Overtime")
                    }
                }
                if card.totals.missingPunches > 0 {
                    AttentionCard(systemImage: "exclamationmark.triangle",
                                  title: "\(card.totals.missingPunches) missing \(card.totals.missingPunches == 1 ? "punch" : "punches")",
                                  meta: "Ask your manager to fix them before payroll closes.",
                                  action: "", tint: Color.nx.orangeInk, background: Color.nx.orangeBg) {}
                }
                VStack(alignment: .leading, spacing: NXSpace.gap) {
                    CardHeader("Days")
                    if card.days.isEmpty {
                        EmptyStateView(systemImage: "clock", tint: Color.nx.brand, headline: "Nothing on the timecard yet",
                                       message: "Days you work in this pay period appear here.")
                            .frame(maxWidth: .infinity)
                            .nexusCard()
                    } else {
                        VStack(spacing: 0) {
                            ForEach(card.days) { day in
                                HStack {
                                    Text(TaskDay.date(from: day.date)?.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) ?? day.date)
                                        .font(.system(size: 15, weight: day.workedMin > 0 ? .medium : .regular))
                                        .foregroundStyle(day.workedMin > 0 ? Color.nx.ink : Color.nx.dim)
                                    Spacer()
                                    if day.otMin > 0 {
                                        Text("+\(NexusTime.duration(minutes: day.otMin)) OT").font(NXType.caption).foregroundStyle(Color.nx.orangeInk)
                                    }
                                    Text(day.workedMin > 0 ? NexusTime.duration(minutes: day.workedMin) : "–")
                                        .font(.system(size: 15, weight: .semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(day.workedMin > 0 ? Color.nx.ink : Color.nx.faint)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                .accessibilityElement(children: .combine)
                            }
                        }
                        .padding(.vertical, 4)
                        .nexusCard()
                    }
                }
            } else if !store.timecardLoaded {
                ProgressView().frame(maxWidth: .infinity).padding(32)
            }
        }
        .task {
            if !store.timecardLoaded { await store.loadTimecard() }
        }
    }

    private func periodTitle(_ card: TimecardPeriod) -> String {
        let f = Date.FormatStyle.dateTime.month(.abbreviated).day()
        let a = TaskDay.date(from: card.periodStart).map { $0.formatted(f) } ?? card.periodStart
        let b = TaskDay.date(from: card.periodEnd).map { $0.formatted(f) } ?? card.periodEnd
        return "Pay period \(a) – \(b)"
    }
}

// MARK: - Documents

/// Paystubs and things to sign aren't in the app yet; the tab says so.
struct DocumentsTabView: View {
    var body: some View {
        EmptyStateView(systemImage: "doc.text", tint: Color.nx.modDocs, headline: "No documents yet",
                       message: "Paystubs and documents to sign will show here.")
            .frame(maxWidth: .infinity)
            .nexusCard()
    }
}

#Preview {
    NavigationStack {
        WorkdayModuleView(service: SampleWorkdayService())
            .navigationTitle("Workday")
    }
    .environment(AppRouter())
}
