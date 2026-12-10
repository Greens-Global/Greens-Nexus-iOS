import SwiftUI

// Home tab, built to Design/Screens/{Light,Dark}/Home.png: greeting, the
// clock hero card, "Your apps" count tiles, and the "Needs you" list. Reads
// the Workday, Tasks and Tickets stores the tabs share, so a punch here is
// the same punch the Workday tab shows.

/// Screens pushed from Home.
enum HomeRoute: Hashable {
    case needsYou
}

struct HomeView: View {
    @Environment(AppRouter.self) private var router
    @Environment(WorkdayStore.self) private var workday
    @Environment(TasksStore.self) private var tasks
    @Environment(TicketsStore.self) private var tickets
    @Environment(\.scenePhase) private var scenePhase
    @State private var path: [HomeRoute] = []

    var body: some View {
        @Bindable var workday = workday
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: NXSpace.section) {
                    header
                    if AppFeatures.isVisible(.workday) && !(workday.status?.timeTrackingExempt ?? false) {
                        ClockHeroCard()
                            .padding(.horizontal, NXSpace.gutter)
                    }
                    appsSection
                    needsYouSection
                }
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(Color.nx.bg)
            .toolbarVisibility(.hidden, for: .navigationBar)
            .navigationDestination(for: HomeRoute.self) { route in
                switch route {
                case .needsYou: NeedsYouListView()
                }
            }
            .sheet(item: $workday.pendingGate) { gate in
                TeamMessageSheet(gate: gate).environment(workday)
            }
            .alert("Something went wrong", isPresented: Binding(
                get: { workday.errorMessage != nil },
                set: { if !$0 { workday.errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(workday.errorMessage ?? "")
            }
            .refreshable { await reload() }
            .task { await loadIfNeeded() }
            // The clock card ticks on its own; the status itself re-reads
            // every 20 seconds while Home is on screen (TimeClock.jsx polls at 20s).
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(20))
                    guard !Task.isCancelled else { break }
                    await workday.refreshStatus()
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await workday.refreshStatus() } }
            }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Date.now, format: .dateTime.weekday(.wide).day().month(.abbreviated))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.nx.faint)
                Text("\(Self.greeting(for: .now)), \(firstName)")
                    .font(NXType.largeTitle)
                    .tracking(-1)
                    .foregroundStyle(Color.nx.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Spacer()
            Button {
                if AppFeatures.isVisible(.more) { router.selectedModule = .more }
            } label: {
                AvatarBadge(initials: initials, size: 44, ringed: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Profile and more")
        }
        .padding(.horizontal, NXSpace.gutter)
    }

    private var firstName: String {
        let name = workday.profile?.firstName ?? ""
        return name.isEmpty ? (TaskPeople.displayName(for: workday.myEmail).split(separator: " ").first.map(String.init) ?? "there") : name
    }

    private var initials: String {
        if let p = workday.profile, !p.firstName.isEmpty {
            return (p.firstName.prefix(1) + p.lastName.prefix(1)).uppercased()
        }
        return TaskPeople.initials(for: workday.myEmail)
    }

    /// "Morning" / "Afternoon" / "Evening" by local hour.
    static func greeting(for date: Date) -> String {
        switch Calendar.current.component(.hour, from: date) {
        case 0..<12: "Morning"
        case 12..<17: "Afternoon"
        default: "Evening"
        }
    }

    // MARK: Your apps

    private var appsSection: some View {
        VStack(alignment: .leading, spacing: NXSpace.gap) {
            Text("Your apps")
                .font(NXType.title)
                .tracking(-0.4)
                .foregroundStyle(Color.nx.ink)
                .padding(.horizontal, NXSpace.gutter)
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    AppCountTile(count: openTasks, label: "Open tasks", systemImage: "checkmark.square", glyph: .tasks,
                                 background: Color.nx.blueBg, fill: Color.nx.modTasks) {
                        router.open(TasksDestination.mine)
                    }
                    if AppFeatures.isVisible(.tickets) {
                    AppCountTile(count: needReply, label: "Need reply", systemImage: "ticket", glyph: .tickets,
                                 background: Color.nx.redBg, fill: Color.nx.modTickets) {
                        router.open(TicketsDestination.queue("needs_reply"))
                    }
                    }
                    AppCountTile(count: dueToday, label: "Due today", systemImage: "sun.max",
                                 background: Color.nx.orangeBg, fill: Color.nx.modItems) {
                        router.open(TasksDestination.mine)
                    }
                    if AppFeatures.isVisible(.workday) {
                    AppCountTile(count: pendingTimeOff, label: "Time off", systemImage: "calendar",
                                 background: Color.nx.greenBg, fill: Color.nx.greenInk) {
                        router.open(WorkdayDestination.timeOff)
                    }
                    }
                }
                .padding(.horizontal, NXSpace.gutter)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
    }

    private var openTasks: Int { tasks.myTasks.filter(\.isOpen).count }
    private var dueToday: Int { tasks.myTasks.filter { $0.isOpen && $0.dueOn == TaskDay.today }.count }
    private var needReply: Int {
        // Desk agents see the queue count; everyone else sees their own.
        tickets.access.onDesk ? tickets.count(for: .needsReply) : tickets.tickets.filter { $0.needsReply && !$0.isClosed }.count
    }
    private var pendingTimeOff: Int { workday.timeOff.filter { $0.status == .pending }.count }

    // MARK: Needs you

    private var needsYouSection: some View {
        let items = NeedsYouItem.build(tasks: tasks, tickets: tickets, workday: workday)
        return VStack(alignment: .leading, spacing: NXSpace.gap) {
            HStack(alignment: .firstTextBaseline) {
                Text("Needs you")
                    .font(NXType.title)
                    .tracking(-0.4)
                    .foregroundStyle(Color.nx.ink)
                Spacer()
                if items.count > 3 {
                    Button("See all \(items.count)") { path.append(.needsYou) }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.nx.brand)
                }
            }
            .padding(.horizontal, NXSpace.gutter)

            if !(tasks.hasLoaded && tickets.hasLoaded) {
                ProgressView().frame(maxWidth: .infinity).padding(24)
            } else if items.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title)
                        .foregroundStyle(Color.nx.greenInk)
                    Text("You're all caught up")
                        .font(NXType.heading)
                        .foregroundStyle(Color.nx.ink)
                    Text("Anything waiting on you shows up here.")
                        .font(NXType.meta)
                        .foregroundStyle(Color.nx.dim)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 22)
                .nxCard()
                .padding(.horizontal, NXSpace.gutter)
            } else {
                VStack(spacing: NXSpace.gap) {
                    ForEach(items.prefix(3)) { item in
                        NeedsYouRow(item: item) { item.open(router) }
                    }
                }
                .padding(.horizontal, NXSpace.gutter)
            }
        }
    }

    // MARK: Loading

    private func loadIfNeeded() async {
        async let a: () = workday.status == nil ? workday.refreshStatus() : ()
        async let b: () = workday.profileLoaded ? () : workday.loadProfile()
        async let c: () = workday.timeOffLoaded ? () : workday.loadTimeOff()
        async let d: () = tasks.hasLoaded ? () : tasks.load()
        async let e: () = tickets.hasLoaded ? () : tickets.load()
        _ = await (a, b, c, d, e)
    }

    private func reload() async {
        async let a: () = workday.refreshStatus()
        async let b: () = workday.loadTimeOff()
        async let c: () = tasks.load()
        async let d: () = tickets.load()
        _ = await (a, b, c, d)
    }
}

// MARK: - Clock hero card

/// The gradient clock card: status, session timer, week hours, punch button.
struct ClockHeroCard: View {
    @Environment(AppRouter.self) private var router
    @Environment(WorkdayStore.self) private var store

    var body: some View {
        let status = store.status
        let clockedIn = status?.isClockedIn ?? false
        let onBreak = status?.isOnBreak ?? false

        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(onBreak ? Color.nx.orange : (clockedIn ? Color(hex: "#7CF2A0") : Color.white.opacity(0.6)))
                            .frame(width: 8, height: 8)
                            .background(Circle().fill(Color.white.opacity(0.2)).frame(width: 16, height: 16))
                        Text(onBreak ? "On break" : (clockedIn ? "Clocked in" : "Clocked out"))
                            .font(.system(size: 13, weight: .semibold))
                            .tracking(0.3)
                            .textCase(.uppercase)
                    }
                    .foregroundStyle(Color.white.opacity(0.85))
                    Spacer()
                    if clockedIn, let start = status?.sessionStart {
                        Text("since \(start.formatted(date: .omitted, time: .shortened))")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.white.opacity(0.75))
                    }
                }

                if clockedIn, let start = status?.sessionStart {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(Self.sessionText(from: start, to: context.date))
                            .font(.system(size: 44, weight: .heavy).monospacedDigit())
                            .tracking(-2)
                        Text("this session")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.8))
                    }
                    .foregroundStyle(.white)
                } else {
                    Text("Off the clock")
                        .font(.system(size: 30, weight: .heavy))
                        .tracking(-1)
                        .foregroundStyle(.white)
                }

                HStack {
                    Text("\(NexusTime.duration(minutes: weekMinutes(now: context.date))) this week")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.white.opacity(0.8))
                    Spacer()
                    punchButton(status)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack(alignment: .topTrailing) {
                    LinearGradient.nxHero
                    // Decorative disc, top-right (the design's rgba(255,255,255,.1) circle).
                    Circle()
                        .fill(Color.white.opacity(0.1))
                        .frame(width: 220, height: 220)
                        .offset(x: 60, y: -90)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: NXRadius.hero, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: NXRadius.hero, style: .continuous))
            .onTapGesture { router.open(WorkdayDestination.overview) }
        }
    }

    /// The next punch the server allows, as the card's one button.
    @ViewBuilder
    private func punchButton(_ status: ClockStatus?) -> some View {
        let kind: ClockPunchKind? = {
            guard let allowed = status?.allowed else { return nil }
            if allowed.contains(.clockOut) { return .clockOut }
            if allowed.contains(.clockIn) { return .clockIn }
            return allowed.first
        }()
        if let kind {
            Button {
                Task { await store.punch(kind) }
            } label: {
                Text(store.isLocating ? "Getting location…" : kind.buttonTitle)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 36)
                    .background(Color.white.opacity(0.2), in: Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.35), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(store.isPunching)
        }
    }

    private func weekMinutes(now: Date) -> Int {
        store.weekDays.reduce(0) { $0 + store.hours(on: $1, now: now).worked }
    }

    /// "2:31" (hours:minutes) for the session so far.
    static func sessionText(from start: Date, to now: Date) -> String {
        let minutes = max(Int(now.timeIntervalSince(start) / 60), 0)
        return "\(minutes / 60):\(String(format: "%02d", minutes % 60))"
    }
}

// MARK: - Pieces

/// Initials in a brand circle; `ringed` adds the white + brand double ring.
struct AvatarBadge: View {
    let initials: String
    var size: CGFloat = 44
    var ringed = false

    var body: some View {
        Text(initials)
            .font(.system(size: size * 0.34, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Color.nx.brand, in: Circle())
            .padding(ringed ? 3 : 0)
            .background(Circle().fill(Color.nx.bg))
            .overlay(Circle().stroke(Color.nx.brand, lineWidth: ringed ? 2 : 0))
    }
}

/// A 104pt-wide tinted tile with an icon, a count and a label.
struct AppCountTile: View {
    let count: Int
    let label: String
    let systemImage: String
    /// The canvas's own drawing for tiles that share a tab's icon.
    var glyph: AppModule? = nil
    let background: Color
    let fill: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 14) {
                Group {
                    if let glyph {
                        TabGlyph(module: glyph, size: 20)
                    } else {
                        Image(systemName: systemImage).font(.system(size: 18, weight: .semibold))
                    }
                }
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(fill, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(count, format: .number)
                        .font(NXType.stat)
                        .tracking(-0.6)
                        .foregroundStyle(Color.nx.ink)
                        .contentTransition(.numericText())
                    Text(label)
                        .font(NXType.caption)
                        .foregroundStyle(Color.nx.ink2)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            .padding(NXSpace.cardPad)
            .frame(width: 104, alignment: .leading)
            .background(background, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(count) \(label)")
    }
}

/// Something waiting on the person, gathered from the module stores.
struct NeedsYouItem: Identifiable {
    enum Target: Hashable {
        case task(String)
        case ticket(String)
        case timeOff
    }

    let id: String
    let title: String
    let subtitle: String
    let cta: String
    let systemImage: String
    let background: Color
    let foreground: Color
    let target: Target
    /// Sort key: most pressing first.
    let rank: Int

    func open(_ router: AppRouter) {
        switch target {
        case .task(let id): router.open(TasksDestination.task(id))
        case .ticket(let id): router.open(TicketsDestination.ticket(id))
        case .timeOff: router.open(WorkdayDestination.timeOff)
        }
    }

    /// Overdue tasks, tickets waiting on my reply or my confirmation, and
    /// tasks due today, in that order.
    static func build(tasks: TasksStore, tickets: TicketsStore, workday: WorkdayStore) -> [NeedsYouItem] {
        let me = tasks.myEmail
        let today = TaskDay.today
        var out: [NeedsYouItem] = []

        for t in tasks.myTasks where t.isOpen && !t.dueOn.isEmpty && t.dueOn < today {
            out.append(NeedsYouItem(id: "task-\(t.id)", title: t.title,
                                    subtitle: "Overdue since \(TaskDay.label(for: t.dueOn))",
                                    cta: "Open", systemImage: "exclamationmark.triangle",
                                    background: Color.nx.redBg, foreground: Color.nx.redInk,
                                    target: .task(t.id), rank: 0))
        }
        let showTickets = AppFeatures.isVisible(.tickets)
        for k in tickets.tickets where showTickets && k.status == .resolved && k.requesterId == me {
            out.append(NeedsYouItem(id: "ticket-confirm-\(k.id)", title: k.subject,
                                    subtitle: "\(k.codeLabel) · resolved, confirm or reopen",
                                    cta: "Confirm", systemImage: "checkmark.circle",
                                    background: Color.nx.greenBg, foreground: Color.nx.greenInk,
                                    target: .ticket(k.id), rank: 1))
        }
        for k in tickets.tickets where showTickets && k.needsReply && !k.isClosed && k.assigneeId == me {
            out.append(NeedsYouItem(id: "ticket-reply-\(k.id)", title: k.subject,
                                    subtitle: "\(k.codeLabel) · \(TaskPeople.displayName(for: k.requesterId)) is waiting",
                                    cta: "Reply", systemImage: "bubble.left",
                                    background: Color.nx.orangeBg, foreground: Color.nx.orangeInk,
                                    target: .ticket(k.id), rank: 2))
        }
        for t in tasks.myTasks where t.isOpen && t.dueOn == today {
            let project = tasks.project(t.projectId)?.name
            out.append(NeedsYouItem(id: "task-today-\(t.id)", title: t.title,
                                    subtitle: project.map { "\($0) · due today" } ?? "Due today",
                                    cta: "Open", systemImage: "checkmark.square",
                                    background: Color.nx.blueBg, foreground: Color.nx.blueInk,
                                    target: .task(t.id), rank: 3))
        }
        return out.sorted { $0.rank < $1.rank }
    }
}

struct NeedsYouRow: View {
    let item: NeedsYouItem
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: item.systemImage)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(item.foreground)
                    .frame(width: 42, height: 42)
                    .background(item.background, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(NXType.body)
                        .foregroundStyle(Color.nx.ink)
                        .lineLimit(1)
                    Text(item.subtitle)
                        .font(NXType.meta)
                        .foregroundStyle(Color.nx.dim)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(item.cta)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.nx.brand)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(Color.nx.bg, in: Capsule())
            }
            .nxCard()
        }
        .buttonStyle(.plain)
    }
}

/// "See all": every Needs-you item.
struct NeedsYouListView: View {
    @Environment(AppRouter.self) private var router
    @Environment(WorkdayStore.self) private var workday
    @Environment(TasksStore.self) private var tasks
    @Environment(TicketsStore.self) private var tickets

    var body: some View {
        let items = NeedsYouItem.build(tasks: tasks, tickets: tickets, workday: workday)
        ScrollView {
            VStack(spacing: NXSpace.gap) {
                ForEach(items) { item in
                    NeedsYouRow(item: item) { item.open(router) }
                }
            }
            .padding(.horizontal, NXSpace.gutter)
            .padding(.vertical, 8)
        }
        .background(Color.nx.bg)
        .navigationTitle("Needs you")
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview {
    let services = AppServices.sample()
    HomeView()
        .environment(AppRouter())
        .environment(WorkdayStore(service: services.workday))
        .environment(TasksStore(service: services.tasks))
        .environment(TicketsStore(service: services.tickets))
}
