import SwiftUI

/// A project's tasks as bars across the days (views/more.jsx TimelineView).
/// A task with one date is a one-day bar, a milestone is a diamond, and a
/// line joins each task to the ones it waits on. Hold a bar, then drag it to
/// move it, or drag its ends to change the start or due date; the server then
/// pushes the tasks that depend on it (`/tasks/{id}/reschedule`).
struct TaskTimeline: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.openTask) private var openTask
    let tasks: [TaskItem]

    private let dayWidth: CGFloat = 36
    private let rowHeight: CGFloat = 48
    private let headerHeight: CGFloat = 46
    private let barHeight: CGFloat = 28

    /// The first day shown, kept once set so moving the earliest bar doesn't
    /// re-anchor (and visually jump) the whole timeline. It only moves
    /// earlier, when a task is dated before it.
    @State private var anchor: String?

    /// The bar being dragged and by how many days.
    @State private var drag: (id: String, mode: DragMode, days: Int)?

    enum DragMode { case move, start, end }

    private struct Row: Identifiable {
        let task: TaskItem
        let start: String
        let end: String
        var id: String { task.id }
    }

    private var rows: [Row] {
        tasks.compactMap { t -> Row? in
            let s = String(t.startOn.prefix(10)), d = String(t.dueOn.prefix(10))
            guard !s.isEmpty || !d.isEmpty else { return nil }
            let start = s.isEmpty ? d : s
            let end = d.isEmpty ? s : max(d, start)
            return Row(task: t, start: start, end: end)
        }
        .sorted { ($0.start, $0.end, $0.task.title) < ($1.start, $1.end, $1.task.title) }
    }

    /// First and last day shown: the tasks plus some air, and always today.
    private func span(_ rows: [Row]) -> (first: String, days: Int) {
        let today = TaskDay.today
        let earliest = min(rows.map(\.start).min() ?? today, today)
        let latest = max(rows.map(\.end).max() ?? today, today)
        let first = min(anchor ?? TaskDay.adding(-3, to: earliest), TaskDay.adding(-3, to: earliest))
        let count = max(dayCount(from: first, to: latest) + 10, 28)
        return (first, count)
    }

    private func dayCount(from a: String, to b: String) -> Int {
        guard let x = TaskDay.date(from: a), let y = TaskDay.date(from: b) else { return 0 }
        return Calendar.current.dateComponents([.day], from: x, to: y).day ?? 0
    }

    var body: some View {
        let rows = rows
        let (first, days) = span(rows)
        let undated = tasks.count - rows.count
        VStack(alignment: .leading, spacing: 8) {
            Text(undated > 0 ? "Hold a bar to move it. \(undated) task\(undated == 1 ? "" : "s") without dates aren't shown."
                             : "Hold a bar to move it, or drag its ends to change the dates.")
                .font(.system(size: 13))
                .foregroundStyle(Color.nx.faint)
                .padding(.horizontal, NXSpace.gutter)
            if rows.isEmpty {
                EmptyStateView(systemImage: "chart.bar.xaxis", tint: Color.nx.blueInk, headline: "Nothing to plot",
                               message: "Give tasks a start or due date and they'll show here.")
                    .frame(maxWidth: .infinity)
                    .nexusCard()
                    .padding(.horizontal, NXSpace.gutter)
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView([.horizontal, .vertical]) {
                        canvas(rows, first: first, days: days)
                            .padding(.bottom, 16)
                    }
                    .scrollIndicators(.hidden)
                    // A bar being dragged owns the finger; the timeline holds still.
                    .scrollDisabled(drag != nil)
                    .onAppear {
                        anchor = first
                        proxy.scrollTo("today", anchor: UnitPoint(x: 0.2, y: 0))
                    }
                    .onChange(of: first) { anchor = first }
                }
            }
        }
    }

    private func canvas(_ rows: [Row], first: String, days: Int) -> some View {
        let width = CGFloat(days) * dayWidth
        let height = headerHeight + CGFloat(rows.count) * rowHeight
        let index = Dictionary(uniqueKeysWithValues: rows.enumerated().map { ($1.id, $0) })
        return ZStack(alignment: .topLeading) {
            // Day columns: weekends shaded, today marked.
            ForEach(0..<days, id: \.self) { n in
                let day = TaskDay.adding(n, to: first)
                let weekend = isWeekend(day)
                Rectangle()
                    .fill(weekend ? Color.nx.cardRaised.opacity(0.6) : .clear)
                    .frame(width: dayWidth, height: height)
                    .overlay(alignment: .leading) { Rectangle().fill(Color.nx.line.opacity(0.5)).frame(width: 0.5) }
                    .overlay(alignment: .top) { dayHeader(day) }
                    .offset(x: CGFloat(n) * dayWidth)
                    .id(day == TaskDay.today ? "today" : day)
            }
            Rectangle()
                .fill(Color.nx.red)
                .frame(width: 2, height: height - headerHeight + 8)
                .offset(x: x(TaskDay.today, first) + dayWidth / 2 - 1, y: headerHeight - 4)

            dependencyLines(rows, index: index, first: first)
                .frame(width: width, height: height)
                .allowsHitTesting(false)

            ForEach(Array(rows.enumerated()), id: \.element.id) { n, row in
                bar(row, first: first)
                    .offset(y: headerHeight + CGFloat(n) * rowHeight + (rowHeight - barHeight) / 2)
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
    }

    private func dayHeader(_ day: String) -> some View {
        let date = TaskDay.date(from: day) ?? .now
        let isToday = day == TaskDay.today
        let firstOfMonth = day.hasSuffix("-01")
        return VStack(spacing: 1) {
            Text(firstOfMonth ? date.formatted(.dateTime.month(.abbreviated)) : date.formatted(.dateTime.weekday(.narrow)))
                .font(.system(size: 10, weight: firstOfMonth ? .bold : .medium))
                .foregroundStyle(firstOfMonth ? Color.nx.ink : Color.nx.faint)
            Text(date, format: .dateTime.day())
                .font(.system(size: 13, weight: isToday ? .bold : .regular))
                .foregroundStyle(isToday ? Color.white : Color.nx.ink)
                .frame(width: 24, height: 24)
                .background(isToday ? Color.nx.red : .clear, in: Circle())
        }
        .frame(width: dayWidth, height: headerHeight)
    }

    /// Saturday or Sunday, read from the date string itself so no time zone
    /// can tip it into the day before.
    private func isWeekend(_ day: String) -> Bool {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        guard let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return false }
        let weekday = calendar.component(.weekday, from: date)
        return weekday == 1 || weekday == 7
    }

    private func x(_ day: String, _ first: String) -> CGFloat {
        CGFloat(dayCount(from: first, to: day)) * dayWidth
    }

    /// The row's dates with any drag in progress applied.
    private func liveDates(_ row: Row) -> (start: String, end: String) {
        guard let drag, drag.id == row.id else { return (row.start, row.end) }
        switch drag.mode {
        case .move: return (TaskDay.adding(drag.days, to: row.start), TaskDay.adding(drag.days, to: row.end))
        case .start: return (min(TaskDay.adding(drag.days, to: row.start), row.end), row.end)
        case .end: return (row.start, max(TaskDay.adding(drag.days, to: row.end), row.start))
        }
    }

    @ViewBuilder
    private func bar(_ row: Row, first: String) -> some View {
        let (start, end) = liveDates(row)
        let left = x(start, first)
        let length = CGFloat(dayCount(from: start, to: end) + 1) * dayWidth
        let task = row.task
        let tint = store.project(task.projectId)?.tint ?? Color.nx.blueInk
        let dragging = drag?.id == row.id
        let title = Text(task.title.isEmpty ? "Untitled task" : task.title)
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1)

        if task.isMilestone {
            HStack(spacing: 6) {
                Rectangle()
                    .fill(task.completed ? Color.nx.green : Color.nx.orange)
                    .frame(width: 16, height: 16)
                    .rotationEffect(.degrees(45))
                    .frame(width: dayWidth, height: barHeight)
                title.foregroundStyle(Color.nx.ink).fixedSize()
            }
            .offset(x: x(end, first))
            .gesture(dragGesture(row, mode: .move))
            .onTapGesture { openTask(task.id) }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(task.title), milestone, \(TaskDay.label(for: end))")
        } else {
            let fitsInside = length >= 110
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(task.completed ? tint.opacity(0.35) : tint)
                    .frame(width: length - 4, height: barHeight)
                    .overlay(alignment: .leading) {
                        if fitsInside { title.foregroundStyle(.white).padding(.horizontal, 10) }
                    }
                    // Short bars have no end handles: they'd cover the whole bar
                    // and leave nothing to grab for a move.
                    .overlay(alignment: .leading) { if length >= dayWidth * 3 { handle(row, mode: .start) } }
                    .overlay(alignment: .trailing) { if length >= dayWidth * 3 { handle(row, mode: .end) } }
                    .shadow(color: .black.opacity(dragging ? 0.25 : 0), radius: 8, y: 4)
                    .gesture(dragGesture(row, mode: .move))
                    .onTapGesture { openTask(task.id) }
                if !fitsInside { title.foregroundStyle(Color.nx.ink).fixedSize() }
            }
            .offset(x: left + 2)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(task.title), \(TaskDay.label(for: start)) to \(TaskDay.label(for: end))")
        }
    }

    /// The grab area at each end of a bar.
    private func handle(_ row: Row, mode: DragMode) -> some View {
        Color.clear
            .frame(width: 16, height: barHeight)
            .overlay {
                Capsule().fill(.white.opacity(0.7)).frame(width: 3, height: 12)
            }
            .contentShape(.rect)
            .gesture(dragGesture(row, mode: mode))
    }

    /// Press-and-hold, then drag: a quick swipe still scrolls the timeline.
    private func dragGesture(_ row: Row, mode: DragMode) -> some Gesture {
        LongPressGesture(minimumDuration: 0.25)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { value in
                guard case .second(true, let dragValue) = value else { return }
                let days = Int(((dragValue?.translation.width ?? 0) / dayWidth).rounded())
                if drag?.days != days || drag?.id != row.id {
                    drag = (row.id, mode, days)
                    UISelectionFeedbackGenerator().selectionChanged()
                }
            }
            .onEnded { _ in
                guard let current = drag, current.id == row.id else { drag = nil; return }
                let (start, end) = liveDates(row)
                drag = nil
                guard current.days != 0 else { return }
                let task = row.task
                // A task that only had a due date keeps having only that.
                let newStart = task.startOn.isEmpty && current.mode == .move ? "" : start
                Task { await store.reschedule(task, startOn: newStart, dueOn: end) }
            }
    }

    /// An elbow from each blocking task's end to the waiting task's start.
    private func dependencyLines(_ rows: [Row], index: [String: Int], first: String) -> some View {
        Canvas { context, _ in
            for (n, row) in rows.enumerated() {
                for blocker in row.task.blockedByIds {
                    guard let m = index[blocker] else { continue }
                    let from = liveDates(rows[m]), to = liveDates(row)
                    let startX = x(from.end, first) + dayWidth
                    let startY = headerHeight + CGFloat(m) * rowHeight + rowHeight / 2
                    let endX = x(to.start, first)
                    let endY = headerHeight + CGFloat(n) * rowHeight + rowHeight / 2
                    var path = Path()
                    path.move(to: CGPoint(x: startX, y: startY))
                    path.addLine(to: CGPoint(x: startX + 8, y: startY))
                    path.addLine(to: CGPoint(x: startX + 8, y: endY))
                    path.addLine(to: CGPoint(x: max(endX, startX + 8), y: endY))
                    let late = to.start <= from.end
                    context.stroke(path, with: .color(late ? Color.nx.red : Color.nx.faint), lineWidth: 1.5)
                }
            }
        }
    }
}
