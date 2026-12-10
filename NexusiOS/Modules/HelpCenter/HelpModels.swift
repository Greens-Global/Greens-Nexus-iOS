import SwiftUI

// Help Center shapes: backend/routers/help_center.py (known issues, Ask Nexus,
// feedback) and routers/kb.py (search cards, page detail). KB replies are
// snake_case, unlike the rest of the API.

// MARK: - Known issues

struct KnownIssue: Identifiable, Hashable, Decodable {
    enum Severity: String, LenientEnum, CaseIterable {
        case info, warning, outage
        static let fallback = Severity.info

        var color: Color {
            switch self {
            case .info: Color.nx.blueInk
            case .warning: Color.nx.orangeInk
            case .outage: Color.nx.redInk
            }
        }

        var systemImage: String {
            switch self {
            case .info: "info.circle"
            case .warning: "exclamationmark.triangle"
            case .outage: "bolt.slash"
            }
        }
    }

    var id: String
    var title: String
    var note: String = ""
    var severity: Severity = .info
    /// `YYYY-MM-DD` the issue is expected to last until, or empty.
    var until: String = ""
    var postedBy: String = ""
    var postedAt: String = ""
    var expired = false

    enum CodingKeys: String, CodingKey {
        case id, title, note, severity, until
        case postedBy = "posted_by", postedAt = "posted_at", expired
    }

    init(id: String, title: String, note: String = "", severity: Severity = .info, until: String = "") {
        self.id = id
        self.title = title
        self.note = note
        self.severity = severity
        self.until = until
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.text(.id)
        title = c.text(.title)
        note = c.text(.note)
        severity = c.value(.severity, .info)
        until = c.day(.until)
        postedBy = c.text(.postedBy)
        postedAt = c.text(.postedAt)
        expired = c.value(.expired, false)
    }
}

struct KnownIssuesReply: Decodable {
    var issues: [KnownIssue] = []
    var canEdit = false

    enum CodingKeys: String, CodingKey { case issues, canEdit }

    init(issues: [KnownIssue]) { self.issues = issues }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        issues = c.value(.issues, [])
        canEdit = c.value(.canEdit, false)
    }
}

// MARK: - Knowledge Base

/// A KB page card (`_page_card` in kb.py), plus the search snippet.
struct KBSearchResult: Identifiable, Hashable, Decodable {
    var id: String
    var code: String = ""
    var title: String
    var summary: String = ""
    var typeLabel: String = ""
    var collection: String = ""
    var departments: [String] = []
    var snippet: String = ""
    var readingMinutes = 1

    enum CodingKeys: String, CodingKey {
        case id, code, title, summary, collection, departments, snippet
        case typeLabel = "type_label", readingMinutes = "reading_minutes"
    }

    init(id: String, title: String, summary: String = "", typeLabel: String = "How-to", collection: String = "") {
        self.id = id
        self.title = title
        self.summary = summary
        self.typeLabel = typeLabel
        self.collection = collection
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.text(.id)
        code = c.text(.code)
        title = c.text(.title, "Untitled page")
        summary = c.text(.summary)
        typeLabel = c.text(.typeLabel, "Page")
        // `collection` is a path string ("Operations / Safety") or an object; keep the text.
        collection = c.text(.collection)
        departments = c.value(.departments, [])
        snippet = c.text(.snippet)
        readingMinutes = max(1, c.integer(.readingMinutes, 1))
    }
}

struct KBSearchReply: Decodable {
    var results: [KBSearchResult] = []
    var total = 0
    var didYouMean = ""

    enum CodingKeys: String, CodingKey { case results, total, didYouMean = "did_you_mean" }

    init(results: [KBSearchResult]) {
        self.results = results
        total = results.count
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        results = c.value(.results, [])
        total = c.integer(.total, results.count)
        didYouMean = c.text(.didYouMean)
    }
}

/// One node of a KB page body (`kb_blocks`, a ProseMirror-style tree).
/// Only what the reader renders is kept; unknown node types still carry
/// their text so nothing silently disappears.
struct KBNode: Hashable, Decodable {
    var type: String
    var text: String = ""
    var level = 2
    var src = ""
    var alt = ""
    var title = ""
    var kind = ""
    var bold = false
    var italic = false
    var href = ""
    var content: [KBNode] = []

    enum CodingKeys: String, CodingKey { case type, text, attrs, marks, content }
    enum AttrKeys: String, CodingKey { case level, src, alt, title, kind, name, url, href }
    enum MarkKeys: String, CodingKey { case type, attrs }

    init(type: String, text: String = "", content: [KBNode] = [], level: Int = 2) {
        self.type = type
        self.text = text
        self.content = content
        self.level = level
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = c.text(.type, "paragraph")
        text = c.text(.text)
        content = c.value(.content, [])
        if let a = try? c.nestedContainer(keyedBy: AttrKeys.self, forKey: .attrs) {
            level = a.integer(.level, 2)
            src = a.text(.src, a.text(.url))
            alt = a.text(.alt)
            title = a.text(.title, a.text(.name))
            kind = a.text(.kind)
        }
        if var marks = try? c.nestedUnkeyedContainer(forKey: .marks) {
            while !marks.isAtEnd {
                guard let m = try? marks.nestedContainer(keyedBy: MarkKeys.self) else { break }
                switch m.text(.type) {
                case "bold", "strong": bold = true
                case "italic", "em": italic = true
                case "link":
                    if let a = try? m.nestedContainer(keyedBy: AttrKeys.self, forKey: .attrs) { href = a.text(.href) }
                default: break
                }
            }
        }
    }

    /// All text inside, paragraphs separated by newlines (kb_blocks.node_text).
    var plainText: String {
        if type == "text" { return text }
        if type == "hardBreak" { return "\n" }
        var out = content.map(\.plainText).joined()
        if !title.isEmpty { out = out.isEmpty ? title : "\(title)\n\(out)" }
        return out
    }

    /// Inline runs with bold/italic/link marks, for paragraphs and headings.
    var attributed: AttributedString {
        var result = AttributedString()
        for child in content {
            if child.type == "text" {
                var run = AttributedString(child.text)
                if child.bold { run.font = .body.bold() }
                if child.italic { run.font = (child.bold ? Font.body.bold() : .body).italic() }
                if let url = URL(string: child.href), !child.href.isEmpty {
                    run.link = url
                    run.foregroundColor = Color.nx.brand
                }
                result += run
            } else if child.type == "hardBreak" {
                result += AttributedString("\n")
            } else {
                result += child.attributed
            }
        }
        return result
    }
}

/// A KB page opened from search (`_page_full` in kb.py).
struct KBPage: Identifiable, Decodable {
    var id: String
    var code: String = ""
    var title: String
    var summary: String = ""
    var typeLabel: String = ""
    var updatedAt: String = ""
    var readingMinutes = 1
    var body: KBNode = KBNode(type: "doc")
    var helpful = 0
    var notHelpful = 0
    /// My vote: true/false, nil when I haven't voted.
    var myVote: Bool?
    var related: [KBSearchResult] = []

    enum CodingKeys: String, CodingKey {
        case id, code, title, summary, blocks, feedback, related
        case typeLabel = "type_label", updatedAt = "updated_at", readingMinutes = "reading_minutes"
    }
    enum FeedbackKeys: String, CodingKey { case helpful, notHelpful = "not_helpful", mine }

    init(id: String, title: String, summary: String = "", body: KBNode) {
        self.id = id
        self.title = title
        self.summary = summary
        self.body = body
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.text(.id)
        code = c.text(.code)
        title = c.text(.title, "Untitled page")
        summary = c.text(.summary)
        typeLabel = c.text(.typeLabel)
        updatedAt = c.text(.updatedAt)
        readingMinutes = max(1, c.integer(.readingMinutes, 1))
        body = c.value(.blocks, KBNode(type: "doc"))
        related = c.value(.related, [])
        if let f = try? c.nestedContainer(keyedBy: FeedbackKeys.self, forKey: .feedback) {
            helpful = f.integer(.helpful)
            notHelpful = f.integer(.notHelpful)
            // `mine` is {helpful: bool} or null.
            if let mine = try? f.nestedContainer(keyedBy: FeedbackKeys.self, forKey: .mine) {
                myVote = (try? mine.decodeIfPresent(Bool.self, forKey: .helpful)) ?? nil
            }
        }
    }
}

// MARK: - Ask Nexus

/// `POST /help-center/ask`. The web sends matching sections of its bundled
/// guide as `guide`; the app has no bundled guide, so the server answers
/// from the Knowledge Base pages the person may read.
struct AskQuestion: Encodable {
    var question: String
    var guide: [GuideSection] = []

    struct GuideSection: Encodable {
        var id: String
        var title: String
        var text: String
    }
}

struct AskAnswer: Decodable {
    struct Source: Identifiable, Hashable, Decodable {
        var kind: String = "kb"
        var id: String
        var title: String
        var code: String = ""
        /// Citation number used in the answer as `[n]`; nil when offline.
        var n: Int?

        enum CodingKeys: String, CodingKey { case kind, id, title, code, n }

        init(id: String, title: String, n: Int? = nil) {
            self.id = id
            self.title = title
            self.n = n
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            kind = c.text(.kind, "kb")
            id = c.text(.id)
            title = c.text(.title)
            code = c.text(.code)
            n = (try? c.decodeIfPresent(Int.self, forKey: .n)) ?? nil
        }
    }

    var answer: String = ""
    var sources: [Source] = []
    var grounded = false
    var offline = false
    var error: String = ""

    enum CodingKeys: String, CodingKey { case answer, sources, grounded, offline, error }

    init(answer: String, sources: [Source] = [], grounded: Bool = true, offline: Bool = false) {
        self.answer = answer
        self.sources = sources
        self.grounded = grounded
        self.offline = offline
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        answer = c.text(.answer)
        sources = c.value(.sources, [])
        grounded = c.value(.grounded, false)
        offline = c.value(.offline, false)
        error = c.text(.error)
    }

    /// "The guides and the Knowledge Base do not cover this yet."
    var isUncovered: Bool { !offline && answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// `POST /help-center/feedback` — one vote per person per target.
struct HelpFeedback: Encodable {
    var targetKind: String
    var targetId: String
    var helpful: Bool
    var note: String = ""
    var question: String = ""
    var title: String = ""

    enum CodingKeys: String, CodingKey {
        case targetKind = "target_kind", targetId = "target_id", helpful, note, question, title
    }
}

/// `POST /help-center/search-log` — zero-result searches, for the admins' signals view.
struct HelpSearchLog: Encodable {
    var q: String
    var results: Int
    var source: String
}

// MARK: - How do I…

/// The web's HowDoI rows: a question, a one-line answer, and where it goes.
struct HowDoIRow: Identifiable {
    enum Action: Hashable {
        case workday(WorkdayDestination)
        case ticket(type: String)
    }

    let id: String
    let question: String
    let answer: String
    let systemImage: String
    let action: Action

    static let all: [HowDoIRow] = [
        HowDoIRow(id: "timeoff", question: "Request time off",
                  answer: "Pick your dates and reason in Workday; your manager gets it right away.",
                  systemImage: "sun.max", action: .workday(.newTimeOff)),
        HowDoIRow(id: "timesheet", question: "Fix my time sheet",
                  answer: "Open Workday > Timesheet to see this period's punches and ask for a correction.",
                  systemImage: "clock.arrow.circlepath", action: .workday(.timesheet)),
        HowDoIRow(id: "access", question: "Request access to something",
                  answer: "File an access request ticket and say which module or tool you need.",
                  systemImage: "key", action: .ticket(type: "access_request")),
        HowDoIRow(id: "bug", question: "Report a bug",
                  answer: "Tell us what you expected and what happened; screenshots help.",
                  systemImage: "ladybug", action: .ticket(type: "bug")),
    ]
}
