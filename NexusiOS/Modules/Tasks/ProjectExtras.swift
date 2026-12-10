import SwiftUI

// The Projects list's search and filter, Duplicate project, and a project's
// followers (ProjectsView.jsx, TemplatesView.jsx's copy dialog,
// ProjectFollow.jsx). Shapes follow routers/task_projects.py
// (DuplicateProjectBody, FollowerBody).

/// Which projects the list shows (ProjectsView.jsx archiveFilter).
enum ProjectListFilter: String, CaseIterable, Identifiable {
    case active, archived, all, following
    var id: String { rawValue }

    var title: String {
        switch self {
        case .active: "Active"
        case .archived: "Archived"
        case .all: "All"
        case .following: "Following"
        }
    }

    func admits(_ project: TaskProject, me: String) -> Bool {
        switch self {
        case .active: !project.archived
        case .archived: project.archived
        case .all: true
        case .following: !project.archived && project.isFollowed(by: me)
        }
    }
}

/// `POST /task-projects/{id}/duplicate`. A copy keeps the original's
/// settings; the flags choose what it carries. A blank name becomes
/// "<name> (copy)" on the server.
struct DuplicateProjectBody: Encodable {
    var name: String?
    var includeTasks = true
    var includeSubtasks = true
    var includeCompleted = false
    var includeAssignees = true
    var includeMembers = true
    var includeDates = true
    var resetStatus = true

    enum CodingKeys: String, CodingKey {
        case name
        case includeTasks = "include_tasks"
        case includeSubtasks = "include_subtasks"
        case includeCompleted = "include_completed"
        case includeAssignees = "include_assignees"
        case includeMembers = "include_members"
        case includeDates = "include_dates"
        case resetStatus = "reset_status"
    }
}

extension TaskProject {
    /// Who may add or remove other followers: the server asks for editor
    /// (require_project_access "editor"); the app knows owner and members,
    /// so it offers it to them and lets the server say no to a viewer.
    func mayManageFollowers(_ email: String) -> Bool {
        let me = email.lowercased()
        return ownerId.lowercased() == me || memberIds.contains { $0.lowercased() == me }
    }
}

// MARK: - Live routes

extension NexusTaskAPI {
    func duplicateProject(id: String, _ body: DuplicateProjectBody) async throws -> TaskProject {
        try await client.post("/task-projects/\(id)/duplicate", body: body)
    }

    func addProjectFollower(projectId: String, email: String) async throws -> TaskProject {
        try await client.post("/task-projects/\(projectId)/followers", body: ["email": JSONValue.string(email)])
    }

    func removeProjectFollower(projectId: String, email: String) async throws -> TaskProject {
        let who = email.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? email
        return try await client.send("DELETE", "/task-projects/\(projectId)/followers/\(who)", query: [:], body: EmptyBody?.none)
    }
}

// MARK: - Sample routes

extension SampleTaskService {
    private func sampleProject(_ id: String) throws -> Int {
        guard let i = projects.firstIndex(where: { $0.id == id }) else {
            throw NexusAPIError(status: 404, payload: Data(#"{"detail":"Project not found"}"#.utf8))
        }
        return i
    }

    func duplicateProject(id: String, _ body: DuplicateProjectBody) async throws -> TaskProject {
        let src = projects[try sampleProject(id)]
        var copy = src
        copy.id = UUID().uuidString
        let name = (body.name ?? "").trimmingCharacters(in: .whitespaces)
        copy.name = name.isEmpty ? "\(src.name) (copy)" : name
        copy.followerIds = []
        copy.archived = false
        if !body.includeMembers { copy.memberIds = [myEmail] }
        copy.ownerId = myEmail
        if body.resetStatus {
            copy.status = .notStarted
            copy.statusNote = ""
            copy.statusSetAt = ""
            copy.statusSetBy = ""
        }
        projects.append(copy)
        // Sections first, so the copied tasks can keep theirs.
        var sectionMap: [String: String] = [:]
        for s in sections where s.projectId == id {
            let made = TaskSection(id: UUID().uuidString, projectId: copy.id, name: s.name, position: s.position, custom: s.custom)
            sections.append(made)
            sectionMap[s.id] = made.id
        }
        guard body.includeTasks else { return copy }
        let top = tasks.filter { $0.projectId == id && $0.parentTaskId.isEmpty && (body.includeCompleted || !$0.completed) }
        var idMap: [String: String] = [:]
        func clone(_ t: TaskItem, parent: String) -> TaskItem {
            var n = t
            n.id = UUID().uuidString
            idMap[t.id] = n.id
            n.parentTaskId = parent
            n.projectId = parent.isEmpty ? copy.id : ""
            n.sectionId = sectionMap[t.sectionId] ?? ""
            n.subtaskIds = []
            n.commentIds = []
            n.attachmentIds = []
            n.followerIds = []
            n.createdBy = myEmail
            n.createdAt = ISO8601DateFormatter().string(from: .now)
            if body.resetStatus { n.status = .notStarted; n.completed = false; n.completedAt = "" }
            if !body.includeAssignees { n.assigneeIds = [] }
            if !body.includeDates { n.dueOn = ""; n.startOn = "" }
            n.dueAgreement = ""
            n.dueProposal = nil
            return n
        }
        for t in top {
            var parent = clone(t, parent: "")
            if body.includeSubtasks {
                for sub in tasks where sub.parentTaskId == t.id && (body.includeCompleted || !sub.completed) {
                    let s = clone(sub, parent: parent.id)
                    parent.subtaskIds.append(s.id)
                    tasks.append(s)
                }
            }
            tasks.append(parent)
        }
        return copy
    }

    func addProjectFollower(projectId: String, email: String) async throws -> TaskProject {
        let i = try sampleProject(projectId)
        let who = email.trimmingCharacters(in: .whitespaces).lowercased()
        guard !who.isEmpty else { throw NexusAPIError(status: 422, payload: Data(#"{"detail":"Pick a person to add."}"#.utf8)) }
        guard !projects[i].archived else {
            throw NexusAPIError(status: 422, payload: Data(#"{"detail":"This project is archived. Restore it to add followers."}"#.utf8))
        }
        guard projects[i].mayManageFollowers(myEmail) else {
            throw NexusAPIError(status: 403, payload: Data(#"{"detail":"You need edit access to this project to add followers."}"#.utf8))
        }
        if !projects[i].followerIds.contains(who) { projects[i].followerIds.append(who) }
        return projects[i]
    }

    func removeProjectFollower(projectId: String, email: String) async throws -> TaskProject {
        let i = try sampleProject(projectId)
        guard projects[i].mayManageFollowers(myEmail) else {
            throw NexusAPIError(status: 403, payload: Data(#"{"detail":"You need edit access to this project to remove followers."}"#.utf8))
        }
        projects[i].followerIds.removeAll { $0 == email.lowercased() }
        return projects[i]
    }
}

// MARK: - Store

extension TasksStore {
    /// Makes the copy, then re-reads so its tasks arrive. Answers the copy.
    func duplicateProject(_ id: String, _ body: DuplicateProjectBody) async -> TaskProject? {
        do {
            let made = try await service.duplicateProject(id: id, body)
            putProject(made)
            await load()
            return made
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    /// Adds or removes another follower; throws so the sheet can say why.
    func setFollower(_ project: TaskProject, _ email: String, following: Bool) async throws {
        let saved = following
            ? try await service.addProjectFollower(projectId: project.id, email: email)
            : try await service.removeProjectFollower(projectId: project.id, email: email)
        putProject(saved)
    }
}

// MARK: - Duplicate sheet

/// The copy dialog: a name and what to carry across.
struct DuplicateProjectSheet: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let project: TaskProject
    /// Called with the copy once it exists.
    var onDone: (TaskProject) -> Void = { _ in }

    @State private var options = DuplicateProjectBody()
    @State private var name = ""
    @State private var saving = false

    var body: some View {
        let count = store.tasks(inProject: project.id).count
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .submitLabel(.done)
                } footer: {
                    Text("The copy keeps the project's settings, sections and fields.")
                }
                Section("Include") {
                    Toggle("Tasks (\(count))", isOn: $options.includeTasks)
                    Group {
                        Toggle("Subtasks", isOn: $options.includeSubtasks)
                        Toggle("Completed tasks", isOn: $options.includeCompleted)
                        Toggle("Assignees", isOn: $options.includeAssignees)
                        Toggle("Dates", isOn: $options.includeDates)
                        Toggle("Start every task as Not started", isOn: $options.resetStatus)
                    }
                    .disabled(!options.includeTasks)
                    Toggle("Members", isOn: $options.includeMembers)
                }
            }
            .navigationTitle("Duplicate project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button("Duplicate") { Task { await save() } }
                            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .onAppear { if name.isEmpty { name = "\(project.name) (copy)" } }
        }
        .presentationDetents([.large])
        .presentationCornerRadius(NXRadius.sheet)
        .tint(Color.nx.brand)
    }

    private func save() async {
        saving = true
        var b = options
        b.name = name.trimmingCharacters(in: .whitespaces)
        let made = await store.duplicateProject(project.id, b)
        saving = false
        if let made {
            dismiss()
            onDone(made)
        }
    }
}

// MARK: - Followers sheet

/// Who follows the project. Owners and members can add and remove others;
/// anyone can follow or unfollow themselves.
struct ProjectFollowersSheet: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let projectId: String
    @State private var adding = false
    @State private var problem: String?
    @State private var busy: String?

    var body: some View {
        let project = store.project(projectId)
        let followers = project?.followerIds ?? []
        let manage = project?.mayManageFollowers(store.myEmail) ?? false
        let me = store.myEmail
        NavigationStack {
            List {
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                        .foregroundStyle(Color.nx.red)
                }
                Section {
                    if followers.isEmpty {
                        Text("No one follows this project yet.")
                            .foregroundStyle(Color.nx.dim)
                    }
                    ForEach(followers, id: \.self) { email in
                        HStack(spacing: 12) {
                            PersonAvatar(email: email, size: 32)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(email == me ? "You" : TaskPeople.displayName(for: email))
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(Color.nx.ink)
                                Text(email).font(NXType.caption).foregroundStyle(Color.nx.dim)
                            }
                            Spacer()
                            if busy == email { ProgressView() }
                        }
                        .swipeActions(edge: .trailing) {
                            if manage || email == me {
                                Button("Remove", systemImage: "person.badge.minus", role: .destructive) {
                                    if let project { Task { await change(project, email, following: false) } }
                                }
                            }
                        }
                    }
                } footer: {
                    Text("Followers hear about new tasks, completions and comments in the project. Following doesn't give access.")
                }
                if let project, !project.archived {
                    Section {
                        if !followers.contains(me) {
                            Button("Follow this project", systemImage: "bell") {
                                Task { await change(project, me, following: true) }
                            }
                        }
                        if manage {
                            Button("Add follower", systemImage: "person.badge.plus") { adding = true }
                        }
                    }
                }
            }
            .navigationTitle("Followers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(isPresented: $adding) {
                PeoplePickerSheet(title: "Add follower", single: true, selected: []) { picked in
                    guard let email = picked.first, let project else { return }
                    Task { await change(project, email, following: true) }
                }
                .environment(store)
            }
        }
        .presentationDetents([.medium, .large])
        .presentationCornerRadius(NXRadius.sheet)
        .tint(Color.nx.brand)
    }

    /// Yourself through Follow / Unfollow (no role needed); anyone else
    /// through the followers route.
    private func change(_ project: TaskProject, _ email: String, following: Bool) async {
        busy = email
        defer { busy = nil }
        problem = nil
        if email == store.myEmail {
            await store.setFollowing(project, following)
            return
        }
        do {
            try await store.setFollower(project, email, following: following)
        } catch let error as NexusAPIError where error.isForbidden {
            problem = "Only the project's owner or an editor can change its followers."
        } catch {
            problem = error.localizedDescription
        }
    }
}
