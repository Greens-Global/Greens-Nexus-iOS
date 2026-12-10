import SwiftUI

// Faster ways to make tasks (AddSeveralModal.jsx, batchPaste.js, SayIt.jsx /
// sayTask.js, TemplatesView.jsx): several at once from a typed or pasted
// list, a task spoken in plain words, and a task from a template.

// MARK: - Lists

/// One line of a list: its title and whether it's a subtask of the line
/// above it (batchPaste.js).
struct ListedTask: Identifiable, Hashable {
    let id: Int
    var title: String
    /// 0 = a task, 1 = a subtask of the nearest task above.
    var depth: Int
    var parentRow: Int?
}

enum TaskListParser {
    /// Bullets, numbers, letters and checkboxes the web strips (twice, so
    /// "- [ ] x" works).
    private static let bullet = try! NSRegularExpression(
        pattern: #"^(?:[-*•◦▪‣]|\d{1,3}[.)]|[a-zA-Z][.)]|\[[ xX]?\]|☐|☑|✓|✔)(?:\s+|$)"#)

    /// One task per non-blank line. Indent (a tab, or two spaces) makes a
    /// subtask, one level deep, under the nearest task above.
    static func parse(_ text: String) -> [ListedTask] {
        let lines = text.components(separatedBy: CharacterSet.newlines).filter {
            !$0.trimmingCharacters(in: .whitespaces).isEmpty
        }
        let indents = lines.map { indent($0) }
        let base = indents.min() ?? 0
        var result: [ListedTask] = []
        var lastTop: Int?
        for (n, line) in lines.enumerated() {
            var title = line.trimmingCharacters(in: .whitespaces)
            for _ in 0..<2 {
                let ns = title as NSString
                if let m = bullet.firstMatch(in: title, range: NSRange(location: 0, length: ns.length)) {
                    title = ns.replacingCharacters(in: m.range, with: "").trimmingCharacters(in: .whitespaces)
                }
            }
            guard !title.isEmpty else { continue }
            let previous = result.last?.depth ?? -1
            let depth = result.isEmpty ? 0 : min(max(indents[n] - base, 0), min(previous + 1, 1))
            let row = result.count + 1
            result.append(ListedTask(id: row, title: String(title.prefix(500)), depth: depth, parentRow: depth == 1 ? lastTop : nil))
            if depth == 0 { lastTop = row }
        }
        return result
    }

    private static func indent(_ line: String) -> Int {
        var tabs = 0, spaces = 0
        for ch in line {
            if ch == "\t" { tabs += 1 } else if ch == " " { spaces += 1 } else { break }
        }
        return tabs + spaces / 2
    }

    /// Two or more lines read as a list (isTaskList).
    static func isList(_ text: String) -> Bool { parse(text).count >= 2 }
}

/// `POST /tasks/import`: rows sharing one project, section, assignees,
/// due date and priority. Run once as a dry run, then for real with the
/// same `import_id`.
struct TaskImportBody: Encodable {
    var projectId: String
    var sectionId: String
    var source: String
    var importId: String
    var dryRun: Bool
    var notifyAssignees = true
    var rows: [Row]

    struct Row: Encodable {
        var row: Int
        var title: String
        var parent: String?
        var assignees: String
        var due: String
        var priority: String
    }

    enum CodingKeys: String, CodingKey {
        case source, rows
        case projectId = "project_id"
        case sectionId = "section_id"
        case importId = "import_id"
        case dryRun = "dry_run"
        case notifyAssignees = "notify_assignees"
    }
}

/// What the import (or its dry run) found: blocking errors, warnings to
/// confirm past.
struct TaskImportReply: Decodable {
    var errors: [String] = []
    var warnings: [String] = []
    var created: Int = 0

    enum CodingKeys: String, CodingKey { case errors, rows, created, tasks }
    private enum RowKeys: String, CodingKey { case row, errors, warnings }

    init(errors: [String] = [], warnings: [String] = [], created: Int = 0) {
        self.errors = errors
        self.warnings = warnings
        self.created = created
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        errors = (try? c.decode([String].self, forKey: .errors)) ?? []
        if var rows = try? c.nestedUnkeyedContainer(forKey: .rows) {
            while !rows.isAtEnd {
                guard let r = try? rows.nestedContainer(keyedBy: RowKeys.self) else { _ = try? rows.decode(HistoryValue.self); continue }
                let n = (try? r.decode(Int.self, forKey: .row)) ?? 0
                errors += ((try? r.decode([String].self, forKey: .errors)) ?? []).map { "Line \(n): \($0)" }
                warnings += ((try? r.decode([String].self, forKey: .warnings)) ?? []).map { "Line \(n): \($0)" }
            }
        }
        created = (try? c.decode(Int.self, forKey: .created)) ?? ((try? c.decode([HistoryValue].self, forKey: .tasks))?.count ?? 0)
    }
}

// MARK: - Templates

/// `GET /task-templates`: a saved task (with its subtasks and checklist)
/// to make again.
struct TaskTemplate: Identifiable, Hashable, Decodable {
    var id: String
    var name: String
    var description: String = ""
    var subtaskCount: Int = 0
    var checklistCount: Int = 0
    var projectId: String = ""

    enum CodingKeys: String, CodingKey { case id, name, description, subtasks, subtaskTitles, checklist, patch }
    private enum PatchKeys: String, CodingKey { case projectId }

    init(id: String, name: String, description: String = "", subtaskCount: Int = 0, checklistCount: Int = 0, projectId: String = "") {
        self.id = id
        self.name = name
        self.description = description
        self.subtaskCount = subtaskCount
        self.checklistCount = checklistCount
        self.projectId = projectId
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.text(.name, "Template")
        description = c.text(.description)
        let subtasks = (try? c.decode([HistoryValue].self, forKey: .subtasks))?.count ?? 0
        let titles = (try? c.decode([String].self, forKey: .subtaskTitles))?.count ?? 0
        subtaskCount = max(subtasks, titles)
        checklistCount = (try? c.decode([HistoryValue].self, forKey: .checklist))?.count ?? 0
        if let patch = try? c.nestedContainer(keyedBy: PatchKeys.self, forKey: .patch) {
            projectId = (try? patch.decode(String.self, forKey: .projectId)) ?? ""
        }
    }
}

private struct UseTemplateBody: Encodable {
    var title: String
    var dueOn: String
    var projectId: String?
    enum CodingKeys: String, CodingKey {
        case title
        case dueOn = "due_on"
        case projectId = "project_id"
    }
}

// MARK: - Routes

extension NexusTaskAPI {
    func importTasks(_ body: TaskImportBody) async throws -> TaskImportReply { try await client.post("/tasks/import", body: body) }
    func fetchTemplates() async throws -> [TaskTemplate] { try await client.get("/task-templates") }
    func useTemplate(id: String, title: String, dueOn: String, projectId: String?) async throws -> TaskItem {
        try await client.post("/task-templates/\(id)/use", body: UseTemplateBody(title: title, dueOn: dueOn, projectId: projectId))
    }
}

extension SampleTaskService {
    func importTasks(_ body: TaskImportBody) async throws -> TaskImportReply {
        var errors: [String] = []
        for row in body.rows where row.title.count > 500 { errors.append("Line \(row.row): the title is longer than 500 characters") }
        if body.rows.isEmpty { errors.append("There's nothing to add.") }
        let warnings = body.rows.first?.due.isEmpty == true
            ? ["No due date: these tasks won't show in My Day until they get one."] : []
        guard !body.dryRun, errors.isEmpty else { return TaskImportReply(errors: errors, warnings: warnings) }
        var made: [Int: String] = [:]
        for row in body.rows {
            let parent = row.parent.flatMap(Int.init).flatMap { made[$0] } ?? ""
            let new = NewTask(title: row.title, priority: TaskPriority(rawValue: row.priority) ?? .medium,
                              assigneeIds: row.assignees.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) },
                              projectId: body.projectId, parentTaskId: parent, dueOn: row.due,
                              sectionId: parent.isEmpty ? body.sectionId : "")
            made[row.row] = try await createTask(new).id
        }
        return TaskImportReply(created: made.count)
    }

    func fetchTemplates() async throws -> [TaskTemplate] {
        [TaskTemplate(id: "tpl-onboard", name: "New starter onboarding", description: "Accounts, keys, safety walkthrough",
                      subtaskCount: 3, checklistCount: 2, projectId: "p-onboarding"),
         TaskTemplate(id: "tpl-audit", name: "Monthly site audit", description: "Walk the site and log anything to fix", subtaskCount: 2)]
            + savedTemplates
    }

    func useTemplate(id: String, title: String, dueOn: String, projectId: String?) async throws -> TaskItem {
        let template = try await fetchTemplates().first { $0.id == id }
        let main = try await createTask(NewTask(title: title, description: template?.description ?? "", assigneeIds: [myEmail],
                                                projectId: projectId ?? template?.projectId ?? "", dueOn: dueOn))
        let subtasks = savedTemplateSubtasks[id]
            ?? (id == "tpl-onboard" ? ["Laptop and accounts", "Site keys", "Safety walkthrough"] : ["Walk the site", "Log fixes"])
        for (n, name) in subtasks.enumerated() {
            _ = try await createTask(NewTask(title: name, assigneeIds: [myEmail], projectId: main.projectId, parentTaskId: main.id,
                                             dueOn: dueOn.isEmpty ? "" : TaskDay.adding(-(subtasks.count - n), to: dueOn)))
        }
        return main
    }
}

// MARK: - Say it

/// Reads a spoken sentence into a task (sayTask.js): the title, a due date
/// in everyday words, a priority, and who it's for. Rules only, no AI.
struct SpokenTask: Equatable {
    var title = ""
    var dueOn: String?
    var priority: TaskPriority?
    var assigneeIds: [String] = []
    /// What was recognised, for the chips under the transcript.
    var matched: [Match] = []

    struct Match: Equatable, Identifiable {
        enum Kind: String { case due, priority, assignee }
        var kind: Kind
        var words: String
        var value: String
        var id: String { kind.rawValue }
    }
}

enum SpokenTaskParser {
    static func parse(_ spoken: String, people: [String], myEmail: String, today: Date = .now,
                      ignore: Set<SpokenTask.Match.Kind> = []) -> SpokenTask {
        var text = spoken
        var result = SpokenTask()
        let calendar = Calendar(identifier: .gregorian)
        let start = calendar.startOfDay(for: today)

        func cut(_ range: Range<String.Index>) {
            text.replaceSubrange(range, with: " ")
        }

        // Dates.
        if !ignore.contains(.due), let (range, date) = findDate(in: text, today: start, calendar: calendar) {
            let words = String(text[range]).trimmingCharacters(in: .whitespaces)
            result.dueOn = TaskDay.string(from: date)
            result.matched.append(.init(kind: .due, words: words, value: TaskDay.label(for: result.dueOn ?? "")))
            cut(range)
        }

        // Priority.
        if !ignore.contains(.priority) {
            let rules: [(String, TaskPriority)] = [
                (#"\b(?:it'?s |it is |this is )(?:an )?emergency\b"#, .urgent),
                (#"\b(?:asap|as soon as possible|right away)\b"#, .urgent),
                (#"\b(?:(?:it'?s |make it |with |as |a )?(?:high|top) priority|priority high)\b"#, .high),
                (#"\burgent(?:ly)?(?=\s*(?:[.,!?]|$|for\b|by\b|due\b|on\b|and\b|before\b|please\b|today\b|tomorrow\b))"#, .urgent),
                (#"\b(?:(?:it'?s |make it |with |as |a )?(?:medium|normal) priority)\b"#, .medium),
                (#"\b(?:(?:it'?s |make it |with |as |a )?low priority)\b"#, .low),
            ]
            for (pattern, priority) in rules {
                if let range = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
                    result.priority = priority
                    result.matched.append(.init(kind: .priority, words: String(text[range]), value: priority.label))
                    cut(range)
                    break
                }
            }
        }

        // Who it's for.
        if !ignore.contains(.assignee) {
            let trigger = #"\b(?:for|assign(?:ed)?(?: it| this)? to|give (?:it|this) to)\s+([A-Za-z][A-Za-z'’-]*(?:\s+[A-Za-z][A-Za-z'’-]*)?(?:\s*,?\s+and\s+[A-Za-z][A-Za-z'’-]*(?:\s+[A-Za-z][A-Za-z'’-]*)?)*)"#
            if let range = text.range(of: trigger, options: [.regularExpression, .caseInsensitive]) {
                let phrase = String(text[range])
                let namesPart = phrase.replacingOccurrences(of: #"^(?i)(?:for|assign(?:ed)?(?: it| this)? to|give (?:it|this) to)\s+"#,
                                                            with: "", options: .regularExpression)
                let names = namesPart.components(separatedBy: " and ").flatMap { $0.components(separatedBy: ",") }
                    .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                var picked: [String] = []
                var usedWords: [String] = []
                for name in names {
                    if let email = person(named: name, people: people, myEmail: myEmail) {
                        picked.append(email)
                        usedWords.append(name)
                    } else if let first = name.split(separator: " ").first,
                              let email = person(named: String(first), people: people, myEmail: myEmail) {
                        picked.append(email)
                        usedWords.append(String(first))
                    } else {
                        break
                    }
                }
                if !picked.isEmpty {
                    result.assigneeIds = picked
                    let lead = phrase.range(of: #"^(?i)(?:for|assign(?:ed)?(?: it| this)? to|give (?:it|this) to)\s+"#, options: .regularExpression)
                        .map { String(phrase[$0]) } ?? ""
                    let spoken = lead + usedWords.joined(separator: " and ")
                    result.matched.append(.init(kind: .assignee, words: spoken,
                                                value: picked.map { $0 == myEmail ? "Me" : TaskPeople.displayName(for: $0) }.joined(separator: ", ")))
                    if let r = text.range(of: spoken, options: .caseInsensitive) { cut(r) }
                }
            }
        }

        result.title = cleanTitle(text)
        return result
    }

    /// One person by full name, or by a first name only they have.
    private static func person(named raw: String, people: [String], myEmail: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespaces).lowercased()
        if name == "me" || name == "myself" { return myEmail }
        if name.hasSuffix("'s") || name.hasSuffix("’s") { return nil }
        let blocked: Set<String> = ["january", "february", "march", "april", "may", "june", "july", "august", "september",
                                    "october", "november", "december", "monday", "tuesday", "wednesday", "thursday",
                                    "friday", "saturday", "sunday", "today", "tomorrow", "the", "a", "an", "site",
                                    "office", "store", "project", "team", "unit", "it", "this", "that", "them", "us"]
        if blocked.contains(name) { return nil }
        let full = people.filter { TaskPeople.displayName(for: $0).lowercased() == name }
        if full.count == 1 { return full[0] }
        if name.contains(" ") { return nil }
        let first = people.filter { TaskPeople.displayName(for: $0).lowercased().split(separator: " ").first.map(String.init) == name }
        return first.count == 1 ? first[0] : nil
    }

    private static let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    private static let numberWords: [String: Int] = [
        "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
        "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "fourteen": 14, "fifteen": 15, "twenty": 20, "thirty": 30,
        "a couple of": 2, "a few": 3,
    ]

    private static func findDate(in text: String, today: Date, calendar: Calendar) -> (Range<String.Index>, Date)? {
        let lead = #"(?:\b(?:due|by|on|before|until|for)\s+)?(?:the\s+)?"#
        func add(_ days: Int) -> Date { calendar.date(byAdding: .day, value: days, to: today) ?? today }
        let weekday = calendar.component(.weekday, from: today) - 1  // 0 = Sunday

        typealias Rule = (String, (String) -> Date?)
        let rules: [Rule] = [
            (#"day after tomorrow"#, { _ in add(2) }),
            (#"(?:today|tonight|this (?:evening|afternoon|morning)|end of (?:the )?day)"#, { _ in add(0) }),
            (#"tomorrow(?:\s+(?:morning|afternoon|evening|night))?"#, { _ in add(1) }),
            (#"in (\d{1,2}|a couple of|a few|an|a|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|fourteen|fifteen|twenty|thirty) (days?|weeks?)"#, { m in
                let parts = m.lowercased().replacingOccurrences(of: "in ", with: "")
                let unitIsWeek = parts.contains("week")
                let qty = parts.replacingOccurrences(of: #"\s*(days?|weeks?)$"#, with: "", options: .regularExpression)
                let n = Int(qty) ?? numberWords[qty] ?? 1
                return add(unitIsWeek ? n * 7 : n)
            }),
            (#"next week"#, { _ in add((8 - weekday) % 7 == 0 ? 7 : (8 - weekday) % 7) }),
            (#"(?:this week|end of (?:the |this )?week)"#, { _ in
                let toFriday = (5 - weekday + 7) % 7
                return add(toFriday)
            }),
            (#"end of (?:the |this )?month"#, { _ in
                calendar.dateInterval(of: .month, for: today).flatMap { calendar.date(byAdding: .day, value: -1, to: $0.end) }
            }),
            (#"next (sunday|monday|tuesday|wednesday|thursday|friday|saturday)"#, { m in
                guard let target = weekdays.firstIndex(where: { m.lowercased().hasSuffix($0) }) else { return nil }
                let toNextMonday = (8 - weekday) % 7 == 0 ? 7 : (8 - weekday) % 7
                let mondayNext = toNextMonday
                return add(mondayNext + (target + 6) % 7)
            }),
            (#"(?:this coming|this|coming) (sunday|monday|tuesday|wednesday|thursday|friday|saturday)"#, { m in
                guard let target = weekdays.firstIndex(where: { m.lowercased().hasSuffix($0) }) else { return nil }
                let diff = (target - weekday + 7) % 7
                return add(diff == 0 && m.lowercased().hasPrefix("this ") && !m.lowercased().hasPrefix("this coming") ? 0 : (diff == 0 ? 7 : diff))
            }),
        ]
        for (pattern, resolve) in rules {
            if let range = text.range(of: lead + "\\b" + pattern + "\\b", options: [.regularExpression, .caseInsensitive]) {
                let core = String(text[range]).replacingOccurrences(of: #"^(?i)(?:(?:due|by|on|before|until|for)\s+)?(?:the\s+)?"#, with: "", options: .regularExpression)
                if let date = resolve(core), date >= today { return (range, date) }
            }
        }
        // Strict forms need a lead word or to end the phrase.
        let strictLead = #"(?:\b(?:due|by|on|before|until)\s+)(?:the\s+)?"#
        let end = #"(?=\s*(?:[.,!?]|$))"#
        let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
        let monthPattern = "(" + months.joined(separator: "|") + ")"
        let strict: [Rule] = [
            (#"(sunday|monday|tuesday|wednesday|thursday|friday|saturday)"#, { m in
                guard let target = weekdays.firstIndex(where: { m.lowercased().hasSuffix($0) }) else { return nil }
                let diff = (target - weekday + 7) % 7
                return add(diff == 0 ? 7 : diff)
            }),
            (monthPattern + #"\s+(\d{1,2})(?:st|nd|rd|th)?(?:,?\s+(\d{4}))?"#, { m in
                let lower = m.lowercased()
                guard let month = months.firstIndex(where: { lower.hasPrefix($0) }),
                      let day = Int(lower.replacingOccurrences(of: #"^[a-z]+\s+(\d{1,2}).*$"#, with: "$1", options: .regularExpression)) else { return nil }
                let year = Int(lower.replacingOccurrences(of: #"^.*(\d{4})$"#, with: "$1", options: .regularExpression)) ?? calendar.component(.year, from: today)
                return calendar.date(from: DateComponents(year: year, month: month + 1, day: day))
            }),
            (#"(\d{1,2})(?:st|nd|rd|th)? of "# + monthPattern, { m in
                let lower = m.lowercased()
                guard let month = months.firstIndex(where: { lower.hasSuffix($0) }),
                      let day = Int(lower.replacingOccurrences(of: #"^(\d{1,2}).*$"#, with: "$1", options: .regularExpression)) else { return nil }
                return calendar.date(from: DateComponents(year: calendar.component(.year, from: today), month: month + 1, day: day))
            }),
            (#"(\d{1,2})/(\d{1,2})(?:/(\d{2,4}))?"#, { m in
                let parts = m.split(separator: "/").compactMap { Int($0) }
                guard parts.count >= 2 else { return nil }
                var year = parts.count > 2 ? parts[2] : calendar.component(.year, from: today)
                if year < 100 { year += 2000 }
                return calendar.date(from: DateComponents(year: year, month: parts[0], day: parts[1]))
            }),
        ]
        for (pattern, resolve) in strict {
            for candidate in [strictLead + "\\b" + pattern + "\\b", "\\b" + pattern + end] {
                if let range = text.range(of: candidate, options: [.regularExpression, .caseInsensitive]) {
                    let core = String(text[range]).replacingOccurrences(of: #"^(?i)(?:(?:due|by|on|before|until)\s+)?(?:the\s+)?"#, with: "", options: .regularExpression)
                    if let date = resolve(core.trimmingCharacters(in: .whitespaces)), date >= today { return (range, date) }
                }
            }
        }
        return nil
    }

    private static func cleanTitle(_ raw: String) -> String {
        var t = raw.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+([,.!?])"#, with: "$1", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        t = t.replacingOccurrences(of: #"^(?i)(?:remind me to|i need to|i have to|we need to|don'?t forget to|make sure to|add a task to|create a task to|new task(?: to)?)\s+"#,
                                   with: "", options: .regularExpression)
        for _ in 0..<3 {
            t = t.replacingOccurrences(of: #"(?i)[\s,]+(?:and|by|on|due|with|for|it'?s)$"#, with: "", options: .regularExpression)
        }
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: " .!,"))
        return t.prefix(1).uppercased() + t.dropFirst()
    }
}
