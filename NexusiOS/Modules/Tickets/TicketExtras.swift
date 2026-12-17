import SwiftUI
import PhotosUI
import QuickLook
import UniformTypeIdentifiers

// The parts of a ticket's page beyond the thread (TicketApproval.jsx,
// TicketAttachments.jsx, TicketActivity.jsx and the drawer's collaborators
// and Escalate): approvals, attachment upload and delete, the history log
// and the collaborator list.

// MARK: - Files

enum TicketFiles {
    /// Files over this size are refused on the phone before upload.
    static let maxBytes = 20 * 1024 * 1024

    /// The bytes of an inline `data:` URL, or nil for a stored file.
    static func inlineData(_ url: String) -> Data? {
        guard url.hasPrefix("data:") else { return nil }
        return url.split(separator: ",", maxSplits: 1).last.flatMap { Data(base64Encoded: String($0)) }
    }

    /// The web's attachment kinds: image · video · audio · doc · other.
    static func kind(for type: UTType?, name: String) -> String {
        if type?.conforms(to: .image) == true { return "image" }
        if type?.conforms(to: .movie) == true { return "video" }
        if type?.conforms(to: .audio) == true { return "audio" }
        let ext = (name as NSString).pathExtension.lowercased()
        if let type, [UTType.pdf, .plainText, .rtf, .spreadsheet, .presentation].contains(where: { type.conforms(to: $0) }) { return "doc" }
        if ["doc", "docx", "xls", "xlsx", "ppt", "pptx", "csv"].contains(ext) { return "doc" }
        return "other"
    }

    static func symbol(for kind: String) -> String {
        switch kind {
        case "image": "photo"
        case "video": "film"
        case "audio": "waveform"
        case "doc": "doc.text"
        default: "doc"
        }
    }

    /// Writes the bytes to Caches so Quick Look can show them.
    static func localFile(for file: TicketAttachment, data: Data) -> URL? {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: "ticket-attachments/\(file.id)", directoryHint: .isDirectory)
        let safeName = file.name.replacingOccurrences(of: "/", with: "-")
        let target = folder.appending(path: safeName.isEmpty ? "file" : safeName)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: target)
            return target
        } catch {
            return nil
        }
    }

    static func cachedFile(for file: TicketAttachment) -> URL? {
        let safeName = file.name.replacingOccurrences(of: "/", with: "-")
        let target = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: "ticket-attachments/\(file.id)/\(safeName.isEmpty ? "file" : safeName)")
        return FileManager.default.fileExists(atPath: target.path()) ? target : nil
    }
}

// MARK: - Store

extension TicketsStore {
    /// The whole collaborator list goes up at once, as the web sends it.
    func setCollaborators(_ ticket: Ticket, _ emails: [String]) async {
        let clean = Array(NSOrderedSet(array: emails.map { $0.lowercased() }.filter { !$0.isEmpty })) as? [String] ?? []
        await update(ticket.id, TicketPatch(watcherEmails: clean)) { $0.watcherIds = clean }
    }

    /// The server answers with the ticket, which replaces the row.
    func decideApproval(_ ticket: Ticket, approve: Bool, note: String) async throws {
        replace(try await service.decideApproval(ticketId: ticket.id, approve: approve, note: note))
    }

    func requestApproval(_ ticket: Ticket, approver: String, note: String) async throws {
        replace(try await service.requestApproval(ticketId: ticket.id, approverEmail: approver, note: note))
    }

    func escalate(_ ticket: Ticket) async throws {
        try await service.escalate(ticketId: ticket.id)
    }

    /// Who may press Escalate (routers/tickets.py escalate_ticket): the
    /// assignee or a manager any time it is open, the requester only once the
    /// SLA has passed. The server has the last word.
    func canEscalate(_ ticket: Ticket) -> Bool {
        guard !ticket.isClosed else { return false }
        let me = myEmail.lowercased()
        if ticket.assigneeId.lowercased() == me || access.privileged || access.canAct { return true }
        return ticket.requesterId.lowercased() == me && TicketSLA.state(ticket) == .breached
    }

    /// Everyone on the ticket, offered first in people pickers.
    func participants(_ ticket: Ticket) -> [String] {
        ([ticket.requesterId, ticket.assigneeId, ticket.approverId] + ticket.watcherIds + tickets.flatMap { [$0.requesterId, $0.assigneeId] })
            .filter { !$0.isEmpty }
    }
}

// MARK: - Approval

/// The approval panel: who is signing it off and, for the right person,
/// the buttons. Hidden for tickets that never needed approval.
struct TicketApprovalCard: View {
    @Environment(TicketsStore.self) private var store
    let ticket: Ticket
    let onChanged: () async -> Void

    @State private var sheet: TicketApprovalSheet.Mode?

    private var status: String { ticket.approvalStatus }
    private var isMine: Bool { !ticket.approverId.isEmpty && ticket.approverId.lowercased() == store.myEmail.lowercased() }
    private var needsRouting: Bool { ticket.isPendingApproval && ticket.approverId.isEmpty }
    /// IT Admin routes it (`canAct` and desk management, as the web checks).
    private var canRoute: Bool { store.access.canAct && store.access.onDesk }

    private var tint: Color {
        switch status {
        case "approved": Color.nx.green
        case "rejected": Color.nx.red
        default: Color.nx.orange
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                IconChip(systemImage: status == "rejected" ? "xmark.seal" : "checkmark.seal", tint: tint, size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(TicketApproval.label(for: status))
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.nx.ink)
                    if !ticket.approverId.isEmpty {
                        Text("\(ticket.isPendingApproval ? "Waiting on" : "By") \(isMine ? "you" : TaskPeople.displayName(for: ticket.approverId))")
                            .font(NXType.caption)
                            .foregroundStyle(Color.nx.dim)
                    }
                }
                Spacer(minLength: 0)
                if let decided = NexusTime.timestamp(ticket.approvalDecidedAt) {
                    Text(decided, format: .dateTime.month(.abbreviated).day())
                        .font(NXType.caption)
                        .foregroundStyle(Color.nx.faint)
                }
            }
            if !ticket.approvalNote.isEmpty {
                Text(ticket.approvalNote).font(.subheadline).foregroundStyle(Color.nx.ink)
            }
            if needsRouting {
                if canRoute {
                    Text("This request needs approval before it can be assigned. Choose who signs it off.")
                        .font(.subheadline).foregroundStyle(Color.nx.dim)
                    Button("Send for approval", systemImage: "paperplane") { sheet = .route }
                        .buttonStyle(NXButtonStyle())
                } else {
                    Text("Waiting for IT to send this for approval. It can't be worked on until it's approved.")
                        .font(.subheadline).foregroundStyle(Color.nx.dim)
                }
            } else if ticket.isPendingApproval {
                if isMine {
                    Text("Approving releases this ticket for assignment. Rejecting closes it.")
                        .font(.subheadline).foregroundStyle(Color.nx.dim)
                    HStack(spacing: 10) {
                        Button("Approve", systemImage: "checkmark.circle") { sheet = .approve }
                            .buttonStyle(NXButtonStyle())
                        Button("Reject", systemImage: "xmark") { sheet = .reject }
                            .buttonStyle(NXButtonStyle(kind: .secondary))
                    }
                } else {
                    Text("It can't be worked on until it's approved.")
                        .font(.subheadline).foregroundStyle(Color.nx.dim)
                    if canRoute {
                        Button("Change approver", systemImage: "arrow.triangle.branch") { sheet = .route }
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.nx.brand)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .nexusCard()
        .sheet(item: $sheet) { mode in
            TicketApprovalSheet(ticket: ticket, mode: mode, onDone: onChanged)
                .environment(store)
        }
    }
}

/// Approve / reject with a note, or route to an approver.
struct TicketApprovalSheet: View {
    enum Mode: Identifiable {
        case approve, reject, route
        var id: Self { self }
    }

    @Environment(TicketsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let ticket: Ticket
    let mode: Mode
    let onDone: () async -> Void

    @State private var note = ""
    @State private var approver = ""
    @State private var pickingApprover = false
    @State private var isSaving = false
    @State private var problem: String?

    private var trimmed: String { note.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var canSave: Bool {
        if isSaving { return false }
        switch mode {
        case .approve: return true
        case .reject: return !trimmed.isEmpty
        case .route: return !approver.isEmpty
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if mode == .route {
                    Section("Approver") {
                        Button {
                            pickingApprover = true
                        } label: {
                            HStack {
                                if approver.isEmpty {
                                    Text("Select approver").foregroundStyle(Color.nx.faint)
                                } else {
                                    PersonAvatar(email: approver, size: 24)
                                    Text(TaskPeople.displayName(for: approver)).foregroundStyle(Color.nx.ink)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.nx.faint)
                            }
                        }
                    }
                }
                Section {
                    TextField(placeholder, text: $note, axis: .vertical).lineLimit(2...6)
                } footer: {
                    Text(footer)
                }
                if let problem {
                    Section { Text(problem).foregroundStyle(Color.nx.red) }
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
                    Button(actionTitle, role: .nxConfirm, action: save).disabled(!canSave)
                }
            }
            .sheet(isPresented: $pickingApprover) {
                PeoplePickerSheet(title: "Approver", single: true,
                                  extraPeople: store.participants(ticket).filter { $0 != store.myEmail },
                                  excluding: [ticket.requesterId],
                                  selected: approver.isEmpty ? [] : [approver]) { picked in
                    approver = picked.first ?? ""
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationCornerRadius(NXRadius.sheet)
        .tint(Color.nx.brand)
    }

    private var title: String {
        switch mode {
        case .approve: "Approve request"
        case .reject: "Reject request"
        case .route: "Send for approval"
        }
    }

    private var actionTitle: String {
        switch mode {
        case .approve: "Approve"
        case .reject: "Reject"
        case .route: "Send"
        }
    }

    private var placeholder: String {
        switch mode {
        case .approve: "Note (optional)"
        case .reject: "Reason"
        case .route: "Note for the approver (optional)"
        }
    }

    private var footer: String {
        switch mode {
        case .approve: "Releases the ticket for assignment. The requester is told."
        case .reject: "Required. Rejecting closes the ticket and tells the requester why."
        case .route: "The approver must be on the Nexus People list and can't be the requester."
        }
    }

    private func save() {
        isSaving = true
        problem = nil
        Task {
            do {
                switch mode {
                case .approve: try await store.decideApproval(ticket, approve: true, note: trimmed)
                case .reject: try await store.decideApproval(ticket, approve: false, note: trimmed)
                case .route: try await store.requestApproval(ticket, approver: approver, note: trimmed)
                }
                await onDone()
                dismiss()
            } catch {
                problem = error.localizedDescription
            }
            isSaving = false
        }
    }
}

// MARK: - Attachments

/// The ticket's files: tap to preview, add a photo or file, and delete your
/// own (managers may delete any; the server decides).
struct TicketAttachmentsCard: View {
    @Environment(TicketsStore.self) private var store
    let ticket: Ticket
    let files: [TicketAttachment]
    let onChanged: () async -> Void

    @State private var pickingPhotos = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var importingFile = false
    @State private var previewURL: URL?
    @State private var busy = false
    @State private var problem: String?
    @State private var deleting: TicketAttachment?

    private var canAdd: Bool { ticket.status != .closed && (store.isSample || NexusStorage.isConfigured) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHeader("Attachments", count: files.isEmpty ? nil : files.count) {
                if busy {
                    ProgressView()
                } else if canAdd {
                    Menu {
                        Button("Photo or video", systemImage: "photo.on.rectangle") { pickingPhotos = true }
                        Button("File", systemImage: "doc") { importingFile = true }
                    } label: {
                        Label("Add", systemImage: "plus")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.nx.brand)
                    }
                    .accessibilityLabel("Add attachment")
                }
            }
            if files.isEmpty {
                Text(canAdd ? "No files yet. Add a screenshot or a document." : "No files.")
                    .font(.subheadline).foregroundStyle(Color.nx.faint)
            }
            ForEach(files) { file in
                row(file)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .nexusCard()
        .photosPicker(isPresented: $pickingPhotos, selection: $photoItems, maxSelectionCount: 5, matching: .any(of: [.images, .videos]))
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            photoItems = []
            Task { await uploadPhotos(items) }
        }
        .fileImporter(isPresented: $importingFile, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { Task { await uploadFiles(urls) } }
        }
        .quickLookPreview($previewURL)
        .alert("Attachment", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem ?? "")
        }
        .confirmationDialog("Remove \(deleting?.name ?? "attachment")?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                if let file = deleting { Task { await delete(file) } }
            }
        } message: {
            Text("Removed from the ticket and noted in its history.")
        }
    }

    private func row(_ file: TicketAttachment) -> some View {
        Button {
            Task { await open(file) }
        } label: {
            HStack(spacing: 12) {
                IconChip(systemImage: TicketFiles.symbol(for: file.kind), tint: file.isImage ? Color.nx.modPeople : Color.nx.dim, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.nx.ink)
                        .lineLimit(1)
                    Text(detail(file))
                        .font(.caption)
                        .foregroundStyle(Color.nx.dim)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "eye").font(.footnote.weight(.semibold)).foregroundStyle(Color.nx.faint)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            if canDelete(file) {
                Button("Remove", systemImage: "trash", role: .destructive) { deleting = file }
            }
        }
    }

    private func canDelete(_ file: TicketAttachment) -> Bool {
        file.addedBy.lowercased() == store.myEmail.lowercased() || store.access.privileged
    }

    private func detail(_ file: TicketAttachment) -> String {
        var parts: [String] = []
        if file.size > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))
        } else if !file.sizeText.isEmpty {
            parts.append(file.sizeText)
        }
        if !file.addedBy.isEmpty {
            parts.append(file.addedBy.lowercased() == store.myEmail.lowercased() ? "You" : TaskPeople.displayName(for: file.addedBy))
        }
        if let added = NexusTime.timestamp(file.addedAt) {
            parts.append(added.formatted(.relative(presentation: .named)))
        }
        return parts.isEmpty ? TicketFiles.symbol(for: file.kind) == "doc" ? "File" : file.kind.capitalized : parts.joined(separator: " · ")
    }

    // MARK: Open

    private func open(_ file: TicketAttachment) async {
        if let cached = TicketFiles.cachedFile(for: file) {
            previewURL = cached
            return
        }
        busy = true
        defer { busy = false }
        do {
            let data = try await store.service.attachmentData(file)
            if let local = TicketFiles.localFile(for: file, data: data) {
                previewURL = local
            } else {
                problem = "\(file.name) couldn't be saved for preview."
            }
        } catch {
            problem = "\(file.name) couldn't be opened. \(error.localizedDescription)"
        }
    }

    // MARK: Add

    private func uploadPhotos(_ items: [PhotosPickerItem]) async {
        busy = true
        defer { busy = false }
        for (n, item) in items.enumerated() {
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            let type = item.supportedContentTypes.first
            let ext = type?.preferredFilenameExtension ?? "jpg"
            let name = "Photo \(Date.now.formatted(.dateTime.year().month().day().hour().minute()))\(items.count > 1 ? "-\(n + 1)" : "").\(ext)"
            await upload(name: name, data: data, type: type)
        }
        await onChanged()
    }

    private func uploadFiles(_ urls: [URL]) async {
        busy = true
        defer { busy = false }
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { continue }
            await upload(name: url.lastPathComponent, data: data, type: UTType(filenameExtension: url.pathExtension))
        }
        await onChanged()
    }

    private func upload(name: String, data: Data, type: UTType?) async {
        guard data.count <= TicketFiles.maxBytes else {
            problem = "\(name) is too large. Files can be up to 20 MB."
            return
        }
        do {
            _ = try await store.service.uploadAttachment(ticketId: ticket.id, name: name, data: data,
                                                         mimeType: type?.preferredMIMEType ?? "application/octet-stream",
                                                         kind: TicketFiles.kind(for: type, name: name))
        } catch {
            problem = "\(name) wasn't attached. \(error.localizedDescription)"
        }
    }

    private func delete(_ file: TicketAttachment) async {
        busy = true
        defer { busy = false }
        do {
            try await store.service.deleteAttachment(id: file.id)
        } catch {
            problem = error.localizedDescription
        }
        await onChanged()
    }
}

// MARK: - Collaborators

/// The Details row for collaborators: avatars and an editor.
struct TicketCollaboratorsRow: View {
    @Environment(TicketsStore.self) private var store
    let ticket: Ticket
    @State private var editing = false

    var body: some View {
        DetailRow("Collaborators") {
            Button {
                editing = true
            } label: {
                HStack(spacing: 6) {
                    if ticket.watcherIds.isEmpty {
                        Text("Add").foregroundStyle(Color.nx.brand)
                    } else {
                        HStack(spacing: -6) {
                            ForEach(ticket.watcherIds.prefix(3), id: \.self) {
                                PersonAvatar(email: $0, size: 22).overlay(Circle().stroke(Color.nx.card, lineWidth: 1.5))
                            }
                        }
                        Text(ticket.watcherIds.count == 1 ? name(ticket.watcherIds[0]) : "\(ticket.watcherIds.count) people")
                            .foregroundStyle(Color.nx.ink)
                            .lineLimit(1)
                    }
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Color.nx.faint)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Collaborators, \(ticket.watcherIds.isEmpty ? "none" : ticket.watcherIds.map(name).joined(separator: ", "))")
        }
        .sheet(isPresented: $editing) {
            PeoplePickerSheet(title: "Collaborators", extraPeople: store.participants(ticket),
                              selected: ticket.watcherIds) { picked in
                Task { await store.setCollaborators(ticket, picked) }
            }
        }
    }

    private func name(_ email: String) -> String {
        email.lowercased() == store.myEmail.lowercased() ? "You" : TaskPeople.displayName(for: email)
    }
}

// MARK: - Activity

/// The history log, newest first: who did what and when.
struct TicketActivityList: View {
    @Environment(TicketsStore.self) private var store
    let entries: [TicketActivityEntry]
    @State private var showAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if entries.isEmpty {
                Text("No activity yet.").font(.subheadline).foregroundStyle(Color.nx.faint)
            }
            ForEach(showAll ? entries : Array(entries.prefix(8))) { entry in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: entry.symbol)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(entry.tint)
                        .frame(width: 28, height: 28)
                        .background(Color.nx.bg, in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(Text(actor(entry)).fontWeight(.semibold)) \(readable(entry.detail))")
                            .font(.subheadline)
                            .foregroundStyle(Color.nx.ink)
                        if let date = entry.date {
                            Text(date, format: .relative(presentation: .named))
                                .font(.caption)
                                .foregroundStyle(Color.nx.faint)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if entries.count > 8 {
                Button(showAll ? "Show less" : "Show all \(entries.count)") { withAnimation(.snappy) { showAll.toggle() } }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.nx.brand)
            }
        }
    }

    /// The server writes raw ticket codes ("001046") and emails into its
    /// lines; show them as "#1046" and names, "you" for the signed-in person.
    private func readable(_ detail: String) -> String {
        var text = detail
        if let codes = try? Regex("\\b0+([1-9][0-9]*)\\b") {
            text = text.replacing(codes) { "#\($0.output[1].substring ?? "")" }
        }
        if let emails = try? Regex("[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}") {
            text = text.replacing(emails) { match in
                let email = String(match.output[0].substring ?? "")
                return email.lowercased() == store.myEmail.lowercased() ? "you" : TaskPeople.displayName(for: email)
            }
        }
        for kind in TicketLinkType.allCases {
            text = text.replacingOccurrences(of: "(\(kind.rawValue.replacingOccurrences(of: "_", with: " ")))", with: "(\(kind.label.lowercased()))")
        }
        return text
    }

    private func actor(_ entry: TicketActivityEntry) -> String {
        if entry.actorId.isEmpty { return "Nexus" }
        return entry.actorId.lowercased() == store.myEmail.lowercased() ? "You" : TaskPeople.displayName(for: entry.actorId)
    }
}

// MARK: - Links, tasks and saved replies (store)

extension TicketsStore {
    /// Links two tickets; the other ticket gets the inverse link locally too,
    /// as the server writes it.
    func link(_ ticket: Ticket, to otherId: String, type: TicketLinkType) async throws {
        replace(try await service.addLink(ticketId: ticket.id, otherId: otherId, type: type))
        if var other = self.ticket(otherId) {
            other.links = other.links.filter { $0.ticketId != ticket.id } + [TicketLink(ticketId: ticket.id, type: type.inverse.rawValue)]
            replace(other)
        }
    }

    func unlink(_ ticket: Ticket, from otherId: String) async throws {
        replace(try await service.removeLink(ticketId: ticket.id, otherId: otherId))
        if var other = self.ticket(otherId) {
            other.links.removeAll { $0.ticketId == ticket.id }
            replace(other)
        }
    }

    /// Makes the task and returns it; the ticket now lists it.
    func createTask(from ticket: Ticket) async throws -> TaskItem {
        let result = try await service.createTask(fromTicket: ticket.id)
        replace(result.ticket)
        return result.task
    }

    func savedReplies(for ticket: Ticket) async throws -> [TicketSavedReply] {
        try await service.fetchSavedReplies(companyId: ticket.companyId)
    }

    /// Desk agents link tickets (the routes need a desk grant).
    var canLink: Bool { access.onDesk || access.canAct }

    /// Whoever is working the ticket, or the desk, may make a task from it.
    func canCreateTask(from ticket: Ticket) -> Bool {
        guard !ticket.isClosed else { return false }
        return access.canEditStatus || ticket.assigneeId.lowercased() == myEmail.lowercased()
    }
}

// MARK: - Related card

/// Linked tickets and tasks made from this ticket, with Link and Create task.
struct TicketRelatedCard: View {
    @Environment(TicketsStore.self) private var store
    @Environment(TasksStore.self) private var tasks
    @Environment(AppRouter.self) private var router
    let ticket: Ticket
    let onChanged: () async -> Void

    @State private var linking = false
    @State private var creatingTask = false
    @State private var confirmingTask = false
    @State private var openedTicketId: String?
    @State private var problem: String?

    /// Shown when there is something to list or something this person can add.
    static func isShown(for ticket: Ticket, store: TicketsStore) -> Bool {
        !ticket.links.isEmpty || !ticket.taskIds.isEmpty || store.canLink || store.canCreateTask(from: ticket)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHeader("Related", count: ticket.links.count + ticket.taskIds.count == 0 ? nil : ticket.links.count + ticket.taskIds.count) {
                if creatingTask {
                    ProgressView()
                } else if store.canLink || store.canCreateTask(from: ticket) {
                    Menu {
                        if store.canLink {
                            Button("Link a ticket", systemImage: "link") { linking = true }
                        }
                        if store.canCreateTask(from: ticket) {
                            Button("Create task from ticket", systemImage: "checklist") { confirmingTask = true }
                        }
                    } label: {
                        Label("Add", systemImage: "plus")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.nx.brand)
                    }
                    .accessibilityLabel("Add related item")
                    // Anchored here so its popover points at Add, not a row.
                    .confirmationDialog("Create a task from this ticket?", isPresented: $confirmingTask, titleVisibility: .visible) {
                        Button("Create task") { createTask() }
                    } message: {
                        Text(ticket.taskIds.isEmpty
                             ? "The task takes the ticket's subject, description, assignee, priority and due date, and stays linked to it."
                             : "This ticket already has \(ticket.taskIds.count == 1 ? "a task" : "\(ticket.taskIds.count) tasks"). Another one is made alongside.")
                    }
                }
            }
            if ticket.links.isEmpty && ticket.taskIds.isEmpty {
                Text("No linked tickets or tasks.").font(.subheadline).foregroundStyle(Color.nx.faint)
            }
            ForEach(ticket.links) { link in
                linkRow(link)
            }
            ForEach(ticket.taskIds, id: \.self) { id in
                taskRow(id)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .nexusCard()
        .navigationDestination(item: $openedTicketId) { id in
            TicketDetailView(ticketId: id).environment(store)
        }
        .sheet(isPresented: $linking) {
            TicketLinkSheet(ticket: ticket, onLinked: onChanged).environment(store)
        }
        .alert("Something went wrong", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem ?? "")
        }
    }

    private func linkRow(_ link: TicketLink) -> some View {
        let other = store.ticket(link.ticketId)
        return HStack(spacing: 12) {
            Button {
                if other != nil { openedTicketId = link.ticketId }
            } label: {
                HStack(spacing: 12) {
                    IconChip(systemImage: "ticket", tint: other.map { TicketTypeMeta.tileColor(for: $0.type) } ?? Color.nx.dim, size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(other?.subject ?? "A ticket you can't open")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.nx.ink)
                            .lineLimit(1)
                        Text([TicketLinkType.label(for: link.type), other?.codeLabel, other?.status.label].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(Color.nx.dim)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if store.canLink {
                Menu {
                    Button("Remove link", systemImage: "link.badge.minus", role: .destructive) { unlink(link) }
                } label: {
                    Image(systemName: "ellipsis").foregroundStyle(Color.nx.faint).frame(width: 44, height: 44).contentShape(.rect)
                }
                .accessibilityLabel("Link options")
            }
        }
    }

    private func taskRow(_ id: String) -> some View {
        let task = tasks.task(id)
        return Button {
            router.open(.task(id))
        } label: {
            HStack(spacing: 12) {
                IconChip(systemImage: task?.status == .completed ? "checkmark.circle" : "checklist", tint: Color.nx.modTasks, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(task?.title ?? "Task")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.nx.ink)
                        .lineLimit(1)
                    Text(["Task", task?.code, task?.status.label].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(Color.nx.dim)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.forward").font(.footnote.weight(.semibold)).foregroundStyle(Color.nx.faint)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the task in Tasks")
    }

    private func unlink(_ link: TicketLink) {
        Task {
            do {
                try await store.unlink(ticket, from: link.ticketId)
                await onChanged()
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func createTask() {
        creatingTask = true
        Task {
            do {
                let task = try await store.createTask(from: ticket)
                tasks.put(task)
                await onChanged()
            } catch {
                problem = error.localizedDescription
            }
            creatingTask = false
        }
    }
}

/// Pick a ticket to link and how it relates. Searches the tickets already
/// loaded (the desk's list holds every ticket it may link).
struct TicketLinkSheet: View {
    @Environment(TicketsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let ticket: Ticket
    let onLinked: () async -> Void

    @State private var type: TicketLinkType = .relates
    @State private var search = ""
    @State private var isSaving = false
    @State private var problem: String?

    private var candidates: [Ticket] {
        let linked = Set(ticket.links.map(\.ticketId))
        let q = search.trimmingCharacters(in: .whitespaces)
        let digits = q.hasPrefix("#") ? String(q.dropFirst()) : q
        return store.tickets
            .filter { $0.id != ticket.id && !linked.contains($0.id) }
            .filter { t in
                q.isEmpty || t.subject.localizedStandardContains(q) || t.codeLabel.contains(q)
                    || (!digits.isEmpty && digits.allSatisfy(\.isNumber) && t.code.contains(digits))
            }
            .sorted { $0.modifiedAt > $1.modifiedAt }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("This ticket", selection: $type) {
                        ForEach(TicketLinkType.allCases) { Text($0.label).tag($0) }
                    }
                } footer: {
                    Text("This ticket \(type.label.lowercased()) the one you pick. The other ticket shows the link too.")
                }
                if let problem {
                    Section { Text(problem).foregroundStyle(Color.nx.red) }
                }
                Section("Tickets") {
                    if candidates.isEmpty {
                        Text(search.isEmpty ? "No other tickets to link." : "No tickets match.").foregroundStyle(Color.nx.faint)
                    }
                    ForEach(candidates) { other in
                        Button {
                            link(other)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(other.subject.isEmpty ? "Untitled ticket" : other.subject)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Color.nx.ink)
                                    .lineLimit(2)
                                Text("\(other.codeLabel) · \(other.status.label)")
                                    .font(.caption)
                                    .foregroundStyle(Color.nx.dim)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .disabled(isSaving)
                    }
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Subject or #number")
            .navigationTitle("Link a ticket")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
            }
        }
        .presentationDetents([.large])
        .presentationCornerRadius(NXRadius.sheet)
        .tint(Color.nx.brand)
    }

    private func link(_ other: Ticket) {
        isSaving = true
        problem = nil
        Task {
            do {
                try await store.link(ticket, to: other.id, type: type)
                await onLinked()
                dismiss()
            } catch {
                problem = error.localizedDescription
            }
            isSaving = false
        }
    }
}

// MARK: - Saved replies

/// The desk's canned answers; picking one fills the composer for this ticket.
struct SavedReplyPickerSheet: View {
    @Environment(TicketsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let ticket: Ticket
    let onPick: (String) -> Void

    @State private var replies: [TicketSavedReply] = []
    @State private var isLoading = true
    @State private var problem: String?
    @State private var search = ""

    private var visible: [TicketSavedReply] {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return replies }
        return replies.filter { $0.title.localizedStandardContains(q) || TicketHTML.plainText($0.body).localizedStandardContains(q) }
    }

    var body: some View {
        NavigationStack {
            List {
                if isLoading {
                    ProgressView().frame(maxWidth: .infinity)
                } else if let problem {
                    Text(problem).foregroundStyle(Color.nx.red)
                } else if visible.isEmpty {
                    Text(replies.isEmpty ? "No saved replies yet. They're added on the web, under Tickets settings." : "No replies match.")
                        .foregroundStyle(Color.nx.faint)
                }
                ForEach(visible) { reply in
                    Button {
                        Task { try? await store.service.markSavedReplyUsed(id: reply.id) }
                        onPick(reply.filled(for: ticket, agent: store.myEmail))
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(reply.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.nx.ink)
                                if reply.shared { Pill(text: "Shared", color: Color.nx.dim) }
                            }
                            Text(reply.filled(for: ticket, agent: store.myEmail))
                                .font(.caption)
                                .foregroundStyle(Color.nx.dim)
                                .lineLimit(2)
                        }
                    }
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search replies")
            .navigationTitle("Saved replies")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
            }
            .task {
                do {
                    replies = try await store.savedReplies(for: ticket)
                } catch {
                    problem = error.localizedDescription
                }
                isLoading = false
            }
        }
        .presentationDetents([.medium, .large])
        .presentationCornerRadius(NXRadius.sheet)
        .tint(Color.nx.brand)
    }
}
