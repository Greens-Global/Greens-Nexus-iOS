import SwiftUI

// The Recycle Bin (routers/task_projects.py list_recycle_bin, ManageView's
// Recycle Bin tab): tasks, projects, portfolios, teams and templates that were
// deleted, until the retention sweep takes them. Outside Manage the web asks
// for `scope=mine` (what you deleted, plus tasks assigned to you), and so does
// the app: the unscoped list is refused to anyone below manager.

/// One row of `GET /task-recycle`.
struct RecycleItem: Identifiable, Hashable, Decodable {
    /// task · project · portfolio · team · template · task_template
    var kind: String
    var itemId: String
    var name: String
    var detail: String = ""
    var deletedAt: String = ""
    var deletedBy: String = ""
    /// When the sweep removes it for good ("" = kept until deleted by hand).
    var purgeAt: String = ""

    var id: String { "\(kind):\(itemId)" }

    enum CodingKeys: String, CodingKey { case kind, id, name, detail, deletedAt, deletedBy, purgeAt }

    init(kind: String, itemId: String, name: String, detail: String = "", deletedAt: String, deletedBy: String, purgeAt: String = "") {
        self.kind = kind
        self.itemId = itemId
        self.name = name
        self.detail = detail
        self.deletedAt = deletedAt
        self.deletedBy = deletedBy
        self.purgeAt = purgeAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = c.text(.kind, "task")
        itemId = c.text(.id)
        name = c.text(.name, "Untitled")
        detail = c.text(.detail)
        deletedAt = c.text(.deletedAt)
        deletedBy = c.text(.deletedBy)
        purgeAt = c.text(.purgeAt)
    }

    /// The list's group, in the order the groups are shown.
    static let kinds: [(String, String, String)] = [
        ("task", "Tasks", "checkmark.circle"),
        ("project", "Projects", "folder"),
        ("portfolio", "Portfolios", "briefcase"),
        ("team", "Teams", "person.3"),
        ("template", "Project templates", "doc.on.doc"),
        ("task_template", "Task templates", "doc.text"),
    ]

    var systemImage: String { Self.kinds.first { $0.0 == kind }?.2 ?? "trash" }
}

private struct RestoreReply: Decodable {
    var restored: Int
    enum CodingKeys: String, CodingKey { case restored }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        restored = c.integer(.restored, 1)
    }
}

// MARK: - Live routes

extension NexusTaskAPI {
    func fetchRecycleBin() async throws -> [RecycleItem] {
        try await client.get("/task-recycle", query: ["scope": "mine"])
    }

    func restoreRecycled(kind: String, id: String) async throws -> Int {
        let reply: RestoreReply = try await client.post("/task-recycle/\(kind)/\(id)/restore")
        return reply.restored
    }

    func purgeRecycled(kind: String, id: String) async throws {
        try await client.delete("/task-recycle/\(kind)/\(id)")
    }
}

// MARK: - Sample routes

/// What the sample keeps of a deleted row, so Restore can put it back.
enum SampleBinnedRow {
    case task(TaskItem)
    case project(TaskProject)
    case portfolio(TaskPortfolio)
    case team(TaskTeam)

    var kind: String {
        switch self {
        case .task: "task"
        case .project: "project"
        case .portfolio: "portfolio"
        case .team: "team"
        }
    }

    var id: String {
        switch self {
        case .task(let t): t.id
        case .project(let p): p.id
        case .portfolio(let p): p.id
        case .team(let t): t.id
        }
    }
}

struct SampleBinned {
    var item: RecycleItem
    var row: SampleBinnedRow
    /// Rows that went with it (a project's tasks, a task's subtasks).
    var with: [TaskItem] = []

    /// One task already in the bin, so the screen has something to show.
    static let seed: [SampleBinned] = {
        let at = ISO8601DateFormatter().string(from: .now.addingTimeInterval(-2 * 86_400))
        let purge = ISO8601DateFormatter().string(from: .now.addingTimeInterval(88 * 86_400))
        var t = TaskItem(id: "t-binned", title: "Old supplier list")
        t.assigneeIds = ["me@nexus.app"]
        t.projectId = "p-audit"
        t.createdBy = "me@nexus.app"
        return [SampleBinned(item: RecycleItem(kind: "task", itemId: t.id, name: t.title, detail: "Quarterly audit",
                                               deletedAt: at, deletedBy: "me@nexus.app", purgeAt: purge),
                             row: .task(t))]
    }()
}

extension SampleTaskService {
    /// Files a deleted row in the bin, the way the server stamps it.
    func bin(_ row: SampleBinnedRow, name: String, detail: String = "", with: [TaskItem] = []) {
        let f = ISO8601DateFormatter()
        let item = RecycleItem(kind: row.kind, itemId: row.id, name: name, detail: detail,
                               deletedAt: f.string(from: .now), deletedBy: myEmail,
                               purgeAt: f.string(from: .now.addingTimeInterval(90 * 86_400)))
        recycleBin.append(SampleBinned(item: item, row: row, with: with))
    }

    func fetchRecycleBin() async throws -> [RecycleItem] {
        recycleBin.map(\.item).sorted { $0.deletedAt > $1.deletedAt }
    }

    private func binIndex(_ kind: String, _ id: String) throws -> Int {
        guard let i = recycleBin.firstIndex(where: { $0.item.kind == kind && $0.item.itemId == id }) else {
            throw NexusAPIError(status: 404, payload: Data(#"{"detail":"That item isn't in the Recycle Bin"}"#.utf8))
        }
        return i
    }

    func restoreRecycled(kind: String, id: String) async throws -> Int {
        let i = try binIndex(kind, id)
        let binned = recycleBin.remove(at: i)
        switch binned.row {
        case .task(let t):
            tasks.append(t)
            if !t.parentTaskId.isEmpty, let p = tasks.firstIndex(where: { $0.id == t.parentTaskId }) {
                tasks[p].subtaskIds.append(t.id)
            }
        case .project(let p): projects.append(p)
        case .portfolio(let p): portfolioList.append(p)
        case .team(let t): teamList.append(t)
        }
        tasks.append(contentsOf: binned.with)
        return 1 + binned.with.count
    }

    func purgeRecycled(kind: String, id: String) async throws {
        recycleBin.remove(at: try binIndex(kind, id))
    }
}

// MARK: - Screen

/// The caller's Recycle Bin, grouped by kind. Swipe right to restore, left to
/// delete for good (asked first). Restoring re-reads the workspace.
struct RecycleBinView: View {
    @Environment(TasksStore.self) private var store
    @State private var items: [RecycleItem] = []
    @State private var loaded = false
    @State private var loadError: String?
    @State private var purging: RecycleItem?
    @State private var working: Set<String> = []
    @State private var notice: String?

    var body: some View {
        List {
            if store.isSample { SampleDataNotice().cardRow() }
            Section {
                Text("What you deleted, and deleted tasks that were assigned to you. Swipe right to restore, left to delete for good. Items are removed for good after the retention period.")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.nx.dim)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: NXSpace.gutter, bottom: 4, trailing: NXSpace.gutter))
            }
            ForEach(RecycleItem.kinds, id: \.0) { kind, title, _ in
                let rows = items.filter { $0.kind == kind }
                if !rows.isEmpty {
                    Section("\(title) (\(rows.count))") {
                        ForEach(rows) { row($0) }
                    }
                }
            }
        }
        .overlay {
            if !loaded {
                ProgressView()
            } else if let loadError {
                LoadErrorView(message: loadError) { await load() }
            } else if items.isEmpty {
                ContentUnavailableView("Recycle Bin is empty", systemImage: "trash",
                                       description: Text("Deleted tasks, projects, portfolios and teams show up here."))
            }
        }
        .navigationTitle("Recycle Bin")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
        .alert("Delete \"\(purging?.name ?? "")\" for good?", isPresented: Binding(get: { purging != nil }, set: { if !$0 { purging = nil } }),
               presenting: purging) { item in
            Button("Delete forever", role: .destructive) { Task { await purge(item) } }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text(item.kind == "project" ? "The project and the tasks binned with it are removed. This can't be undone." : "This can't be undone.")
        }
        .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    private func row(_ item: RecycleItem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: item.systemImage)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.nx.dim)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color.nx.ink)
                    .lineLimit(2)
                if !item.detail.isEmpty {
                    Text(item.detail).font(NXType.caption).foregroundStyle(Color.nx.dim).lineLimit(1)
                }
                Text(meta(item)).font(NXType.caption).foregroundStyle(Color.nx.faint).lineLimit(2)
            }
            Spacer(minLength: 0)
            if working.contains(item.id) { ProgressView() }
        }
        .padding(.vertical, 2)
        .swipeActions(edge: .leading) {
            Button("Restore", systemImage: "arrow.uturn.backward") { Task { await restore(item) } }
                .tint(Color.nx.green)
        }
        .swipeActions(edge: .trailing) {
            Button("Delete forever", systemImage: "trash") { purging = item }
                .tint(Color.nx.red)
        }
        .contextMenu {
            Button("Restore", systemImage: "arrow.uturn.backward") { Task { await restore(item) } }
            Button("Delete forever", systemImage: "trash", role: .destructive) { purging = item }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Restore") { Task { await restore(item) } }
        .accessibilityAction(named: "Delete forever") { purging = item }
    }

    /// "Deleted 2 days ago by You · Gone for good Feb 18"
    private func meta(_ item: RecycleItem) -> String {
        var parts: [String] = []
        if let at = TaskDay.timestamp(from: item.deletedAt) {
            let by = item.deletedBy.isEmpty ? "" : " by \(item.deletedBy == store.myEmail ? "you" : TaskPeople.displayName(for: item.deletedBy))"
            parts.append("Deleted \(at.formatted(.relative(presentation: .named)))\(by)")
        }
        if let purge = TaskDay.timestamp(from: item.purgeAt) {
            parts.append("Gone for good \(purge.formatted(.dateTime.month(.abbreviated).day()))")
        }
        return parts.joined(separator: " · ")
    }

    private func load() async {
        do {
            items = try await store.service.fetchRecycleBin()
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
        loaded = true
    }

    private func restore(_ item: RecycleItem) async {
        working.insert(item.id)
        defer { working.remove(item.id) }
        do {
            let n = try await store.service.restoreRecycled(kind: item.kind, id: item.itemId)
            withAnimation(.snappy) { items.removeAll { $0.id == item.id } }
            await store.load()
            if n > 1 { notice = "Restored \"\(item.name)\" and \(n - 1) more." }
        } catch {
            notice = error.localizedDescription
        }
    }

    private func purge(_ item: RecycleItem) async {
        working.insert(item.id)
        defer { working.remove(item.id) }
        do {
            try await store.service.purgeRecycled(kind: item.kind, id: item.itemId)
            withAnimation(.snappy) { items.removeAll { $0.id == item.id } }
        } catch {
            notice = error.localizedDescription
        }
    }
}

#Preview {
    @Previewable @State var store = TasksStore(service: SampleTaskService())
    NavigationStack {
        RecycleBinView()
    }
    .environment(store)
}
