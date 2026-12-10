import Foundation

/// Everything the Tickets module reads and writes. `NexusTicketAPI` talks to
/// the Nexus backend (the same routes as frontend/src/api.js);
/// `SampleTicketService` keeps sample data in memory until sign-in exists.
protocol TicketService: Sendable {
    /// Email of the signed-in person.
    var myEmail: String { get }
    /// True when the data is sample data, so screens can say so.
    var isSample: Bool { get }

    /// The whole list the server lets this person see (desk: everything;
    /// anyone else: tickets they raised, own, watch or approve).
    func fetchTickets() async throws -> [Ticket]
    func fetchAccess() async throws -> TicketAccess
    func createTicket(_ ticket: NewTicket) async throws -> Ticket
    func updateTicket(id: String, patch: TicketPatch) async throws -> Ticket
    func fetchComments(ticketId: String) async throws -> [TicketComment]
    func fetchAttachments(ticketId: String) async throws -> [TicketAttachment]
    /// Clears the requester's unread marker; failures are not worth surfacing.
    func markSeen(ticketId: String) async throws

    /// The history log, newest first.
    func fetchActivity(ticketId: String) async throws -> [TicketActivityEntry]
    /// Stores the file, then records it on the ticket.
    func uploadAttachment(ticketId: String, name: String, data: Data, mimeType: String, kind: String) async throws -> TicketAttachment
    /// Whoever attached it, or a manager (the server decides).
    func deleteAttachment(id: String) async throws
    /// The file's bytes, for Quick Look.
    func attachmentData(_ file: TicketAttachment) async throws -> Data
    /// The named approver approves or rejects (a reason is required to reject).
    func decideApproval(ticketId: String, approve: Bool, note: String) async throws -> Ticket
    /// The desk routes a request that needs sign-off to its approver.
    func requestApproval(ticketId: String, approverEmail: String, note: String) async throws -> Ticket
    /// Alerts the department head; the requester only once the SLA has passed.
    func escalate(ticketId: String) async throws

    /// Links two tickets (desk only); the reply is this ticket.
    func addLink(ticketId: String, otherId: String, type: TicketLinkType) async throws -> Ticket
    func removeLink(ticketId: String, otherId: String) async throws -> Ticket
    /// The agent's own replies plus the shared ones of the ticket's company.
    func fetchSavedReplies(companyId: String) async throws -> [TicketSavedReply]
    /// Counts a use (the desk's Manage list sorts by it); fire and forget.
    func markSavedReplyUsed(id: String) async throws
    /// One call makes the task and lists it on the ticket.
    func createTask(fromTicket ticketId: String) async throws -> TicketTaskResult
}

// MARK: - Live API

/// Ticket routes over the shared `NexusAPIClient`.
struct NexusTicketAPI: TicketService {
    let client: NexusAPIClient
    let myEmail: String
    var isSample: Bool { false }

    func fetchTickets() async throws -> [Ticket] { try await client.get("/task-tickets") }
    func fetchAccess() async throws -> TicketAccess { try await client.get("/task-tickets/my-access") }
    func createTicket(_ ticket: NewTicket) async throws -> Ticket { try await client.post("/task-tickets", body: ticket) }
    func updateTicket(id: String, patch: TicketPatch) async throws -> Ticket {
        try await client.patch("/task-tickets/\(id)", body: patch)
    }
    func fetchComments(ticketId: String) async throws -> [TicketComment] { try await client.get("/task-tickets/\(ticketId)/comments") }
    func fetchAttachments(ticketId: String) async throws -> [TicketAttachment] {
        try await client.get("/task-tickets/\(ticketId)/attachments")
    }
    func markSeen(ticketId: String) async throws { try await client.fire("POST", "/task-tickets/\(ticketId)/seen") }

    func fetchActivity(ticketId: String) async throws -> [TicketActivityEntry] {
        try await client.get("/task-tickets/\(ticketId)/activity")
    }

    func uploadAttachment(ticketId: String, name: String, data: Data, mimeType: String, kind: String) async throws -> TicketAttachment {
        // The private ticket-evidence bucket, like the web drawer.
        let url = try await NexusStorage.upload(data, name: name, mimeType: mimeType, bucket: "ticket-evidence", prefix: kind)
        let size = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
        return try await client.post("/task-tickets/\(ticketId)/attachments",
                                     body: TicketAttachmentBody(name: name, size: size, kind: kind, url: url))
    }

    func deleteAttachment(id: String) async throws { try await client.delete("/task-tickets/attachments/\(id)") }

    func attachmentData(_ file: TicketAttachment) async throws -> Data {
        if let inline = TicketFiles.inlineData(file.url) { return inline }
        return try await client.data("/files/view", query: ["u": file.url])
    }

    func decideApproval(ticketId: String, approve: Bool, note: String) async throws -> Ticket {
        try await client.post("/task-tickets/\(ticketId)/approval",
                              body: TicketApprovalDecision(decision: approve ? "approve" : "reject", note: note))
    }

    func requestApproval(ticketId: String, approverEmail: String, note: String) async throws -> Ticket {
        try await client.post("/task-tickets/\(ticketId)/request-approval",
                              body: TicketApprovalRequest(approverEmail: approverEmail, note: note))
    }

    func escalate(ticketId: String) async throws { try await client.fire("POST", "/task-tickets/\(ticketId)/escalate") }

    func addLink(ticketId: String, otherId: String, type: TicketLinkType) async throws -> Ticket {
        try await client.post("/task-tickets/\(ticketId)/links", body: TicketLinkBody(ticketId: otherId, type: type.rawValue))
    }

    func removeLink(ticketId: String, otherId: String) async throws -> Ticket {
        try await client.send("DELETE", "/task-tickets/\(ticketId)/links/\(otherId)", query: [:], body: EmptyBody?.none)
    }

    func fetchSavedReplies(companyId: String) async throws -> [TicketSavedReply] {
        try await client.get("/ticket-saved-replies", query: companyId.isEmpty ? [:] : ["company_id": companyId])
    }

    func markSavedReplyUsed(id: String) async throws { try await client.fire("POST", "/ticket-saved-replies/\(id)/use") }

    func createTask(fromTicket ticketId: String) async throws -> TicketTaskResult {
        try await client.post("/task-tickets/\(ticketId)/tasks")
    }
}

// MARK: - Sample data

/// In-memory stand-in: a desk agent's view of a small, busy queue, with
/// tickets spread across statuses, priorities and SLA states. Timestamps are
/// relative to now so the clocks read sensibly whenever the app runs.
final class SampleTicketService: TicketService {
    /// Who the sample signs in as; switching changes the email, the access
    /// and which tickets come back, as the server would.
    var persona: SamplePersona = SamplePersona.saved
    var myEmail: String { persona.email }
    var isSample: Bool { true }

    private var tickets: [Ticket]
    private var comments: [String: [TicketComment]] = [:]
    private var attachments: [String: [TicketAttachment]] = [:]
    private var activity: [String: [TicketActivityEntry]] = [:]
    private var lastEscalated: [String: Date] = [:]
    private var nextCode = 1047
    /// Sample mode makes a ticket's task in the sample Tasks service, so it
    /// shows up in Tasks (set by `AppServices.sample()`).
    var makeTask: ((NewTask) async throws -> TaskItem)?
    private let savedReplies: [TicketSavedReply] = [
        TicketSavedReply(id: "sr1", title: "Looking into it",
                         body: "<p>Hi {requester_first_name},</p><p>Thanks for raising {ticket_number}. I'm looking into it now and will update you here.</p><p>{agent_first_name}</p>",
                         shared: true),
        TicketSavedReply(id: "sr2", title: "Need more detail",
                         body: "<p>Hi {requester_first_name}, could you send a screenshot and the steps that lead to the problem? That will help us fix \"{ticket_subject}\" faster.</p>",
                         shared: true),
        TicketSavedReply(id: "sr3", title: "Fixed, please confirm",
                         body: "<p>Hi {requester_first_name}, this should be fixed now. Please check and confirm the resolution when you can.</p><p>Thanks, {agent_name}</p>"),
    ]

    private nonisolated static func stamp(hours: Double) -> String {
        ISO8601DateFormatter().string(from: .now.addingTimeInterval(hours * 3600))
    }

    init() {
        let me = "me@nexus.app"
        let alex = "alex.rivera@nexus.app"
        let priya = "priya.nair@nexus.app"
        let jordan = "jordan.lee@nexus.app"
        let maya = "maya.chen@nexus.app"
        let sam = "sam.okafor@nexus.app"
        func stamp(hours: Double) -> String { Self.stamp(hours: hours) }

        // Builds a ticket whose SLA deadlines follow the default targets from
        // its age, so each row's clock is consistent with its priority.
        func ticket(_ n: Int, _ subject: String, type: String = "incident", status: TicketStatus = .open,
                    priority: TaskPriority = .medium, requester: String, assignee: String = "",
                    ageHours: Double, responded: Bool = false, description: String = "",
                    property: String = "", source: String = "", approval: String = "none", approver: String = "",
                    tweak: (inout Ticket) -> Void = { _ in }) -> Ticket {
            var t = Ticket(id: "tk\(n)", subject: subject)
            t.code = String(format: "%06d", n)
            t.type = type
            t.status = status
            t.priority = priority
            t.requesterId = requester
            t.createdById = requester
            t.assigneeId = assignee
            t.createdAt = stamp(hours: -ageHours)
            t.modifiedAt = stamp(hours: -min(ageHours, 1.5))
            t.slaDueAt = stamp(hours: TicketSLA.resolutionHours(priority) - ageHours)
            t.firstResponseDueAt = stamp(hours: TicketSLA.firstResponseHours(priority) - ageHours)
            if responded { t.firstResponseAt = stamp(hours: -ageHours + 0.5) }
            t.description = description.isEmpty ? "" : TicketHTML.paragraphs(description)
            t.propertyName = property
            t.source = source
            t.approvalStatus = approval
            t.approverId = approver
            t.needsReply = !status.isClosed && !TicketSLA.isPaused(t) && assignee != requester && !responded
            tweak(&t)
            return t
        }

        tickets = [
            ticket(1031, "Front desk printer jams on every third page", status: .inProgress, priority: .high,
                   requester: jordan, assignee: me, ageHours: 30, responded: true,
                   description: "The Canon at the lobby desk jams on duplex jobs. Single-sided prints are fine.\nStarted after the toner change on Monday.",
                   property: "Riverside Commons") { t in
                t.latestComment = TicketLatestComment(authorId: jordan, body: "Still jamming this morning, tried the reset steps.", createdAt: stamp(hours: -2))
                t.needsReply = true
                t.lastCommentAt = stamp(hours: -2)
                t.links = [TicketLink(ticketId: "tk1040", type: "relates")]
            },
            ticket(1034, "Cannot sign in to the payroll portal", type: "access_request", priority: .urgent,
                   requester: maya, ageHours: 5,
                   description: "Password reset emails never arrive. Payroll closes tomorrow at noon.", source: "email"),
            ticket(1036, "Request a second monitor for the leasing office", type: "other", status: .waitingUser,
                   requester: sam, assignee: alex, ageHours: 50, responded: true,
                   description: "One screen makes the lease review workflow slow.", property: "Oakview Flats") { t in
                t.slaPausedAt = stamp(hours: -6)
                t.latestComment = TicketLatestComment(authorId: alex, body: "Which model do you have now? I need the part number from the back.", createdAt: stamp(hours: -6))
            },
            ticket(1037, "Resident app crashes when opening the payments tab", type: "bug", priority: .high,
                   requester: me, ageHours: 20,
                   description: "Reproduced on two phones. Tap Payments, spinner, then the app closes.") { t in
                t.requesterUpdateAt = stamp(hours: -1)
                t.requesterSeenAt = stamp(hours: -8)
                t.latestComment = TicketLatestComment(authorId: priya, body: "Thanks, we can reproduce this. Looking at the crash logs now.", createdAt: stamp(hours: -1))
                t.firstResponseAt = stamp(hours: -1)
                t.needsReply = false
            },
            ticket(1038, "Add a 'Ready for inspection' status to work orders", type: "feature_request", priority: .low,
                   requester: alex, assignee: priya, ageHours: 100, responded: true,
                   description: "Maintenance wants a step between Completed and Verified."),
            ticket(1039, "New hire needs an email account before Monday", type: "access_request", status: .open,
                   priority: .medium, requester: maya, ageHours: 4,
                   description: "Starting date is Monday. Needs email, calendar and the leasing shared mailbox.", approval: "pending"),
            ticket(1040, "Conference room TV shows no signal from the laptop dock", status: .inProgress,
                   priority: .medium, requester: sam, assignee: me, ageHours: 68, responded: true,
                   property: "Riverside Commons") { t in
                t.latestComment = TicketLatestComment(authorId: me, body: "Dock firmware updated, testing with the Lenovo next.", createdAt: stamp(hours: -3), internalNote: true)
                t.links = [TicketLink(ticketId: "tk1031", type: "relates")]
            },
            ticket(1041, "Door badge reader on the loading dock keeps rebooting", status: .waitingVendor, priority: .urgent,
                   requester: jordan, assignee: alex, ageHours: 12, responded: true, property: "Harbor Point Lofts") { t in
                t.slaPaused = true
                t.slaPausedAt = stamp(hours: -3)
            },
            ticket(1042, "Replace a cracked tablet at the gate kiosk", type: "other", status: .resolved,
                   requester: me, assignee: priya, ageHours: 90, responded: true, property: "Oakview Flats") { t in
                t.resolvedAt = stamp(hours: -10)
                t.resolution = "fixed"
                t.resolutionNote = "Swapped the kiosk tablet and re-enrolled it in device management."
                t.requesterUpdateAt = stamp(hours: -10)
            },
            ticket(1043, "Spreadsheet export drops the last column", type: "bug", status: .closed,
                   requester: sam, assignee: me, ageHours: 200, responded: true) { t in
                t.resolvedAt = stamp(hours: -120)
                t.resolution = "fixed"
                t.resolutionNote = "Export template had a stale column range; widened it."
                t.csatRating = 5
                t.modifiedAt = stamp(hours: -118)
            },
            ticket(1044, "Vendor invoice upload rejects PDFs over 10 MB", type: "bug", priority: .medium,
                   requester: alex, ageHours: 60, responded: false,
                   description: "Scanned invoices from the copier are about 14 MB each."),
            ticket(1045, "Request an approval for a new label printer", type: "other", status: .open,
                   requester: jordan, ageHours: 3,
                   description: "The storage room shares one printer with the mailroom.", approval: "pending", approver: me) { t in
                t.watcherIds = [maya]
            },
            ticket(1046, "Wi-Fi drops in the north stairwell every afternoon", status: .reopened, priority: .high,
                   requester: me, assignee: alex, ageHours: 45, responded: true, property: "Harbor Point Lofts") { t in
                t.latestComment = TicketLatestComment(authorId: me, body: "It came back today around 3pm, same spot.", createdAt: stamp(hours: -5))
                t.needsReply = true
            },
        ]

        comments["tk1031"] = [
            TicketComment(id: "c1", ticketId: "tk1031", authorId: me, body: "<p>Thanks Jordan, I'll take a look this afternoon. Can you try the maintenance reset from the panel first?</p>", createdAt: stamp(hours: -28)),
            TicketComment(id: "c2", ticketId: "tk1031", authorId: me, body: "<p>Roller kit on order, ETA Thursday.</p>", internalNote: true, createdAt: stamp(hours: -20)),
            TicketComment(id: "c3", ticketId: "tk1031", authorId: jordan, body: "<p>Still jamming this morning, tried the reset steps.</p>", createdAt: stamp(hours: -2)),
        ]
        comments["tk1037"] = [
            TicketComment(id: "c4", ticketId: "tk1037", authorId: priya, body: "<p>Thanks, we can reproduce this. Looking at the crash logs now.</p>", createdAt: stamp(hours: -1)),
        ]
        comments["tk1040"] = [
            TicketComment(id: "c5", ticketId: "tk1040", authorId: me, body: "<p>Dock firmware updated, testing with the Lenovo next.</p>", internalNote: true, createdAt: stamp(hours: -3)),
        ]
        attachments["tk1037"] = [
            TicketAttachment(id: "a1", name: "crash-payments-tab.txt", size: 18_204, kind: "text"),
            TicketAttachment(id: "a2", name: "IMG_2231.jpg", size: 1_843_200, kind: "image"),
        ]
        activity["tk1031"] = [
            TicketActivityEntry(id: "h3", type: "commented", actorId: jordan, at: stamp(hours: -2), detail: "replied"),
            TicketActivityEntry(id: "h2", type: "status_changed", actorId: me, at: stamp(hours: -28), detail: "changed status from Open to In progress"),
            TicketActivityEntry(id: "h1b", type: "assigned", actorId: alex, at: stamp(hours: -29), detail: "assigned to \(me)"),
            TicketActivityEntry(id: "h1", type: "created", actorId: jordan, at: stamp(hours: -30), detail: "created this ticket"),
        ]
        activity["tk1039"] = [
            TicketActivityEntry(id: "h4", type: "created", actorId: maya, at: stamp(hours: -4), detail: "created this ticket - it needs approval before it can be worked"),
        ]
    }

    /// Appends a history line, newest first, as the server's `log_activity` does.
    private func log(_ ticketId: String, _ type: String, _ detail: String) {
        let entry = TicketActivityEntry(id: UUID().uuidString, type: type, actorId: myEmail, at: Self.stamp(hours: 0), detail: detail)
        activity[ticketId, default: []].insert(entry, at: 0)
    }

    private func sampleError(_ status: Int, _ detail: String) -> NexusAPIError {
        let body = (try? JSONSerialization.data(withJSONObject: ["detail": detail])) ?? Data()
        return NexusAPIError(status: status, payload: body)
    }

    /// The desk gets everything; anyone else only tickets they raised, work,
    /// collaborate on or approve (the server's participant scope).
    func fetchTickets() async throws -> [Ticket] {
        guard persona != .desk else { return tickets }
        let me = myEmail.lowercased()
        return tickets.filter { t in
            t.requesterId.lowercased() == me || t.assigneeId.lowercased() == me
                || t.approverId.lowercased() == me || t.watcherIds.map { $0.lowercased() }.contains(me)
        }
    }

    func fetchAccess() async throws -> TicketAccess {
        // Off the desk the server grants nothing extra: what they may do
        // comes from being the requester or the assignee of a ticket.
        guard persona == .desk else { return TicketAccess() }
        var access = TicketAccess()
        access.onDesk = true
        access.canAct = true
        access.role = "agent"
        access.canWorkQueue = true
        access.canReadInternal = true
        access.canAssign = true
        return access
    }

    func createTicket(_ new: NewTicket) async throws -> Ticket {
        var t = Ticket(id: UUID().uuidString, subject: new.subject)
        nextCode += 1
        t.code = String(format: "%06d", nextCode)
        t.description = new.description
        t.type = new.type
        t.priority = new.priority
        t.requesterId = (new.requesterEmail ?? "").isEmpty ? myEmail : (new.requesterEmail ?? myEmail)
        t.createdById = myEmail
        t.createdAt = Self.stamp(hours: 0)
        t.modifiedAt = t.createdAt
        t.slaDueAt = Self.stamp(hours: TicketSLA.resolutionHours(new.priority))
        t.firstResponseDueAt = Self.stamp(hours: TicketSLA.firstResponseHours(new.priority))
        t.needsReply = true
        tickets.insert(t, at: 0)
        return t
    }

    func updateTicket(id: String, patch: TicketPatch) async throws -> Ticket {
        guard let i = tickets.firstIndex(where: { $0.id == id }) else {
            throw NexusAPIError(status: 404, payload: Data(#"{"detail":"Ticket not found"}"#.utf8))
        }
        var t = tickets[i]
        // The same gates the server applies, so the sheets' error paths are exercised.
        if patch.assigneeEmail != nil, t.isPendingApproval {
            throw NexusAPIError(status: 409, payload: Data(#"{"detail":"This request is awaiting approval - it can be assigned once approved."}"#.utf8))
        }
        if let status = patch.status, status.isClosed, !t.isClosed {
            let note = (patch.resolutionNote ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let selfResolve = t.requesterId == myEmail && status == .resolved
            if note.isEmpty && !selfResolve {
                throw NexusAPIError(status: 400, payload: Data(#"{"detail":"Describe the resolution - what was done to fix it - before resolving this ticket."}"#.utf8))
            }
            t.resolutionNote = note.isEmpty ? "Resolved by the requester." : note
            t.resolvedAt = Self.stamp(hours: 0)
        }
        if let status = patch.status {
            if status == .closed, let rating = patch.csatRating { t.csatRating = rating }
            if status == .closed, let text = patch.csatComment { t.csatComment = text }
            if status == .reopened { t.resolvedAt = ""; t.resolution = ""; t.resolutionNote = "" }
            t.status = status
            t.slaPausedAt = status == .waitingUser ? Self.stamp(hours: 0) : ""
        }
        if let status = patch.status, status != t.status {
            log(id, "status_changed", "changed status from \(t.status.label) to \(status.label)")
        }
        if let v = patch.priority, v != t.priority { log(id, "priority_changed", "changed priority to \(v.label)") }
        if let v = patch.assigneeEmail, v != t.assigneeId {
            log(id, "assigned", v.isEmpty ? "unassigned this ticket" : "assigned to \(v)")
        }
        if let v = patch.watcherEmails {
            let added = v.filter { !t.watcherIds.contains($0) }
            let removed = t.watcherIds.filter { !v.contains($0) }
            if !added.isEmpty { log(id, "watcher_added", "added \(added.joined(separator: ", ")) as collaborator\(added.count > 1 ? "s" : "")") }
            if !removed.isEmpty { log(id, "watcher_removed", "removed \(removed.joined(separator: ", ")) as collaborator\(removed.count > 1 ? "s" : "")") }
            t.watcherIds = v
        }
        if let v = patch.priority { t.priority = v }
        if let v = patch.assigneeEmail { t.assigneeId = v }
        if let v = patch.resolution { t.resolution = v }
        if let body = patch.comment, !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let internalNote = patch.commentInternal ?? false
            let c = TicketComment(id: UUID().uuidString, ticketId: id, authorId: myEmail, body: TicketHTML.paragraphs(body),
                                  internalNote: internalNote, createdAt: Self.stamp(hours: 0))
            comments[id, default: []].append(c)
            log(id, "commented", internalNote ? "added an internal note" : "replied")
            t.lastCommentAt = c.createdAt
            t.latestComment = TicketLatestComment(authorId: myEmail, body: body, createdAt: c.createdAt, internalNote: internalNote)
            if !internalNote {
                if t.firstResponseAt.isEmpty && t.requesterId != myEmail { t.firstResponseAt = c.createdAt }
                if t.requesterId != myEmail { t.requesterUpdateAt = c.createdAt }
                t.needsReply = t.requesterId == myEmail && !t.isClosed
            }
        }
        if t.isClosed || TicketSLA.isPaused(t) { t.needsReply = false }
        t.modifiedAt = Self.stamp(hours: 0)
        tickets[i] = t
        return t
    }

    func fetchComments(ticketId: String) async throws -> [TicketComment] { comments[ticketId] ?? [] }
    func fetchAttachments(ticketId: String) async throws -> [TicketAttachment] { attachments[ticketId] ?? [] }

    func markSeen(ticketId: String) async throws {
        if let i = tickets.firstIndex(where: { $0.id == ticketId }) { tickets[i].requesterSeenAt = Self.stamp(hours: 0) }
    }

    func fetchActivity(ticketId: String) async throws -> [TicketActivityEntry] { activity[ticketId] ?? [] }

    func uploadAttachment(ticketId: String, name: String, data: Data, mimeType: String, kind: String) async throws -> TicketAttachment {
        // Kept inline: sample mode has no storage to put it in.
        let file = TicketAttachment(id: UUID().uuidString, name: name, size: data.count, kind: kind,
                                    url: "data:\(mimeType);base64,\(data.base64EncodedString())", addedBy: myEmail)
        attachments[ticketId, default: []].append(file)
        log(ticketId, "attached", "attached \"\(name)\"")
        return file
    }

    func deleteAttachment(id: String) async throws {
        for (ticketId, files) in attachments {
            guard let file = files.first(where: { $0.id == id }) else { continue }
            attachments[ticketId] = files.filter { $0.id != id }
            log(ticketId, "attachment_removed", "removed attachment \"\(file.name)\"")
        }
    }

    func attachmentData(_ file: TicketAttachment) async throws -> Data {
        if let inline = TicketFiles.inlineData(file.url) { return inline }
        // The seeded files have no bytes behind them; show a stand-in.
        return Data("Sample attachment: \(file.name)".utf8)
    }

    func decideApproval(ticketId: String, approve: Bool, note: String) async throws -> Ticket {
        guard let i = tickets.firstIndex(where: { $0.id == ticketId }) else { throw sampleError(404, "Ticket not found") }
        var t = tickets[i]
        guard t.isPendingApproval else { throw sampleError(409, "This ticket was already \(t.approvalStatus).") }
        guard t.approverId.lowercased() == myEmail else { throw sampleError(403, "Only the named approver can decide this ticket.") }
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !approve && text.isEmpty { throw sampleError(422, "A reason is required when rejecting.") }
        t.approvalStatus = approve ? "approved" : "rejected"
        t.approvalNote = text
        t.approvalDecidedAt = Self.stamp(hours: 0)
        if !approve {
            // Rejected requests are closed, as on the server.
            t.status = .closed
            t.resolution = "wont_fix"
            t.resolvedAt = t.approvalDecidedAt
        }
        t.modifiedAt = t.approvalDecidedAt
        log(ticketId, approve ? "approved" : "rejected",
            approve ? "approved this request" + (text.isEmpty ? "" : ": \(text)") : "rejected this request: \(text)")
        tickets[i] = t
        return t
    }

    func requestApproval(ticketId: String, approverEmail: String, note: String) async throws -> Ticket {
        guard let i = tickets.firstIndex(where: { $0.id == ticketId }) else { throw sampleError(404, "Ticket not found") }
        var t = tickets[i]
        let approver = approverEmail.trimmingCharacters(in: .whitespaces).lowercased()
        guard t.isPendingApproval else { throw sampleError(409, "This ticket does not require approval.") }
        guard !approver.isEmpty else { throw sampleError(422, "An approver is required.") }
        guard approver != t.requesterId.lowercased() else {
            throw sampleError(422, "A request cannot be approved by the person who raised it.")
        }
        let resent = !t.approverId.isEmpty && t.approverId != approver
        t.approverId = approver
        t.modifiedAt = Self.stamp(hours: 0)
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        log(ticketId, "approval_requested", (resent ? "re-routed" : "sent") + " for approval to \(approver)" + (text.isEmpty ? "" : ": \(text)"))
        tickets[i] = t
        return t
    }

    func escalate(ticketId: String) async throws {
        guard let t = tickets.first(where: { $0.id == ticketId }) else { throw sampleError(404, "Ticket not found") }
        if t.isClosed { throw sampleError(400, "This ticket is already closed out - nothing to escalate") }
        if let last = lastEscalated[ticketId], Date.now.timeIntervalSince(last) < 30 * 60 {
            throw sampleError(429, "This ticket was escalated in the last 30 minutes - the department head has already been alerted.")
        }
        lastEscalated[ticketId] = .now
        log(ticketId, "escalated", "Escalated - flagged for the department head's urgent attention")
    }

    func addLink(ticketId: String, otherId: String, type: TicketLinkType) async throws -> Ticket {
        guard ticketId != otherId else { throw sampleError(422, "A ticket cannot be linked to itself") }
        guard let i = tickets.firstIndex(where: { $0.id == ticketId }),
              let j = tickets.firstIndex(where: { $0.id == otherId }) else { throw sampleError(404, "Ticket not found") }
        tickets[i].links = tickets[i].links.filter { $0.ticketId != otherId } + [TicketLink(ticketId: otherId, type: type.rawValue)]
        tickets[j].links = tickets[j].links.filter { $0.ticketId != ticketId } + [TicketLink(ticketId: ticketId, type: type.inverse.rawValue)]
        log(ticketId, "linked", "linked \(tickets[j].code) (\(type.rawValue.replacingOccurrences(of: "_", with: " ")))")
        return tickets[i]
    }

    func removeLink(ticketId: String, otherId: String) async throws -> Ticket {
        guard let i = tickets.firstIndex(where: { $0.id == ticketId }) else { throw sampleError(404, "Ticket not found") }
        let had = tickets[i].links.contains { $0.ticketId == otherId }
        tickets[i].links.removeAll { $0.ticketId == otherId }
        if let j = tickets.firstIndex(where: { $0.id == otherId }) {
            tickets[j].links.removeAll { $0.ticketId == ticketId }
            if had { log(ticketId, "unlinked", "unlinked \(tickets[j].code)") }
        }
        return tickets[i]
    }

    func fetchSavedReplies(companyId: String) async throws -> [TicketSavedReply] { savedReplies }

    func markSavedReplyUsed(id: String) async throws {}

    func createTask(fromTicket ticketId: String) async throws -> TicketTaskResult {
        guard let i = tickets.firstIndex(where: { $0.id == ticketId }) else { throw sampleError(404, "Ticket not found") }
        guard let makeTask else { throw sampleError(503, "Tasks aren't available in this sample.") }
        let t = tickets[i]
        // What the server copies over: subject, description, assignee,
        // priority, collaborators as followers, and the SLA day as the due date.
        var new = NewTask(title: t.subject.isEmpty ? "Ticket task" : t.subject)
        new.description = t.description
        new.priority = t.priority
        new.assigneeIds = t.assigneeId.isEmpty ? [] : [t.assigneeId]
        new.followerIds = t.watcherIds.filter { $0 != t.assigneeId }
        if let due = NexusTime.timestamp(t.slaDueAt) { new.dueOn = TaskDay.string(from: due) } else { new.dueOn = t.slaDueOn }
        var task = try await makeTask(new)
        task.sourceTicketId = t.id
        tickets[i].taskIds.append(task.id)
        tickets[i].modifiedAt = Self.stamp(hours: 0)
        log(ticketId, "task_created", "created task \(task.code.isEmpty ? task.title : task.code)")
        return TicketTaskResult(task: task, ticket: tickets[i])
    }
}
