import SwiftUI

// The Tasks module's Home section (HomeView.jsx, homeWidgets.jsx and
// homeRules.js): four focus tiles, then cards - Tasks, Updates, Bookmarks
// and compact widgets - that the person can hide and reorder. The web keeps
// that layout in /task-prefs; here it is kept on the device.

// MARK: - Widgets

enum HomeWidget: String, CaseIterable, Identifiable {
    case tasks, updates, bookmarks, myDay, weekAhead, completed, atRisk, priority

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tasks: "Tasks"
        case .updates: "Updates"
        case .bookmarks: "Bookmarks"
        case .myDay: "My Day"
        case .weekAhead: "Week ahead"
        case .completed: "Completed this week"
        case .atRisk: "Projects at risk"
        case .priority: "By priority"
        }
    }

    var systemImage: String {
        switch self {
        case .tasks: "checkmark.square"
        case .updates: "waveform.path.ecg"
        case .bookmarks: "star"
        case .myDay: "sun.max"
        case .weekAhead: "calendar"
        case .completed: "checkmark.circle"
        case .atRisk: "exclamationmark.triangle"
        case .priority: "chevron.up.2"
        }
    }

    /// A stored order: known keys in their saved order, then any new widget.
    static func ordered(_ raw: String) -> [HomeWidget] {
        let saved = raw.split(separator: ",").compactMap { HomeWidget(rawValue: String($0)) }
        var seen = Set<HomeWidget>()
        let unique = saved.filter { seen.insert($0).inserted }
        return unique + allCases.filter { !seen.contains($0) }
    }

    static func hidden(_ raw: String) -> Set<HomeWidget> {
        Set(raw.split(separator: ",").compactMap { HomeWidget(rawValue: String($0)) })
    }
}

/// The Tasks card's tabs.
enum HomeTaskTab: String, CaseIterable, Identifiable {
    case upcoming, overdue, inProgress, completed
    var id: String { rawValue }
    var title: String {
        switch self {
        case .upcoming: "Upcoming"
        case .overdue: "Overdue"
        case .inProgress: "In progress"
        case .completed: "Completed"
        }
    }
}

// MARK: - Home

/// The module's front page.
struct TasksHomeView: View {
    @Environment(TasksStore.self) private var store
    @Binding var area: TasksArea
    @Binding var section: TasksSection

    @AppStorage("tasks.home.order") private var orderRaw = ""
    @AppStorage("tasks.home.hidden") private var hiddenRaw = ""
    @State private var tab: HomeTaskTab = .upcoming
    @State private var customizing = false

    var body: some View {
        let hidden = HomeWidget.hidden(hiddenRaw)
        let widgets = HomeWidget.ordered(orderRaw).filter { !hidden.contains($0) }
        let counts = TasksStore.tileCounts(store.myTasks)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: NXSpace.section) {
                    if store.isSample { SampleDataNotice() }

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        tile(counts.overdue, "Overdue", "exclamationmark.triangle.fill", Color.nx.red) {
                            pick(.overdue, proxy: proxy, else: .list)
                        }
                        tile(counts.today, "Due today", "sun.max.fill", Color.nx.orange) {
                            pick(.upcoming, proxy: proxy, else: .myDay)
                        }
                        tile(counts.week, "This week", "calendar", Color.nx.blueInk) {
                            pick(.upcoming, proxy: proxy, else: .calendar)
                        }
                        tile(counts.inProgress, "In progress", "circle.lefthalf.filled", Color.nx.greenInk) {
                            pick(.inProgress, proxy: proxy, else: .board)
                        }
                    }

                    ForEach(widgets) { widget in
                        card(widget).id(widget)
                    }

                    Button("Customize Home", systemImage: "slider.horizontal.3") { customizing = true }
                        .font(.system(size: 15, weight: .semibold))
                        .tint(Color.nx.brand)
                        .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, NXSpace.gutter)
                .padding(.bottom, 16)
            }
        }
        .overlay { if !store.hasLoaded { ProgressView() } }
        .refreshable {
            await store.load()
            await store.loadUpdates()
        }
        .task {
            // A visit reads the feed and stamps it seen (only when it shows).
            if !HomeWidget.hidden(hiddenRaw).contains(.updates) { await store.visitUpdates() }
        }
        .sheet(isPresented: $customizing) {
            HomeCustomizeSheet(orderRaw: $orderRaw, hiddenRaw: $hiddenRaw)
        }
    }

    @ViewBuilder
    private func card(_ widget: HomeWidget) -> some View {
        switch widget {
        case .tasks: HomeTasksCard(tab: $tab) { show(.list) }
        case .updates: TaskUpdatesCard()
        case .bookmarks: HomeBookmarksCard { area = .projects }
        case .myDay: HomeMyDayCard { show(.myDay) }
        case .weekAhead: HomeWeekAheadCard { day in
            store.calendarFocusDay = day
            show(.calendar)
        }
        case .completed: HomeCompletedCard()
        case .atRisk: HomeAtRiskCard()
        case .priority: HomePriorityCard { show(.list) }
        }
    }

    /// A tile picks the Tasks card's tab and scrolls to it (HomeView.jsx
    /// pickTile); with the card hidden it opens the matching view instead.
    private func pick(_ newTab: HomeTaskTab, proxy: ScrollViewProxy, else fallback: TasksSection) {
        guard !HomeWidget.hidden(hiddenRaw).contains(.tasks) else { return show(fallback) }
        withAnimation(.snappy) {
            tab = newTab
            proxy.scrollTo(HomeWidget.tasks, anchor: .top)
        }
    }

    private func show(_ view: TasksSection) {
        section = view
        area = .tasks
    }

    private func tile(_ n: Int, _ label: String, _ symbol: String, _ tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                IconChip(systemImage: symbol, tint: tint, size: 36, filled: true)
                Text(n, format: .number).font(NXType.stat).foregroundStyle(Color.nx.ink)
                Text(label).font(.system(size: 14, weight: .medium)).foregroundStyle(Color.nx.dim)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(NXSpace.cardPad)
            .nexusCard()
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Card pieces

/// Every Home card's one header: a soft icon chip, the title, then the
/// card's own trailing piece (a count, a way out).
struct HomeCardHeader<Trailing: View>: View {
    let title: String
    let systemImage: String
    var tint: Color = Color.nx.blueInk
    @ViewBuilder var trailing: Trailing

    init(title: String, systemImage: String, tint: Color = Color.nx.blueInk, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.systemImage = systemImage
        self.tint = tint
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 10) {
            IconChip(systemImage: systemImage, tint: tint, size: 28)
            Text(title)
                .font(NXType.heading)
                .foregroundStyle(Color.nx.ink)
                .lineLimit(1)
            Spacer(minLength: 6)
            trailing
        }
        .accessibilityElement(children: .contain)
    }
}

/// A plain link in a card header.
private struct HeaderLink: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(title, action: action)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Color.nx.brand)
            .buttonStyle(.plain)
    }
}

/// One task in a Home card: tick, title, project and due.
struct HomeTaskLine: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.openTask) private var openTask
    let task: TaskItem

    var body: some View {
        HStack(spacing: 10) {
            CompleteButton(task: task, size: 26) {
                Task { await store.toggleComplete(task) }
            }
            .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(task.title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(task.completed ? Color.nx.faint : Color.nx.ink)
                    .strikethrough(task.completed)
                    .lineLimit(1)
                let meta = [project, due].filter { !$0.isEmpty }.joined(separator: " · ")
                if !meta.isEmpty {
                    Text(meta)
                        .font(NXType.meta)
                        .foregroundStyle(dueColor)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if task.isOpen && (task.priority == .urgent || task.priority == .high) {
                Circle().fill(Color.nx.priority(task.priority)).frame(width: 8, height: 8)
                    .accessibilityLabel("\(task.priority.label) priority")
            }
        }
        .contentShape(.rect)
        .onTapGesture { openTask(task.id) }
        .accessibilityAction(named: "Open") { openTask(task.id) }
    }

    private var project: String {
        let pid = task.projectId.isEmpty ? (store.task(task.parentTaskId)?.projectId ?? "") : task.projectId
        return store.project(pid)?.name ?? ""
    }

    private var due: String {
        if task.completed {
            guard let d = NexusTime.timestamp(task.completedAt) else { return "" }
            return "Done \(TaskDay.label(for: TaskDay.string(from: d)))"
        }
        return task.dueOn.isEmpty ? "" : TaskDay.label(for: task.dueOn)
    }

    private var dueColor: Color {
        guard task.isOpen, !task.dueOn.isEmpty else { return Color.nx.faint }
        let today = TaskDay.today
        if task.dueOn < today { return Color.nx.red }
        if task.dueOn == today { return Color.nx.orange }
        return Color.nx.faint
    }
}

// MARK: - Tasks card

/// My tasks by tab, Upcoming grouped by when they're due; ~12 rows then
/// View all (My Tasks' List).
struct HomeTasksCard: View {
    @Environment(TasksStore.self) private var store
    @Binding var tab: HomeTaskTab
    let viewAll: () -> Void

    private static let cap = 12

    var body: some View {
        let mine = store.myTasks
        let today = TaskDay.today
        let open = mine.filter(\.isOpen)
        let overdue = open.filter { !$0.dueOn.isEmpty && String($0.dueOn.prefix(10)) < today }.sorted { TasksStore.byDueThenPriority($0, $1) }
        let inProgress = open.filter { $0.status == .inProgress }.sorted { TasksStore.byDueThenPriority($0, $1) }
        let weekAgo = TaskDay.adding(-6, to: today)
        let completed = mine
            .filter { t in t.completed && (NexusTime.timestamp(t.completedAt).map { TaskDay.string(from: $0) >= weekAgo } ?? false) }
            .sorted { $0.completedAt > $1.completedAt }
        let upcoming = TasksStore.upcomingGroups(mine)
        let groups: [TaskGroup] = switch tab {
        case .upcoming: upcoming
        case .overdue: [TaskGroup(id: "overdue", title: "", tasks: overdue)]
        case .inProgress: [TaskGroup(id: "inProgress", title: "", tasks: inProgress)]
        case .completed: [TaskGroup(id: "completed", title: "", tasks: completed)]
        }
        let total = groups.reduce(0) { $0 + $1.tasks.count }
        let capped = Self.capped(groups, to: Self.cap)
        let counts: [HomeTaskTab: Int] = [
            .upcoming: upcoming.reduce(0) { $0 + $1.tasks.count }, .overdue: overdue.count,
            .inProgress: inProgress.count, .completed: completed.count,
        ]

        VStack(alignment: .leading, spacing: 12) {
            HomeCardHeader(title: "Tasks", systemImage: "checkmark.square", tint: Color.nx.brand) {
                HeaderLink(title: "View all", action: viewAll)
            }

            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(HomeTaskTab.allCases) { t in
                        Button {
                            withAnimation(.snappy) { tab = t }
                        } label: {
                            HStack(spacing: 5) {
                                Text(t.title)
                                Text(counts[t] ?? 0, format: .number)
                                    .foregroundStyle(tab == t ? Color.nx.selectedInk.opacity(0.7) : Color.nx.faint)
                            }
                            .font(NXType.chip)
                            .foregroundStyle(tab == t ? Color.nx.selectedInk : Color.nx.ink)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(tab == t ? Color.nx.selected : Color.nx.cardRaised, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(tab == t ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.hidden)

            if total == 0 {
                Text(emptyText)
                    .font(.system(size: 14))
                    .foregroundStyle(Color.nx.faint)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(capped) { group in
                        if !group.title.isEmpty {
                            Text(group.title)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(group.id == "today" ? Color.nx.orangeInk : Color.nx.faint)
                                .padding(.top, 6)
                        }
                        ForEach(group.tasks) { HomeTaskLine(task: $0) }
                    }
                }
                if total > Self.cap {
                    Button("View all \(total)", action: viewAll)
                        .font(.system(size: 15, weight: .semibold))
                        .tint(Color.nx.brand)
                }
            }
        }
        .padding(NXSpace.cardPad)
        .nexusCard()
    }

    private var emptyText: String {
        switch tab {
        case .upcoming: "Nothing due in the next 30 days."
        case .overdue: "Nothing overdue. Nice."
        case .inProgress: "Nothing in progress."
        case .completed: "Nothing completed in the last 7 days."
        }
    }

    /// The first `cap` rows across groups, groups kept.
    static func capped(_ groups: [TaskGroup], to cap: Int) -> [TaskGroup] {
        var left = cap
        var out: [TaskGroup] = []
        for g in groups where left > 0 {
            let rows = Array(g.tasks.prefix(left))
            left -= rows.count
            out.append(TaskGroup(id: g.id, title: g.title, tasks: rows))
        }
        return out
    }
}

// MARK: - Bookmarks

/// Starred projects with their progress. Star a project from its header.
struct HomeBookmarksCard: View {
    @Environment(TasksStore.self) private var store
    let viewAll: () -> Void

    var body: some View {
        let projects = store.bookmarkedProjects
        VStack(alignment: .leading, spacing: 12) {
            HomeCardHeader(title: "Bookmarks", systemImage: "star.fill", tint: Color.nx.orangeInk) {
                HeaderLink(title: "All projects", action: viewAll)
            }
            if projects.isEmpty {
                Text("No bookmarks yet. Open a project and tap the star next to its status to pin it here.")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.nx.faint)
                    .padding(.vertical, 6)
            }
            ForEach(projects) { project in
                let tasks = store.tasks(inProject: project.id)
                let done = tasks.filter(\.completed).count
                NavigationLink(value: TaskRoute.project(project.id)) {
                    HStack(spacing: 12) {
                        IconChip(systemImage: "folder.fill", tint: project.tint, size: 32, filled: true)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(project.name)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Color.nx.ink)
                                    .lineLimit(1)
                                Spacer()
                                Text("\(done)/\(tasks.count)")
                                    .font(NXType.meta)
                                    .monospacedDigit()
                                    .foregroundStyle(Color.nx.faint)
                            }
                            ProgressBar(value: Double(done), total: Double(max(tasks.count, 1)), color: project.tint, height: 5)
                        }
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Color.nx.chevron)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Remove bookmark", systemImage: "star.slash") {
                        Task { await store.toggleBookmark(project.id) }
                    }
                }
            }
        }
        .padding(NXSpace.cardPad)
        .nexusCard()
    }
}

// MARK: - Compact widgets

/// Today's list: how much is done, and the way in.
struct HomeMyDayCard: View {
    @Environment(TasksStore.self) private var store
    let open: () -> Void

    var body: some View {
        let list = store.myDayList()
        VStack(alignment: .leading, spacing: 12) {
            HomeCardHeader(title: "My Day", systemImage: "sun.max.fill", tint: Color.nx.orangeInk)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(list.done.count, format: .number).font(NXType.stat).foregroundStyle(Color.nx.ink)
                Text(list.total == 0 ? "Nothing planned yet" : "of \(list.total) done today")
                    .font(.system(size: 15))
                    .foregroundStyle(Color.nx.dim)
            }
            if list.total > 0 {
                ProgressBar(value: Double(list.done.count), total: Double(list.total), color: Color.nx.orange)
            }
            Button("Open My Day", systemImage: "arrow.right", action: open)
                .font(.system(size: 15, weight: .semibold))
                .tint(Color.nx.brand)
        }
        .padding(NXSpace.cardPad)
        .nexusCard()
    }
}

/// Open tasks due each of the next 7 days; a day opens the Calendar on it.
struct HomeWeekAheadCard: View {
    @Environment(TasksStore.self) private var store
    let openDay: (String) -> Void

    private static let letters = ["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"]

    var body: some View {
        let today = TaskDay.today
        let open = store.myTasks.filter(\.isOpen)
        let days = (0..<7).map { i -> (String, Int) in
            let iso = TaskDay.adding(i, to: today)
            return (iso, open.filter { String($0.dueOn.prefix(10)) == iso }.count)
        }
        let peak = max(days.map(\.1).max() ?? 0, 1)
        let total = days.reduce(0) { $0 + $1.1 }
        VStack(alignment: .leading, spacing: 12) {
            HomeCardHeader(title: "Week ahead", systemImage: "calendar", tint: Color.nx.blueInk) {
                Text("\(total) due").font(NXType.meta).foregroundStyle(Color.nx.faint)
            }
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(days, id: \.0) { iso, n in
                    Button { openDay(iso) } label: {
                        VStack(spacing: 6) {
                            Text(n, format: .number)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(n > 0 ? Color.nx.ink : Color.nx.faint)
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(n > 0 ? Color.nx.blueInk.opacity(iso == today ? 1 : 0.55) : Color.nx.cardRaised)
                                .frame(height: 8 + 44 * CGFloat(n) / CGFloat(peak))
                            Text(letter(iso))
                                .font(.system(size: 12, weight: iso == today ? .bold : .medium))
                                .foregroundStyle(iso == today ? Color.nx.ink : Color.nx.faint)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(TaskDay.label(for: iso)): \(n) due")
                }
            }
        }
        .padding(NXSpace.cardPad)
        .nexusCard()
    }

    private func letter(_ iso: String) -> String {
        guard let d = TaskDay.date(from: iso) else { return "" }
        return Self.letters[(Calendar.current.component(.weekday, from: d) - 1) % 7]
    }
}

/// What I finished each of the last 7 days, against the 7 before.
struct HomeCompletedCard: View {
    @Environment(TasksStore.self) private var store

    var body: some View {
        let today = TaskDay.today
        let doneDays = store.myTasks.filter(\.completed).compactMap { t in
            NexusTime.timestamp(t.completedAt).map { TaskDay.string(from: $0) }
        }
        let days = (0..<7).reversed().map { i -> (String, Int) in
            let iso = TaskDay.adding(-i, to: today)
            return (iso, doneDays.filter { $0 == iso }.count)
        }
        let total = days.reduce(0) { $0 + $1.1 }
        let from = TaskDay.adding(-13, to: today), to = TaskDay.adding(-7, to: today)
        let lastWeek = doneDays.filter { $0 >= from && $0 <= to }.count
        let peak = max(days.map(\.1).max() ?? 0, 1)
        VStack(alignment: .leading, spacing: 12) {
            HomeCardHeader(title: "Completed this week", systemImage: "checkmark.circle.fill", tint: Color.nx.greenInk)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(total, format: .number).font(NXType.stat).foregroundStyle(Color.nx.ink)
                Text(Self.versus(total, lastWeek))
                    .font(.system(size: 14))
                    .foregroundStyle(total >= lastWeek ? Color.nx.greenInk : Color.nx.dim)
            }
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(days, id: \.0) { iso, n in
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(n > 0 ? Color.nx.greenInk : Color.nx.cardRaised)
                        .frame(height: 6 + 30 * CGFloat(n) / CGFloat(peak))
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel("\(TaskDay.label(for: iso)): \(n) completed")
                }
            }
        }
        .padding(NXSpace.cardPad)
        .nexusCard()
    }

    /// homeRules.js versusLastWeek.
    static func versus(_ total: Int, _ lastWeek: Int) -> String {
        if total == lastWeek { return "Same as last week" }
        return "\(abs(total - lastWeek)) \(total > lastWeek ? "more" : "fewer") than last week"
    }
}

/// Active projects whose status says At risk or Off track, worst first.
struct HomeAtRiskCard: View {
    @Environment(TasksStore.self) private var store

    var body: some View {
        let today = TaskDay.today
        let risky = store.activeProjects
            .filter { $0.status == .atRisk || $0.status == .offTrack }
            .sorted { ($0.status == .offTrack ? 0 : 1, $0.name) < ($1.status == .offTrack ? 0 : 1, $1.name) }
        VStack(alignment: .leading, spacing: 12) {
            HomeCardHeader(title: "Projects at risk", systemImage: "exclamationmark.triangle.fill", tint: Color.nx.redInk) {
                if !risky.isEmpty {
                    Text(risky.count, format: .number).font(NXType.meta).foregroundStyle(Color.nx.faint)
                }
            }
            if risky.isEmpty {
                Text("No project is at risk or off track.")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.nx.faint)
            }
            ForEach(risky.prefix(5)) { project in
                let overdue = store.tasks(inProject: project.id)
                    .filter { $0.isOpen && !$0.dueOn.isEmpty && String($0.dueOn.prefix(10)) < today }.count
                NavigationLink(value: TaskRoute.project(project.id)) {
                    HStack(spacing: 10) {
                        Circle().fill(project.tint).frame(width: 10, height: 10)
                        Text(project.name)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Color.nx.ink)
                            .lineLimit(1)
                        Spacer()
                        if overdue > 0 {
                            Text("\(overdue) overdue").font(NXType.meta).foregroundStyle(Color.nx.red)
                        }
                        DotStatus(text: project.status.label, color: project.status.color, font: NXType.caption)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(NXSpace.cardPad)
        .nexusCard()
    }
}

/// My open tasks by priority.
struct HomePriorityCard: View {
    @Environment(TasksStore.self) private var store
    let open: () -> Void

    var body: some View {
        let mine = store.myTasks.filter(\.isOpen)
        let counts = TaskPriority.allCases.map { p in (p, mine.filter { $0.priority == p }.count) }
        let peak = max(counts.map(\.1).max() ?? 0, 1)
        Button(action: open) {
            VStack(alignment: .leading, spacing: 12) {
                HomeCardHeader(title: "By priority", systemImage: "chevron.up.2", tint: Color.nx.orangeInk) {
                    Text("\(mine.count) open").font(NXType.meta).foregroundStyle(Color.nx.faint)
                }
                ForEach(counts, id: \.0) { p, n in
                    HStack(spacing: 10) {
                        Text(p.label)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Color.nx.ink)
                            .frame(width: 64, alignment: .leading)
                        GeometryReader { geo in
                            Capsule()
                                .fill(n > 0 ? barColor(p) : Color.nx.cardRaised)
                                .frame(width: max(6, geo.size.width * CGFloat(n) / CGFloat(peak)))
                        }
                        .frame(height: 8)
                        Text(n, format: .number)
                            .font(.system(size: 14, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(Color.nx.dim)
                            .frame(width: 28, alignment: .trailing)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(p.label): \(n) open")
                }
            }
            .padding(NXSpace.cardPad)
            .nexusCard()
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func barColor(_ p: TaskPriority) -> Color {
        switch p {
        case .urgent: Color.nx.red
        case .high: Color.nx.orange
        case .medium: Color.nx.blueInk
        case .low: Color.nx.gray4
        }
    }
}

// MARK: - Customize

/// Show, hide and reorder Home's cards, kept on this device.
struct HomeCustomizeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var orderRaw: String
    @Binding var hiddenRaw: String

    var body: some View {
        let order = HomeWidget.ordered(orderRaw)
        let hidden = HomeWidget.hidden(hiddenRaw)
        NavigationStack {
            List {
                Section {
                    ForEach(order) { widget in
                        Toggle(isOn: Binding(
                            get: { !hidden.contains(widget) },
                            set: { show in
                                var next = hidden
                                if show { next.remove(widget) } else { next.insert(widget) }
                                hiddenRaw = HomeWidget.allCases.filter(next.contains).map(\.rawValue).joined(separator: ",")
                            }
                        )) {
                            Label(widget.title, systemImage: widget.systemImage)
                        }
                    }
                    .onMove { from, to in
                        var next = order
                        next.move(fromOffsets: from, toOffset: to)
                        orderRaw = next.map(\.rawValue).joined(separator: ",")
                    }
                } footer: {
                    Text("Drag to reorder. Hidden cards stay hidden on this device only.")
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Customize Home")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Reset") {
                        orderRaw = ""
                        hiddenRaw = ""
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
