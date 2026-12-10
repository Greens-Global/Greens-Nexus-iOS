import SwiftUI

// My Day (MyDayView.jsx, myDay.js, routers/task_my_day.py): a short personal
// list for today. It starts with my tasks due today plus whatever I add, and
// empties at my local midnight. The tasks themselves are never changed by it.
//
// Membership and order are kept apart, as on the server:
// - `addedIds` are my picks, newest first;
// - due-today tasks join by themselves, less the ones I took off (`dismissedIds`);
// - `orderIds` is only for sorting.
// The list on screen is composed from the server's answer AND the live task
// list, so a due-today task leaves the moment it's reassigned or re-dated.

// MARK: - Wire shapes

/// Every My Day route answers this (`_payload` in task_my_day.py).
struct MyDayPayload {
    var day: String = ""
    /// Today's list in display order.
    var tasks: [TaskItem] = []
    var addedIds: [String] = []
    var dismissedIds: [String] = []
    var orderIds: [String] = []
    /// Overdue, Due Tomorrow, In Progress, Recently Assigned; ten each.
    var suggestions: [MyDaySuggestionGroup] = []
    /// Left From Last Time: last planned day's picks that are still open.
    var carryOver: MyDayCarryOver?
}

struct MyDaySuggestionGroup: Decodable {
    var key: String
    var tasks: [TaskItem]

    enum CodingKeys: String, CodingKey { case key, tasks }
    init(key: String, tasks: [TaskItem]) {
        self.key = key
        self.tasks = tasks
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = c.text(.key)
        tasks = c.value(.tasks, [TaskItem]())
    }
}

/// `{day, count, tasks}`; `count` may exceed the rows listed (CARRY_CAP).
struct MyDayCarryOver: Decodable, Equatable {
    var day: String
    var count: Int
    var tasks: [TaskItem]

    enum CodingKeys: String, CodingKey { case day, count, tasks }
    init(day: String, count: Int, tasks: [TaskItem]) {
        self.day = day
        self.count = count
        self.tasks = tasks
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        day = c.day(.day)
        tasks = c.value(.tasks, [TaskItem]())
        count = max(tasks.count, c.integer(.count))
    }
}

extension MyDayPayload: Decodable {
    enum CodingKeys: String, CodingKey { case day, tasks, addedIds, dismissedIds, orderIds, suggestions, carryOver }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        day = c.day(.day)
        tasks = c.value(.tasks, [TaskItem]())
        addedIds = c.value(.addedIds, [String]())
        dismissedIds = c.value(.dismissedIds, [String]())
        orderIds = c.value(.orderIds, [String]())
        suggestions = c.value(.suggestions, [MyDaySuggestionGroup]())
        let offer = c.value(.carryOver, MyDayCarryOver?.none)
        carryOver = (offer?.tasks.isEmpty ?? true) ? nil : offer
    }
}

/// `MyDayTask`: `pick: false` only takes the task off `dismissed` (Undo of a
/// due-today task).
private struct MyDayTaskBody: Encodable {
    var day: String
    var taskId: String
    var pick: Bool = true
    enum CodingKeys: String, CodingKey {
        case day, pick
        case taskId = "task_id"
    }
}

/// `MyDayOrder`.
private struct MyDayOrderBody: Encodable {
    var day: String
    var taskIds: [String]
    enum CodingKeys: String, CodingKey {
        case day
        case taskIds = "task_ids"
    }
}

/// `MyDayCarry`.
private struct MyDayCarryBody: Encodable {
    var day: String
    var accept: Bool
}

// MARK: - Live routes

extension NexusTaskAPI {
    func fetchMyDay(day: String) async throws -> MyDayPayload {
        try await client.get("/tasks/my-day", query: ["day": day])
    }
    func addToMyDay(day: String, taskId: String, pick: Bool) async throws -> MyDayPayload {
        try await client.post("/tasks/my-day/add", body: MyDayTaskBody(day: day, taskId: taskId, pick: pick))
    }
    func removeFromMyDay(day: String, taskId: String) async throws -> MyDayPayload {
        try await client.post("/tasks/my-day/remove", body: MyDayTaskBody(day: day, taskId: taskId))
    }
    func reorderMyDay(day: String, taskIds: [String]) async throws -> MyDayPayload {
        try await client.put("/tasks/my-day/order", body: MyDayOrderBody(day: day, taskIds: taskIds))
    }
    func carryMyDay(day: String, accept: Bool) async throws -> MyDayPayload {
        try await client.post("/tasks/my-day/carry", body: MyDayCarryBody(day: day, accept: accept))
    }
}

// MARK: - Sample routes

/// One day's My Day document in the sample service.
struct SampleMyDayDoc {
    var added: [String] = []
    var dismissed: [String] = []
    var order: [String] = []
    /// The carry-over offer was answered for this day.
    var carryAnswered = false
}

extension SampleTaskService {
    /// The server's rules (task_my_day.py `_payload`) over the sample tasks.
    private func myDayPayload(_ day: String) async throws -> MyDayPayload {
        let all = try await fetchTasks(since: "").tasks.filter { !$0.isSection }
        let byId = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let doc = myDayDocs[day] ?? SampleMyDayDoc()
        let shown = myDayListIds(day, doc: doc, all: all, byId: byId)
        let inList = Set(shown)

        // Suggestions: my open work outside today's list, each task in one group.
        func due(_ t: TaskItem) -> String { String(t.dueOn.prefix(10)) }
        let tomorrow = TaskDay.adding(1, to: day)
        let openMine = all.filter { $0.assigneeIds.contains(myEmail) && $0.isOpen && !inList.contains($0.id) }
        let weekAgo = ISO8601DateFormatter().string(from: .now.addingTimeInterval(-7 * 86_400))
        let pools: [(String, [TaskItem])] = [
            ("overdue", openMine.filter { !due($0).isEmpty && due($0) < day }
                .sorted { (due($0), $0.priority.rank) < (due($1), $1.priority.rank) }),
            ("dueTomorrow", openMine.filter { due($0) == tomorrow }
                .sorted { ($0.priority.rank, $0.title.lowercased()) < ($1.priority.rank, $1.title.lowercased()) }),
            ("inProgress", openMine.filter { $0.status == .inProgress }.sorted { $0.modifiedAt > $1.modifiedAt }),
            ("recentlyAssigned", openMine.filter { !$0.createdAt.isEmpty && $0.createdAt >= weekAgo && $0.createdBy != myEmail && !$0.isRecurring }
                .sorted { $0.createdAt > $1.createdAt }),
        ]
        var taken = Set<String>()
        let suggestions = pools.map { key, pool in
            MyDaySuggestionGroup(key: key, tasks: Array(pool.filter { taken.insert($0.id).inserted }.prefix(10)))
        }

        var carry: MyDayCarryOver?
        if let (prevDay, ids) = myDayCarry(day, doc: doc, byId: byId, inList: inList) {
            carry = MyDayCarryOver(day: prevDay, count: ids.count, tasks: ids.compactMap { byId[$0] })
        }
        return MyDayPayload(day: day, tasks: shown.compactMap { byId[$0] },
                            addedIds: doc.added.filter { byId[$0] != nil }, dismissedIds: doc.dismissed.sorted(),
                            orderIds: doc.order.filter(inList.contains), suggestions: suggestions, carryOver: carry)
    }

    /// Picks, then my due-today tasks not taken off (by priority, then
    /// title), with `order` naming the ones that come first.
    private func myDayListIds(_ day: String, doc: SampleMyDayDoc, all: [TaskItem], byId: [String: TaskItem]) -> [String] {
        let dismissed = Set(doc.dismissed)
        let picks = doc.added.filter { byId[$0] != nil }
        let pickSet = Set(picks)
        let auto = all.filter { $0.assigneeIds.contains(myEmail) && String($0.dueOn.prefix(10)) == day
            && !dismissed.contains($0.id) && !pickSet.contains($0.id) }
            .sorted { ($0.priority.rank, $0.title.lowercased()) < ($1.priority.rank, $1.title.lowercased()) }
            .map(\.id)
        let base = picks + auto
        let on = Set(base)
        let first = doc.order.filter(on.contains)
        let firstSet = Set(first)
        return first + base.filter { !firstSet.contains($0) }
    }

    /// The last planned day's picks still open and not on today's list,
    /// offered until answered and for at most 14 days (CARRY_DAYS).
    private func myDayCarry(_ day: String, doc: SampleMyDayDoc, byId: [String: TaskItem], inList: Set<String>) -> (String, [String])? {
        guard !doc.carryAnswered,
              let prev = myDayDocs.filter({ $0.key < day && !$0.value.added.isEmpty }).keys.max(),
              let from = TaskDay.date(from: prev), let to = TaskDay.date(from: day),
              (Calendar.current.dateComponents([.day], from: from, to: to).day ?? 99) <= 14 else { return nil }
        let dismissed = Set(doc.dismissed)
        let ids = (myDayDocs[prev]?.added ?? []).filter { id in
            guard let t = byId[id] else { return false }
            return !t.completed && !inList.contains(id) && !dismissed.contains(id)
        }
        return ids.isEmpty ? nil : (prev, ids)
    }

    func fetchMyDay(day: String) async throws -> MyDayPayload { try await myDayPayload(day) }

    func addToMyDay(day: String, taskId: String, pick: Bool) async throws -> MyDayPayload {
        guard try await fetchTasks(since: "").tasks.contains(where: { $0.id == taskId }) else {
            throw NexusAPIError(status: 404, payload: Data(#"{"detail":"Task not found"}"#.utf8))
        }
        var doc = myDayDocs[day] ?? SampleMyDayDoc()
        doc.dismissed.removeAll { $0 == taskId }
        if pick {
            doc.added = [taskId] + doc.added.filter { $0 != taskId }
            doc.order = [taskId] + doc.order.filter { $0 != taskId }
        }
        myDayDocs[day] = doc
        return try await myDayPayload(day)
    }

    func removeFromMyDay(day: String, taskId: String) async throws -> MyDayPayload {
        var doc = myDayDocs[day] ?? SampleMyDayDoc()
        doc.added.removeAll { $0 == taskId }
        doc.order.removeAll { $0 == taskId }
        doc.dismissed = doc.dismissed.filter { $0 != taskId } + [taskId]
        myDayDocs[day] = doc
        return try await myDayPayload(day)
    }

    func reorderMyDay(day: String, taskIds: [String]) async throws -> MyDayPayload {
        var doc = myDayDocs[day] ?? SampleMyDayDoc()
        let on = Set(try await myDayPayload(day).tasks.map(\.id))
        var seen = Set<String>()
        let named = taskIds.filter { on.contains($0) && seen.insert($0).inserted }
        doc.order = named + doc.order.filter { !seen.contains($0) }
        myDayDocs[day] = doc
        return try await myDayPayload(day)
    }

    func carryMyDay(day: String, accept: Bool) async throws -> MyDayPayload {
        var doc = myDayDocs[day] ?? SampleMyDayDoc()
        if accept, let offer = try await myDayPayload(day).carryOver {
            let have = Set(doc.added)
            doc.added += offer.tasks.map(\.id).filter { !have.contains($0) }
        }
        doc.carryAnswered = true
        myDayDocs[day] = doc
        return try await myDayPayload(day)
    }
}

// MARK: - State

/// The browser copy of today's list (myDay.js `state`), held by the store.
struct MyDayState {
    enum Phase { case idle, loading, ready, failed }

    var day = ""
    var phase: Phase = .idle
    var addedIds: [String] = []
    var dismissedIds: [String] = []
    var orderIds: [String] = []
    /// The list as the server last ordered it.
    var serverOrder: [String] = []
    /// Rows the server sent (tasks the store may not hold, e.g. someone
    /// else's task I picked).
    var serverTasks: [String: TaskItem] = [:]
    /// Suggestion group key → task ids, in the server's order.
    var suggestions: [String: [String]] = [:]
    var carryOver: MyDayCarryOver?
    /// Suggestions waved off with "Not today" (kept in memory for the day;
    /// the web has no such dismissal to persist).
    var notToday: Set<String> = []
    /// Bumped by every local change, so an older answer never lands over a newer one.
    var seq = 0

    mutating func apply(_ p: MyDayPayload) {
        phase = .ready
        addedIds = p.addedIds
        dismissedIds = p.dismissedIds
        orderIds = p.orderIds
        serverOrder = p.tasks.map(\.id)
        var rows: [String: TaskItem] = [:]
        for t in p.tasks { rows[t.id] = t }
        var groups: [String: [String]] = [:]
        for g in p.suggestions {
            groups[g.key] = g.tasks.map(\.id)
            for t in g.tasks where rows[t.id] == nil { rows[t.id] = t }
        }
        serverTasks = rows
        suggestions = groups
        carryOver = p.carryOver
    }
}

/// Today's list composed for the screen: open tasks first, finished after.
struct MyDayList {
    var open: [TaskItem] = []
    var done: [TaskItem] = []
    var ids: Set<String> = []
    var total: Int { open.count + done.count }
}

/// One suggestion group with live rows.
struct MyDaySuggestionRows: Identifiable {
    let id: String
    let title: String
    let tasks: [TaskItem]
}

extension TasksStore {
    /// The suggestion groups in the server's order, as the panel names them.
    static let myDaySuggestionGroups: [(key: String, title: String)] = [
        ("overdue", "Overdue"), ("dueTomorrow", "Due tomorrow"),
        ("inProgress", "In progress"), ("recentlyAssigned", "Recently assigned"),
    ]

    /// On today's list by itself: mine and due today.
    private func dueTodayForMe(_ task: TaskItem, day: String) -> Bool {
        !day.isEmpty && String(task.dueOn.prefix(10)) == day && task.assigneeIds.contains(myEmail)
    }

    /// Whether a task is on today's list, for the sun in menus and the detail.
    func isInMyDay(_ task: TaskItem) -> Bool {
        guard myDay.day == TaskDay.today else { return false }
        if myDay.addedIds.contains(task.id) { return true }
        return myDay.phase == .ready && !myDay.dismissedIds.contains(task.id) && dueTodayForMe(task, day: myDay.day)
    }

    /// `composeMyDay`: picks, then due-today tasks (the server's, then any the
    /// store has since made due today), ordered by `orderIds`, with live rows.
    func myDayList() -> MyDayList {
        let s = myDay
        var byId: [String: TaskItem] = [:]
        for t in tasks { byId[t.id] = t }
        func live(_ id: String) -> TaskItem? { byId[id] ?? s.serverTasks[id] }
        let picks = s.addedIds.filter { live($0) != nil }
        let pickSet = Set(picks)
        let dismissed = Set(s.dismissedIds)
        var auto: [String] = []
        var autoSet = Set<String>()
        func take(_ id: String) {
            if !pickSet.contains(id) && !dismissed.contains(id) && autoSet.insert(id).inserted { auto.append(id) }
        }
        for id in s.serverOrder where !pickSet.contains(id) {
            if let fresh = byId[id] {
                // The store's copy is newer: no longer mine and due today, it leaves.
                if dueTodayForMe(fresh, day: s.day) { take(id) }
            } else if s.serverTasks[id] != nil {
                take(id)
            }
        }
        if s.phase == .ready {
            tasks.filter { !$0.isSection && dueTodayForMe($0, day: s.day) }
                .sorted { ($0.priority.rank, $0.title.lowercased()) < ($1.priority.rank, $1.title.lowercased()) }
                .forEach { take($0.id) }
        }
        let base = picks + auto
        let on = Set(base)
        let first = s.orderIds.filter(on.contains)
        let firstSet = Set(first)
        let rows = (first + base.filter { !firstSet.contains($0) }).compactMap(live)
        return MyDayList(open: rows.filter { !$0.completed }, done: rows.filter(\.completed), ids: Set(rows.map(\.id)))
    }

    /// `composeSuggestions`: live rows, leaving out what's on the list now,
    /// finished, or waved off for today. Empty groups are dropped.
    func myDaySuggestions(excluding onList: Set<String>) -> [MyDaySuggestionRows] {
        var byId: [String: TaskItem] = [:]
        for t in tasks { byId[t.id] = t }
        return Self.myDaySuggestionGroups.compactMap { group in
            let rows = (myDay.suggestions[group.key] ?? []).compactMap { byId[$0] ?? myDay.serverTasks[$0] }
                .filter { !$0.completed && !onList.contains($0.id) && !myDay.notToday.contains($0.id) }
            return rows.isEmpty ? nil : MyDaySuggestionRows(id: group.key, title: group.title, tasks: rows)
        }
    }

    // MARK: Loading

    /// Makes sure the copy is for today: a new date starts empty (that IS the
    /// midnight reset). True when it had to switch.
    @discardableResult
    private func myDayOnToday() -> Bool {
        let today = TaskDay.today
        guard myDay.day != today else { return false }
        var fresh = MyDayState()
        fresh.day = today
        fresh.phase = .loading
        fresh.seq = myDay.seq + 1   // whatever was in flight belongs to the old day
        myDay = fresh
        return true
    }

    /// Loads today's list once a day; `force` re-reads it in the background.
    func loadMyDay(force: Bool = false) async {
        let switched = myDayOnToday()
        if !switched && !force && myDay.phase == .ready { return }
        let day = myDay.day
        let started = myDay.seq
        if myDay.phase != .ready { myDay.phase = .loading }
        do {
            let reply = try await service.fetchMyDay(day: day)
            guard started == myDay.seq, myDay.day == day else { return }
            myDay.apply(reply)
        } catch {
            guard myDay.day == day, myDay.phase != .ready else { return }
            myDay.phase = .failed
        }
    }

    // MARK: Changes

    /// One optimistic change: applied now, sent, the server's answer taken if
    /// nothing newer happened; put back (with a notice) if it fails.
    private func changeMyDay(_ failure: String, _ change: (inout MyDayState) -> Void,
                             send: (String) async throws -> MyDayPayload) async {
        myDayOnToday()
        let before = myDay
        myDay.seq += 1
        let mine = myDay.seq
        withAnimation(.snappy) { change(&myDay) }
        let day = myDay.day
        do {
            let reply = try await send(day)
            if mine == myDay.seq && myDay.day == day { withAnimation(.snappy) { myDay.apply(reply) } }
        } catch {
            guard myDay.day == day else { return }
            if (error as? NexusAPIError)?.isConflict == true {
                // Another device already started a new day: start over.
                myDay.day = ""
                await loadMyDay()
            } else if mine == myDay.seq && before.phase == .ready {
                var restored = before
                restored.seq = myDay.seq
                withAnimation(.snappy) { myDay = restored }
            } else {
                await loadMyDay(force: true)
            }
            errorMessage = "Could not \(failure). Please try again."
        }
    }

    /// Puts a task on top as a pick (`pick: false` only un-dismisses it).
    func addToMyDay(_ task: TaskItem, pick: Bool = true) async {
        let id = task.id
        await changeMyDay("add that to My Day", { s in
            s.dismissedIds.removeAll { $0 == id }
            if s.serverTasks[id] == nil { s.serverTasks[id] = task }
            if pick {
                s.addedIds = [id] + s.addedIds.filter { $0 != id }
                s.orderIds = [id] + s.orderIds.filter { $0 != id }
                s.serverOrder = [id] + s.serverOrder.filter { $0 != id }
                for key in s.suggestions.keys { s.suggestions[key]?.removeAll { $0 == id } }
            } else {
                s.serverOrder = s.serverOrder.filter { $0 != id } + [id]
            }
        }, send: { try await service.addToMyDay(day: $0, taskId: id, pick: pick) })
    }

    func removeFromMyDay(_ task: TaskItem) async {
        let id = task.id
        await changeMyDay("remove that from My Day", { s in
            s.addedIds.removeAll { $0 == id }
            s.dismissedIds = s.dismissedIds.filter { $0 != id } + [id]
            s.orderIds.removeAll { $0 == id }
            s.serverOrder.removeAll { $0 == id }
        }, send: { try await service.removeFromMyDay(day: $0, taskId: id) })
    }

    /// `ids` = the list in its new order. Only the order changes.
    func reorderMyDay(_ ids: [String]) async {
        await changeMyDay("reorder My Day", { s in
            var seen = Set<String>()
            let named = ids.filter { seen.insert($0).inserted }
            s.orderIds = named + s.orderIds.filter { !seen.contains($0) }
        }, send: { try await service.reorderMyDay(day: $0, taskIds: ids) })
    }

    /// Moves an open task `delta` places among the open ones (finished stay after).
    func moveInMyDay(_ id: String, by delta: Int) async {
        let list = myDayList()
        var open = list.open.map(\.id)
        guard let from = open.firstIndex(of: id) else { return }
        let to = max(0, min(open.count - 1, from + delta))
        guard to != from else { return }
        open.remove(at: from)
        open.insert(id, at: to)
        await reorderMyDay(open + list.done.map(\.id))
    }

    /// Answers Left From Last Time; either way the offer is over.
    func answerCarryOver(_ accept: Bool) async {
        await changeMyDay(accept ? "add those to My Day" : "save that", { $0.carryOver = nil },
                          send: { try await service.carryMyDay(day: $0, accept: accept) })
    }

    /// "Not today" on a suggestion: hidden until tomorrow, on this device.
    func skipSuggestion(_ task: TaskItem) {
        myDayOnToday()
        _ = withAnimation(.snappy) { myDay.notToday.insert(task.id) }
    }

    /// The quick add: a task of mine due today, then picked for today.
    @discardableResult
    func quickAddToMyDay(title: String) async -> Bool {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return false }
        myDayOnToday()
        let new = NewTask(title: name, assigneeIds: [myEmail], ownerId: myEmail, dueOn: myDay.day)
        guard let made = await create(new) else { return false }
        await addToMyDay(made)
        return true
    }
}

// MARK: - Row actions

extension EnvironmentValues {
    /// Set on My Day's rows: the ⋯ menu offers Move up / Move down.
    @Entry var myDayMove: MyDayMoveAction?
}

struct MyDayMoveAction {
    var up: (() -> Void)?
    var down: (() -> Void)?
}

// MARK: - Screen

/// Today's list in the server's order with a progress bar, the quick add,
/// Left From Last Time, and Suggestions underneath (MyDayView.jsx).
struct MyDayView: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var newTitle = ""
    @State private var adding = false
    @State private var reordering = false
    @FocusState private var addFocused: Bool

    var body: some View {
        let list = store.myDayList()
        let suggestions = store.myDaySuggestions(excluding: list.ids)
        List {
            if store.isSample { SampleDataNotice().cardRow() }
            summary(list).cardRow()
            quickAdd.cardRow()
            if store.myDay.phase == .ready, let offer = store.myDay.carryOver {
                carryBanner(offer).cardRow()
            }

            if list.total == 0 {
                emptyState.cardRow()
            }
            ForEach(Array(list.open.enumerated()), id: \.element.id) { n, task in
                row(task)
                    .environment(\.myDayMove, MyDayMoveAction(
                        up: n > 0 ? { move(task.id, -1) } : nil,
                        down: n < list.open.count - 1 ? { move(task.id, 1) } : nil))
            }
            .onMove { from, to in
                var ids = list.open.map(\.id)
                ids.move(fromOffsets: from, toOffset: to)
                Task { await store.reorderMyDay(ids + list.done.map(\.id)) }
            }
            if !list.done.isEmpty {
                GroupHeader(title: "Done", count: list.done.count, color: Color.nx.greenInk)
                    .cardRow()
                    .padding(.top, 8)
                ForEach(list.done) { row($0).moveDisabled(true) }
            }

            if !suggestions.isEmpty && !reordering {
                HStack(spacing: 8) {
                    Image(systemName: "lightbulb.fill").foregroundStyle(Color.nx.orange)
                    Text("Suggestions").font(NXType.title).tracking(-0.4).foregroundStyle(Color.nx.ink)
                    Spacer()
                }
                .cardRow()
                .padding(.top, 14)
                ForEach(suggestions) { group in
                    Text(group.title.uppercased())
                        .font(.system(size: 12, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(group.id == "overdue" ? Color.nx.redInk : Color.nx.faint)
                        .cardRow()
                        .padding(.top, 4)
                    ForEach(group.tasks) { task in
                        MyDaySuggestionRow(task: task, overdueGroup: group.id == "overdue")
                            .cardRow()
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .contentMargins(.bottom, 16, for: .scrollContent)
        .environment(\.editMode, .constant(reordering ? .active : .inactive))
        .overlay {
            if !store.hasLoaded && list.total == 0 { ProgressView() }
        }
        .refreshable { await store.load() }
        .task { await store.loadMyDay() }
        // The midnight check: back in the foreground on a new date resets and reloads.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await store.loadMyDay() } }
        }
    }

    private func row(_ task: TaskItem) -> some View {
        TaskRow(task: task)
            .swipeActions(edge: .leading) {
                Button(task.completed ? "Reopen" : "Complete", systemImage: task.completed ? "arrow.uturn.backward" : "checkmark") {
                    Task { await store.toggleComplete(task) }
                }
                .tint(task.completed ? Color.nx.dim : Color.nx.green)
            }
            .swipeActions(edge: .trailing) {
                Button("Remove", systemImage: "sun.max.trianglebadge.exclamationmark") {
                    Task { await store.removeFromMyDay(task) }
                }
                .tint(Color.nx.orange)
            }
            .cardRow()
    }

    private func move(_ id: String, _ delta: Int) {
        Task { await store.moveInMyDay(id, by: delta) }
    }

    /// Sun, the date, "3 of 7 done" and the bar; Reorder when there's an order to change.
    private func summary(_ list: MyDayList) -> some View {
        let done = list.done.count
        let total = list.total
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "sun.max.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.nx.orange)
                    .frame(width: 40, height: 40)
                    .background(Color.nx.orangeBg, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.dateLabel(store.myDay.day.isEmpty ? TaskDay.today : store.myDay.day))
                        .font(NXType.heading)
                        .foregroundStyle(Color.nx.ink)
                    Text(total == 0 ? "Nothing planned yet" : done == total ? "All done for today" : "\(done) of \(total) done")
                        .font(.system(size: 14, weight: total > 0 && done == total ? .semibold : .regular))
                        .foregroundStyle(total > 0 && done == total ? Color.nx.greenInk : Color.nx.dim)
                }
                Spacer()
                if list.open.count > 1 || reordering {
                    Button(reordering ? "Done" : "Reorder") {
                        withAnimation(.snappy) { reordering.toggle() }
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.nx.brand)
                    .buttonStyle(.borderless)
                }
            }
            if total > 0 {
                ProgressBar(value: Double(done), total: Double(total))
                    .accessibilityLabel("My Day progress")
            }
        }
        .padding(NXSpace.cardPad)
        .nexusCard()
    }

    /// "Add a task for today": made due today, assigned to me, then picked.
    private var quickAdd: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.nx.brand)
            TextField("Add a task for today", text: $newTitle)
                .font(.system(size: 16))
                .focused($addFocused)
                .submitLabel(.done)
                .onSubmit(add)
                .disabled(adding)
            if adding {
                ProgressView()
            } else if !newTitle.trimmingCharacters(in: .whitespaces).isEmpty {
                Button("Add", action: add)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.nx.brand)
                    .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, NXSpace.cardPad)
        .frame(minHeight: 50)
        .nexusCard()
    }

    private func add() {
        let title = newTitle
        guard !title.trimmingCharacters(in: .whitespaces).isEmpty, !adding else { return }
        adding = true
        Task {
            if await store.quickAddToMyDay(title: title) { newTitle = "" }
            adding = false
            addFocused = true
        }
    }

    /// Left From Last Time: offered once, never moved by itself.
    private func carryBanner(_ offer: MyDayCarryOver) -> some View {
        let names = offer.tasks.prefix(3).map { $0.title.isEmpty ? "Untitled task" : $0.title }
        let more = offer.count - names.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "arrow.uturn.forward.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(Color.nx.blueInk)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(offer.count) left from \(Self.dayName(offer.day))")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.nx.ink)
                    Text(names.joined(separator: ", ") + (more > 0 ? " and \(more) more" : ""))
                        .font(.system(size: 14))
                        .foregroundStyle(Color.nx.dim)
                        .lineLimit(2)
                }
            }
            HStack(spacing: 10) {
                // Equal halves: a priority on the first squeezed "Not today" to nothing.
                Button { Task { await store.answerCarryOver(true) } } label: {
                    Text("Bring them to today").lineLimit(1).minimumScaleFactor(0.7)
                }
                .buttonStyle(.nxPrimary)
                Button { Task { await store.answerCarryOver(false) } } label: {
                    Text("Not today").lineLimit(1).minimumScaleFactor(0.7)
                }
                .buttonStyle(.nxSecondary)
            }
        }
        .padding(NXSpace.cardPad)
        .background(Color.nx.blueBg, in: RoundedRectangle(cornerRadius: NXRadius.card, style: .continuous))
    }

    @ViewBuilder
    private var emptyState: some View {
        switch store.myDay.phase {
        case .failed:
            VStack(spacing: 10) {
                Text("My Day couldn't be loaded right now.")
                    .font(.system(size: 15))
                    .foregroundStyle(Color.nx.dim)
                Button("Try again") { Task { await store.loadMyDay(force: true) } }
                    .foregroundStyle(Color.nx.brand)
                    .buttonStyle(.borderless)
            }
            .frame(maxWidth: .infinity)
            .padding(NXSpace.cardPad)
            .nexusCard()
        case .ready:
            EmptyStateView(systemImage: "sun.max", tint: Color.nx.orange, headline: "Nothing planned for today yet",
                           message: "Add a task above, or pick from Suggestions: what's overdue, due tomorrow and in progress.")
                .frame(maxWidth: .infinity)
                .nexusCard()
        case .idle, .loading:
            ProgressView().frame(maxWidth: .infinity).padding(24)
        }
    }

    /// "Thursday, November 20".
    static func dateLabel(_ day: String) -> String {
        TaskDay.date(from: day)?.formatted(.dateTime.weekday(.wide).month(.wide).day()) ?? day
    }

    /// "yesterday", "Monday", "Nov 3".
    static func dayName(_ day: String) -> String {
        let label = TaskDay.label(for: day)
        return label == "Yesterday" ? "yesterday" : label
    }
}

/// A suggestion: name, project and due, with Add to today / Not today.
private struct MyDaySuggestionRow: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.openTask) private var openTask
    let task: TaskItem
    /// Under the Overdue heading the word is already said: the date alone.
    var overdueGroup = false

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(task.title.isEmpty ? "Untitled task" : task.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.nx.ink)
                    .lineLimit(2)
                let due = DueLabel(task: task)
                let project = store.project(task.projectId)?.name ?? ""
                if !task.dueOn.isEmpty || !project.isEmpty {
                    let sep = task.dueOn.isEmpty || project.isEmpty ? "" : " · "
                    let dueText = task.dueOn.isEmpty ? Text("") : Text(overdueGroup ? TaskDay.label(for: task.dueOn) : due.text).foregroundStyle(due.color)
                    Text("\(dueText)\(sep)\(project)")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.nx.dim)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                Task { await store.addToMyDay(task) }
            } label: {
                Label("Add to today", systemImage: "plus")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.nx.brand)
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(Color.nx.brandTint, in: Capsule())
            }
            .buttonStyle(.borderless)
            .fixedSize()
            Button {
                store.skipSuggestion(task)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.nx.faint)
                    .frame(width: 32, height: 32)
                    .background(Color.nx.bg, in: Circle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Not today")
        }
        .padding(.horizontal, NXSpace.cardPad)
        .padding(.vertical, 10)
        .nexusCard()
        .contentShape(.rect)
        .onTapGesture { openTask(task.id) }
        .accessibilityElement(children: .contain)
    }
}
