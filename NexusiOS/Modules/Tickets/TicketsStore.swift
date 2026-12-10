import SwiftUI

/// The desk's work queues (tickets/queues.js), in tab order. Counts are over
/// the whole list, so a tab's number is what the desk owes.
enum TicketQueue: String, CaseIterable, Identifiable {
    /// Off the desk: every live ticket I'm part of, what needs me first.
    case yours
    case needsReply = "needs_reply"
    case unassigned, mine
    case dueSoon = "due_soon"
    case waiting, open, done, route, approve, raised

    var id: String { rawValue }

    var label: String {
        switch self {
        case .yours: "My tickets"
        case .needsReply: "Needs reply"
        case .unassigned: "Unassigned"
        case .mine: "Mine"
        case .dueSoon: "Due soon"
        case .waiting: "Waiting"
        case .open: "All open"
        case .done: "Done"
        case .route: "To route"
        case .approve: "To approve"
        case .raised: "Raised by me"
        }
    }

    /// Hidden when it has nothing in it (and To route only for the desk).
    var hidesWhenEmpty: Bool { self == .route || self == .approve }

    /// Urgency queues sort by the next clock; the rest by last update.
    var sortsByClock: Bool { self == .needsReply || self == .dueSoon }

    /// The desk's work queues; a requester or field technician gets My tickets and Done.
    static let deskQueues: [TicketQueue] = [.needsReply, .unassigned, .mine, .dueSoon, .waiting, .open, .done, .route, .approve, .raised]

    /// What an empty queue says; a list with no tickets at all says something else.
    var emptyHeadline: String {
        switch self {
        case .yours: "Nothing open"
        case .needsReply: "All caught up"
        case .unassigned: "Everything has an owner"
        case .mine: "Nothing assigned to you"
        case .dueSoon: "Nothing due soon"
        case .waiting: "Nothing parked"
        case .open: "No open tickets"
        case .done: "Nothing finished yet"
        case .route: "Nothing to route"
        case .approve: "Nothing to approve"
        case .raised: "No tickets raised"
        }
    }

    var emptySymbol: String {
        switch self {
        case .yours: "checkmark.circle"
        case .needsReply: "checkmark.bubble"
        case .unassigned: "person.crop.circle.badge.checkmark"
        case .mine: "tray"
        case .dueSoon: "clock.badge.checkmark"
        case .waiting: "pause.circle"
        case .open: "ticket"
        case .done: "archivebox"
        case .route: "arrow.triangle.branch"
        case .approve: "checkmark.seal"
        case .raised: "paperplane"
        }
    }

    /// Does `t` belong here? (`queueMatches` in queues.js.)
    func matches(_ t: Ticket, me: String, onDesk: Bool, now: Date) -> Bool {
        let mine = me.lowercased()
        switch self {
        case .yours:
            // A resolved ticket stays until its requester confirms the fix.
            guard TicketNeed.involves(t, me: mine) else { return false }
            return !t.isClosed || (t.status == .resolved && t.requesterId.lowercased() == mine)
        case .needsReply: return t.needsReply
        case .unassigned: return !t.isClosed && t.assigneeId.isEmpty
        case .mine: return !t.isClosed && !mine.isEmpty && t.assigneeId.lowercased() == mine
        case .dueSoon:
            if t.isClosed || TicketSLA.isPaused(t) { return false }
            let s = TicketSLA.state(t, now: now)
            return s == .breached || s == .atRisk || TicketSLA.replyClockBites(t, now: now)
        case .waiting: return t.status.isWaiting
        case .open: return !t.isClosed
        case .done: return t.isClosed
        case .route: return onDesk && t.isPendingApproval && t.approverId.isEmpty
        case .approve: return !mine.isEmpty && t.isPendingApproval && t.approverId.lowercased() == mine
        case .raised: return !mine.isEmpty && t.requesterId.lowercased() == mine
        }
    }
}

/// Why a ticket needs me right now, for the My tickets list: the first
/// group shows under "Needs you", most urgent first.
enum TicketNeed: Int, Comparable {
    case approve, work, confirm, answer, update, none

    static func < (a: TicketNeed, b: TicketNeed) -> Bool { a.rawValue < b.rawValue }

    static func involves(_ t: Ticket, me: String) -> Bool {
        t.requesterId.lowercased() == me || t.assigneeId.lowercased() == me
            || t.approverId.lowercased() == me || t.watcherIds.map { $0.lowercased() }.contains(me)
    }

    init(_ t: Ticket, me: String) {
        let me = me.lowercased()
        let requester = t.requesterId.lowercased() == me
        let assignee = t.assigneeId.lowercased() == me
        if t.isPendingApproval && t.approverId.lowercased() == me {
            self = .approve
        } else if assignee && !t.isClosed && !t.status.isWaiting && !t.isPendingApproval {
            self = .work
        } else if requester && t.status == .resolved {
            self = .confirm
        } else if requester && t.status == .waitingUser {
            self = .answer
        } else if requester && t.hasUnreadUpdate {
            self = .update
        } else {
            self = .none
        }
    }

    var needsYou: Bool { self != .none }

    /// The short reason printed on the card.
    var reason: String {
        switch self {
        case .approve: "Approve or reject"
        case .work: "Assigned to you"
        case .confirm: "Confirm the fix"
        case .answer: "Waiting on your reply"
        case .update: "New update"
        case .none: ""
        }
    }
}

/// The Tickets module's shared state, like the web's TasksContext slice for
/// tickets: one list every screen reads, the caller's access, and optimistic writes.
@Observable
final class TicketsStore {
    private(set) var tickets: [Ticket] = []
    private(set) var access = TicketAccess()
    private(set) var isLoading = false
    private(set) var hasLoaded = false
    var errorMessage: String?

    /// List state lives here so a routed `.queue(...)` lands before the view exists.
    var queue: TicketQueue = .needsReply
    var search = ""
    var statusFilter: TicketStatus?
    var priorityFilter: TaskPriority?

    let service: any TicketService
    /// Read through the store so views refresh when the sample persona changes.
    var myEmail: String { samplePersona?.email ?? service.myEmail }
    var isSample: Bool { service.isSample }

    init(service: any TicketService) {
        self.service = service
        samplePersona = (service as? SampleTicketService)?.persona
    }

    // MARK: Loading

    /// Loads the list and the caller's access together. Access failing is
    /// not fatal: the server scopes the list anyway, so the requester view shows.
    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            async let list = service.fetchTickets()
            async let rights = try? service.fetchAccess()
            tickets = try await list
            if let rights = await rights { access = rights }
            hasLoaded = true
            // A queue this person can't see (or a routed one that is empty) falls back.
            if !visibleQueues.contains(queue) { queue = defaultQueue }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Lookups

    func ticket(_ id: String) -> Ticket? { tickets.first { $0.id == id } }

    /// The desk sees every queue; a requester sees only their own tickets'
    /// (the server scopes the list the same way).
    var visibleQueues: [TicketQueue] {
        let all: [TicketQueue] = access.onDesk ? TicketQueue.deskQueues : [.yours, .done]
        return all.filter { !$0.hidesWhenEmpty || count(for: $0) > 0 }
    }

    var defaultQueue: TicketQueue { access.onDesk ? .needsReply : .yours }

    /// The status moves are theirs: the desk, or whoever the ticket is
    /// assigned to (the server's working fields).
    func canWork(_ ticket: Ticket) -> Bool {
        access.canEditStatus || (!ticket.assigneeId.isEmpty && ticket.assigneeId.lowercased() == myEmail.lowercased())
    }

    func need(_ ticket: Ticket) -> TicketNeed { TicketNeed(ticket, me: myEmail) }

    // MARK: Sample persona

    /// Set only in sample mode: who the app is pretending to be. Stored here
    /// (not read off the service) so SwiftUI sees it change.
    private(set) var samplePersona: SamplePersona?

    /// Signs the sample in as someone else and reloads their view.
    func switchPersona(_ persona: SamplePersona) async {
        guard let sample = service as? SampleTicketService, sample.persona != persona else { return }
        sample.persona = persona
        samplePersona = persona
        SamplePersona.saved = persona
        access = TicketAccess()
        search = ""
        statusFilter = nil
        priorityFilter = nil
        await load()
        queue = defaultQueue
    }

    func count(for queue: TicketQueue) -> Int {
        let now = Date.now
        return tickets.filter { queue.matches($0, me: myEmail, onDesk: access.onDesk, now: now) }.count
    }

    var hasActiveFilters: Bool { statusFilter != nil || priorityFilter != nil }

    /// The selected queue, narrowed by search and filters, in the queue's order.
    var visibleTickets: [Ticket] {
        let now = Date.now
        let needle = search.trimmingCharacters(in: .whitespaces).lowercased()
        let rows = tickets.filter { t in
            guard queue.matches(t, me: myEmail, onDesk: access.onDesk, now: now) else { return false }
            if let statusFilter, t.status != statusFilter { return false }
            if let priorityFilter, t.priority != priorityFilter { return false }
            guard !needle.isEmpty else { return true }
            let digits = needle.hasPrefix("#") ? String(needle.dropFirst()) : needle
            return t.subject.lowercased().contains(needle)
                || t.codeLabel.lowercased().contains(needle)
                || (!digits.isEmpty && t.code.contains(digits))
                || t.requesterId.lowercased().contains(needle)
                || TaskPeople.displayName(for: t.requesterId).lowercased().contains(needle)
        }
        if queue == .yours {
            // What needs me first, then by whichever clock bites next.
            return rows.sorted { a, b in
                let na = need(a), nb = need(b)
                if na != nb { return na < nb }
                let ca = TicketClock(a, now: now).sortAt, cb = TicketClock(b, now: now).sortAt
                return ca != cb ? ca < cb : a.modifiedAt > b.modifiedAt
            }
        }
        if queue.sortsByClock {
            return rows.sorted { a, b in
                let ca = TicketClock(a, now: now).sortAt, cb = TicketClock(b, now: now).sortAt
                return ca != cb ? ca < cb : a.modifiedAt > b.modifiedAt
            }
        }
        return rows.sorted { $0.modifiedAt > $1.modifiedAt }
    }

    // MARK: Writes

    /// Applies `local` right away, then takes the server's answer; on failure
    /// the row goes back and the server's words (409 approval pending, 400
    /// missing note) are surfaced. Returns whether the save landed.
    @discardableResult
    func update(_ id: String, _ patch: TicketPatch, local: (inout Ticket) -> Void = { _ in }) async -> Bool {
        guard let i = tickets.firstIndex(where: { $0.id == id }) else { return false }
        let before = tickets[i]
        withAnimation(.snappy) { local(&tickets[i]) }
        do {
            let saved = try await service.updateTicket(id: id, patch: patch)
            replace(saved)
            return true
        } catch {
            replace(before)
            errorMessage = error.localizedDescription
            return false
        }
    }

    func setStatus(_ ticket: Ticket, _ status: TicketStatus) async {
        await update(ticket.id, TicketPatch(status: status)) { $0.status = status }
    }

    func assign(_ ticket: Ticket, to email: String) async {
        await update(ticket.id, TicketPatch(assigneeEmail: email)) { $0.assigneeId = email }
    }

    /// Posts a reply or internal note; the server answers with the ticket
    /// (its latestComment and needsReply move), so the list stays current.
    func comment(_ ticket: Ticket, body: String, internalNote: Bool) async -> Bool {
        await update(ticket.id, TicketPatch(comment: body, commentInternal: internalNote))
    }

    @discardableResult
    func create(_ new: NewTicket) async -> Ticket? {
        do {
            let made = try await service.createTicket(new)
            withAnimation(.snappy) { tickets.insert(made, at: 0) }
            return made
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    /// The requester opened the ticket: clear the unread dot, quietly.
    func markSeen(_ ticket: Ticket) async {
        guard ticket.requesterId.lowercased() == myEmail.lowercased(), ticket.hasUnreadUpdate else { return }
        try? await service.markSeen(ticketId: ticket.id)
        if let i = tickets.firstIndex(where: { $0.id == ticket.id }) {
            tickets[i].requesterSeenAt = ISO8601DateFormatter().string(from: .now)
        }
    }

    func replace(_ ticket: Ticket) {
        guard let i = tickets.firstIndex(where: { $0.id == ticket.id }) else { return }
        withAnimation(.snappy) { tickets[i] = ticket }
    }
}
