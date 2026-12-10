import SwiftUI
import QuickLook

// The Tasks module's other screens: the Calendar, Dashboard, Files and Time
// views of My Tasks, and the Portfolios and Teams sections. Phone-sized
// versions of views/more.jsx, TimeSheetView.jsx, PortfoliosView.jsx and
// TeamsView.jsx. The Home section (TasksHomeView) is in TasksHome.swift.

// MARK: - Calendar

/// A month of tasks by due date (views/extras.jsx CalendarView). Tap a day
/// for its list; drag a task from the list onto another day to move it, or
/// onto Unscheduled to clear its date. Undated tasks wait in the Unscheduled
/// sheet, each with a Schedule date (UnscheduledPane.jsx's phone form).
struct TaskCalendarView: View {
    @Environment(TasksStore.self) private var store
    /// The tasks to place (filtering already applied).
    let tasks: [TaskItem]
    @Binding var draft: TaskDraft?
    /// New tasks made here land in this project.
    var projectId = ""
    @State private var month = Calendar.current.dateInterval(of: .month, for: .now)?.start ?? .now
    @State private var selected = TaskDay.today
    @State private var showingUnscheduled = false
    @State private var dropDay: String?
    @AppStorage("nx.tasks.calendarMode") private var mode: CalendarMode = .month

    private let calendar = Calendar.current

    /// Month grid, or the selected day's week as seven rows (views/extras.jsx week mode).
    enum CalendarMode: String, CaseIterable, Identifiable {
        case month, week
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    /// The seven days of the selected day's week, from the first weekday.
    private var weekDays: [String] {
        guard let date = TaskDay.date(from: selected),
              let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start else { return [] }
        let first = TaskDay.string(from: start)
        return (0..<7).map { TaskDay.adding($0, to: first) }
    }

    /// "November 2026", or "Nov 15 – 21" in week mode.
    private var periodTitle: String {
        if mode == .month { return month.formatted(.dateTime.month(.wide).year()) }
        guard let first = weekDays.first, let last = weekDays.last, let a = TaskDay.date(from: first), let b = TaskDay.date(from: last) else { return "" }
        return (a..<b.addingTimeInterval(1)).formatted(.interval.month(.abbreviated).day())
    }

    /// One day of the week: its tasks, a drop target for the whole row.
    private func weekDay(_ day: String, tasks: [TaskItem]) -> some View {
        let today = day == TaskDay.today
        let targeted = dropDay == day
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(TaskDay.date(from: day)?.formatted(.dateTime.weekday(.abbreviated).day()) ?? day)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(today ? Color.nx.brand : (day < TaskDay.today ? Color.nx.dim : Color.nx.ink))
                if today {
                    Text("Today").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.nx.brand)
                }
                Text(tasks.count, format: .number).font(.system(size: 14, weight: .medium)).foregroundStyle(Color.nx.faint)
                Spacer()
                Button("Add task on \(TaskDay.label(for: day))", systemImage: "plus") {
                    draft = TaskDraft(projectId: projectId, dueOn: day)
                }
                .labelStyle(.iconOnly)
                .font(.system(size: 15, weight: .semibold))
                .tint(Color.nx.brand)
                .buttonStyle(.borderless)
            }
            if tasks.isEmpty {
                Text("Nothing due")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.nx.faint)
            }
            ForEach(tasks) { task in
                TaskRow(task: task, dragToken: CalendarDrag.token(task.id))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(targeted ? Color.nx.brand.opacity(0.12) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .stroke(targeted ? Color.nx.brand : Color.nx.line, lineWidth: targeted ? 2 : 1))
        .contentShape(.rect)
        .dropDestination(for: String.self) { tokens, _ in
            let ids = tokens.compactMap(CalendarDrag.taskId)
            for id in ids { if let task = store.task(id) { Task { await store.moveToDay(task, day) } } }
            if !ids.isEmpty { selected = day }
            return !ids.isEmpty
        } isTargeted: { dropDay = $0 ? day : (dropDay == day ? nil : dropDay) }
    }

    var body: some View {
        let byDay = Dictionary(grouping: tasks.filter { !$0.dueOn.isEmpty }, by: { String($0.dueOn.prefix(10)) })
        let dayTasks = (byDay[selected] ?? []).sorted { TasksStore.byDueThenPriority($0, $1) }
        let unscheduled = UnscheduledSheet.list(tasks)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(spacing: 12) {
                    Picker("Calendar", selection: $mode) {
                        ForEach(CalendarMode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    HStack {
                        Text(periodTitle)
                            .font(NXType.heading)
                            .foregroundStyle(Color.nx.ink)
                        Spacer()
                        Button(mode == .month ? "Previous month" : "Previous week", systemImage: "chevron.left") { step(-1) }
                        Button("Today") {
                            month = calendar.dateInterval(of: .month, for: .now)?.start ?? .now
                            selected = TaskDay.today
                        }
                        .font(.system(size: 15, weight: .semibold))
                        Button(mode == .month ? "Next month" : "Next week", systemImage: "chevron.right") { step(1) }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .tint(Color.nx.brand)

                    if mode == .month {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 6) {
                            ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                                Text(symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.nx.faint)
                            }
                            ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                                if let day {
                                    dayCell(day, count: byDay[day]?.count ?? 0)
                                } else {
                                    Color.clear.frame(height: 44)
                                }
                            }
                        }
                    }

                    unscheduledButton(count: unscheduled.count)
                }
                .padding(NXSpace.cardPad)
                .nexusCard()

                if mode == .week {
                    Text("Hold a task and drag it onto another day to move it.")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.nx.faint)
                    ForEach(weekDays, id: \.self) { day in
                        weekDay(day, tasks: (byDay[day] ?? []).sorted { TasksStore.byDueThenPriority($0, $1) })
                    }
                } else {
                    HStack {
                        Text(TaskDay.label(for: selected)).font(NXType.title).tracking(-0.4).foregroundStyle(Color.nx.ink)
                        Spacer()
                        Button("Add task", systemImage: "plus") { draft = TaskDraft(projectId: projectId, dueOn: selected) }
                            .font(.system(size: 15, weight: .semibold))
                            .tint(Color.nx.brand)
                    }
                    if dayTasks.isEmpty {
                        Text("Nothing due.")
                            .font(.system(size: 15))
                            .foregroundStyle(Color.nx.dim)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 20)
                            .nexusCard()
                    } else {
                        Text("Hold a task and drag it onto another day to move it.")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.nx.faint)
                    }
                    ForEach(dayTasks) { task in
                        TaskRow(task: task, dragToken: CalendarDrag.token(task.id))
                    }
                }
            }
            .padding(.horizontal, NXSpace.gutter)
            .padding(.bottom, 16)
        }
        .refreshable { await store.load() }
        .onAppear(perform: takeFocusDay)
        .onChange(of: store.calendarFocusDay) { takeFocusDay() }
        .sheet(isPresented: $showingUnscheduled) {
            UnscheduledSheet(tasks: tasks)
                .environment(store)
        }
    }

    /// Opens on the day Home's Week ahead asked for, once.
    private func takeFocusDay() {
        guard let day = store.calendarFocusDay, let date = TaskDay.date(from: day) else { return }
        store.calendarFocusDay = nil
        selected = day
        month = calendar.dateInterval(of: .month, for: date)?.start ?? month
    }

    private func unscheduledButton(count: Int) -> some View {
        let targeted = dropDay == "unscheduled"
        return Button {
            showingUnscheduled = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "tray")
                Text("Unscheduled")
                Text(count, format: .number).foregroundStyle(Color.nx.dim)
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.nx.chevron)
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Color.nx.ink)
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(targeted ? Color.nx.brand.opacity(0.15) : Color.nx.cardRaised,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .dropDestination(for: String.self) { tokens, _ in
            let ids = tokens.compactMap(CalendarDrag.taskId)
            for id in ids { if let task = store.task(id) { Task { await store.unschedule(task) } } }
            return !ids.isEmpty
        } isTargeted: { dropDay = $0 ? "unscheduled" : (dropDay == "unscheduled" ? nil : dropDay) }
        .accessibilityHint("Shows tasks with no due date. Drop a task here to clear its date.")
    }

    private var weekdaySymbols: [String] {
        let symbols = calendar.veryShortWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }

    /// The month's days as `YYYY-MM-DD`, padded with blanks to start on the
    /// first weekday.
    private var days: [String?] {
        guard let range = calendar.range(of: .day, in: .month, for: month) else { return [] }
        let lead = (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
        let start = TaskDay.string(from: month)
        return Array(repeating: nil, count: lead) + range.map { TaskDay.adding($0 - 1, to: start) }
    }

    /// A month, or a week in week mode (the month follows the week along).
    private func step(_ n: Int) {
        if mode == .week {
            selected = TaskDay.adding(7 * n, to: selected)
            if let d = TaskDay.date(from: selected) { month = calendar.dateInterval(of: .month, for: d)?.start ?? month }
        } else if let next = calendar.date(byAdding: .month, value: n, to: month) {
            month = next
        }
    }

    private func dayCell(_ day: String, count: Int) -> some View {
        let on = day == selected
        let today = day == TaskDay.today
        let targeted = dropDay == day
        return Button {
            selected = day
        } label: {
            VStack(spacing: 3) {
                Text(String(Int(day.suffix(2)) ?? 0))
                    .font(.system(size: 16, weight: today || on ? .bold : .regular))
                    .foregroundStyle(on ? Color.white : today ? Color.nx.brand : Color.nx.ink)
                    .frame(width: 34, height: 34)
                    .background(on ? Color.nx.brand : targeted ? Color.nx.brand.opacity(0.2) : .clear, in: Circle())
                Circle()
                    .fill(count > 0 ? (day < TaskDay.today ? Color.nx.red : Color.nx.orange) : .clear)
                    .frame(width: 5, height: 5)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .dropDestination(for: String.self) { tokens, _ in
            let ids = tokens.compactMap(CalendarDrag.taskId)
            for id in ids { if let task = store.task(id) { Task { await store.moveToDay(task, day) } } }
            if !ids.isEmpty { selected = day }
            return !ids.isEmpty
        } isTargeted: { dropDay = $0 ? day : (dropDay == day ? nil : dropDay) }
        .accessibilityLabel("\(TaskDay.label(for: day)), \(count) due")
    }
}

/// What a dragged calendar task carries.
nonisolated enum CalendarDrag {
    static func token(_ taskId: String) -> String { "nexus-task:\(taskId)" }
    static func taskId(_ token: String) -> String? {
        token.hasPrefix("nexus-task:") ? String(token.dropFirst("nexus-task:".count)) : nil
    }
}

/// Open tasks with no due date, most urgent first, each with a Schedule
/// date (no past days), as the web's Unscheduled pane on a phone.
struct UnscheduledSheet: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let tasks: [TaskItem]
    @State private var search = ""

    /// calendarMove.js order: priority, then newest, then title; at most 200.
    static func list(_ tasks: [TaskItem]) -> [TaskItem] {
        Array(tasks.filter { $0.isOpen && $0.dueOn.isEmpty }.sorted { a, b in
            if a.priority.rank != b.priority.rank { return a.priority.rank < b.priority.rank }
            if a.createdAt != b.createdAt { return a.createdAt > b.createdAt }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }.prefix(200))
    }

    var body: some View {
        let rows = Self.list(tasks.compactMap { store.task($0.id) })
            .filter { search.isEmpty || $0.title.localizedStandardContains(search) }
        NavigationStack {
            List {
                if rows.isEmpty {
                    ContentUnavailableView(search.isEmpty ? "Everything has a date" : "No matches",
                                           systemImage: search.isEmpty ? "calendar.badge.checkmark" : "magnifyingglass")
                }
                ForEach(rows) { task in
                    HStack(spacing: 12) {
                        Circle().fill(task.priority.color).frame(width: 8, height: 8)
                        Text(task.title.isEmpty ? "Untitled task" : task.title)
                            .font(.system(size: 16))
                            .lineLimit(2)
                        Spacer()
                        DatePicker("Schedule", selection: Binding(
                            get: { .now },
                            set: { date in Task { await store.moveToDay(task, TaskDay.string(from: date)) } }
                        ), in: Calendar.current.startOfDay(for: .now)..., displayedComponents: .date)
                        .labelsHidden()
                        .accessibilityLabel("Schedule \(task.title)")
                    }
                }
            }
            .searchable(text: $search, prompt: "Search unscheduled")
            .navigationTitle("Unscheduled")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        // Opaque, so the floating + behind the sheet doesn't show through.
        .presentationBackground(Color.nx.bg)
    }
}

// MARK: - Dashboard

/// My tasks counted: totals, then by status, priority and project.
struct TaskDashboardView: View {
    @Environment(TasksStore.self) private var store
    /// The tasks to count; my tasks when nil.
    var scope: [TaskItem]?
    /// Hides the by-project card (a project's own dashboard).
    var showProjects = true

    var body: some View {
        let mine = scope ?? store.myTasks
        let open = mine.filter(\.isOpen)
        let done = mine.filter(\.completed).count
        let overdue = open.filter { !$0.dueOn.isEmpty && $0.dueOn < TaskDay.today }.count
        ScrollView {
            VStack(alignment: .leading, spacing: NXSpace.section) {
                HStack(spacing: 12) {
                    stat(open.count, "Open", Color.nx.blueInk)
                    stat(done, "Done", Color.nx.greenInk)
                    stat(overdue, "Overdue", Color.nx.red)
                }

                breakdown("By status", rows: TaskStatus.pickable.map { status in
                    (status.label, mine.filter { $0.status == status }.count, status.color)
                }, total: mine.count)

                breakdown("By priority", rows: TaskPriority.allCases.map { priority in
                    (priority.label, open.filter { $0.priority == priority }.count, priority.color)
                }, total: open.count)

                let projectRows = store.activeProjects.compactMap { project -> (String, Int, Color)? in
                    let n = open.filter { $0.projectId == project.id }.count
                    return n > 0 ? (project.name, n, project.tint) : nil
                }
                if showProjects, !projectRows.isEmpty {
                    breakdown("Open by project", rows: projectRows, total: open.count)
                }
            }
            .padding(.horizontal, NXSpace.gutter)
            .padding(.bottom, 16)
        }
        .overlay { if !store.hasLoaded { ProgressView() } }
        .refreshable { await store.load() }
    }

    private func stat(_ n: Int, _ label: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(n, format: .number).font(NXType.stat).foregroundStyle(tint)
            Text(label).font(.system(size: 14, weight: .medium)).foregroundStyle(Color.nx.dim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(NXSpace.cardPad)
        .nexusCard()
    }

    private func breakdown(_ title: String, rows: [(String, Int, Color)], total: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(NXType.heading).foregroundStyle(Color.nx.ink)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(row.0).font(.system(size: 15)).foregroundStyle(Color.nx.ink).lineLimit(1)
                        Spacer()
                        Text(row.1, format: .number).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.nx.dim)
                    }
                    ProgressBar(value: Double(row.1), total: Double(max(total, 1)), color: row.2)
                }
            }
        }
        .padding(NXSpace.cardPad)
        .nexusCard()
    }
}

// MARK: - Files

/// Every attachment on my tasks, newest first (views/more.jsx FilesView).
struct TaskFilesView: View {
    @Environment(TasksStore.self) private var store
    /// Whose attachments; my tasks when nil.
    var scope: [TaskItem]?
    @Environment(\.openTask) private var openTask
    @Environment(\.openURL) private var openURL
    @State private var files: [TaskAttachment]?
    @State private var search = ""
    @State private var previewURL: URL?

    private var visible: [TaskAttachment] {
        guard let files else { return [] }
        guard !search.isEmpty else { return files }
        return files.filter { file in
            file.name.localizedStandardContains(search) || (store.task(file.taskId)?.title.localizedStandardContains(search) ?? false)
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                SearchField(text: $search, prompt: "Search files or tasks")
                if files == nil {
                    ProgressView().padding(40)
                } else if visible.isEmpty {
                    EmptyStateView(systemImage: "paperclip", tint: Color.nx.modFiles,
                                   headline: search.isEmpty ? "No attachments yet" : "No files match",
                                   message: search.isEmpty ? "Files attached to any of your tasks show up here." : "Try another name.")
                        .frame(maxWidth: .infinity)
                        .nexusCard()
                }
                ForEach(visible) { row($0) }
            }
            .padding(.horizontal, NXSpace.gutter)
            .padding(.bottom, 16)
        }
        .task(id: (scope ?? store.myTasks).map(\.attachmentIds)) { await load() }
        .quickLookPreview($previewURL)
        .refreshable { await load() }
    }

    private func load() async {
        let withFiles = (scope ?? store.myTasks).filter { !$0.attachmentIds.isEmpty }
        let service = store.service
        let all = await withTaskGroup(of: [TaskAttachment].self) { group in
            for task in withFiles {
                group.addTask { (try? await service.fetchAttachments(taskId: task.id)) ?? [] }
            }
            return await group.reduce(into: []) { $0 += $1 }
        }
        files = all.sorted { $0.addedAt > $1.addedAt }
    }

    private func row(_ file: TaskAttachment) -> some View {
        Button {
            Task {
                // Links open in the browser; files preview here.
                if file.isLink, let url = URL(string: file.url) {
                    openURL(url)
                } else if let local = await AttachmentCache.localFile(for: file) {
                    previewURL = local
                } else {
                    openTask(file.taskId)
                }
            }
        } label: {
            HStack(spacing: 14) {
                IconChip(systemImage: file.systemImage, tint: file.tint, size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(file.name).font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.nx.ink).lineLimit(1)
                    Text([store.task(file.taskId)?.title ?? "", file.size].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 14))
                        .foregroundStyle(Color.nx.dim)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: file.isLink ? "arrow.up.right" : "eye")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.nx.chevron)
            }
            .padding(NXSpace.cardPad)
            .nexusCard()
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Time

/// My time entries a week at a time (TimeSheetView.jsx): effort on tasks,
/// not clock punches.
struct TaskTimeView: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.openTask) private var openTask
    @State private var weekStart = TaskTimeView.startOfWeek(TaskDay.today)
    @State private var entries: [TaskTimeEntry]?

    var body: some View {
        let weekEnd = TaskDay.adding(6, to: weekStart)
        let total = (entries ?? []).reduce(0) { $0 + $1.minutes }
        let byDay = Dictionary(grouping: entries ?? [], by: \.day)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                HStack {
                    Button("Previous week", systemImage: "chevron.left") { weekStart = TaskDay.adding(-7, to: weekStart) }
                    Spacer()
                    VStack(spacing: 2) {
                        Text("\(TaskDay.label(for: weekStart)) – \(TaskDay.label(for: weekEnd))")
                            .font(NXType.heading)
                            .foregroundStyle(Color.nx.ink)
                        Text("\(NexusTime.duration(minutes: total)) logged")
                            .font(.system(size: 14))
                            .foregroundStyle(Color.nx.dim)
                    }
                    Spacer()
                    Button("Next week", systemImage: "chevron.right") { weekStart = TaskDay.adding(7, to: weekStart) }
                        .disabled(weekEnd >= TaskDay.today)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .tint(Color.nx.brand)
                .padding(NXSpace.cardPad)
                .nexusCard()

                if entries == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                } else if entries?.isEmpty == true {
                    EmptyStateView(systemImage: "clock", tint: Color.nx.modWorkday, headline: "No time logged",
                                   message: "Time you track on tasks this week shows up here.")
                        .frame(maxWidth: .infinity)
                        .nexusCard()
                }
                ForEach(byDay.keys.sorted(by: >), id: \.self) { day in
                    let rows = byDay[day] ?? []
                    HStack {
                        Text(TaskDay.label(for: day)).font(NXType.heading).foregroundStyle(Color.nx.ink)
                        Spacer()
                        Text(NexusTime.duration(minutes: rows.reduce(0) { $0 + $1.minutes }))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.nx.dim)
                    }
                    .padding(.top, 6)
                    ForEach(rows) { row($0) }
                }
            }
            .padding(.horizontal, NXSpace.gutter)
            .padding(.bottom, 16)
        }
        .task(id: weekStart) { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        entries = nil
        entries = (try? await store.service.fetchMyTime(from: weekStart, to: TaskDay.adding(6, to: weekStart))) ?? []
    }

    private func row(_ entry: TaskTimeEntry) -> some View {
        Button {
            openTask(entry.taskId)
        } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.taskTitle.isEmpty ? "Task" : entry.taskTitle)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.nx.ink)
                        .lineLimit(1)
                    if !entry.note.isEmpty || entry.billable {
                        Text([entry.note, entry.billable ? "Billable" : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.system(size: 14))
                            .foregroundStyle(Color.nx.dim)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Text(NexusTime.duration(minutes: entry.minutes))
                    .font(.system(size: 16, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color.nx.ink)
            }
            .padding(NXSpace.cardPad)
            .nexusCard()
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    static func startOfWeek(_ day: String) -> String {
        guard let date = TaskDay.date(from: day),
              let start = Calendar.current.dateInterval(of: .weekOfYear, for: date)?.start else { return day }
        return TaskDay.string(from: start)
    }
}

// MARK: - Portfolios

struct PortfoliosView: View {
    @Environment(TasksStore.self) private var store

    var body: some View {
        let top = store.portfolios.filter { !$0.archived && $0.parentId.isEmpty }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        ScrollView {
            LazyVStack(spacing: 12) {
                if store.isSample { SampleDataNotice() }
                if store.hasLoaded && top.isEmpty {
                    EmptyStateView(systemImage: "briefcase", tint: Color.nx.modWorkflows, headline: "No portfolios yet",
                                   message: "Tap + to group projects into a portfolio.")
                        .frame(maxWidth: .infinity)
                        .nexusCard()
                }
                ForEach(top) { PortfolioLink(portfolio: $0) }
            }
            .padding(.horizontal, NXSpace.gutter)
            .padding(.bottom, 16)
        }
        .overlay { if !store.hasLoaded { ProgressView() } }
        .refreshable { await store.load() }
    }
}

/// A portfolio card: name, project count and progress across its projects.
struct PortfolioLink: View {
    @Environment(TasksStore.self) private var store
    let portfolio: TaskPortfolio

    var body: some View {
        let tasks = portfolio.projectIds.flatMap { store.tasks(inProject: $0) }
        let done = tasks.filter(\.completed).count
        NavigationLink(value: TaskRoute.portfolio(portfolio.id)) {
            HStack(spacing: 14) {
                IconChip(systemImage: "briefcase.fill", tint: portfolio.tint, size: 52, filled: true)
                VStack(alignment: .leading, spacing: 8) {
                    Text(portfolio.name)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.nx.ink)
                        .lineLimit(1)
                    ProgressBar(value: Double(done), total: Double(max(tasks.count, 1)), color: portfolio.tint)
                    Text("\(portfolio.projectIds.count) project\(portfolio.projectIds.count == 1 ? "" : "s") · \(done) of \(tasks.count) tasks done")
                        .font(.system(size: 15))
                        .foregroundStyle(Color.nx.dim)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.nx.chevron)
            }
            .padding(NXSpace.cardPad)
            .nexusCard()
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// A portfolio's projects, and any portfolios nested in it.
struct PortfolioDetailView: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let portfolioId: String
    @State private var editing: TaskPortfolio?
    @State private var nesting = false
    @State private var confirmingDelete = false

    var body: some View {
        let portfolio = store.portfolios.first { $0.id == portfolioId }
        let children = store.portfolios.filter { $0.parentId == portfolioId && !$0.archived }
        let projects = (portfolio?.projectIds ?? []).compactMap { store.project($0) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if let description = portfolio?.description, !description.isEmpty {
                    Text(description).font(.system(size: 15)).foregroundStyle(Color.nx.dim)
                }
                if !children.isEmpty {
                    Text("Portfolios").font(NXType.heading).foregroundStyle(Color.nx.ink)
                    ForEach(children) { PortfolioLink(portfolio: $0) }
                }
                Text("Projects").font(NXType.heading).foregroundStyle(Color.nx.ink).padding(.top, children.isEmpty ? 0 : 8)
                if projects.isEmpty {
                    Text("No projects in this portfolio yet.")
                        .font(.system(size: 15))
                        .foregroundStyle(Color.nx.dim)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                        .nexusCard()
                }
                ForEach(projects) { project in
                    NavigationLink(value: TaskRoute.project(project.id)) {
                        ProjectRow(project: project, tasks: store.tasks(inProject: project.id))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, NXSpace.gutter)
            .padding(.bottom, 16)
        }
        .background(Color.nx.bg)
        .navigationTitle(portfolio?.name ?? "Portfolio")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let portfolio {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Edit portfolio", systemImage: "pencil") { editing = portfolio }
                        Button("New portfolio inside", systemImage: "plus") { nesting = true }
                        Button(portfolio.archived ? "Unarchive" : "Archive", systemImage: "archivebox") {
                            Task { await store.updatePortfolio(portfolio.id, PortfolioBody(archived: !portfolio.archived)) }
                        }
                        Button("Delete portfolio", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                    } label: {
                        Label("Portfolio options", systemImage: "ellipsis")
                    }
                }
            }
        }
        .sheet(item: $editing) { PortfolioEditorSheet(portfolio: $0).environment(store) }
        .sheet(isPresented: $nesting) { PortfolioEditorSheet(portfolio: nil, parentId: portfolioId).environment(store) }
        .confirmationDialog("Delete \(portfolio?.name ?? "portfolio")?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete portfolio", role: .destructive) {
                Task {
                    await store.deletePortfolio(portfolioId)
                    dismiss()
                }
            }
        } message: {
            Text("Its projects stay; they just leave the portfolio.")
        }
    }
}

// MARK: - Teams

struct TeamsView: View {
    @Environment(TasksStore.self) private var store

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                if store.isSample { SampleDataNotice() }
                if store.hasLoaded && store.teams.isEmpty {
                    EmptyStateView(systemImage: "person.3", tint: Color.nx.modPeople, headline: "No teams yet",
                                   message: "Tap + to make a team, or ask to join one.")
                        .frame(maxWidth: .infinity)
                        .nexusCard()
                }
                ForEach(store.teams.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { team in
                    NavigationLink(value: TaskRoute.team(team.id)) {
                        HStack(spacing: 14) {
                            IconChip(systemImage: "person.3.fill", tint: Color(cssHex: team.color) ?? Color.nx.modPeople, size: 52, filled: true)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 8) {
                                    Text(team.name)
                                        .font(.system(size: 17, weight: .semibold))
                                        .foregroundStyle(Color.nx.ink)
                                        .lineLimit(1)
                                    TeamApprovalChip(team: team)
                                }
                                Text("\(team.memberIds.count) member\(team.memberIds.count == 1 ? "" : "s") · \(team.projectIds.count) project\(team.projectIds.count == 1 ? "" : "s")")
                                    .font(.system(size: 15))
                                    .foregroundStyle(Color.nx.dim)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(Color.nx.chevron)
                        }
                        .padding(NXSpace.cardPad)
                        .nexusCard()
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, NXSpace.gutter)
            .padding(.bottom, 16)
        }
        .overlay { if !store.hasLoaded { ProgressView() } }
        .refreshable { await store.load() }
    }
}

/// A team's projects and members.
struct TeamDetailView: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let teamId: String
    @State private var editing: TaskTeam?
    @State private var confirmingDelete = false

    var body: some View {
        let team = store.team(teamId)
        let projects = (team?.projectIds ?? []).compactMap { store.project($0) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if let team, team.approval != .approved { TeamApprovalCard(team: team) }
                Text("Projects").font(NXType.heading).foregroundStyle(Color.nx.ink)
                if projects.isEmpty {
                    Text("No projects yet.")
                        .font(.system(size: 15))
                        .foregroundStyle(Color.nx.dim)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                        .nexusCard()
                }
                ForEach(projects) { project in
                    NavigationLink(value: TaskRoute.project(project.id)) {
                        ProjectRow(project: project, tasks: store.tasks(inProject: project.id))
                    }
                    .buttonStyle(.plain)
                }
                if let members = team?.memberIds, !members.isEmpty {
                    Text("Members").font(NXType.heading).foregroundStyle(Color.nx.ink).padding(.top, 8)
                    VStack(spacing: 0) {
                        ForEach(members, id: \.self) { email in
                            NavigationLink(value: TaskRoute.person(email)) {
                                HStack(spacing: 12) {
                                    PersonAvatar(email: email, size: 34)
                                    Text(email == store.myEmail ? "You" : TaskPeople.displayName(for: email))
                                        .font(.system(size: 16))
                                        .foregroundStyle(Color.nx.ink)
                                    if email == team?.createdById {
                                        Text("Creator").font(NXType.caption).foregroundStyle(Color.nx.faint)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(Color.nx.chevron)
                                }
                                .padding(.vertical, 8)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, NXSpace.cardPad)
                    .nexusCard()
                }
            }
            .padding(.horizontal, NXSpace.gutter)
            .padding(.bottom, 16)
        }
        .background(Color.nx.bg)
        .navigationTitle(team?.name ?? "Team")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let team {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Edit team", systemImage: "pencil") { editing = team }
                        Button("Delete team", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                    } label: {
                        Label("Team options", systemImage: "ellipsis")
                    }
                }
            }
        }
        .sheet(item: $editing) { TeamEditorSheet(team: $0).environment(store) }
        .confirmationDialog("Delete \(team?.name ?? "team")?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete team", role: .destructive) {
                Task {
                    await store.deleteTeam(teamId)
                    dismiss()
                }
            }
        } message: {
            Text("Its projects and tasks stay.")
        }
    }
}
