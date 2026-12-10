import SwiftUI

// Time tracking on tasks (TimeTracking.jsx, RunningTimerChip.jsx): one
// running timer per person, started from a task and stopped from anywhere,
// plus time added by hand. Effort on tasks, not clock punches.

/// What the timer routes answer: the entry and the task it's on (whose
/// `actualHours` the server has just recounted).
struct TimerReply: Decodable {
    var entry: TaskTimeEntry
    var task: TaskItem?

    enum CodingKeys: String, CodingKey { case entry, task }

    init(entry: TaskTimeEntry, task: TaskItem?) {
        self.entry = entry
        self.task = task
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        entry = try c.decode(TaskTimeEntry.self, forKey: .entry)
        task = try? c.decode(TaskItem.self, forKey: .task)
    }
}

/// `POST /tasks/{id}/time`: time added by hand for a day (default today).
struct TimeEntryBody: Encodable {
    var minutes: Int
    var note: String = ""
    var billable = false
    var on: String = ""
}

/// `PATCH /tasks/time/{id}`.
struct TimeEntryPatch: Encodable {
    var minutes: Int?
    var note: String?
    var billable: Bool?
}

private struct TimerStopBody: Encodable {
    var note: String
    var billable: Bool?
}

/// `DELETE /tasks/time/{id}` answers the task, recounted.
private struct TaskOnly: Decodable {
    var task: TaskItem?
    enum CodingKeys: String, CodingKey { case task }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        task = try? c.decode(TaskItem.self, forKey: .task)
    }
}

// MARK: - Live routes

extension NexusTaskAPI {
    func fetchRunningTimer() async throws -> TimerReply? {
        let reply: TimerReply? = try await client.get("/tasks/time/running")
        return reply
    }
    func startTimer(taskId: String) async throws -> TimerReply {
        try await client.post("/tasks/\(taskId)/time/start")
    }
    func stopTimer(note: String, billable: Bool?) async throws -> TimerReply? {
        try await client.post("/tasks/time/stop", body: TimerStopBody(note: note, billable: billable))
    }
    func fetchTimeEntries(taskId: String) async throws -> [TaskTimeEntry] {
        try await client.get("/tasks/\(taskId)/time")
    }
    func addTime(taskId: String, _ body: TimeEntryBody) async throws -> TimerReply {
        try await client.post("/tasks/\(taskId)/time", body: body)
    }
    func updateTime(entryId: String, _ patch: TimeEntryPatch) async throws -> TimerReply {
        try await client.patch("/tasks/time/\(entryId)", body: patch)
    }
    func deleteTime(entryId: String) async throws -> TaskItem? {
        let reply: TaskOnly = try await client.send("DELETE", "/tasks/time/\(entryId)", query: [:], body: EmptyBody?.none)
        return reply.task
    }
}

// MARK: - Sample routes

extension SampleTaskService {
    private func task(_ id: String) async throws -> TaskItem? {
        try await fetchTasks(since: "").tasks.first { $0.id == id }
    }

    /// Recounts a task's logged hours from its closed entries, as the server does.
    private func recount(_ taskId: String) async throws -> TaskItem? {
        let minutes = timeEntries.filter { $0.taskId == taskId && !$0.running }.reduce(0) { $0 + $1.minutes }
        guard var t = try await task(taskId) else { return nil }
        t.actualHours = minutes == 0 ? nil : Double(minutes) / 60
        setActualHours(taskId, t.actualHours)
        return t
    }

    func fetchRunningTimer() async throws -> TimerReply? {
        guard let e = timeEntries.first(where: { $0.running && $0.personId == myEmail }) else { return nil }
        return TimerReply(entry: e, task: try await task(e.taskId))
    }

    func startTimer(taskId: String) async throws -> TimerReply {
        if let running = timeEntries.first(where: { $0.running && $0.personId == myEmail }) {
            if running.taskId == taskId { return TimerReply(entry: running, task: try await task(taskId)) }
            _ = try await stopTimer(note: "", billable: nil)
        }
        let t = try await task(taskId)
        var e = TaskTimeEntry(id: UUID().uuidString, taskId: taskId, taskTitle: t?.title ?? "",
                              startedAt: NexusTime.naiveUTC(.now), minutes: 0)
        e.personId = myEmail
        e.running = true
        timeEntries.append(e)
        return TimerReply(entry: e, task: t)
    }

    func stopTimer(note: String, billable: Bool?) async throws -> TimerReply? {
        guard let i = timeEntries.firstIndex(where: { $0.running && $0.personId == myEmail }) else { return nil }
        let started = NexusTime.timestamp(timeEntries[i].startedAt) ?? .now
        timeEntries[i].running = false
        timeEntries[i].endedAt = NexusTime.naiveUTC(.now)
        timeEntries[i].minutes = max(1, Int(Date.now.timeIntervalSince(started) / 60))
        if !note.isEmpty { timeEntries[i].note = note }
        if let billable { timeEntries[i].billable = billable }
        let e = timeEntries[i]
        return TimerReply(entry: e, task: try await recount(e.taskId))
    }

    func fetchTimeEntries(taskId: String) async throws -> [TaskTimeEntry] {
        timeEntries.filter { $0.taskId == taskId }.sorted { $0.startedAt > $1.startedAt }
    }

    func addTime(taskId: String, _ body: TimeEntryBody) async throws -> TimerReply {
        let day = body.on.isEmpty ? TaskDay.today : body.on
        var e = TaskTimeEntry(id: UUID().uuidString, taskId: taskId, taskTitle: try await task(taskId)?.title ?? "",
                              startedAt: "\(day)T12:00:00+00:00", minutes: body.minutes, note: body.note, billable: body.billable)
        e.personId = myEmail
        e.endedAt = e.startedAt
        e.source = "manual"
        timeEntries.append(e)
        return TimerReply(entry: e, task: try await recount(taskId))
    }

    func updateTime(entryId: String, _ patch: TimeEntryPatch) async throws -> TimerReply {
        guard let i = timeEntries.firstIndex(where: { $0.id == entryId }) else {
            throw NexusAPIError(status: 404, payload: Data(#"{"detail":"Time entry not found"}"#.utf8))
        }
        if let v = patch.minutes { timeEntries[i].minutes = v }
        if let v = patch.note { timeEntries[i].note = v }
        if let v = patch.billable { timeEntries[i].billable = v }
        let e = timeEntries[i]
        return TimerReply(entry: e, task: try await recount(e.taskId))
    }

    func deleteTime(entryId: String) async throws -> TaskItem? {
        guard let e = timeEntries.first(where: { $0.id == entryId }) else { return nil }
        timeEntries.removeAll { $0.id == entryId }
        return try await recount(e.taskId)
    }
}

// MARK: - Task details

/// The Time section of a task: the timer, hours logged against the
/// estimate, Add time, and the entries (tap to edit, swipe to delete your own).
struct TaskTimeSection: View {
    @Environment(TasksStore.self) private var store
    let task: TaskItem
    @State private var entries: [TaskTimeEntry] = []
    @State private var adding = false
    @State private var stopping = false
    @State private var editing: TaskTimeEntry?

    var body: some View {
        let runningHere = store.runningTimer?.entry.taskId == task.id
        Section {
            HStack(spacing: 12) {
                if runningHere, let start = store.runningTimer.flatMap({ NexusTime.timestamp($0.entry.startedAt) }) {
                    Image(systemName: "record.circle").foregroundStyle(Color.nx.red).symbolEffect(.pulse)
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(TaskTimerClock.elapsed(since: start, now: context.date))
                            .font(.system(size: 22, weight: .bold).monospacedDigit())
                            .foregroundStyle(Color.nx.ink)
                    }
                    Spacer()
                    Button { stopping = true } label: {
                        timerButtonLabel("Stop", systemImage: "stop.fill", tint: Color.nx.red)
                    }
                    .buttonStyle(.plain)
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(logged)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Color.nx.ink)
                        if store.runningTimer != nil {
                            Text("Starting here stops your other timer.")
                                .font(.caption)
                                .foregroundStyle(Color.nx.dim)
                        }
                    }
                    Spacer()
                    Button {
                        Task {
                            await store.startTimer(task)
                            await reload()
                        }
                    } label: {
                        timerButtonLabel("Start", systemImage: "play.fill", tint: Color.nx.brand)
                    }
                    .buttonStyle(.plain)
                    .disabled(task.completed)
                    .opacity(task.completed ? 0.4 : 1)
                    .accessibilityLabel("Start timer")
                }
            }
            .padding(.vertical, 4)
            // On one row, not the Section: a Form presents a Section's
            // sheets once per row, so they opened (and closed) several times.
            .task(id: "\(task.id)|\(store.runningTimer?.entry.id ?? "")") { await reload() }
            .sheet(isPresented: $adding) {
                AddTimeSheet(task: task) { await reload() }
                    .environment(store)
            }
            .sheet(isPresented: $stopping) {
                StopTimerSheet { await reload() }
                    .environment(store)
            }
            .sheet(item: $editing) { entry in
                EditTimeSheet(entry: entry) { await reload() }
                    .environment(store)
            }

            Button("Add time", systemImage: "plus.circle") { adding = true }

            ForEach(entries.filter { !$0.running }) { entry in
                let mine = entry.personId == store.myEmail
                // Your own entries open to edit; others' are read-only.
                Group {
                    if mine {
                        Button {
                            editing = entry
                        } label: {
                            entryRow(entry)
                        }
                        .foregroundStyle(Color.nx.ink)
                        .accessibilityHint("Edit this entry")
                    } else {
                        entryRow(entry)
                    }
                }
                .swipeActions {
                    if mine {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            Task {
                                await store.deleteTime(entry)
                                await reload()
                            }
                        }
                    }
                }
            }
        } header: {
            Text("Time")
        }
    }

    private func entryRow(_ entry: TaskTimeEntry) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(TaskDay.label(for: entry.day)) · \(TaskPeople.displayName(for: entry.personId))")
                    .font(.subheadline.weight(.medium))
                if !entry.note.isEmpty || entry.billable {
                    Text([entry.note, entry.billable ? "Billable" : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(Color.nx.dim)
                }
            }
            Spacer()
            Text(NexusTime.duration(minutes: entry.minutes))
                .font(.subheadline.weight(.semibold).monospacedDigit())
        }
        .contentShape(.rect)
    }

    private func timerButtonLabel(_ title: String, systemImage: String, tint: Color) -> some View {
        // An HStack, not a Label: inside a Form row the Label went icon-only.
        HStack(spacing: 6) {
            Image(systemName: systemImage)
            Text(title).lineLimit(1)
        }
        .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(height: 38)
            .background(tint, in: Capsule())
            .fixedSize()
    }

    /// "1h 30m logged of 3h estimated", from the entries once they're in.
    private var logged: String {
        let fromEntries = entries.filter { !$0.running }.reduce(0) { $0 + $1.minutes }
        let minutes = fromEntries > 0 ? fromEntries : Int(((task.actualHours ?? 0) * 60).rounded())
        let done = minutes == 0 ? "No time logged" : "\(NexusTime.duration(minutes: minutes)) logged"
        guard let estimate = task.estimateHours, estimate > 0 else { return done }
        return "\(done) of \(TaskHours.label(estimate)) estimated"
    }

    private func reload() async {
        entries = await store.timeEntries(for: task.id)
    }
}

/// `h:mm:ss` from a start time.
enum TaskTimerClock {
    static func elapsed(since start: Date, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        return String(format: "%d:%02d:%02d", seconds / 3600, seconds % 3600 / 60, seconds % 60)
    }
}

/// Hours and minutes for a day up to today, a note, and Billable.
struct AddTimeSheet: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let task: TaskItem
    var onSaved: () async -> Void = {}

    @State private var hours = 1
    @State private var minutes = 0
    @State private var day = Date.now
    @State private var note = ""
    @State private var billable = false
    @State private var saving = false

    private var total: Int { hours * 60 + minutes }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Picker("Hours", selection: $hours) {
                            ForEach(0...23, id: \.self) { Text("\($0) h").tag($0) }
                        }
                        .pickerStyle(.wheel)
                        Picker("Minutes", selection: $minutes) {
                            ForEach(Array(stride(from: 0, through: 55, by: 5)), id: \.self) { Text("\($0) min").tag($0) }
                        }
                        .pickerStyle(.wheel)
                    }
                    .frame(height: 140)
                    DatePicker("Day", selection: $day, in: ...Date.now, displayedComponents: .date)
                } footer: {
                    Text("For \(task.title)")
                }
                Section {
                    TextField("Note (optional)", text: $note, axis: .vertical)
                    Toggle("Billable", isOn: $billable)
                }
            }
            .navigationTitle("Add time")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        saving = true
                        Task {
                            await store.addTime(task, TimeEntryBody(minutes: total, note: note, billable: billable,
                                                                    on: TaskDay.string(from: day)))
                            await onSaved()
                            dismiss()
                        }
                    }
                    .disabled(total == 0 || saving)
                }
            }
        }
        .presentationDetents([.large])
    }
}

/// Stopping asks what the time was for (optional), as the web does.
struct StopTimerSheet: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var onStopped: () async -> Void = {}
    @State private var note = ""
    @State private var billable = false

    var body: some View {
        NavigationStack {
            Form {
                if let running = store.runningTimer {
                    Section {
                        LabeledContent("Task", value: running.task?.title ?? running.entry.taskTitle)
                        if let start = NexusTime.timestamp(running.entry.startedAt) {
                            TimelineView(.periodic(from: .now, by: 1)) { context in
                                LabeledContent("Elapsed", value: TaskTimerClock.elapsed(since: start, now: context.date))
                            }
                        }
                    }
                }
                Section {
                    TextField("What did you work on? (optional)", text: $note, axis: .vertical)
                    Toggle("Billable", isOn: $billable)
                }
            }
            .navigationTitle("Stop timer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Stop") {
                        Task {
                            await store.stopTimer(note: note, billable: billable)
                            await onStopped()
                            dismiss()
                        }
                    }
                }
            }
        }
        .presentationDetents([.medium])
        .presentationBackground(Color.nx.bg)
    }
}

/// The running timer, pinned under the Tasks header wherever you are in the
/// module (RunningTimerChip.jsx): task, elapsed time, Stop. Tap to open it.
struct RunningTimerBar: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.openTask) private var openTask
    @State private var stopping = false

    var body: some View {
        if let running = store.runningTimer {
            HStack(spacing: 10) {
                Image(systemName: "record.circle").foregroundStyle(Color.nx.red).symbolEffect(.pulse)
                VStack(alignment: .leading, spacing: 1) {
                    Text(running.task?.title ?? running.entry.taskTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.nx.ink)
                        .lineLimit(1)
                    if let start = NexusTime.timestamp(running.entry.startedAt) {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(TaskTimerClock.elapsed(since: start, now: context.date))
                                .font(.system(size: 13).monospacedDigit())
                                .foregroundStyle(Color.nx.dim)
                        }
                    }
                }
                Spacer()
                Button("Stop") { stopping = true }
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .background(Color.nx.red, in: Capsule())
                    .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color.nx.redBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(.rect)
            .onTapGesture { openTask(running.entry.taskId) }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Timer running on \(running.task?.title ?? running.entry.taskTitle)")
            .accessibilityAction(named: "Stop timer") { stopping = true }
            .sheet(isPresented: $stopping) {
                StopTimerSheet().environment(store)
            }
        }
    }
}
