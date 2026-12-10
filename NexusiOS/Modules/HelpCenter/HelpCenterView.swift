import SwiftUI

// MARK: - Store

/// Help Center state: known issues, the search box, Ask Nexus. Tickets live in
/// a `TicketsStore` the Help Center owns, so the Tickets module's row, detail
/// and create sheet are reused as they are.
@Observable
final class HelpStore {
    private(set) var knownIssues: [KnownIssue] = []
    private(set) var results: [KBSearchResult] = []
    private(set) var isSearching = false
    var errorMessage: String?

    let service: any HelpService
    var myEmail: String { service.myEmail }
    var isSample: Bool { service.isSample }

    init(service: any HelpService) {
        self.service = service
    }

    func loadKnownIssues() async {
        guard let reply = try? await service.fetchKnownIssues() else { return }
        let today = TaskDay.today
        // The server already hides expired issues from most people; editors
        // get them all, so expire locally too (knownIssuesStore.js).
        knownIssues = reply.issues.filter { !$0.expired && ($0.until.isEmpty || $0.until >= today) }
    }

    func search(_ query: String) async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2 else {
            results = []
            return
        }
        isSearching = true
        defer { isSearching = false }
        do {
            let reply = try await service.searchKB(q, limit: 8)
            results = reply.results
            if results.isEmpty { await service.logEmptySearch(q) }
        } catch {
            results = []
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Module root

/// Screens pushed inside the Help Center.
enum HelpRoute: Hashable {
    case ask(String)
    case page(String)
    case ticket(String)
    case myTickets
}

/// Root of the Help Center tab (views/Support.jsx): known issues, search with
/// Ask Nexus, the four tiles, My tickets, and "How do I…".
struct HelpModuleView: View {
    @Environment(AppRouter.self) private var router
    @State private var store: HelpStore
    @State private var tickets: TicketsStore
    /// Screens Home asks for. Help Center lives inside More's stack (typed to
    /// MoreRoute), so it can't own a path; each request becomes one push.
    @State private var path: [HelpRoute] = []
    @State private var pushed: HelpRoute?
    @State private var draft: TicketDraft?

    init(service: any HelpService, tickets: any TicketService) {
        _store = State(initialValue: HelpStore(service: service))
        _tickets = State(initialValue: TicketsStore(service: tickets))
    }

    var body: some View {
        HelpHomeView(path: $path, draft: $draft)
            .navigationDestination(for: HelpRoute.self) { destination($0) }
            .navigationDestination(item: $pushed) { destination($0) }
            .onChange(of: path) { _, new in
                guard let last = new.last else { return }
                pushed = last
                path.removeAll()
            }
            .sheet(item: $draft) { draft in
                CreateTicketView(subject: draft.subject, description: draft.description, type: draft.type)
                    .environment(tickets)
            }
            .alert("Something went wrong", isPresented: Binding(
                get: { store.errorMessage != nil || tickets.errorMessage != nil },
                set: { if !$0 { store.errorMessage = nil; tickets.errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(store.errorMessage ?? tickets.errorMessage ?? "")
            }
            .task {
                async let issues: () = store.loadKnownIssues()
                async let list: () = tickets.load()
                _ = await (issues, list)
            }
            .onChange(of: router.pendingHelp, initial: true) { _, destination in
                guard let destination else { return }
                router.pendingHelp = nil
                if destination == .myTickets { path = [.myTickets] }
            }
            .environment(store)
            .environment(tickets)
            .environment(\.openTicket, OpenTicketAction { pushed = .ticket($0) })
    }

    private func destination(_ route: HelpRoute) -> some View {
        HelpDestinationView(route: route, draft: $draft)
            .environment(store)
            .environment(tickets)
    }
}

/// One pushed Help Center screen. It hosts its own next push so a ticket
/// opened from My tickets stacks on top instead of replacing the list.
struct HelpDestinationView: View {
    @Environment(HelpStore.self) private var store
    @Environment(TicketsStore.self) private var tickets
    let route: HelpRoute
    @Binding var draft: TicketDraft?
    @State private var next: HelpRoute?

    var body: some View {
        Group {
            switch route {
            case .ask(let q): AskNexusView(question: q, draft: $draft)
            case .page(let id): KBPageView(pageId: id, draft: $draft)
            case .ticket(let id): TicketDetailView(ticketId: id)
            case .myTickets: MyTicketsView(draft: $draft)
            }
        }
        .environment(\.openTicket, OpenTicketAction { next = .ticket($0) })
        .navigationDestination(item: $next) { route in
            HelpDestinationView(route: route, draft: $draft)
                .environment(store)
                .environment(tickets)
        }
    }
}

// MARK: - Home

struct HelpHomeView: View {
    @Environment(HelpStore.self) private var store
    @Environment(TicketsStore.self) private var tickets
    @Environment(AppRouter.self) private var router
    @Binding var path: [HelpRoute]
    @Binding var draft: TicketDraft?
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("How can we help?")
                        .font(NXType.largeTitle)
                        .tracking(-1)
                        .foregroundStyle(Color.nx.ink)
                    Text("Guides, Knowledge Base, or a real person")
                        .font(.system(size: 17))
                        .foregroundStyle(Color.nx.dim)
                }

                searchBox
                if !query.trimmingCharacters(in: .whitespaces).isEmpty { searchResults }

                if store.isSample { SampleDataNotice() }
                ForEach(store.knownIssues) { KnownIssueBanner(issue: $0) }

                HStack(spacing: 12) {
                    HelpTile(title: "Submit a ticket", detail: "Any department", systemImage: "ticket", tint: Color.nx.brand, prominent: true) {
                        draft = TicketDraft()
                    }
                    HelpTile(title: "Ask Nexus", detail: "Instant answers", systemImage: "bubble.left", tint: Color.nx.brand) {
                        searchFocused = true
                    }
                }

                howDoICard

                HStack(spacing: 12) {
                    QuickCard(systemImage: "book", tint: Color.nx.blueInk, title: "Documentation", subtitle: "Guides") {
                        searchFocused = true
                    }
                    QuickCard(systemImage: "graduationcap", tint: Color.nx.modPeople, title: "Training", subtitle: "Coming soon") {}
                        .disabled(true)
                        .opacity(0.6)
                }

                myTicketsCard
            }
            .padding(.horizontal, NXSpace.gutter)
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .background(Color.nx.bg)
        .scrollDismissesKeyboard(.interactively)
        .refreshable {
            await store.loadKnownIssues()
            await tickets.load()
        }
    }

    private var openCount: Int {
        tickets.tickets.filter { !$0.isClosed && $0.requesterId == tickets.myEmail }.count
    }

    // MARK: Search

    private var searchBox: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Color.nx.faint)
            TextField("Ask Nexus anything...", text: $query)
                .font(.system(size: 17))
                .focused($searchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit { askIfPossible() }
            if !query.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { query = "" }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(Color.nx.faint)
                    .buttonStyle(.plain)
            } else {
                // Dictation lives on the keyboard; the mic just opens it.
                Button("Dictate", systemImage: "mic") { searchFocused = true }
                    .labelStyle(.iconOnly)
                    .font(.system(size: 18))
                    .foregroundStyle(Color.nx.faint)
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 56)
        .background(Color.nx.card, in: Capsule())
        .task(id: query) {
            // Debounce like the web's dropdown: a short pause, then search.
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await store.search(query)
        }
    }

    private func askIfPossible() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 3 else { return }
        searchFocused = false
        path.append(.ask(q))
    }

    @ViewBuilder
    private var searchResults: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        VStack(alignment: .leading, spacing: 0) {
            Button {
                askIfPossible()
            } label: {
                Label("Ask Nexus: \u{201C}\(q)\u{201D}", systemImage: "sparkles")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.nx.brand)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            }
            Divider().overlay(Color.nx.line)
            if store.isSearching && store.results.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Searching the Knowledge Base…").font(.footnote).foregroundStyle(Color.nx.dim)
                }
                .padding(14)
            } else if store.results.isEmpty {
                Text("No Knowledge Base page matches \u{201C}\(q)\u{201D}. Ask Nexus above, or file a ticket.")
                    .font(.footnote)
                    .foregroundStyle(Color.nx.dim)
                    .padding(14)
            } else {
                ForEach(store.results) { result in
                    NavigationLink(value: HelpRoute.page(result.id)) {
                        KBResultRow(result: result)
                    }
                    .buttonStyle(.plain)
                    Divider().overlay(Color.nx.line).padding(.leading, 14)
                }
            }
        }
        .nexusCard()
    }

    // MARK: Cards

    private var myTicketsCard: some View {
        let mine = tickets.tickets
            .filter { !$0.isClosed && $0.requesterId == tickets.myEmail }
            .sorted { $0.modifiedAt > $1.modifiedAt }
        return VStack(alignment: .leading, spacing: NXSpace.gap) {
            CardHeader("My tickets", count: mine.count) {
                Button("See all") { path.append(.myTickets) }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.nx.brand)
            }
            if !tickets.hasLoaded {
                ProgressView().frame(maxWidth: .infinity).padding(24)
            } else if mine.isEmpty {
                VStack(spacing: 4) {
                    EmptyStateView(systemImage: "checkmark.circle", tint: Color.nx.greenInk, headline: "Nothing open right now",
                                   message: "Anything you submit shows up here with its status.")
                }
                .frame(maxWidth: .infinity)
                .nexusCard()
            } else {
                ForEach(mine.prefix(3)) { ticket in
                    TicketRow(ticket: ticket, myEmail: tickets.myEmail)
                }
            }
        }
    }

    private var howDoICard: some View {
        VStack(alignment: .leading, spacing: NXSpace.gap) {
            Text("How do I…").font(NXType.title).tracking(-0.4).foregroundStyle(Color.nx.ink)
            ForEach(HowDoIRow.all) { row in
                Button {
                    switch row.action {
                    case .workday(let destination): router.open(destination)
                    case .ticket(let type): draft = TicketDraft(type: type)
                    }
                } label: {
                    HStack {
                        Text(row.question).font(.system(size: 17)).foregroundStyle(Color.nx.ink)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Color.nx.chevron)
                    }
                    .padding(.horizontal, 18)
                    .frame(height: 60)
                    .background(Color.nx.card, in: RoundedRectangle(cornerRadius: NXRadius.card, style: .continuous))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint(row.answer)
            }
        }
    }
}

struct HelpTile: View {
    let title: String
    let detail: String
    let systemImage: String
    let tint: Color
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: systemImage)
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(prominent ? Color.white : tint)
                Spacer(minLength: 16)
                Text(title)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(prominent ? Color.white : Color.nx.ink)
                Text(detail)
                    .font(.system(size: 14))
                    .foregroundStyle(prominent ? Color.white.opacity(0.75) : Color.nx.dim)
            }
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
            .padding(16)
            .background(prominent ? Color.nx.brand : Color.nx.card, in: RoundedRectangle(cornerRadius: NXRadius.card, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

struct KnownIssueBanner: View {
    let issue: KnownIssue

    private var background: Color {
        switch issue.severity {
        case .info: Color.nx.blueBg
        case .warning: Color.nx.orangeBg
        case .outage: Color.nx.redBg
        }
    }

    private var ink: Color {
        switch issue.severity {
        case .info: Color.nx.blueInk
        case .warning: Color.nx.orangeInk
        case .outage: Color.nx.redInk
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: issue.severity.systemImage)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(ink)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(Text("Known issue:").bold()) \(issue.note.isEmpty ? issue.title : "\(issue.title). \(issue.note)")")
                    .font(.system(size: 16))
                    .foregroundStyle(Color.nx.ink)
                if !issue.until.isEmpty {
                    Text("Expected until \(TaskDay.label(for: issue.until)). No need to file a ticket.")
                        .font(NXType.meta)
                        .foregroundStyle(Color.nx.dim)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(background, in: RoundedRectangle(cornerRadius: NXRadius.card, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

struct KBResultRow: View {
    let result: KBSearchResult

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            IconChip(systemImage: "doc.text", tint: Color.nx.blueInk, size: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(result.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.nx.ink)
                Text(result.snippet.isEmpty ? result.summary : result.snippet)
                    .font(.footnote).foregroundStyle(Color.nx.dim).lineLimit(2)
                HStack(spacing: 6) {
                    Pill(text: "Knowledge base", color: Color.nx.blueInk)
                    if !result.collection.isEmpty {
                        Text(result.collection).font(.caption).foregroundStyle(Color.nx.faint).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .contentShape(.rect)
    }
}

// MARK: - Ask Nexus

struct AskNexusView: View {
    @Environment(HelpStore.self) private var store
    let question: String
    @Binding var draft: TicketDraft?
    @State private var answer: AskAnswer?
    @State private var failure: String?
    @State private var vote: Bool?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(question)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color.nx.ink)

                Group {
                    if let failure {
                        LoadErrorView(message: failure) { await load() }
                    } else if let answer {
                        answerCard(answer)
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Nexus is reading the guides…").font(.subheadline).foregroundStyle(Color.nx.dim)
                            ForEach(0..<3, id: \.self) { i in
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(Color.nx.cardRaised)
                                    .frame(width: i == 2 ? 180 : nil, height: 12)
                            }
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .nexusCard()
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Still need help?").font(.headline).foregroundStyle(Color.nx.ink)
                    Text("Our support team can help with this.").font(.subheadline).foregroundStyle(Color.nx.dim)
                    // Seed the subject from the question, cut at a word (ticketSeed.js).
                    // Primary when the answer didn't cover it, otherwise secondary.
                    if needsTicket {
                        Button("File a ticket", action: fileTicket).buttonStyle(.borderedProminent)
                    } else {
                        Button("File a ticket", action: fileTicket).buttonStyle(.bordered)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .nexusCard()
            }
            .padding()
        }
        .background(Color.nx.bg)
        .navigationTitle("Ask Nexus")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func fileTicket() {
        draft = TicketDraft(subject: Self.seedSubject(question), description: question)
    }

    private var needsTicket: Bool { failure != nil || (answer?.isUncovered ?? false) || (answer?.offline ?? false) }

    private func load() async {
        failure = nil
        do {
            answer = try await store.service.ask(question)
        } catch {
            failure = (error as? NexusAPIError)?.status == 429
                ? error.localizedDescription
                : "Nexus could not answer right now. Try again in a moment."
        }
    }

    @ViewBuilder
    private func answerCard(_ answer: AskAnswer) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if answer.offline {
                Text("Nexus cannot write an answer right now. These may help:")
                    .font(.subheadline).foregroundStyle(Color.nx.dim)
            } else if answer.isUncovered {
                Text("The guides and the Knowledge Base do not cover this yet.")
                    .font(.subheadline).foregroundStyle(Color.nx.dim)
            } else {
                Text(Self.render(answer.answer))
                    .font(.body)
                    .foregroundStyle(Color.nx.ink)
                    .textSelection(.enabled)
            }
            if !answer.sources.isEmpty {
                Text("Sources").font(.caption.weight(.semibold)).foregroundStyle(Color.nx.dim)
                ForEach(answer.sources) { source in
                    NavigationLink(value: HelpRoute.page(source.id)) {
                        HStack(spacing: 8) {
                            if let n = source.n {
                                Text("\(n)")
                                    .font(.caption2.weight(.bold))
                                    .frame(width: 18, height: 18)
                                    .background(Color.nx.brandTint, in: .circle)
                                    .foregroundStyle(Color.nx.brand)
                            }
                            Text(source.title).font(.subheadline).foregroundStyle(Color.nx.brand)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.nx.faint)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            if !answer.isUncovered && !answer.offline {
                Divider().overlay(Color.nx.line)
                HelpfulRow(vote: $vote, title: "Was this helpful?") { helpful in
                    try? await store.service.sendFeedback(HelpFeedback(targetKind: "answer", targetId: question, helpful: helpful, question: question))
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .nexusCard()
    }

    /// The answer uses `**bold**`, "1." steps, "-" bullets and `[n]` cites.
    /// Markdown handles the first; the lists are kept as plain lines.
    static func render(_ text: String) -> AttributedString {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            let t = line.trimmingCharacters(in: .whitespaces)
            return t.hasPrefix("- ") ? "•" + t.dropFirst() : t
        }
        let joined = lines.joined(separator: "\n")
        return (try? AttributedString(markdown: joined, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(joined)
    }

    static func seedSubject(_ q: String) -> String {
        guard q.count > 120 else { return q }
        let cut = q.prefix(117)
        let atWord = cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)
        return atWord + "..."
    }
}

/// Thumbs up / down, one vote that can be changed.
struct HelpfulRow: View {
    @Binding var vote: Bool?
    let title: String
    let send: (Bool) async -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(vote == nil ? title : "Thanks for the feedback.")
                .font(.subheadline)
                .foregroundStyle(Color.nx.dim)
            Spacer()
            ForEach([true, false], id: \.self) { helpful in
                Button {
                    vote = helpful
                    Task { await send(helpful) }
                } label: {
                    Image(systemName: helpful ? "hand.thumbsup" : "hand.thumbsdown")
                        .symbolVariant(vote == helpful ? .fill : .none)
                        .foregroundStyle(vote == helpful ? Color.nx.brand : Color.nx.dim)
                        .frame(width: 36, height: 36)
                        .background(Color.nx.cardRaised, in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(helpful ? "Yes, helpful" : "No, not helpful")
            }
        }
    }
}

// MARK: - Knowledge Base page

struct KBPageView: View {
    @Environment(HelpStore.self) private var store
    let pageId: String
    @Binding var draft: TicketDraft?
    @State private var page: KBPage?
    @State private var failure: String?
    @State private var vote: Bool?

    var body: some View {
        ScrollView {
            if let failure {
                LoadErrorView(message: failure) { await load() }
            } else if let page {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            if !page.typeLabel.isEmpty { Pill(text: page.typeLabel, color: Color.nx.blueInk) }
                            Text("\(page.readingMinutes) min read").font(.caption).foregroundStyle(Color.nx.faint)
                        }
                        Text(page.title).font(.title2.weight(.bold)).foregroundStyle(Color.nx.ink)
                        if !page.summary.isEmpty {
                            Text(page.summary).font(.subheadline).foregroundStyle(Color.nx.dim)
                        }
                    }
                    KBBodyView(node: page.body)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .nexusCard()
                    HelpfulRow(vote: $vote, title: "Was this page helpful?") { helpful in
                        try? await store.service.votePage(id: page.id, helpful: helpful)
                    }
                    .padding(16)
                    .nexusCard()
                    if !page.related.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            CardHeader("Related").padding(16)
                            ForEach(page.related) { related in
                                NavigationLink(value: HelpRoute.page(related.id)) {
                                    HStack {
                                        Text(related.title).font(.subheadline).foregroundStyle(Color.nx.ink)
                                        Spacer()
                                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.nx.faint)
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 12)
                                }
                                .buttonStyle(.plain)
                                Divider().overlay(Color.nx.line).padding(.leading, 16)
                            }
                        }
                        .nexusCard()
                    }
                }
                .padding()
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(40)
            }
        }
        .background(Color.nx.bg)
        .navigationTitle(page?.code.isEmpty == false ? (page?.code ?? "") : "Knowledge base")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: pageId) { await load() }
    }

    private func load() async {
        failure = nil
        do {
            let loaded = try await store.service.fetchPage(id: pageId)
            page = loaded
            vote = loaded.myVote
        } catch {
            failure = (error as? NexusAPIError)?.isNotFound == true
                ? "This page isn't available to you, or it was removed."
                : error.localizedDescription
        }
    }
}

/// Renders a KB block tree: headings, paragraphs, lists, callouts, steps, images.
struct KBBodyView: View {
    let node: KBNode

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(node.content.enumerated()), id: \.offset) { _, child in
                block(child)
            }
        }
    }

    @ViewBuilder
    private func block(_ n: KBNode) -> some View {
        switch n.type {
        case "heading":
            Text(n.attributed)
                .font(n.level <= 2 ? .title3.weight(.semibold) : .headline)
                .foregroundStyle(Color.nx.ink)
                .padding(.top, 6)
        case "paragraph":
            Text(n.attributed).font(.body).foregroundStyle(Color.nx.ink)
        case "bulletList", "orderedList", "checklist":
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(n.content.enumerated()), id: \.offset) { i, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(n.type == "orderedList" ? "\(i + 1)." : (n.type == "checklist" ? "☐" : "•"))
                            .font(.body.monospacedDigit())
                            .foregroundStyle(Color.nx.dim)
                        KBBodyView(node: item)
                    }
                }
            }
        case "steps":
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(n.content.enumerated()), id: \.offset) { i, step in
                    HStack(alignment: .top, spacing: 10) {
                        Text("\(i + 1)")
                            .font(.caption.weight(.bold))
                            .frame(width: 22, height: 22)
                            .background(Color.nx.brandTint, in: .circle)
                            .foregroundStyle(Color.nx.brand)
                        VStack(alignment: .leading, spacing: 4) {
                            if !step.title.isEmpty {
                                Text(step.title).font(.body.weight(.semibold)).foregroundStyle(Color.nx.ink)
                            }
                            KBBodyView(node: step)
                        }
                    }
                }
            }
        case "callout":
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: n.kind == "warning" ? "exclamationmark.triangle" : "info.circle")
                    .foregroundStyle(n.kind == "warning" ? Color.nx.orangeInk : Color.nx.blueInk)
                KBBodyView(node: n)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background((n.kind == "warning" ? Color.nx.orangeInk : Color.nx.blueInk).opacity(0.1), in: .rect(cornerRadius: 8))
        case "image":
            if let url = URL(string: n.src), !n.src.isEmpty {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFit()
                } placeholder: {
                    Color.nx.cardRaised.frame(height: 160)
                }
                .clipShape(.rect(cornerRadius: 8))
                .accessibilityLabel(n.alt)
            }
        case "file", "video", "embedPage":
            if let url = URL(string: n.src), !n.src.isEmpty {
                Link(destination: url) {
                    Label(n.title.isEmpty ? "Attachment" : n.title, systemImage: "paperclip")
                }
                .font(.subheadline)
            } else if !n.title.isEmpty {
                Label(n.title, systemImage: "paperclip").font(.subheadline).foregroundStyle(Color.nx.dim)
            }
        case "text":
            Text(n.text).font(.body).foregroundStyle(Color.nx.ink)
        case "table":
            // Tables flatten to one line per row; the web renders a grid.
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(n.content.enumerated()), id: \.offset) { _, row in
                    Text(row.content.map(\.plainText).joined(separator: " · "))
                        .font(.footnote)
                        .foregroundStyle(Color.nx.dim)
                }
            }
        default:
            if n.content.isEmpty {
                if !n.plainText.isEmpty { Text(n.plainText).font(.body).foregroundStyle(Color.nx.ink) }
            } else {
                KBBodyView(node: n)
            }
        }
    }
}

// MARK: - My tickets

/// The requester's own tickets: Open / Following / Closed (Support.jsx).
struct MyTicketsView: View {
    @Environment(TicketsStore.self) private var tickets
    @Binding var draft: TicketDraft?
    @State private var tab: Tab = .open
    @State private var search = ""

    enum Tab: String, CaseIterable, Identifiable {
        case open, following, closed
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    private func matches(_ t: Ticket, _ tab: Tab) -> Bool {
        let me = tickets.myEmail
        let mine = t.requesterId == me
        let involved = t.watcherIds.contains(me) || t.createdById == me || t.approverId == me
        switch tab {
        case .open: return !t.isClosed && mine
        case .following: return !t.isClosed && !mine && involved
        case .closed: return t.isClosed && (mine || involved)
        }
    }

    private var rows: [Ticket] {
        tickets.tickets
            .filter { matches($0, tab) }
            .filter { search.isEmpty || $0.subject.localizedStandardContains(search) || $0.code.contains(search) }
            .sorted { $0.modifiedAt > $1.modifiedAt }
    }

    var body: some View {
        List {
            Section {
                Picker("Tab", selection: $tab) {
                    ForEach(Tab.allCases) { t in
                        Text("\(t.title) \(tickets.tickets.filter { matches($0, t) }.count)").tag(t)
                    }
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            Section {
                ForEach(rows) { ticket in
                    TicketRow(ticket: ticket, myEmail: tickets.myEmail)
                        .listRowInsets(EdgeInsets(top: 5, leading: 0, bottom: 5, trailing: 0))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.nx.bg)
        .searchable(text: $search, prompt: "Ticket number or title")
        .overlay {
            if tickets.hasLoaded && rows.isEmpty {
                if !search.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else {
                    emptyState
                }
            } else if !tickets.hasLoaded {
                ProgressView()
            }
        }
        .refreshable { await tickets.load() }
        .navigationTitle("My tickets")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Submit a ticket", systemImage: "plus") { draft = TicketDraft() }
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        switch tab {
        case .open:
            VStack(spacing: 8) {
                EmptyStateView(systemImage: "checkmark.circle", tint: Color.nx.greenInk, headline: "Nothing open right now",
                               message: "Anything you submit shows up here with its status.")
                Button("Submit a ticket") { draft = TicketDraft() }.buttonStyle(.borderedProminent)
            }
        case .following:
            EmptyStateView(systemImage: "eye", tint: Color.nx.blueInk, headline: "Not following any tickets",
                           message: "A ticket you raise for someone else, or are added to, shows up here until it is closed.")
        case .closed:
            EmptyStateView(systemImage: "archivebox", tint: Color.nx.dim, headline: "No closed tickets yet",
                           message: "Tickets you confirm as resolved move here.")
        }
    }
}

#Preview {
    NavigationStack {
        HelpModuleView(service: SampleHelpService(), tickets: SampleTicketService())
            .navigationTitle("Help Center")
    }
    .environment(AppRouter())
}
