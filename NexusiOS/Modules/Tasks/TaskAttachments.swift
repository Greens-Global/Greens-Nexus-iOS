import SwiftUI
import PhotosUI
import QuickLook
import UniformTypeIdentifiers

// Attachments on a task (attachmentParts.jsx, egnyteLinks.js, webLinks.js):
// upload photos and files, preview them in the app, keep versions of a
// file, and add web or Egnyte links. Files go up inline as `data:` URLs; the
// server moves them to storage.

/// A file ready to send.
struct AttachmentUpload: Encodable {
    var name: String
    var size: String
    var kind: String
    var url: String

    /// Reads the data into a `data:` URL with a readable size and the web's
    /// kind (image · doc · other).
    init(name: String, data: Data, type: UTType?) {
        self.name = name
        size = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
        let mime = type?.preferredMIMEType ?? "application/octet-stream"
        if type?.conforms(to: .image) == true {
            kind = "image"
        } else if let type, [UTType.pdf, .plainText, .rtf, .spreadsheet, .presentation].contains(where: { type.conforms(to: $0) })
                    || ["doc", "docx", "xls", "xlsx", "ppt", "pptx", "csv"].contains((name as NSString).pathExtension.lowercased()) {
            kind = "doc"
        } else {
            kind = "other"
        }
        url = "data:\(mime);base64,\(data.base64EncodedString())"
    }
}

/// Files over this size are refused on the phone before upload.
let maxAttachmentBytes = 20 * 1024 * 1024

private struct LinkBody: Encodable {
    var url: String
    var name: String
}

// MARK: - Live routes

extension NexusTaskAPI {
    func uploadAttachment(taskId: String, _ file: AttachmentUpload) async throws -> TaskAttachment {
        try await client.post("/tasks/\(taskId)/attachments", body: file)
    }
    func addWebLink(taskId: String, url: String, name: String) async throws -> TaskAttachment {
        try await client.post("/tasks/\(taskId)/links", body: LinkBody(url: url, name: name))
    }
    func addEgnyteLink(taskId: String, url: String, name: String) async throws -> TaskAttachment {
        try await client.post("/tasks/\(taskId)/egnyte-links", body: LinkBody(url: url, name: name))
    }
    func deleteAttachment(id: String) async throws { try await client.delete("/tasks/attachments/\(id)") }
    func fetchVersions(attachmentId: String) async throws -> [TaskAttachment] {
        try await client.get("/tasks/attachments/\(attachmentId)/versions")
    }
    func uploadVersion(attachmentId: String, _ file: AttachmentUpload) async throws -> TaskAttachment {
        try await client.post("/tasks/attachments/\(attachmentId)/versions", body: file)
    }
}

// MARK: - Sample routes

extension SampleTaskService {
    private func added(_ a: TaskAttachment) -> TaskAttachment {
        attachments.append(a)
        setAttachmentIds(a.taskId, attachments.filter { $0.taskId == a.taskId }.map(\.id))
        return a
    }

    func uploadAttachment(taskId: String, _ file: AttachmentUpload) async throws -> TaskAttachment {
        added(TaskAttachment(id: UUID().uuidString, taskId: taskId, name: file.name, kind: file.kind, url: file.url,
                             size: file.size, addedAt: ISO8601DateFormatter().string(from: .now), addedBy: myEmail))
    }

    func addWebLink(taskId: String, url: String, name: String) async throws -> TaskAttachment {
        guard url.lowercased().hasPrefix("https://") || url.lowercased().hasPrefix("http://") else {
            throw NexusAPIError(status: 422, payload: Data(#"{"detail":"Enter a web address starting with https://"}"#.utf8))
        }
        return added(TaskAttachment(id: UUID().uuidString, taskId: taskId, name: name.isEmpty ? url : name, kind: "link",
                                    url: url, addedAt: ISO8601DateFormatter().string(from: .now), addedBy: myEmail))
    }

    func addEgnyteLink(taskId: String, url: String, name: String) async throws -> TaskAttachment {
        guard url.lowercased().contains("egnyte.com") else {
            throw NexusAPIError(status: 422, payload: Data(#"{"detail":"That isn't an Egnyte link."}"#.utf8))
        }
        return added(TaskAttachment(id: UUID().uuidString, taskId: taskId, name: name.isEmpty ? "Egnyte item" : name, kind: "egnyte",
                                    url: url, addedAt: ISO8601DateFormatter().string(from: .now), addedBy: myEmail))
    }

    func deleteAttachment(id: String) async throws {
        guard let a = attachments.first(where: { $0.id == id }) else { return }
        let group = a.versionGroup.isEmpty ? a.id : a.versionGroup
        attachments.removeAll { $0.id == id || $0.versionGroup == group }
        setAttachmentIds(a.taskId, attachments.filter { $0.taskId == a.taskId }.map(\.id))
    }

    func fetchVersions(attachmentId: String) async throws -> [TaskAttachment] {
        guard let a = attachments.first(where: { $0.id == attachmentId }) else { return [] }
        let group = a.versionGroup.isEmpty ? a.id : a.versionGroup
        return attachments.filter { $0.id == group || $0.versionGroup == group }.sorted { $0.version > $1.version }
    }

    func uploadVersion(attachmentId: String, _ file: AttachmentUpload) async throws -> TaskAttachment {
        let versions = try await fetchVersions(attachmentId: attachmentId)
        guard let base = versions.last, let newest = versions.first else {
            throw NexusAPIError(status: 404, payload: Data(#"{"detail":"Attachment not found"}"#.utf8))
        }
        if let i = attachments.firstIndex(where: { $0.id == base.id }) { attachments[i].versionGroup = base.id }
        var v = TaskAttachment(id: UUID().uuidString, taskId: base.taskId, name: file.name, kind: file.kind, url: file.url,
                               size: file.size, addedAt: ISO8601DateFormatter().string(from: .now), addedBy: myEmail)
        v.version = newest.version + 1
        v.versionGroup = base.id
        return added(v)
    }
}

// MARK: - Store

extension TasksStore {
    func attachments(for taskId: String) async -> [TaskAttachment] {
        (try? await service.fetchAttachments(taskId: taskId)) ?? []
    }

    /// Runs an attachment write, then re-reads the task (its file count moves).
    @discardableResult
    func attachmentWrite<T>(_ taskId: String, _ work: () async throws -> T) async -> T? {
        do {
            let result = try await work()
            await refresh(taskId)
            return result
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }
}

// MARK: - Task details section

/// The Attachments section of a task: the files and links, an Add menu
/// (photo, file, web link, Egnyte link), tap to preview, and per-file
/// versions and delete.
struct TaskAttachmentsSection: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.openURL) private var openURL
    let task: TaskItem

    @State private var files: [TaskAttachment] = []
    @State private var pickingPhotos = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var importingFile = false
    @State private var linkKind: LinkKind?
    @State private var linkURL = ""
    @State private var linkName = ""
    @State private var previewURL: URL?
    @State private var versionsOf: TaskAttachment?
    @State private var busy = false
    @State private var openProblem: String?

    enum LinkKind: Identifiable {
        case web, egnyte
        var id: Self { self }
    }

    var body: some View {
        Section {
            ForEach(files) { file in
                row(file)
            }
            Menu {
                Button("Photo or video", systemImage: "photo.on.rectangle") { pickingPhotos = true }
                Button("File", systemImage: "doc") { importingFile = true }
                Divider()
                Button("Web link", systemImage: "link") { startLink(.web) }
                Button("Egnyte link", systemImage: "externaldrive") { startLink(.egnyte) }
            } label: {
                HStack {
                    Label("Add attachment", systemImage: "paperclip")
                    if busy { Spacer(); ProgressView() }
                }
            }
            .disabled(busy)
            // Presenters live on this one row: on the Section, a Form shows
            // them once per row.
            .task(id: task.attachmentIds) { await reload() }
            .photosPicker(isPresented: $pickingPhotos, selection: $photoItems, maxSelectionCount: 5, matching: .any(of: [.images, .videos]))
            .onChange(of: photoItems) { _, items in
                guard !items.isEmpty else { return }
                photoItems = []
                Task { await uploadPhotos(items) }
            }
            .fileImporter(isPresented: $importingFile, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { Task { await uploadFiles(urls) } }
            }
            .alert(linkKind == .egnyte ? "Add Egnyte link" : "Add web link",
                   isPresented: Binding(get: { linkKind != nil }, set: { if !$0 { linkKind = nil } })) {
                TextField(linkKind == .egnyte ? "https://yourcompany.egnyte.com/…" : "https://", text: $linkURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                TextField("Name (optional)", text: $linkName)
                Button("Cancel", role: .cancel) { linkKind = nil }
                Button("Add") { addLink() }
            }
            .quickLookPreview($previewURL)
            .alert("Can't open this file", isPresented: Binding(get: { openProblem != nil }, set: { if !$0 { openProblem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(openProblem ?? "")
            }
            .sheet(item: $versionsOf) { file in
                AttachmentVersionsSheet(file: file) { await reload() }
                    .environment(store)
            }
        } header: {
            Text("Attachments")
        } footer: {
            Text("Files up to \(ByteCountFormatter.string(fromByteCount: Int64(maxAttachmentBytes), countStyle: .file)).")
        }
    }

    private func row(_ file: TaskAttachment) -> some View {
        Button {
            Task { await open(file) }
        } label: {
            HStack(spacing: 12) {
                IconChip(systemImage: file.systemImage, tint: file.tint, size: 36)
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
                Image(systemName: file.isLink ? "arrow.up.right" : "eye")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.nx.faint)
            }
        }
        .contextMenu {
            if !file.isLink {
                Button("Versions", systemImage: "clock.arrow.circlepath") { versionsOf = file }
            }
            if file.addedBy == store.myEmail || task.ownerId == store.myEmail {
                Button("Delete", systemImage: "trash", role: .destructive) { delete(file) }
            }
        }
        .swipeActions {
            if file.addedBy == store.myEmail || task.ownerId == store.myEmail {
                Button("Delete", systemImage: "trash", role: .destructive) { delete(file) }
            }
            if !file.isLink {
                Button("Versions", systemImage: "clock.arrow.circlepath") { versionsOf = file }
                    .tint(Color.nx.blueInk)
            }
        }
    }

    private func detail(_ file: TaskAttachment) -> String {
        var parts: [String] = []
        if file.version > 1 { parts.append("v\(file.version)") }
        if !file.size.isEmpty { parts.append(file.size) }
        if file.kind == "link", let host = URL(string: file.url)?.host() { parts.append(host) }
        if file.kind == "egnyte" { parts.append("Egnyte") }
        parts.append(TaskPeople.displayName(for: file.addedBy))
        return parts.joined(separator: " · ")
    }

    private func reload() async {
        files = await store.attachments(for: task.id)
    }

    // MARK: Open

    /// Links open in the browser (or Egnyte); files preview in Quick Look.
    private func open(_ file: TaskAttachment) async {
        if file.isLink {
            if let url = URL(string: file.url) { openURL(url) }
            return
        }
        busy = true
        defer { busy = false }
        if let local = await AttachmentCache.localFile(for: file) {
            previewURL = local
        } else {
            // Shown here, not through the module's alert, which sits behind
            // this pushed screen and only appeared on the way back.
            openProblem = file.url.isEmpty
                ? "\(file.name) is sample data, so there's no file to preview."
                : "\(file.name) couldn't be opened. It may have been removed."
        }
    }

    // MARK: Add

    private func startLink(_ kind: LinkKind) {
        linkURL = ""
        linkName = ""
        linkKind = kind
    }

    private func addLink() {
        guard let kind = linkKind else { return }
        let url = linkURL.trimmingCharacters(in: .whitespaces)
        let name = linkName.trimmingCharacters(in: .whitespaces)
        linkKind = nil
        guard !url.isEmpty else { return }
        Task {
            await store.attachmentWrite(task.id) {
                kind == .egnyte ? try await store.service.addEgnyteLink(taskId: task.id, url: url, name: name)
                                : try await store.service.addWebLink(taskId: task.id, url: url, name: name)
            }
            await reload()
        }
    }

    private func uploadPhotos(_ items: [PhotosPickerItem]) async {
        busy = true
        defer { busy = false }
        for (n, item) in items.enumerated() {
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            let type = item.supportedContentTypes.first
            let ext = type?.preferredFilenameExtension ?? "jpg"
            let name = "Photo \(Date.now.formatted(.dateTime.year().month().day().hour().minute()))\(items.count > 1 ? "-\(n + 1)" : "").\(ext)"
            await upload(AttachmentUpload(name: name, data: data, type: type))
        }
        await reload()
    }

    private func uploadFiles(_ urls: [URL]) async {
        busy = true
        defer { busy = false }
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { continue }
            await upload(AttachmentUpload(name: url.lastPathComponent, data: data, type: UTType(filenameExtension: url.pathExtension)))
        }
        await reload()
    }

    private func upload(_ file: AttachmentUpload) async {
        // The size string is for people; check the real bytes.
        let bytes = file.url.split(separator: ",", maxSplits: 1).last.map { $0.count * 3 / 4 } ?? 0
        guard bytes <= maxAttachmentBytes else {
            store.errorMessage = "\(file.name) is too large. Files can be up to 20 MB."
            return
        }
        await store.attachmentWrite(task.id) { try await store.service.uploadAttachment(taskId: task.id, file) }
    }

    private func delete(_ file: TaskAttachment) {
        Task {
            await store.attachmentWrite(task.id) { try await store.service.deleteAttachment(id: file.id) }
            await reload()
        }
    }
}

extension TaskAttachment {
    /// Opens elsewhere rather than previewing.
    var isLink: Bool { kind == "link" || kind == "egnyte" }
}

/// Turns an attachment into a local file Quick Look can show: inline
/// `data:` files are decoded, stored ones downloaded, both kept in Caches.
enum AttachmentCache {
    static func localFile(for file: TaskAttachment) async -> URL? {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: "attachments/\(file.id)", directoryHint: .isDirectory)
        let safeName = file.name.replacingOccurrences(of: "/", with: "-")
        let target = folder.appending(path: safeName.isEmpty ? "file" : safeName)
        if FileManager.default.fileExists(atPath: target.path()) { return target }
        let data: Data?
        if file.url.hasPrefix("data:") {
            data = file.url.split(separator: ",", maxSplits: 1).last.flatMap { Data(base64Encoded: String($0)) }
        } else if let url = URL(string: file.url), url.scheme?.hasPrefix("http") == true {
            data = try? await URLSession.shared.data(from: url).0
        } else {
            data = nil
        }
        guard let data else { return nil }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: target)
            return target
        } catch {
            return nil
        }
    }
}

/// Every version of a file, newest first, with Upload new version.
struct AttachmentVersionsSheet: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let file: TaskAttachment
    var onChange: () async -> Void = {}

    @State private var versions: [TaskAttachment] = []
    @State private var importing = false
    @State private var previewURL: URL?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(versions) { v in
                    Button {
                        Task { previewURL = await AttachmentCache.localFile(for: v) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Version \(v.version)\(v.id == versions.first?.id ? " · current" : "")")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Color.nx.ink)
                                Text([v.name, v.size, TaskPeople.displayName(for: v.addedBy)].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption)
                                    .foregroundStyle(Color.nx.dim)
                                    .lineLimit(1)
                                if let when = TaskDay.timestamp(from: v.addedAt) {
                                    Text(when, format: .relative(presentation: .named))
                                        .font(.caption)
                                        .foregroundStyle(Color.nx.faint)
                                }
                            }
                            Spacer()
                            Image(systemName: "eye").foregroundStyle(Color.nx.faint)
                        }
                    }
                }
                Section {
                    Button {
                        importing = true
                    } label: {
                        HStack {
                            Label("Upload new version", systemImage: "arrow.up.doc")
                            if busy { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(busy || file.commentId.isEmpty == false)
                } footer: {
                    if !file.commentId.isEmpty {
                        Text("A file attached to a comment can't take new versions. Attach the new file to the task instead.")
                    }
                }
            }
            .navigationTitle(file.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task { await reload() }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { result in
                guard case .success(let url) = result else { return }
                Task { await upload(url) }
            }
            .quickLookPreview($previewURL)
        }
    }

    private func reload() async {
        versions = (try? await store.service.fetchVersions(attachmentId: file.id)) ?? [file]
    }

    private func upload(_ url: URL) async {
        busy = true
        defer { busy = false }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return }
        guard data.count <= maxAttachmentBytes else {
            store.errorMessage = "\(url.lastPathComponent) is too large. Files can be up to 20 MB."
            return
        }
        let upload = AttachmentUpload(name: url.lastPathComponent, data: data, type: UTType(filenameExtension: url.pathExtension))
        await store.attachmentWrite(file.taskId) { try await store.service.uploadVersion(attachmentId: file.id, upload) }
        await reload()
        await onChange()
    }
}
