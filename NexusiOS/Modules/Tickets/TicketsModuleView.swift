import SwiftUI

/// Where a tap inside the module navigates.
enum TicketRoute: Hashable {
    case ticket(String)
}

extension EnvironmentValues {
    /// Opens a ticket's detail. Set by whoever lists tickets (Tickets, Help
    /// Center); rows call it from a tap on the card so their buttons keep working.
    @Entry var openTicket = OpenTicketAction { _ in }
}

/// A callable wrapper so the environment holds a value, not a bare closure.
struct OpenTicketAction {
    let handler: (String) -> Void
    init(_ handler: @escaping (String) -> Void) { self.handler = handler }
    func callAsFunction(_ id: String) { handler(id) }
}

/// Defaults for the create sheet (a Help Center article can pre-fill it).
struct TicketDraft: Identifiable {
    let id = UUID()
    var subject = ""
    var description = ""
    var type = ""
}

/// Root of the Tickets tab (Design/Screens/Tickets.png): title and summary,
/// search, queue chips and the ticket cards. Shown inside
/// a NavigationStack titled "Tickets" by the parent; the bar is hidden here.
struct TicketsModuleView: View {
    @Environment(AppRouter.self) private var router
    @State private var store: TicketsStore
    @State private var draft: TicketDraft?
    /// A ticket another module asked for (`TicketsDestination.ticket`).
    @State private var routedTicketId: String?

    init(service: any TicketService) {
        _store = State(initialValue: TicketsStore(service: service))
    }

    /// Shares a store owned higher up (the Home tab reads the same one).
    init(store: TicketsStore) {
        _store = State(initialValue: store)
    }

    var body: some View {
        TicketListView(draft: $draft)
            .background(Color.nx.bg)
            .toolbarVisibility(.hidden, for: .navigationBar)
            .onChange(of: router.createRequest) { _, request in
                guard request == .tickets else { return }
                router.createRequest = nil
                draft = TicketDraft()
            }
            .navigationDestination(for: TicketRoute.self) { route in
                switch route {
                case .ticket(let id): TicketDetailView(ticketId: id).environment(store)
                }
            }
            .navigationDestination(item: $routedTicketId) { id in
                TicketDetailView(ticketId: id).environment(store)
            }
            .sheet(item: $draft) { draft in
                CreateTicketView(subject: draft.subject, description: draft.description, type: draft.type)
                    .environment(store)
            }
            .alert("Something went wrong", isPresented: Binding(
                get: { store.errorMessage != nil },
                set: { if !$0 { store.errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(store.errorMessage ?? "")
            }
            .task {
                consumeRoute()
                if !store.hasLoaded { await store.load() }
            }
            .onChange(of: router.pendingTickets) { _, _ in consumeRoute() }
            .environment(store)
            .environment(\.openTicket, OpenTicketAction { routedTicketId = $0 })
    }

    /// Acts on a cross-module request once, then clears it.
    private func consumeRoute() {
        guard let destination = router.pendingTickets else { return }
        router.pendingTickets = nil
        switch destination {
        case .queue(let key):
            if let queue = TicketQueue(rawValue: key) { store.queue = queue }
        case .ticket(let id):
            routedTicketId = id
        case .create(let subject, let description, let type):
            draft = TicketDraft(subject: subject, description: description, type: type)
        }
    }
}

// MARK: - List

/// Header, search, queue chips and the cards of the selected queue.
struct TicketListView: View {
    @Environment(TicketsStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Binding var draft: TicketDraft?
    @State private var searchText = ""

    var body: some View {
        @Bindable var store = store
        let rows = store.visibleTickets
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ScreenHeader(title: "Tickets", subtitle: subtitle, initials: TaskPeople.initials(for: store.myEmail)) {
                    if AppFeatures.isVisible(.more) { router.selectedModule = .more }
                }
                .padding(.horizontal, NXSpace.gutter)

                SearchField(text: $searchText, prompt: "Search tickets", trailing: AnyView(filterMenu))
                    .padding(.horizontal, NXSpace.gutter)

                ChipBar(items: store.visibleQueues, selection: $store.queue,
                        label: { "\($0.label) \(store.count(for: $0))" })

                if store.isSample {
                    if store.samplePersona != nil {
                        SamplePersonaMenu().padding(.horizontal, NXSpace.gutter)
                    } else {
                        SampleDataNotice().padding(.horizontal, NXSpace.gutter)
                    }
                }

                if !store.hasLoaded {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                } else if rows.isEmpty {
                    emptyState.padding(.horizontal, NXSpace.gutter)
                } else {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        if store.queue == .yours {
                            // What needs me, then everything else I'm part of.
                            let needsYou = rows.filter { store.need($0).needsYou }
                            let rest = rows.filter { !store.need($0).needsYou }
                            if !needsYou.isEmpty {
                                groupHeader("Needs you", count: needsYou.count)
                                ForEach(needsYou) { TicketRow(ticket: $0, myEmail: store.myEmail) }
                            }
                            if !rest.isEmpty {
                                groupHeader(needsYou.isEmpty ? "Your tickets" : "Waiting on others", count: rest.count)
                                    .padding(.top, needsYou.isEmpty ? 0 : 8)
                                ForEach(rest) { TicketRow(ticket: $0, myEmail: store.myEmail) }
                            }
                        } else {
                            ForEach(rows) { ticket in
                                TicketRow(ticket: ticket, myEmail: store.myEmail)
                            }
                        }
                    }
                    .padding(.horizontal, NXSpace.gutter)
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 16)
        }
        .refreshable { await store.load() }
        // Search waits for typing to settle (~200ms), as the web's search row does.
        .task(id: searchText) {
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            store.search = searchText
        }
    }

    private func groupHeader(_ title: String, count: Int) -> some View {
        Text("\(title) · \(count)")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color.nx.dim)
            .textCase(.uppercase)
            .padding(.leading, 4)
    }

    /// Desk: "3 need a reply · 1 SLA at risk". Anyone else: "2 need you".
    private var subtitle: String {
        if !store.access.onDesk {
            let mine = store.tickets.filter { TicketQueue.yours.matches($0, me: store.myEmail, onDesk: false, now: .now) }
            let needs = mine.filter { store.need($0).needsYou }.count
            if mine.isEmpty { return "Nothing open" }
            return needs == 0 ? "\(mine.count) open · nothing needs you" : (needs == 1 ? "1 needs you" : "\(needs) need you")
        }
        let me = store.myEmail
        let live = store.tickets.filter { !$0.isClosed }
        let reply = store.access.onDesk ? live.filter(\.needsReply).count : live.filter { $0.needsReply && $0.assigneeId.lowercased() == me.lowercased() }.count
        let risk = live.filter { let c = TicketClock($0); return c.tone == .red || c.tone == .orange }.count
        var parts: [String] = []
        parts.append(reply == 1 ? "1 needs a reply" : "\(reply) need a reply")
        if risk > 0 { parts.append(risk == 1 ? "1 SLA at risk" : "\(risk) SLAs at risk") }
        return parts.joined(separator: " · ")
    }

    private var filterMenu: some View {
        @Bindable var store = store
        return Menu {
            Picker("Status", selection: $store.statusFilter) {
                Text("Any status").tag(TicketStatus?.none)
                ForEach(TicketStatus.allCases) { Text($0.label).tag(TicketStatus?.some($0)) }
            }
            Picker("Priority", selection: $store.priorityFilter) {
                Text("Any priority").tag(TaskPriority?.none)
                ForEach(TaskPriority.allCases) { Text($0.label).tag(TaskPriority?.some($0)) }
            }
            if store.hasActiveFilters {
                Button("Clear filters", systemImage: "xmark.circle") {
                    store.statusFilter = nil
                    store.priorityFilter = nil
                }
            }
        } label: {
            Image(systemName: store.hasActiveFilters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(store.hasActiveFilters ? Color.nx.brand : Color.nx.faint)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .accessibilityLabel("Filters")
    }

    @ViewBuilder
    private var emptyState: some View {
        Group {
            if store.tickets.isEmpty {
                EmptyStateView(systemImage: "ticket", tint: Color.nx.modItems, headline: "No tickets yet",
                               message: "Tap + to report a problem or ask for help.")
            } else if !store.search.isEmpty || store.hasActiveFilters {
                EmptyStateView(systemImage: "line.3.horizontal.decrease.circle", tint: Color.nx.dim,
                               headline: "No tickets match your filters", message: "Try another queue, or clear the search and filters.")
            } else {
                EmptyStateView(systemImage: store.queue.emptySymbol, tint: Color.nx.greenInk,
                               headline: store.queue.emptyHeadline, message: "Tickets that land in this queue will show up here.")
            }
        }
        .frame(maxWidth: .infinity)
        .nexusCard()
    }
}

// MARK: - Row

/// One compact ticket card: type tile, priority dot and subject,
/// "#code · who · status" with the SLA in words, and one optional line
/// (why it needs me, approval, or the latest comment). Also embedded by the Help Center's "My tickets", hence
/// `myEmail` is passed in rather than read from a store.
struct TicketRow: View {
    @Environment(TicketsStore.self) private var store
    @Environment(\.openTicket) private var openTicket
    let ticket: Ticket
    var myEmail: String
    /// A status move that needs a note or rating, asked for in a sheet.
    @State private var action: TicketAction?

    private var isRequester: Bool { ticket.requesterId.lowercased() == myEmail.lowercased() }

    /// "#1842 · You · In progress"
    private var meta: String {
        var who = "Unassigned"
        if !ticket.assigneeId.isEmpty {
            who = ticket.assigneeId.lowercased() == myEmail.lowercased() ? "You"
                : (TaskPeople.displayName(for: ticket.assigneeId).split(separator: " ").first.map(String.init) ?? "Assigned")
        }
        // "Open" is the resting state; leaving it out keeps room for the SLA.
        let parts = [ticket.codeLabel, who, ticket.status == .open ? "" : ticket.status.shortLabel]
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        let clock = TicketClock(ticket)
        let need = store.need(ticket)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 12) {
                Text(TicketTypeMeta.code(for: ticket.type))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(TicketTypeMeta.tileColor(for: ticket.type), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityLabel(TicketTypeMeta.label(for: ticket.type))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        // Priority as a dot; an unread update rings it in brand.
                        Circle()
                            .fill(Color.nx.priority(ticket.priority))
                            .frame(width: 8, height: 8)
                            .overlay {
                                if isRequester && ticket.hasUnreadUpdate {
                                    Circle().stroke(Color.nx.brand, lineWidth: 2).padding(-3)
                                }
                            }
                            .accessibilityLabel("\(ticket.priority.label) priority\(isRequester && ticket.hasUnreadUpdate ? ", unread update" : "")")
                        Text(ticket.subject.isEmpty ? "Untitled ticket" : ticket.subject)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color.nx.ink)
                            .lineLimit(1)
                    }
                    HStack(spacing: 8) {
                        Text(meta)
                            .font(.system(size: 13))
                            .foregroundStyle(Color.nx.dim)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        clockText(clock)
                    }
                }
            }

            // One optional line: why it needs me, approval, or the latest word.
            if need.needsYou || ticket.isPendingApproval || (ticket.latestComment.map { !$0.body.isEmpty } ?? false)
                || showsAssignToMe {
                HStack(spacing: 8) {
                    if need.needsYou {
                        Text(need.reason)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.nx.brand)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.nx.brand.opacity(0.1), in: Capsule())
                    } else if ticket.isPendingApproval {
                        Pill(text: "Awaiting approval", color: Color.nx.modDocs)
                    }
                    // No room for the preview beside a reason and the Take it button.
                    if let latest = ticket.latestComment, !latest.body.isEmpty, !(showsAssignToMe && (need.needsYou || ticket.isPendingApproval)) {
                        Text("\(firstName(latest.authorId)): \(TicketHTML.plainText(latest.body))")
                            .font(.system(size: 13))
                            .italic()
                            .foregroundStyle(Color.nx.dim)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if showsAssignToMe {
                        Button {
                            Task { await store.assign(ticket, to: myEmail) }
                        } label: {
                            Label("Take it", systemImage: "person.badge.plus")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color.nx.brand)
                                .padding(.horizontal, 10)
                                .frame(minHeight: 30)
                                .background(Color.nx.bg, in: Capsule())
                                // 30pt to look at, 44pt to hit.
                                .padding(.vertical, 7)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityHint("Assigns this ticket to you")
                    }
                }
                .padding(.leading, 52)
                .padding(.vertical, showsAssignToMe ? -7 : 0)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .nexusCard()
        .contentShape(.rect)
        // The card opens the ticket; long-press has the quick actions.
        .onTapGesture { openTicket(ticket.id) }
        // One element for VoiceOver, with the card's actions on it.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { openTicket(ticket.id) }
        .accessibilityAction(named: "Assign to me") {
            if showsAssignToMe { Task { await store.assign(ticket, to: myEmail) } }
        }
        .contextMenu { menuItems }
        .sheet(item: $action) { action in
            TicketActionSheet(ticket: ticket, action: action) {}
                .environment(store)
        }
    }

    private var accessibilitySummary: String {
        var parts = [TicketTypeMeta.label(for: ticket.type), ticket.subject, meta, "\(ticket.priority.label) priority"]
        let need = store.need(ticket)
        if need.needsYou { parts.append(need.reason) }
        let clock = TicketClock(ticket)
        if !ticket.isClosed && !clock.label.isEmpty { parts.append(clock.label) }
        if isRequester && ticket.hasUnreadUpdate { parts.append("Unread update") }
        if let latest = ticket.latestComment, !latest.body.isEmpty {
            parts.append("Latest from \(firstName(latest.authorId)): \(TicketHTML.plainText(latest.body))")
        }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private var showsAssignToMe: Bool { canAssign && ticket.assigneeId.isEmpty && !ticket.isClosed }

    /// The SLA in words, coloured by how close it is; a tick once finished.
    @ViewBuilder
    private func clockText(_ clock: TicketClock) -> some View {
        if ticket.isClosed {
            Label(ticket.status == .closed ? "Closed" : "Resolved", systemImage: "checkmark")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.nx.greenInk)
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
        } else if clock.kind != .none {
            Text(clock.label)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(clock.color)
                .lineLimit(1)
                .layoutPriority(1)
        }
    }

    // MARK: Quick actions

    private var canAssign: Bool { store.access.canAssign }

    @ViewBuilder
    private var menuItems: some View {
        if canAssign && !ticket.isClosed {
            if ticket.assigneeId.lowercased() != myEmail.lowercased() {
                Button("Assign to me", systemImage: "person.badge.plus") { Task { await store.assign(ticket, to: myEmail) } }
            }
            if !ticket.assigneeId.isEmpty {
                Button("Unassign", systemImage: "person.badge.minus") { Task { await store.assign(ticket, to: "") } }
            }
        }
        if store.canWork(ticket) {
            if !ticket.isClosed {
                Section {
                    ForEach([TicketStatus.inProgress, .waitingUser, .waitingVendor, .onHold].filter { $0 != ticket.status }) { status in
                        Button(status.label) { Task { await store.setStatus(ticket, status) } }
                    }
                    Button("Resolve…", systemImage: "checkmark.circle") { action = .resolve }
                }
            } else {
                Button("Reopen…", systemImage: "arrow.uturn.backward") { action = .reopen }
            }
        } else if isRequester {
            if !ticket.isClosed {
                Button("Mark resolved…", systemImage: "checkmark.circle") { action = .selfResolve }
            } else if ticket.status == .resolved {
                Button("Confirm resolution…", systemImage: "star") { action = .confirm }
                Button("Reopen…", systemImage: "arrow.uturn.backward") { action = .reopen }
            }
        }
        Button("Open", systemImage: "arrow.up.forward") { openTicket(ticket.id) }
    }

    private func firstName(_ email: String) -> String {
        if email.lowercased() == myEmail.lowercased() { return "You" }
        return TaskPeople.displayName(for: email).split(separator: " ").first.map(String.init) ?? "Someone"
    }
}

#Preview {
    NavigationStack {
        TicketsModuleView(service: SampleTicketService())
            .navigationTitle("Tickets")
    }
    .environment(AppRouter())
}

// MARK: - Sample persona

/// Sample mode only: "Sample data · viewing as Desk manager ▾". Switching
/// shows the app as that kind of user, with their access and tickets.
struct SamplePersonaMenu: View {
    @Environment(TicketsStore.self) private var store

    var body: some View {
        let current = store.samplePersona ?? .desk
        Menu {
            Section("Show the app as") {
                ForEach(SamplePersona.allCases) { persona in
                    Button {
                        Task { await store.switchPersona(persona) }
                    } label: {
                        // Label + Text: the menu shows the second line as a subtitle.
                        Label(persona.label, systemImage: persona == current ? "checkmark" : persona.symbol)
                        Text(persona.detail)
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: current.symbol)
                    .foregroundStyle(Color.nx.brand)
                Text("Sample data · viewing as \(Text(current.label).foregroundStyle(Color.nx.ink).fontWeight(.semibold))")
                    .foregroundStyle(Color.nx.dim)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.nx.faint)
            }
            .font(NXType.meta)
            .padding(12)
            .frame(minHeight: 44)
            .background(Color.nx.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .accessibilityLabel("Sample data, viewing as \(current.label). Change user type")
    }
}
