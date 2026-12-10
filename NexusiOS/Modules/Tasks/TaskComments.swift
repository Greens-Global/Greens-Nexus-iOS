import SwiftUI
import UIKit

// Task comments with threads and @mentions (CommentThread.jsx). A comment
// body is the web editor's HTML; a mention is a mailto link
// (`<a href="mailto:x@y">@Name</a>`), which is how the server finds who to
// notify (task_util.extract_mentions). A reply joins its thread's root.

/// Builds a comment's HTML from what was typed plus the people picked from
/// the @ list; plain text when there's nothing to mark up.
enum CommentHTML {
    static func body(_ text: String, mentions: [String: String]) -> String {
        let used = mentions.filter { text.contains("@\($0.key)") }
        guard !used.isEmpty else { return text }
        var html = escape(text)
        // Longest names first, so "@Alex Rivera" wins over "@Alex".
        for (name, email) in used.sorted(by: { $0.key.count > $1.key.count }) {
            html = html.replacingOccurrences(of: "@\(escape(name))", with: "<a href=\"mailto:\(escape(email))\">@\(escape(name))</a>")
        }
        return html.components(separatedBy: "\n").map { "<p>\($0)</p>" }.joined()
    }

    /// A comment body for display: HTML (mentions as links) or plain text.
    /// Read by hand, not with the system HTML importer: that one runs the
    /// main run loop and can't be used while SwiftUI is drawing a view.
    static func display(_ body: String) -> AttributedString {
        guard RichHTML.isHTML(body) else { return AttributedString(body) }
        let tag = try! NSRegularExpression(pattern: "<(/?)([a-zA-Z0-9]+)([^>]*)>")
        let ns = body as NSString
        var result = AttributedString()
        var bold = 0, italic = 0
        var href: String?
        var cursor = 0
        var startedParagraph = false

        func append(_ raw: String) {
            guard !raw.isEmpty else { return }
            var piece = AttributedString(unescape(raw))
            if bold > 0 { piece.inlinePresentationIntent = .stronglyEmphasized }
            if italic > 0 { piece.inlinePresentationIntent = (piece.inlinePresentationIntent ?? []).union(.emphasized) }
            if let href {
                if href.lowercased().hasPrefix("mailto:") {
                    // A mention reads as a name, not a link to mail.
                    piece.foregroundColor = Color.nx.brand
                    piece.inlinePresentationIntent = .stronglyEmphasized
                } else if let url = URL(string: href) {
                    piece.link = url
                }
            }
            result += piece
        }

        for match in tag.matches(in: body, range: NSRange(location: 0, length: ns.length)) {
            append(ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor)))
            cursor = match.range.location + match.range.length
            let closing = ns.substring(with: match.range(at: 1)) == "/"
            let name = ns.substring(with: match.range(at: 2)).lowercased()
            let attrs = ns.substring(with: match.range(at: 3))
            switch name {
            case "strong", "b": bold += closing ? -1 : 1
            case "em", "i": italic += closing ? -1 : 1
            case "a":
                if closing { href = nil } else {
                    href = attrs.range(of: #"href\s*=\s*"([^"]*)""#, options: .regularExpression)
                        .map { String(attrs[$0]).replacingOccurrences(of: #"^href\s*=\s*"|"$"#, with: "", options: .regularExpression) }
                }
            case "p", "li", "h1", "h2", "h3", "h4", "blockquote":
                if !closing {
                    if startedParagraph { result += AttributedString("\n") }
                    startedParagraph = true
                }
            case "br": result += AttributedString("\n")
            case "img": result += AttributedString("[image]")
            default: break
            }
        }
        append(ns.substring(from: cursor))
        return result
    }

    /// Display name → email for the mentions in a comment's HTML, so an
    /// edit can keep them as mentions.
    static func mentions(in body: String) -> [String: String] {
        let link = try! NSRegularExpression(pattern: #"<a[^>]*href\s*=\s*"mailto:([^"]+)"[^>]*>@([^<]+)</a>"#, options: .caseInsensitive)
        let ns = body as NSString
        var out: [String: String] = [:]
        for m in link.matches(in: body, range: NSRange(location: 0, length: ns.length)) {
            out[unescape(ns.substring(with: m.range(at: 2)))] = unescape(ns.substring(with: m.range(at: 1)))
        }
        return out
    }

    private static func unescape(_ s: String) -> String {
        s.replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

/// The Comments section: threads (replies indented under their comment),
/// Reply on each, and a composer that suggests people after "@". Each
/// comment has a ⋯ menu (react, pin, assign, resolve, and edit / delete your
/// own) and its reactions as tappable pills. Pinned threads come first;
/// resolved ones fold away behind "Show resolved".
struct TaskCommentsSection: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.openPerson) private var openPerson
    let task: TaskItem

    @State private var comments: [TaskComment] = []
    @State private var draft = ""
    @State private var replyTo: TaskComment?
    /// Display name → email for people picked from the @ list.
    @State private var mentions: [String: String] = [:]
    @State private var showResolved = false
    @State private var editing: TaskComment?
    @State private var assigning: TaskComment?
    @State private var deleting: TaskComment?
    @FocusState private var composing: Bool

    /// Thread roots, pinned first and otherwise oldest first, as on the web.
    private var roots: [TaskComment] {
        let ids = Set(comments.map(\.id))
        let list = comments.filter { $0.parentId.isEmpty || !ids.contains($0.parentId) }
        return list.filter(\.pinned) + list.filter { !$0.pinned }
    }

    var body: some View {
        Section("Comments") {
            let all = roots
            let open = all.filter { !$0.isResolved }
            let resolved = all.count - open.count
            if all.isEmpty {
                Text("No comments yet. Mention someone with @ to let them know.")
                    .font(.subheadline)
                    .foregroundStyle(Color.nx.faint)
            }
            ForEach(showResolved ? all : open) { root in
                commentRow(root, isReply: false)
                ForEach(comments.filter { $0.parentId == root.id }) { reply in
                    commentRow(reply, isReply: true)
                }
            }
            if resolved > 0 {
                Button {
                    withAnimation(.snappy) { showResolved.toggle() }
                } label: {
                    Label(showResolved ? "Hide resolved" : "Show \(resolved) resolved", systemImage: showResolved ? "chevron.up" : "checkmark.circle")
                        .font(.subheadline.weight(.semibold))
                }
            }
            composer
        }
        .task(id: "\(task.id)|\(task.commentIds.count)") { await reload() }
    }

    private func name(_ email: String) -> String {
        email == store.myEmail ? "You" : TaskPeople.displayName(for: email)
    }

    /// The author's avatar or name, opening their page where that's possible.
    @ViewBuilder
    private func authorButton<V: View>(_ email: String, @ViewBuilder label: () -> V) -> some View {
        if let openPerson, !email.isEmpty {
            Button { openPerson(email) } label: { label() }
                .buttonStyle(.borderless)
                .accessibilityHint("Opens their page")
        } else {
            label()
        }
    }

    private func commentRow(_ comment: TaskComment, isReply: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            authorButton(comment.authorId) {
                PersonAvatar(email: comment.authorId, size: isReply ? 22 : 28)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    authorButton(comment.authorId) {
                        Text(name(comment.authorId))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.nx.ink)
                    }
                    if let date = comment.createdDate {
                        Text(date, format: .relative(presentation: .named))
                            .font(.caption)
                            .foregroundStyle(Color.nx.faint)
                    }
                    if comment.isEdited {
                        Text("(edited)").font(.caption).italic().foregroundStyle(Color.nx.faint)
                    }
                    if comment.pinned {
                        Label("Pinned", systemImage: "pin.fill")
                            .font(.caption2.weight(.bold))
                            .textCase(.uppercase)
                            .foregroundStyle(Color.nx.orangeInk)
                    }
                    Spacer(minLength: 0)
                    actionsMenu(comment, isReply: isReply)
                }
                if !isReply, !comment.assigneeId.isEmpty || comment.isResolved {
                    assigneeChip(comment)
                }
                Text(CommentHTML.display(comment.body))
                    .font(.subheadline)
                    .foregroundStyle(comment.isResolved ? Color.nx.dim : Color.nx.ink)
                    .textSelection(.enabled)
                reactionPills(comment)
                if !isReply, !comment.isResolved {
                    Button("Reply") {
                        replyTo = comment
                        composing = true
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.nx.dim)
                    .buttonStyle(.borderless)
                }
            }
        }
        .padding(.leading, isReply ? 30 : 0)
        .listRowBackground(comment.pinned ? Color.nx.orangeBg : nil)
    }

    /// "Assigned to Alex" / "Assigned to you", or "Resolved by …" once done.
    private func assigneeChip(_ c: TaskComment) -> some View {
        let tint = c.isResolved ? Color.nx.greenInk : Color.nx.blueInk
        let text = c.isResolved
            ? (c.resolvedBy.isEmpty ? "Resolved" : "Resolved by \(name(c.resolvedBy))")
            : (c.assigneeId == store.myEmail ? "Assigned to you" : "Assigned to \(TaskPeople.displayName(for: c.assigneeId))")
        return Label(text, systemImage: c.isResolved ? "checkmark.circle.fill" : "person.crop.circle")
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(c.isResolved ? Color.nx.greenBg : Color.nx.blueBg, in: Capsule())
    }

    /// "👍 2" pills; yours are highlighted, and a tap toggles yours.
    @ViewBuilder
    private func reactionPills(_ c: TaskComment) -> some View {
        let used = TaskComment.reactionChoices.filter { !(c.reactions[$0] ?? []).isEmpty }
        if !used.isEmpty {
            HStack(spacing: 6) {
                ForEach(used, id: \.self) { emoji in
                    let people = c.reactions[emoji] ?? []
                    let mine = people.contains(store.myEmail)
                    Button {
                        react(c, emoji)
                    } label: {
                        Text("\(emoji) \(people.count)")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(mine ? Color.nx.brand : Color.nx.dim)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(mine ? Color.nx.brandTint : Color.nx.cardRaised, in: Capsule())
                            .overlay(Capsule().stroke(mine ? Color.nx.brand : Color.nx.line, lineWidth: 1))
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("\(emoji), \(people.count) \(people.count == 1 ? "reaction" : "reactions")\(mine ? ", including yours" : "")")
                }
            }
        }
    }

    private func actionsMenu(_ c: TaskComment, isReply: Bool) -> some View {
        let mine = c.authorId == store.myEmail
        return Menu {
            Menu("React", systemImage: "face.smiling") {
                ForEach(TaskComment.reactionChoices, id: \.self) { emoji in
                    Button(emoji) { react(c, emoji) }
                }
            }
            Button(c.pinned ? "Unpin" : "Pin", systemImage: c.pinned ? "pin.slash" : "pin") {
                edit(c, CommentPatch(pinned: !c.pinned)) { $0.pinned.toggle() }
            }
            if !isReply {
                Button(c.assigneeId.isEmpty ? "Assign to…" : "Reassign…", systemImage: "person.crop.circle.badge.plus") { assigning = c }
                // An action item (assigned, or already resolved) can be closed or reopened.
                if !c.assigneeId.isEmpty || c.isResolved {
                    if c.isResolved {
                        Button("Reopen", systemImage: "arrow.uturn.backward") {
                            edit(c, CommentPatch(resolved: false)) { $0.resolvedAt = ""; $0.resolvedBy = "" }
                        }
                    } else {
                        Button("Resolve", systemImage: "checkmark.circle") {
                            let me = store.myEmail
                            edit(c, CommentPatch(resolved: true)) { $0.resolvedAt = ISO8601DateFormatter().string(from: .now); $0.resolvedBy = me }
                        }
                    }
                }
            }
            if mine {
                Divider()
                Button("Edit", systemImage: "pencil") { editing = c }
                Button("Delete", systemImage: "trash", role: .destructive) { deleting = c }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.nx.faint)
                .frame(width: 28, height: 22)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Comment actions")
    }

    // MARK: Comment actions

    /// Applies `local` at once, then the server's copy; puts it back on failure.
    private func edit(_ c: TaskComment, _ patch: CommentPatch, local: (inout TaskComment) -> Void) {
        guard let i = comments.firstIndex(where: { $0.id == c.id }) else { return }
        let before = comments[i]
        withAnimation(.snappy) { local(&comments[i]) }
        Task {
            do {
                let saved = try await store.service.editComment(id: c.id, patch)
                put(saved)
                await store.refresh(task.id)
            } catch {
                put(before)
                store.errorMessage = error.localizedDescription
            }
        }
    }

    private func react(_ c: TaskComment, _ emoji: String) {
        let me = store.myEmail
        guard let i = comments.firstIndex(where: { $0.id == c.id }) else { return }
        let before = comments[i]
        var people = before.reactions[emoji] ?? []
        if people.contains(me) { people.removeAll { $0 == me } } else { people.append(me) }
        let next = people
        withAnimation(.snappy) { comments[i].reactions[emoji] = next.isEmpty ? nil : next }
        Task {
            do {
                put(try await store.service.reactToComment(id: c.id, emoji: emoji))
            } catch {
                put(before)
                store.errorMessage = error.localizedDescription
            }
        }
    }

    private func put(_ c: TaskComment) {
        if let i = comments.firstIndex(where: { $0.id == c.id }) { withAnimation(.snappy) { comments[i] = c } }
    }

    private func delete(_ c: TaskComment) {
        Task {
            do {
                try await store.service.deleteComment(id: c.id)
                withAnimation(.snappy) { comments.removeAll { $0.id == c.id || $0.parentId == c.id } }
                await store.refresh(task.id)
            } catch {
                store.errorMessage = error.localizedDescription
            }
        }
    }

    private func saveEdit(_ c: TaskComment, body: String) async -> Bool {
        do {
            put(try await store.service.editComment(id: c.id, CommentPatch(body: body)))
            return true
        } catch {
            store.errorMessage = error.localizedDescription
            return false
        }
    }

    private func assign(_ c: TaskComment, to email: String) {
        guard email != c.assigneeId else { return }
        // A hand-off reopens the item, as the server does.
        edit(c, CommentPatch(assigneeEmail: email)) {
            $0.assigneeId = email
            $0.resolvedAt = ""
            $0.resolvedBy = ""
        }
    }

    // MARK: Composer

    /// The word being typed after an "@", if any.
    private var mentionQuery: String? {
        guard let at = draft.lastIndex(of: "@") else { return nil }
        let after = draft[draft.index(after: at)...]
        // Stop suggesting once the name is picked or the line moves on.
        guard !after.contains("\n"), after.count <= 30 else { return nil }
        if mentions.keys.contains(where: { after.hasPrefix($0) }) { return nil }
        let before = at == draft.startIndex ? " " : draft[draft.index(before: at)]
        guard before == " " || before == "\n" else { return nil }
        return String(after)
    }

    private var suggestions: [String] {
        guard let query = mentionQuery else { return [] }
        return store.knownPeople.filter { email in
            email != store.myEmail &&
            (query.isEmpty || TaskPeople.displayName(for: email).localizedStandardContains(query) || email.localizedStandardContains(query))
        }
        .prefix(5).map { $0 }
    }

    @ViewBuilder
    private var composer: some View {
        if let replyTo {
            HStack {
                Label("Replying to \(replyTo.authorId == store.myEmail ? "yourself" : TaskPeople.displayName(for: replyTo.authorId))",
                      systemImage: "arrowshape.turn.up.left")
                    .font(.caption)
                    .foregroundStyle(Color.nx.dim)
                Spacer()
                Button("Cancel reply", systemImage: "xmark.circle.fill") { self.replyTo = nil }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(Color.nx.faint)
                    .buttonStyle(.borderless)
            }
        }
        ForEach(suggestions, id: \.self) { email in
            Button {
                pick(email)
            } label: {
                HStack(spacing: 10) {
                    PersonAvatar(email: email, size: 24)
                    Text(TaskPeople.displayName(for: email)).foregroundStyle(Color.nx.ink)
                    Spacer()
                    Text(email).font(.caption).foregroundStyle(Color.nx.faint).lineLimit(1)
                }
            }
        }
        HStack(alignment: .bottom) {
            TextField(replyTo == nil ? "Add a comment — @ to mention" : "Write a reply", text: $draft, axis: .vertical)
                .lineLimit(1...6)
                .focused($composing)
            Button("Send", systemImage: "arrow.up.circle.fill", action: send)
                .labelStyle(.iconOnly)
                .font(.title2)
                .foregroundStyle(trimmed.isEmpty ? Color.nx.faint : Color.nx.brand)
                .disabled(trimmed.isEmpty)
                .buttonStyle(.plain)
        }
        // On one row, not the Section: a Form presents a Section's sheets
        // once per row.
        .sheet(item: $editing) { c in
            CommentEditSheet(comment: c) { body in await saveEdit(c, body: body) }
        }
        .sheet(item: $assigning) { c in
            PeoplePickerSheet(title: "Assign comment", single: true, allowNone: true,
                              selected: c.assigneeId.isEmpty ? [] : [c.assigneeId]) { list in
                assign(c, to: list.first ?? "")
            }
            .environment(store)
        }
        .confirmationDialog("Delete this comment?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { c in
            Button("Delete", role: .destructive) { delete(c) }
        } message: { _ in
            Text("It can't be brought back.")
        }
    }

    private var trimmed: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Replaces the half-typed "@que" with "@Full Name ".
    private func pick(_ email: String) {
        guard let at = draft.lastIndex(of: "@") else { return }
        let name = TaskPeople.displayName(for: email)
        draft = String(draft[..<at]) + "@\(name) "
        mentions[name] = email
    }

    private func send() {
        let text = trimmed
        guard !text.isEmpty else { return }
        let body = CommentHTML.body(text, mentions: mentions)
        let parent = replyTo?.id ?? ""
        draft = ""
        mentions = [:]
        replyTo = nil
        Task {
            do {
                let posted = try await store.service.addComment(taskId: task.id, body: body, parentId: parent)
                withAnimation { comments.append(posted) }
                await store.refresh(task.id)
            } catch {
                draft = text
                store.errorMessage = error.localizedDescription
            }
        }
    }

    private func reload() async {
        let all = ((try? await store.service.fetchComments(taskId: task.id)) ?? []).sorted { $0.createdAt < $1.createdAt }
        comments = all
    }
}

#Preview("Comments") {
    @Previewable @State var store = TasksStore(service: SampleTaskService())
    Form {
        if let task = store.task("t1") { TaskCommentsSection(task: task) }
    }
    .environment(store)
    .task { await store.load() }
}
