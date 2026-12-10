import SwiftUI

// Projects, sections, portfolios and teams as things a person can change:
// the request bodies and routes behind the project screens. Shapes follow
// routers/task_projects.py (ProjectBody, PortfolioBody, TeamBody) and
// routers/tasks.py (SectionBody, RescheduleBody).

/// A project's current status (task_projects.py PROJECT_STATUSES). The older
/// `in_progress` / `completed` values still arrive and read as On track /
/// Finished.
enum ProjectHealth: String, CaseIterable, Identifiable {
    case notStarted = "not_started"
    case onTrack = "on_track"
    case atRisk = "at_risk"
    case offTrack = "off_track"
    case finished

    var id: String { rawValue }

    init?(rawValue: String) {
        switch rawValue {
        case "not_started", "": self = .notStarted
        case "on_track", "in_progress": self = .onTrack
        case "at_risk": self = .atRisk
        case "off_track": self = .offTrack
        case "finished", "completed": self = .finished
        default: return nil
        }
    }

    var label: String {
        switch self {
        case .notStarted: "Not started"
        case .onTrack: "On track"
        case .atRisk: "At risk"
        case .offTrack: "Off track"
        case .finished: "Finished"
        }
    }

    var color: Color {
        switch self {
        case .notStarted: Color(hex: "#64748B")
        case .onTrack: Color.nx.greenInk
        case .atRisk: Color.nx.orange
        case .offTrack: Color.nx.red
        case .finished: Color.nx.faint
        }
    }
}

/// A custom section in a project (`/tasks/meta/sections`). Only `custom`
/// sections are shown; the others are kept Asana imports.
struct TaskSection: Identifiable, Hashable, Decodable {
    var id: String
    var projectId: String
    var name: String
    var position: Int = 0
    var custom: Bool = true
    var createdAt: String = ""

    enum CodingKeys: String, CodingKey { case id, projectId, name, position, custom, createdAt }

    init(id: String, projectId: String, name: String, position: Int, custom: Bool = true) {
        self.id = id
        self.projectId = projectId
        self.name = name
        self.position = position
        self.custom = custom
        self.createdAt = ISO8601DateFormatter().string(from: .now)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        projectId = c.text(.projectId)
        name = c.text(.name)
        position = c.integer(.position)
        custom = c.value(.custom, false)
        createdAt = c.text(.createdAt)
    }
}

/// `POST` / `PATCH /task-projects`: only set fields are sent.
struct ProjectBody: Encodable {
    var name: String?
    var description: String?
    var color: String?
    var memberIds: [String]?
    var portfolioId: String?
    var accessLevel: String?
    var status: String?
    var statusNote: String?
    var startOn: String?
    var dueOn: String?
    var archived: Bool?

    enum CodingKeys: String, CodingKey {
        case name, description, color, status, archived
        case memberIds = "member_emails"
        case portfolioId = "portfolio_id"
        case accessLevel = "access_level"
        case statusNote = "status_note"
        case startOn = "start_on"
        case dueOn = "due_on"
    }
}

/// `POST` / `PATCH /task-portfolios`.
struct PortfolioBody: Encodable {
    var name: String?
    var description: String?
    var color: String?
    var parentId: String?
    var projectIds: [String]?
    var archived: Bool?

    enum CodingKeys: String, CodingKey {
        case name, description, color, archived
        case parentId = "parent_id"
        case projectIds = "project_ids"
    }
}

/// `POST` / `PATCH /task-teams`.
struct TeamBody: Encodable {
    var name: String?
    var color: String?
    var projectIds: [String]?
    var memberIds: [String]?

    enum CodingKeys: String, CodingKey {
        case name, color
        case projectIds = "project_ids"
        case memberIds = "member_emails"
    }
}

/// `POST /tasks/meta/sections` and its PATCH (name or position alone).
struct SectionBody: Encodable {
    var projectId: String?
    var name: String?
    var position: Int?
    var custom: Bool?

    enum CodingKeys: String, CodingKey {
        case name, position, custom
        case projectId = "project_id"
    }
}

/// `POST /tasks/{id}/reschedule` answers the task and whatever moved with it.
private struct RescheduleReply: Decodable {
    var task: TaskItem
}

private struct RescheduleBody: Encodable {
    var startOn: String
    var dueOn: String
    var cascade = true

    enum CodingKeys: String, CodingKey {
        case cascade
        case startOn = "start_on"
        case dueOn = "due_on"
    }
}

// MARK: - Live routes

extension NexusTaskAPI {
    func createProject(_ body: ProjectBody) async throws -> TaskProject { try await client.post("/task-projects", body: body) }
    func updateProject(id: String, _ body: ProjectBody) async throws -> TaskProject { try await client.patch("/task-projects/\(id)", body: body) }
    func deleteProject(id: String) async throws { try await client.fire("DELETE", "/task-projects/\(id)") }
    func setFollowing(projectId: String, _ follow: Bool) async throws -> TaskProject {
        try await client.send(follow ? "POST" : "DELETE", "/task-projects/\(projectId)/follow", query: [:], body: EmptyBody?.none)
    }

    func fetchSections() async throws -> [TaskSection] { try await client.get("/tasks/meta/sections") }
    func createSection(_ body: SectionBody) async throws -> TaskSection { try await client.post("/tasks/meta/sections", body: body) }
    func updateSection(id: String, _ body: SectionBody) async throws { try await client.fire("PATCH", "/tasks/meta/sections/\(id)", body: body) }
    func deleteSection(id: String) async throws { try await client.delete("/tasks/meta/sections/\(id)") }

    func createPortfolio(_ body: PortfolioBody) async throws -> TaskPortfolio { try await client.post("/task-portfolios", body: body) }
    func updatePortfolio(id: String, _ body: PortfolioBody) async throws -> TaskPortfolio { try await client.patch("/task-portfolios/\(id)", body: body) }
    func deletePortfolio(id: String) async throws { try await client.delete("/task-portfolios/\(id)") }

    func createTeam(_ body: TeamBody) async throws -> TaskTeam { try await client.post("/task-teams", body: body) }
    func updateTeam(id: String, _ body: TeamBody) async throws -> TaskTeam { try await client.patch("/task-teams/\(id)", body: body) }
    func deleteTeam(id: String) async throws { try await client.delete("/task-teams/\(id)") }

    func reschedule(taskId: String, startOn: String, dueOn: String) async throws -> TaskItem {
        let reply: RescheduleReply = try await client.post("/tasks/\(taskId)/reschedule",
                                                           body: RescheduleBody(startOn: startOn, dueOn: dueOn))
        return reply.task
    }
}

// MARK: - Sample routes

extension SampleTaskService {
    private func missing(_ what: String) -> NexusAPIError {
        NexusAPIError(status: 404, payload: Data(#"{"detail":"\#(what) not found"}"#.utf8))
    }

    func createProject(_ body: ProjectBody) async throws -> TaskProject {
        var p = TaskProject(id: UUID().uuidString, name: body.name ?? "Untitled project", color: body.color ?? "",
                            ownerId: myEmail, memberIds: Array(Set((body.memberIds ?? []) + [myEmail])), dueOn: body.dueOn ?? "")
        p.description = body.description ?? ""
        p.startOn = body.startOn ?? ""
        p.accessLevel = body.accessLevel ?? "restricted"
        p.portfolioId = body.portfolioId ?? ""
        projects.append(p)
        return p
    }

    func updateProject(id: String, _ body: ProjectBody) async throws -> TaskProject {
        guard let i = projects.firstIndex(where: { $0.id == id }) else { throw missing("Project") }
        var p = projects[i]
        if let v = body.name { p.name = v }
        if let v = body.description { p.description = v }
        if let v = body.color { p.color = v }
        if let v = body.memberIds { p.memberIds = v }
        if let v = body.portfolioId { p.portfolioId = v }
        if let v = body.accessLevel { p.accessLevel = v }
        if let v = body.startOn { p.startOn = v }
        if let v = body.dueOn { p.dueOn = v }
        if let v = body.archived { p.archived = v }
        if let v = body.statusNote { p.statusNote = String(v.prefix(300)) }
        if let raw = body.status, let v = ProjectHealth(rawValue: raw) {
            p.status = v
            p.statusSetBy = myEmail
            p.statusSetAt = ISO8601DateFormatter().string(from: .now)
        }
        projects[i] = p
        return p
    }

    /// To the Recycle Bin with every task in it, as the server does.
    func deleteProject(id: String) async throws {
        guard let p = projects.first(where: { $0.id == id }) else { throw missing("Project") }
        let inside = Set(tasks.filter { $0.projectId == id }.map(\.id))
        let going = tasks.filter { inside.contains($0.id) || inside.contains($0.parentTaskId) }
        tasks.removeAll { inside.contains($0.id) || inside.contains($0.parentTaskId) }
        projects.removeAll { $0.id == id }
        bin(.project(p), name: p.name, detail: going.isEmpty ? "" : "\(going.count) task\(going.count == 1 ? "" : "s") binned with it", with: going)
    }

    func setFollowing(projectId: String, _ follow: Bool) async throws -> TaskProject {
        guard let i = projects.firstIndex(where: { $0.id == projectId }) else { throw missing("Project") }
        projects[i].followerIds.removeAll { $0 == myEmail }
        if follow { projects[i].followerIds.append(myEmail) }
        return projects[i]
    }

    func fetchSections() async throws -> [TaskSection] { sections }

    func createSection(_ body: SectionBody) async throws -> TaskSection {
        let s = TaskSection(id: UUID().uuidString, projectId: body.projectId ?? "", name: body.name ?? "Section",
                            position: body.position ?? 0, custom: body.custom ?? true)
        sections.append(s)
        return s
    }

    func updateSection(id: String, _ body: SectionBody) async throws {
        guard let i = sections.firstIndex(where: { $0.id == id }) else { throw missing("Section") }
        if let v = body.name { sections[i].name = v }
        if let v = body.position { sections[i].position = v }
    }

    func deleteSection(id: String) async throws {
        sections.removeAll { $0.id == id }
        // The server files the section's tasks under No Section.
        for task in try await fetchTasks(since: "").tasks where task.sectionId == id {
            _ = try await updateTask(id: task.id, patch: TaskPatch(sectionId: ""))
        }
    }

    func createPortfolio(_ body: PortfolioBody) async throws -> TaskPortfolio {
        var p = TaskPortfolio(id: UUID().uuidString, name: body.name ?? "Portfolio", color: body.color ?? "",
                              ownerId: myEmail, parentId: body.parentId ?? "", projectIds: body.projectIds ?? [])
        p.description = body.description ?? ""
        portfolioList.append(p)
        return p
    }

    func updatePortfolio(id: String, _ body: PortfolioBody) async throws -> TaskPortfolio {
        guard let i = portfolioList.firstIndex(where: { $0.id == id }) else { throw missing("Portfolio") }
        if let v = body.name { portfolioList[i].name = v }
        if let v = body.description { portfolioList[i].description = v }
        if let v = body.color { portfolioList[i].color = v }
        if let v = body.parentId { portfolioList[i].parentId = v }
        if let v = body.projectIds { portfolioList[i].projectIds = v }
        if let v = body.archived { portfolioList[i].archived = v }
        return portfolioList[i]
    }

    func deletePortfolio(id: String) async throws {
        guard let p = portfolioList.first(where: { $0.id == id }) else { throw missing("Portfolio") }
        portfolioList.removeAll { $0.id == id }
        bin(.portfolio(p), name: p.name, detail: p.parentId.isEmpty ? "" : "Sub-portfolio")
    }

    func createTeam(_ body: TeamBody) async throws -> TaskTeam {
        var t = TaskTeam(id: UUID().uuidString, name: body.name ?? "Team", color: body.color ?? "",
                         projectIds: body.projectIds ?? [], memberIds: Array(Set((body.memberIds ?? []) + [myEmail])))
        // A team made here is its creator's own until a manager approves it.
        t.approvalStatus = "personal"
        t.createdById = myEmail
        teamList.append(t)
        return t
    }

    func updateTeam(id: String, _ body: TeamBody) async throws -> TaskTeam {
        guard let i = teamList.firstIndex(where: { $0.id == id }) else { throw missing("Team") }
        if let v = body.name { teamList[i].name = v }
        if let v = body.color { teamList[i].color = v }
        if let v = body.projectIds { teamList[i].projectIds = v }
        if let v = body.memberIds { teamList[i].memberIds = v }
        return teamList[i]
    }

    func deleteTeam(id: String) async throws {
        guard let t = teamList.first(where: { $0.id == id }) else { throw missing("Team") }
        teamList.removeAll { $0.id == id }
        bin(.team(t), name: t.name)
    }

    func reschedule(taskId: String, startOn: String, dueOn: String) async throws -> TaskItem {
        try await updateTask(id: taskId, patch: TaskPatch(startOn: startOn, dueOn: dueOn))
    }
}
