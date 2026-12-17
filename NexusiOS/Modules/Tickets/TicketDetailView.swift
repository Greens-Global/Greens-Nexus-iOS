import SwiftUI

/// The status moves that need more than a status (TicketActionDialog.jsx).
enum TicketAction: Identifiable {
    /// Desk: resolution kind + required note.
    case resolve
    /// Requester closing their own ticket: optional "what fixed it".
    case selfResolve
    /// Requester confirming a resolution: 1–5 stars + optional comment.
    case confirm
    /// Back from resolved: required reason.
    case reopen

    var id: Self { self }
}

/// A ticket's page: header, approval, details, description, attachments and
/// the conversation (with its reply composer) or the history log. Also pushed by the Help Center,
/// so it reads everything from the `TicketsStore` in the environment.
struct TicketDetailView: View {
    @Environment(TicketsStore.self) private var store
    let ticketId: String

    @State private var comments: [TicketComment] = []
    @State private var attachments: [TicketAttachment] = []
    @State private var reply = ""
    @State private var replyInternal = false
    @State private var isSending = false
    @State private var activity: [TicketActivityEntry] = []
    @State private var pane: Pane = .conversation
    @State private var action: TicketAction?
    @State private var pickingAssignee = false
    @State private var confirmingEscalate = false
    @State private var problem: String?
    @State private var notice: String?
    @State private var pickingSavedReply = false
    @FocusState private var replyFocused: Bool

    enum Pane: Hashable { case conversation, activity }

    init(ticketId: String) {
        self.ticketId = ticketId
    }

    var body: some View {
        if let ticket = store.ticket(ticketId) {
            content(ticket)
                .hidesModuleCapsule()
                .navigationTitle(ticket.codeLabel.isEmpty ? "Ticket" : ticket.codeLabel)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    statusMenu(ticket)
                    moreMenu(ticket)
                }
                .sheet(item: $action) { action in
                    TicketActionSheet(ticket: ticket, action: action) { await loadThread() }
                        .environment(store)
                }
                .sheet(isPresented: $pickingAssignee) {
                    PeoplePickerSheet(title: "Assignee", single: true, allowNone: true,
                                      extraPeople: store.participants(ticket),
                                      selected: ticket.assigneeId.isEmpty ? [] : [ticket.assigneeId]) { picked in
                        let email = picked.first ?? ""
                        if email != ticket.assigneeId { Task { await store.assign(ticket, to: email) } }
                    }
                }
                .sheet(isPresented: $pickingSavedReply) {
                    SavedReplyPickerSheet(ticket: ticket) { text in
                        reply = reply.isEmpty ? text : reply + "\n\n" + text
                        replyInternal = false
                    }
                    .environment(store)
                }
                .confirmationDialog("Escalate this ticket?", isPresented: $confirmingEscalate, titleVisibility: .visible) {
                    Button("Escalate", role: .destructive) { escalate(ticket) }
                } message: {
                    Text("The department head is alerted that it needs urgent attention. It doesn't change the priority.")
                }
                // Shown here: the module's alert sits behind this pushed screen.
                .alert(problem == nil ? "Done" : "Something went wrong", isPresented: Binding(
                    get: { problem != nil || notice != nil }, set: { if !$0 { problem = nil; notice = nil } })) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(problem ?? notice ?? "")
                }
                .task(id: ticketId) {
                    await store.markSeen(ticket)
                    await loadThread()
                }
                // Any saved change (status, assignee, collaborators…) adds history.
                .onChange(of: ticket.modifiedAt) { Task { await loadActivity() } }
        } else {
            ContentUnavailableView("Ticket not found", systemImage: "ticket",
                                   description: Text("It may have been deleted or moved somewhere you can't see."))
        }
    }

    private func content(_ ticket: Ticket) -> some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header(ticket)
                if ticket.approvalStatus != "none" && !ticket.approvalStatus.isEmpty {
                    TicketApprovalCard(ticket: ticket) { await loadActivity() }
                }
                details(ticket)
                descriptionCard(ticket)
                TicketAttachmentsCard(ticket: ticket, files: attachments) { await loadThread() }
                if TicketRelatedCard.isShown(for: ticket, store: store) {
                    TicketRelatedCard(ticket: ticket) { await loadActivity() }
                }
                conversation(ticket)
                // Scroll target under the reply card: leaves a gap above the bar.
                Color.clear.frame(height: 4).id(Self.composerID)
            }
            .padding()
        }
        .background(Color.nx.bg)
        .scrollDismissesKeyboard(.interactively)
        // As a reply grows past a line, keep the box and Send in view.
        .onChange(of: reply) {
            guard replyFocused else { return }
            followComposer(proxy)
        }
        .onChange(of: replyFocused) { _, focused in
            if focused { followComposer(proxy) }
        }
        }
    }

    private static let composerID = "reply-composer"

    /// Waits a frame so the field has grown, then brings the end of the page up.
    private func followComposer(_ proxy: ScrollViewProxy) {
        Task {
            await Task.yield()
            withAnimation(.snappy) { proxy.scrollTo(Self.composerID, anchor: .bottom) }
        }
    }

    // MARK: Header

    private func header(_ ticket: Ticket) -> some View {
        let clock = TicketClock(ticket)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Text(TicketTypeMeta.code(for: ticket.type))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
                    .background(TicketTypeMeta.tileColor(for: ticket.type), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(ticket.codeLabel) · \(TicketTypeMeta.label(for: ticket.type))")
                        .font(.system(size: 15))
                        .foregroundStyle(Color.nx.dim)
                    if ticket.isFromEmail {
                        Label("Via email", systemImage: "envelope").font(NXType.caption).foregroundStyle(Color.nx.faint)
                    }
                }
            }
            Text(ticket.subject.isEmpty ? "Untitled ticket" : ticket.subject)
                .font(.system(size: 22, weight: .bold))
                .tracking(-0.4)
                .foregroundStyle(Color.nx.ink)
            HStack(spacing: 14) {
                DotStatus(text: ticket.status.label, color: ticket.status.color, font: .system(size: 15, weight: .medium))
                DotStatus(text: "\(ticket.priority.label) priority", color: Color.nx.priority(ticket.priority), font: .system(size: 15, weight: .medium))
                if ticket.isPendingApproval {
                    Pill(text: "Awaiting approval", color: Color.nx.modDocs)
                }
            }
            if clock.kind != .none && !ticket.isClosed {
                HStack(spacing: 12) {
                    ProgressBar(value: clock.fraction, color: clock.color)
                    Text(clock.label)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(clock.color)
                        .layoutPriority(1)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .nexusCard()
    }

    // MARK: Details

    private func details(_ ticket: Ticket) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            CardHeader("Details").padding(16)
            DetailRow("Requester") { person(ticket.requesterId) }
            DetailRow("Assignee") { assignee(ticket) }
            TicketCollaboratorsRow(ticket: ticket)
            if !ticket.departmentId.isEmpty {
                DetailRow("Department") { Text(ticket.departmentId) }
            }
            if !ticket.propertyName.isEmpty {
                DetailRow("Property") {
                    Text(ticket.propertyUnit.isEmpty ? ticket.propertyName : "\(ticket.propertyName) · \(ticket.propertyUnit)")
                }
            }
            if let created = ticket.createdDate {
                DetailRow("Created") { Text(created, format: .dateTime.month(.abbreviated).day().hour().minute()) }
            }
            if let modified = ticket.modifiedDate {
                DetailRow("Updated") { Text(modified, format: .relative(presentation: .named)) }
            }
            DetailRow("SLA") { slaText(ticket) }
            if ticket.isClosed && !ticket.resolutionNote.isEmpty {
                DetailRow("Resolution") {
                    VStack(alignment: .trailing, spacing: 2) {
                        if let kind = TicketResolution(rawValue: ticket.resolution) {
                            Text(kind.label).font(.subheadline.weight(.medium))
                        }
                        Text(ticket.resolutionNote).font(.subheadline).foregroundStyle(Color.nx.dim)
                    }
                }
            }
            if ticket.csatRating > 0 {
                DetailRow("Rating") {
                    HStack(spacing: 2) {
                        ForEach(1...5, id: \.self) { star in
                            Image(systemName: star <= ticket.csatRating ? "star.fill" : "star")
                                .font(.caption)
                                .foregroundStyle(star <= ticket.csatRating ? Color.nx.orangeInk : Color.nx.faint)
                        }
                    }
                    .accessibilityLabel("\(ticket.csatRating) of 5 stars")
                }
            }
        }
        .padding(.bottom, 8)
        .nexusCard()
    }

    private func person(_ email: String) -> some View {
        HStack(spacing: 6) {
            if !email.isEmpty { PersonAvatar(email: email, size: 22) }
            Text(email.lowercased() == store.myEmail.lowercased() ? "You" : TaskPeople.displayName(for: email))
        }
    }

    /// Assignee with the desk's Assign to me / Unassign menu.
    private func assignee(_ ticket: Ticket) -> some View {
        HStack(spacing: 6) {
            if ticket.assigneeId.isEmpty {
                Text("Unassigned").foregroundStyle(Color.nx.faint)
            } else {
                person(ticket.assigneeId)
            }
            if store.access.canAssign {
                Menu {
                    if ticket.assigneeId.lowercased() != store.myEmail.lowercased() {
                        Button("Assign to me", systemImage: "person.badge.plus") {
                            Task { await store.assign(ticket, to: store.myEmail) }
                        }
                    }
                    Button("Assign to…", systemImage: "person.crop.circle") { pickingAssignee = true }
                    if !ticket.assigneeId.isEmpty {
                        Button("Unassign", systemImage: "person.badge.minus") {
                            Task { await store.assign(ticket, to: "") }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").foregroundStyle(Color.nx.brand)
                }
                .accessibilityLabel("Change assignee")
            }
        }
    }

    @ViewBuilder
    private func slaText(_ ticket: Ticket) -> some View {
        let clock = TicketClock(ticket)
        if ticket.isClosed {
            if let resolved = NexusTime.timestamp(ticket.resolvedAt) {
                Text("Resolved \(resolved, format: .relative(presentation: .named))").foregroundStyle(Color.nx.greenInk)
            } else {
                Text("Finished").foregroundStyle(Color.nx.dim)
            }
        } else if clock.label.isEmpty {
            Text("No deadline").foregroundStyle(Color.nx.faint)
        } else {
            Text(clock.label).foregroundStyle(clock.color)
        }
    }

    // MARK: Description

    private func descriptionCard(_ ticket: Ticket) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            CardHeader("Description")
            let text = TicketHTML.plainText(ticket.description)
            if text.isEmpty {
                Text("No description").font(.subheadline).foregroundStyle(Color.nx.faint)
            } else {
                Text(text).font(.subheadline).foregroundStyle(Color.nx.ink).textSelection(.enabled)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .nexusCard()
    }

    // MARK: Conversation

    private func conversation(_ ticket: Ticket) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Show", selection: $pane) {
                Text(comments.isEmpty ? "Conversation" : "Conversation (\(comments.count))").tag(Pane.conversation)
                Text("Activity").tag(Pane.activity)
            }
            .pickerStyle(.segmented)
            if pane == .activity {
                TicketActivityList(entries: activity)
            } else {
                thread(ticket)
            }
        }
        .padding(16)
        .nexusCard()
    }

    @ViewBuilder
    private func thread(_ ticket: Ticket) -> some View {
        if comments.isEmpty {
            Text("No replies yet.").font(.subheadline).foregroundStyle(Color.nx.faint)
        }
        ForEach(comments) { comment in
            HStack(alignment: .top, spacing: 10) {
                PersonAvatar(email: comment.authorId, size: 28)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(comment.authorId.lowercased() == store.myEmail.lowercased() ? "You" : TaskPeople.displayName(for: comment.authorId))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.nx.ink)
                        if let date = comment.createdDate {
                            Text(date, format: .relative(presentation: .named))
                                .font(.caption)
                                .foregroundStyle(Color.nx.faint)
                        }
                        if comment.internalNote {
                            Pill(text: "Internal", color: Color.nx.orangeInk)
                        }
                    }
                    Text(TicketHTML.plainText(comment.body))
                        .font(.subheadline)
                        .foregroundStyle(Color.nx.ink)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(comment.internalNote ? Color.nx.orangeBg : Color.clear, in: .rect(cornerRadius: 8))
            .accessibilityElement(children: .combine)
        }
        if ticket.status != .closed { composer(ticket) }
    }

    /// Reply box with the Public / Internal switch (internal notes only for
    /// people the server lets read them).
    private func composer(_ ticket: Ticket) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if store.access.canReadInternal {
                Picker("Audience", selection: $replyInternal) {
                    Text("Public reply").tag(false)
                    Text("Internal note").tag(true)
                }
                .pickerStyle(.segmented)
            }
            HStack(alignment: .bottom, spacing: 8) {
                // Saved replies are the desk's; requesters don't get the button.
                if store.access.onDesk || store.access.canReadInternal {
                    Button("Saved replies", systemImage: "text.badge.plus") { pickingSavedReply = true }
                        .labelStyle(.iconOnly)
                        .font(.title3)
                        .foregroundStyle(Color.nx.brand)
                        .buttonStyle(.plain)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                TextField(replyInternal ? "Add a note for the desk" : "Write a reply", text: $reply, axis: .vertical)
                    .lineLimit(1...6)
                    .focused($replyFocused)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.nx.bg, in: .rect(cornerRadius: 8))
                Button("Send", systemImage: "arrow.up.circle.fill") { send(ticket) }
                    .labelStyle(.iconOnly)
                    .font(.title2)
                    .foregroundStyle(canSend ? Color.nx.brand : Color.nx.faint)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
                    .disabled(!canSend)
                    .buttonStyle(.plain)
            }
        }
        .padding(.top, 4)
    }

    private var canSend: Bool { !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSending }

    private func send(_ ticket: Ticket) {
        let body = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        isSending = true
        reply = ""
        Task {
            let ok = await store.comment(ticket, body: TicketHTML.paragraphs(body), internalNote: replyInternal && store.access.canReadInternal)
            if ok { await loadThread() } else { reply = body }
            isSending = false
        }
    }

    private func loadThread() async {
        async let thread = try? store.service.fetchComments(ticketId: ticketId)
        async let files = try? store.service.fetchAttachments(ticketId: ticketId)
        async let history = try? store.service.fetchActivity(ticketId: ticketId)
        comments = (await thread ?? []).sorted { $0.createdAt < $1.createdAt }
        attachments = await files ?? []
        activity = await history ?? []
    }

    private func loadActivity() async {
        activity = (try? await store.service.fetchActivity(ticketId: ticketId)) ?? activity
    }

    private func escalate(_ ticket: Ticket) {
        Task {
            do {
                try await store.escalate(ticket)
                notice = "Escalated. The department head has been alerted."
                await loadActivity()
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    // MARK: Status

    /// The desk may move to any status; a requester only resolves, confirms
    /// or reopens (routers/tickets.py allowed_transitions).
    @ToolbarContentBuilder
    private func statusMenu(_ ticket: Ticket) -> some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                if store.canWork(ticket) {
                    ForEach(TicketStatus.allCases.filter { $0 != ticket.status }) { status in
                        Button(status.label) { move(ticket, to: status) }
                    }
                } else if ticket.requesterId.lowercased() == store.myEmail.lowercased() {
                    if !ticket.isClosed {
                        Button("Mark resolved", systemImage: "checkmark.circle") { action = .selfResolve }
                    } else if ticket.status == .resolved {
                        Button("Confirm resolution", systemImage: "star") { action = .confirm }
                        Button("Reopen", systemImage: "arrow.uturn.backward") { action = .reopen }
                    }
                }
            } label: {
                Label("Change status", systemImage: "arrow.triangle.swap")
            }
            .disabled(ticket.status == .closed && !store.canWork(ticket))
        }
    }

    /// Escalate lives here, apart from the status moves.
    @ToolbarContentBuilder
    private func moreMenu(_ ticket: Ticket) -> some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button("Escalate", systemImage: "exclamationmark.triangle") { confirmingEscalate = true }
                    .disabled(!store.canEscalate(ticket))
                if !ticket.codeLabel.isEmpty {
                    Button("Copy ticket number", systemImage: "doc.on.doc") { UIPasteboard.general.string = ticket.codeLabel }
                }
            } label: {
                Label("More", systemImage: "ellipsis")
            }
        }
    }

    /// Resolving from a live state needs a write-up; reopening needs a reason.
    private func move(_ ticket: Ticket, to status: TicketStatus) {
        if status.isClosed && !ticket.isClosed {
            action = .resolve
        } else if status == .reopened {
            action = .reopen
        } else {
            Task { await store.setStatus(ticket, status) }
        }
    }
}

/// Label on the left, value on the right, with a soft divider.
struct DetailRow<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            Divider().overlay(Color.nx.line.opacity(0.6))
            HStack(alignment: .firstTextBaseline) {
                Text(label).font(.subheadline).foregroundStyle(Color.nx.dim)
                Spacer(minLength: 16)
                content
                    .font(.subheadline)
                    .foregroundStyle(Color.nx.ink)
                    .multilineTextAlignment(.trailing)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }
}

// MARK: - Action sheet

/// Resolve / self-resolve / confirm / reopen, each a small form that sends
/// one PATCH. Server refusals (409 approval pending, 400 missing note) show
/// through the store's error alert.
struct TicketActionSheet: View {
    @Environment(TicketsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let ticket: Ticket
    let action: TicketAction
    let onSaved: () async -> Void

    @State private var resolution: TicketResolution = .fixed
    @State private var note = ""
    @State private var rating = 0
    @State private var isSaving = false

    private var title: String {
        switch action {
        case .resolve, .selfResolve: "Resolve ticket"
        case .confirm: "Confirm resolution"
        case .reopen: "Reopen ticket"
        }
    }

    private var canSave: Bool {
        if isSaving { return false }
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        switch action {
        case .resolve: return !text.isEmpty && text.count <= 2000
        case .selfResolve: return true
        case .confirm: return (1...5).contains(rating)
        case .reopen: return !text.isEmpty
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                switch action {
                case .resolve:
                    Section {
                        Picker("Resolution", selection: $resolution) {
                            ForEach(TicketResolution.allCases) { Text($0.label).tag($0) }
                        }
                    }
                    Section {
                        TextField("Resolution note", text: $note, axis: .vertical).lineLimit(3...8)
                    } header: {
                        Text("What was done to fix it?")
                    } footer: {
                        Text("\(note.count)/2000 · Required, it's the record the next time this comes up.")
                    }
                case .selfResolve:
                    Section {
                        TextField("Optional", text: $note, axis: .vertical).lineLimit(2...6)
                    } header: {
                        Text("What fixed it?")
                    } footer: {
                        Text("Marks your ticket resolved. The desk will see your note.")
                    }
                case .confirm:
                    Section {
                        HStack(spacing: 8) {
                            ForEach(1...5, id: \.self) { star in
                                Button {
                                    rating = star
                                } label: {
                                    Image(systemName: star <= rating ? "star.fill" : "star")
                                        .font(.title2)
                                        .foregroundStyle(star <= rating ? Color.nx.orangeInk : Color.nx.faint)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(star) star\(star == 1 ? "" : "s")")
                            }
                        }
                        .frame(maxWidth: .infinity)
                        TextField("Anything to add? (optional)", text: $note, axis: .vertical).lineLimit(2...6)
                    } header: {
                        Text("How was your ticket handled?")
                    } footer: {
                        Text("Confirming closes the ticket.")
                    }
                case .reopen:
                    Section {
                        TextField("Reason", text: $note, axis: .vertical).lineLimit(3...8)
                    } header: {
                        Text("Why is it coming back?")
                    } footer: {
                        Text("Required. Tell the desk what is still wrong.")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.nx.bg)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action == .reopen ? "Reopen" : action == .confirm ? "Confirm" : "Resolve", role: .nxConfirm, action: save)
                        .disabled(!canSave)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationCornerRadius(NXRadius.sheet)
        .tint(Color.nx.brand)
    }

    private func save() {
        isSaving = true
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        var patch: TicketPatch
        var local: (inout Ticket) -> Void
        switch action {
        case .resolve:
            patch = TicketPatch(status: .resolved, resolution: resolution.rawValue, resolutionNote: text)
            local = { $0.status = .resolved }
        case .selfResolve:
            patch = TicketPatch(status: .resolved)
            if !text.isEmpty { patch.comment = TicketHTML.paragraphs(text) }
            local = { $0.status = .resolved }
        case .confirm:
            patch = TicketPatch(status: .closed, csatRating: rating)
            if !text.isEmpty { patch.csatComment = text }
            local = { $0.status = .closed }
        case .reopen:
            patch = TicketPatch(status: .reopened, reopenReason: text)
            local = { $0.status = .reopened }
        }
        Task {
            let ok = await store.update(ticket.id, patch, local: local)
            isSaving = false
            if ok {
                await onSaved()
                dismiss()
            }
        }
    }
}

#Preview {
    let store = TicketsStore(service: SampleTicketService())
    let tasks = TasksStore(service: SampleTaskService())
    NavigationStack {
        TicketDetailView(ticketId: "tk1045")
            .environment(store)
            .environment(tasks)
            .environment(AppRouter())
    }
    .task { await store.load() }
}
