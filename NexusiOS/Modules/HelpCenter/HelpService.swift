import Foundation

/// Help Center data: known issues, Knowledge Base search and pages, Ask Nexus,
/// feedback. Tickets come through `TicketService`, which the Help Center shares
/// with the Tickets tab.
protocol HelpService: Sendable {
    var myEmail: String { get }
    var isSample: Bool { get }

    func fetchKnownIssues() async throws -> KnownIssuesReply
    func searchKB(_ query: String, limit: Int) async throws -> KBSearchReply
    func fetchPage(id: String) async throws -> KBPage
    func votePage(id: String, helpful: Bool) async throws
    func ask(_ question: String) async throws -> AskAnswer
    func sendFeedback(_ feedback: HelpFeedback) async throws
    func logEmptySearch(_ query: String) async
}

// MARK: - Live API

struct NexusHelpAPI: HelpService {
    let client: NexusAPIClient
    let myEmail: String
    var isSample: Bool { false }

    func fetchKnownIssues() async throws -> KnownIssuesReply { try await client.get("/help-center/known-issues") }

    func searchKB(_ query: String, limit: Int) async throws -> KBSearchReply {
        try await client.get("/kb/search", query: ["q": query, "limit": String(limit)])
    }

    func fetchPage(id: String) async throws -> KBPage { try await client.get("/kb/pages/\(id)") }

    func votePage(id: String, helpful: Bool) async throws {
        try await client.fire("POST", "/kb/pages/\(id)/feedback", body: ["helpful": JSONValue.bool(helpful)])
    }

    func ask(_ question: String) async throws -> AskAnswer {
        try await client.post("/help-center/ask", body: AskQuestion(question: question))
    }

    func sendFeedback(_ feedback: HelpFeedback) async throws {
        try await client.fire("POST", "/help-center/feedback", body: feedback)
    }

    /// Best effort: a failed log is nobody's problem.
    func logEmptySearch(_ query: String) async {
        try? await client.fire("POST", "/help-center/search-log", body: HelpSearchLog(q: query, results: 0, source: "help"))
    }
}

// MARK: - Sample data

final class SampleHelpService: HelpService {
    let myEmail = "me@nexus.app"
    var isSample: Bool { true }

    private var votes: [String: Bool] = [:]

    private let pages: [KBPage] = [
        KBPage(id: "kb-timeoff", title: "Requesting time off", summary: "How to ask for vacation, sick, or personal days and what happens next.",
               body: KBNode(type: "doc", content: [
                KBNode(type: "paragraph", content: [KBNode(type: "text", text: "Time off is requested from Workday. Your manager is notified right away and you'll see the decision in My requests.")]),
                KBNode(type: "heading", content: [KBNode(type: "text", text: "Steps")], level: 2),
                KBNode(type: "orderedList", content: [
                    KBNode(type: "listItem", content: [KBNode(type: "paragraph", content: [KBNode(type: "text", text: "Open Workday and choose Time off.")])]),
                    KBNode(type: "listItem", content: [KBNode(type: "paragraph", content: [KBNode(type: "text", text: "Tap Request time off, pick the dates and a reason.")])]),
                    KBNode(type: "listItem", content: [KBNode(type: "paragraph", content: [KBNode(type: "text", text: "Add a note if it helps your manager plan cover.")])]),
                ]),
                KBNode(type: "callout", content: [KBNode(type: "paragraph", content: [KBNode(type: "text", text: "Requests for past dates need the past-date option turned on.")])]),
               ])),
        KBPage(id: "kb-punch", title: "Clocking in and out", summary: "Punching from your phone, breaks, and what the location check does.",
               body: KBNode(type: "doc", content: [
                KBNode(type: "paragraph", content: [KBNode(type: "text", text: "Punch in when you start work and out when you finish. Your location is checked only at the moment you punch.")]),
                KBNode(type: "bulletList", content: [
                    KBNode(type: "listItem", content: [KBNode(type: "paragraph", content: [KBNode(type: "text", text: "Start and end breaks from the same card.")])]),
                    KBNode(type: "listItem", content: [KBNode(type: "paragraph", content: [KBNode(type: "text", text: "Forgot to punch? Ask for a fix from the Timesheet tab.")])]),
                ]),
               ])),
        KBPage(id: "kb-tickets", title: "Getting help with a ticket", summary: "When to file a ticket, what to include, and how replies work.",
               body: KBNode(type: "doc", content: [
                KBNode(type: "paragraph", content: [KBNode(type: "text", text: "File a ticket for anything broken, missing, or needed. Describe what you expected and what happened.")]),
                KBNode(type: "paragraph", content: [KBNode(type: "text", text: "You'll get a reply in the ticket itself; confirm it's resolved or reopen it if not.")]),
               ])),
    ]

    func fetchKnownIssues() async throws -> KnownIssuesReply {
        KnownIssuesReply(issues: [
            KnownIssue(id: "ki-1", title: "Photo uploads are slow on cellular", note: "Attachments may take a minute to appear. No need to file a ticket.",
                       severity: .warning, until: TaskDay.adding(2, to: TaskDay.today)),
        ])
    }

    func searchKB(_ query: String, limit: Int) async throws -> KBSearchReply {
        let words = query.lowercased().split(separator: " ").map(String.init)
        let hits = pages.filter { p in
            let hay = (p.title + " " + p.summary + " " + p.body.plainText).lowercased()
            return words.contains { hay.contains($0) }
        }
        return KBSearchReply(results: hits.prefix(limit).map { p in
            var r = KBSearchResult(id: p.id, title: p.title, summary: p.summary, typeLabel: "How-to", collection: "Employee guide")
            r.snippet = p.summary
            return r
        })
    }

    func fetchPage(id: String) async throws -> KBPage {
        guard var page = pages.first(where: { $0.id == id }) else {
            throw NexusAPIError(status: 404, payload: Data(#"{"detail":"Page not found"}"#.utf8))
        }
        page.helpful = 12
        page.notHelpful = 1
        page.myVote = votes[id]
        page.related = pages.filter { $0.id != id }.map { KBSearchResult(id: $0.id, title: $0.title, summary: $0.summary) }
        return page
    }

    func votePage(id: String, helpful: Bool) async throws { votes[id] = helpful }

    func ask(_ question: String) async throws -> AskAnswer {
        try await Task.sleep(for: .milliseconds(900))
        let reply = try await searchKB(question, limit: 3)
        guard !reply.results.isEmpty else { return AskAnswer(answer: "", sources: [], grounded: false) }
        let sources = reply.results.enumerated().map { i, r in AskAnswer.Source(id: r.id, title: r.title, n: i + 1) }
        let first = reply.results[0]
        return AskAnswer(answer: "**\(first.title)**\n\n\(first.summary) [1]\n\n1. Open the module named in the page.\n2. Follow the steps there; the page has the details.\n\n- Still stuck? File a ticket and the team will take it from here.",
                         sources: sources)
    }

    func sendFeedback(_ feedback: HelpFeedback) async throws {}
    func logEmptySearch(_ query: String) async {}
}
