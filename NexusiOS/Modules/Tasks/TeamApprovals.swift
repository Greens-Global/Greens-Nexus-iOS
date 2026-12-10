import SwiftUI

// Personal teams and their approval (TeamsView.jsx TeamApprovalAction /
// TeamStatusChip, routers/task_projects.py request_team_approval and
// decide_team_approval). A team made from the Teams screen is its creator's
// own: it hands each member individual project access. A manager approving
// it makes it a workspace team that grants access itself. The server decides
// who may approve; the app offers the buttons and explains a refusal.

extension TaskTeam {
    enum Approval { case personal, pending, approved }

    var approval: Approval {
        switch approvalStatus {
        case "personal": .personal
        case "pending": .pending
        default: .approved
        }
    }
}

private struct TeamDecisionBody: Encodable {
    var decision: String
}

// MARK: - Routes

extension NexusTaskAPI {
    func requestTeamApproval(teamId: String) async throws -> TaskTeam {
        try await client.post("/task-teams/\(teamId)/request-approval")
    }

    func decideTeamApproval(teamId: String, approve: Bool) async throws -> TaskTeam {
        try await client.post("/task-teams/\(teamId)/approval", body: TeamDecisionBody(decision: approve ? "approved" : "rejected"))
    }
}

extension SampleTaskService {
    private func teamIndex(_ id: String) throws -> Int {
        guard let i = teamList.firstIndex(where: { $0.id == id }) else {
            throw NexusAPIError(status: 404, payload: Data(#"{"detail":"Team not found"}"#.utf8))
        }
        return i
    }

    func requestTeamApproval(teamId: String) async throws -> TaskTeam {
        let i = try teamIndex(teamId)
        guard teamList[i].createdById == myEmail else {
            throw NexusAPIError(status: 403, payload: Data(#"{"detail":"Only the person who created this team can ask for it to be approved."}"#.utf8))
        }
        guard teamList[i].approval != .approved else {
            throw NexusAPIError(status: 409, payload: Data(#"{"detail":"This team is already approved."}"#.utf8))
        }
        teamList[i].approvalStatus = "pending"
        teamList[i].requestedAt = ISO8601DateFormatter().string(from: .now)
        return teamList[i]
    }

    /// The sample plays a manager, except on a team the caller made.
    func decideTeamApproval(teamId: String, approve: Bool) async throws -> TaskTeam {
        let i = try teamIndex(teamId)
        guard teamList[i].createdById != myEmail else {
            throw NexusAPIError(status: 403, payload: Data(#"{"detail":"Manager access required"}"#.utf8))
        }
        teamList[i].approvalStatus = approve ? "approved" : "personal"
        teamList[i].decidedById = myEmail
        return teamList[i]
    }
}

// MARK: - Store

extension TasksStore {
    /// Asks for approval, or decides it; throws so the card can explain.
    func requestApproval(_ team: TaskTeam) async throws {
        putTeam(try await service.requestTeamApproval(teamId: team.id))
    }

    func decideApproval(_ team: TaskTeam, approve: Bool) async throws {
        putTeam(try await service.decideTeamApproval(teamId: team.id, approve: approve))
    }
}

// MARK: - Views

/// "Personal" / "Awaiting approval" beside a team's name; nothing when approved.
struct TeamApprovalChip: View {
    let team: TaskTeam

    var body: some View {
        switch team.approval {
        case .approved:
            EmptyView()
        case .pending:
            chip("Awaiting approval", Color.nx.orangeInk)
        case .personal:
            chip("Personal", Color.nx.dim)
        }
    }

    private func chip(_ text: String, _ tint: Color) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.12), in: Capsule())
            .fixedSize()
    }
}

/// The team's approval state and what the viewer can do about it.
struct TeamApprovalCard: View {
    @Environment(TasksStore.self) private var store
    let team: TaskTeam
    @State private var busy: String?
    @State private var problem: String?

    private var isMine: Bool { team.createdById.lowercased() == store.myEmail.lowercased() }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.nx.ink)
                    Text(message).font(.system(size: 14)).foregroundStyle(Color.nx.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            actions
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.nx.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(NXSpace.cardPad)
        .frame(maxWidth: .infinity, alignment: .leading)
        .nexusCard()
    }

    @ViewBuilder
    private var actions: some View {
        switch team.approval {
        case .personal where isMine:
            button("Ask a manager to make this a workspace team", key: "ask", primary: true) {
                try await store.requestApproval(team)
            }
        case .pending where !isMine:
            HStack(spacing: 10) {
                button("Approve team", key: "approve", primary: true) { try await store.decideApproval(team, approve: true) }
                button("Send back", key: "reject", primary: false) { try await store.decideApproval(team, approve: false) }
            }
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private func button(_ title: String, key: String, primary: Bool, run: @escaping () async throws -> Void) -> some View {
        let core = Button {
            Task {
                busy = key
                problem = nil
                do { try await run() } catch { problem = explain(error) }
                busy = nil
            }
        } label: {
            HStack(spacing: 6) {
                if busy == key { ProgressView().controlSize(.small) }
                Text(title).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
        }
        .disabled(busy != nil)
        if primary { core.buttonStyle(.nxPrimary) } else { core.buttonStyle(.nxSecondary) }
    }

    private func explain(_ error: Error) -> String {
        guard let api = error as? NexusAPIError else { return error.localizedDescription }
        if api.isForbidden {
            return team.approval == .pending
                ? "Only a manager can approve or send back a team."
                : (api.detail.isEmpty ? "You can't do that for this team." : api.detail)
        }
        return api.errorDescription ?? "That didn't work."
    }

    private var icon: String {
        switch team.approval {
        case .personal: "person.crop.circle"
        case .pending: "hourglass"
        case .approved: "checkmark.seal.fill"
        }
    }

    private var tint: Color {
        switch team.approval {
        case .personal: Color.nx.dim
        case .pending: Color.nx.orangeInk
        case .approved: Color.nx.greenInk
        }
    }

    private var title: String {
        switch team.approval {
        case .personal: "Personal team"
        case .pending: "Awaiting approval"
        case .approved: "Workspace team"
        }
    }

    private var message: String {
        switch team.approval {
        case .personal:
            isMine ? "Only you can see this team. Its members get project access one by one until a manager approves it."
                   : "This team belongs to \(TaskPeople.displayName(for: team.createdById)). Its members get project access one by one."
        case .pending:
            isMine ? "A manager has been asked to make this a workspace team."
                   : "\(TaskPeople.displayName(for: team.createdById)) asked for this to become a workspace team."
        case .approved:
            "Members get access to the team's projects through the team."
        }
    }
}
