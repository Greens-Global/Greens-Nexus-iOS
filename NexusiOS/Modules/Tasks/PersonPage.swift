import SwiftUI

// A person's page (PersonView.jsx, routers/tasks.py person_profile): who they
// are, how they do against deadlines, their teams and projects, and their
// work in the buckets the web offers. Every list goes through the server's
// visibility rule, so the page shows only work the caller could open anyway.

/// One task as the person page lists it (person_profile `shape`).
struct PersonTask: Identifiable, Hashable, Decodable {
    var id: String
    var title: String
    var completed = false
    var status = ""
    var dueOn = ""
    var assigneeId = ""
    var dueExtensionCount = 0
    var projectId = ""
    var projectName = ""

    enum CodingKeys: String, CodingKey {
        case id, title, completed, status, dueOn, assigneeId, dueExtensionCount, projectId, projectName
    }

    init(_ t: TaskItem, projectName: String) {
        id = t.id
        title = t.title
        completed = t.completed
        status = t.status.rawValue
        dueOn = t.dueOn
        assigneeId = t.assigneeIds.first ?? ""
        projectId = t.projectId
        self.projectName = projectName
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.text(.id)
        title = c.text(.title, "Untitled task")
        completed = c.value(.completed, false)
        status = c.text(.status)
        dueOn = c.day(.dueOn)
        assigneeId = c.text(.assigneeId)
        dueExtensionCount = c.integer(.dueExtensionCount)
        projectId = c.text(.projectId)
        projectName = c.text(.projectName)
    }

    func isOverdue(today: String = TaskDay.today) -> Bool { !completed && !dueOn.isEmpty && dueOn < today }
}

/// `GET /tasks/people/{email}`.
struct PersonProfile: Decodable {
    struct Person: Decodable {
        var email = ""
        var name = ""
        var displayName = ""
        var jobTitle = ""
        var department = ""
        var location = ""
        var identityType = "internal"
        var status = ""
        var inDirectory = true

        enum CodingKeys: String, CodingKey {
            case email, name, displayName, jobTitle, department, location, identityType, status, inDirectory
        }

        init(email: String) {
            self.email = email
            name = TaskPeople.displayName(for: email)
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            email = c.text(.email)
            name = c.text(.name)
            displayName = c.text(.displayName)
            jobTitle = c.text(.jobTitle)
            department = c.text(.department)
            location = c.text(.location)
            identityType = c.text(.identityType, "internal")
            status = c.text(.status)
            inDirectory = c.value(.inDirectory, true)
        }
    }

    struct Buckets: Decodable {
        var assigned: [PersonTask] = []
        var assignedByYou: [PersonTask] = []
        var created: [PersonTask] = []
        var collaboratingWithYou: [PersonTask] = []

        enum CodingKeys: String, CodingKey { case assigned, assignedByYou, created, collaboratingWithYou }

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            assigned = c.value(.assigned, [])
            assignedByYou = c.value(.assignedByYou, [])
            created = c.value(.created, [])
            collaboratingWithYou = c.value(.collaboratingWithYou, [])
        }
    }

    /// A project or team the person belongs to.
    struct Place: Identifiable, Hashable, Decodable {
        var id: String
        var name: String
        var color = ""

        enum CodingKeys: String, CodingKey { case id, name, color }

        init(id: String, name: String, color: String) {
            self.id = id
            self.name = name
            self.color = color
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = c.text(.id)
            name = c.text(.name, "Untitled")
            color = c.text(.color)
        }
    }

    /// How they do against deadlines (task_due.person_record). Only sent to
    /// a manager or the person themselves.
    struct DeadlineRecord: Decodable {
        var windowDays = 90
        var completedWithDueDate = 0
        var completedLate = 0
        var onTimePct: Int?
        var openOverdue = 0
        var tasksExtended = 0
        var totalExtensions = 0
        var selfExtensions = 0
        var flags: [String] = []

        enum CodingKeys: String, CodingKey {
            case windowDays, completedWithDueDate, completedLate, onTimePct, openOverdue
            case tasksExtended, totalExtensions, selfExtensions, flags
        }

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            windowDays = c.integer(.windowDays, 90)
            completedWithDueDate = c.integer(.completedWithDueDate)
            completedLate = c.integer(.completedLate)
            onTimePct = c.value(.onTimePct, Int?.none)
            openOverdue = c.integer(.openOverdue)
            tasksExtended = c.integer(.tasksExtended)
            totalExtensions = c.integer(.totalExtensions)
            selfExtensions = c.integer(.selfExtensions)
            flags = c.value(.flags, [])
        }
    }

    var person: Person
    var tasks = Buckets()
    var projects: [Place] = []
    var teams: [Place] = []
    var deadlineRecord: DeadlineRecord?

    enum CodingKeys: String, CodingKey { case person, tasks, projects, teams, deadlineRecord }

    init(person: Person) { self.person = person }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        person = c.value(.person, Person(email: ""))
        tasks = c.value(.tasks, Buckets())
        projects = c.value(.projects, [])
        teams = c.value(.teams, [])
        deadlineRecord = c.value(.deadlineRecord, DeadlineRecord?.none)
    }
}

// MARK: - Routes

extension NexusTaskAPI {
    func fetchPerson(email: String) async throws -> PersonProfile {
        let who = email.lowercased().addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? email
        return try await client.get("/tasks/people/\(who)")
    }
}

extension SampleTaskService {
    /// Built from the sample tasks the way person_profile builds it.
    func fetchPerson(email: String) async throws -> PersonProfile {
        let who = email.lowercased()
        var profile = PersonProfile(person: .init(email: who))
        let jobs = ["alex.rivera@nexus.app": ("Marketing Lead", "Growth"),
                    "priya.nair@nexus.app": ("Finance Manager", "Finance"),
                    "me@nexus.app": ("Operations Coordinator", "Operations")]
        if let job = jobs[who] {
            profile.person.jobTitle = job.0
            profile.person.department = job.1
            profile.person.location = "Los Angeles"
        } else {
            profile.person.inDirectory = false
            profile.person.identityType = "external"
        }
        func name(_ id: String) -> String { projects.first { $0.id == id }?.name ?? "" }
        func shape(_ list: [TaskItem]) -> [PersonTask] {
            list.sorted { ($0.completed ? 1 : 0, $0.dueOn.isEmpty ? "9999" : $0.dueOn, $0.title.lowercased())
                        < ($1.completed ? 1 : 0, $1.dueOn.isEmpty ? "9999" : $1.dueOn, $1.title.lowercased()) }
                .map { PersonTask($0, projectName: name($0.projectId)) }
        }
        func onIt(_ t: TaskItem, _ e: String) -> Bool { t.assigneeIds.contains(e) || t.followerIds.contains(e) }
        let assigned = tasks.filter { $0.assigneeIds.contains(who) }
        profile.tasks.assigned = shape(assigned)
        profile.tasks.assignedByYou = shape(assigned.filter { $0.createdBy == myEmail })
        profile.tasks.created = shape(tasks.filter { $0.createdBy == who && !$0.assigneeIds.contains(who) })
        profile.tasks.collaboratingWithYou = who == myEmail ? [] : shape(tasks.filter { onIt($0, who) && onIt($0, myEmail) })
        let held = Set(assigned.map(\.projectId))
        profile.projects = projects.filter { !$0.archived && ($0.memberIds.contains(who) || $0.ownerId == who || held.contains($0.id)) }
            .map { .init(id: $0.id, name: $0.name, color: $0.color) }
        profile.teams = teamList.filter { $0.memberIds.contains(who) }.map { .init(id: $0.id, name: $0.name, color: $0.color) }
        // The sample treats the caller as a manager, so the record always shows.
        var record = PersonProfile.DeadlineRecord()
        let today = TaskDay.today
        let dated = assigned.filter { $0.completed && !$0.dueOn.isEmpty }
        let late = dated.filter { !$0.completedAt.isEmpty && String($0.completedAt.prefix(10)) > $0.dueOn }
        record.completedWithDueDate = dated.count
        record.completedLate = late.count
        record.onTimePct = dated.isEmpty ? nil : Int((100 * Double(dated.count - late.count) / Double(dated.count)).rounded())
        record.openOverdue = assigned.filter { !$0.completed && !$0.dueOn.isEmpty && $0.dueOn < today }.count
        record.totalExtensions = assigned.filter { $0.dueAgreement == "extension_requested" }.count
        record.tasksExtended = record.totalExtensions
        profile.deadlineRecord = record
        return profile
    }
}

// MARK: - Opening a person

/// Opens a person's page from inside a pushed screen (TaskPushHost sets it).
struct OpenPersonAction {
    let handler: (String) -> Void
    init(_ handler: @escaping (String) -> Void) { self.handler = handler }
    func callAsFunction(_ email: String) { handler(email) }
}

extension EnvironmentValues {
    /// nil where nothing can push a person page; rows then aren't tappable.
    @Entry var openPerson: OpenPersonAction?
}

/// Avatars and names of a task's people, each opening that person's page.
struct PeopleLinksRow: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.openPerson) private var openPerson
    let emails: [String]

    var body: some View {
        if let openPerson, !emails.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(emails, id: \.self) { email in
                        Button {
                            openPerson(email)
                        } label: {
                            HStack(spacing: 6) {
                                PersonAvatar(email: email, size: 22)
                                Text(email == store.myEmail ? "You" : TaskPeople.displayName(for: email))
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(Color.nx.ink)
                                    .lineLimit(1)
                            }
                            .padding(.leading, 3)
                            .padding(.trailing, 10)
                            .frame(height: 30)
                            .background(Color.nx.cardRaised, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Open \(TaskPeople.displayName(for: email))'s page")
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }
}

// MARK: - Screen

/// Which of the person's tasks are listed.
enum PersonTaskFilter: String, CaseIterable, Identifiable {
    case all, open, overdue, completed, byThem, byYou, collaborating
    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .open: "Open"
        case .overdue: "Overdue"
        case .completed: "Completed"
        case .byThem: "Assigned by them"
        case .byYou: "Assigned by you"
        case .collaborating: "Collaborating"
        }
    }

    func rows(_ b: PersonProfile.Buckets, today: String = TaskDay.today) -> [PersonTask] {
        switch self {
        case .all: b.assigned
        case .open: b.assigned.filter { !$0.completed }
        case .overdue: b.assigned.filter { $0.isOverdue(today: today) }
        case .completed: b.assigned.filter(\.completed)
        case .byThem: b.created
        case .byYou: b.assignedByYou
        case .collaborating: b.collaboratingWithYou
        }
    }
}

struct PersonPageView: View {
    @Environment(TasksStore.self) private var store
    let email: String

    @State private var profile: PersonProfile?
    @State private var loadError: String?
    @State private var filter: PersonTaskFilter = .all
    @State private var shown = 25

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                header
                if let profile {
                    statTiles(profile)
                    if let record = profile.deadlineRecord { deadlineCard(record) }
                    places("Teams", profile.teams, systemImage: "person.3.fill") { TaskRoute.team($0) }
                    places("Projects", profile.projects, systemImage: "folder.fill") { TaskRoute.project($0) }
                    taskList(profile)
                } else if let loadError {
                    LoadErrorView(message: loadError) { await load() }
                        .nexusCard()
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                }
            }
            .padding(.horizontal, NXSpace.gutter)
            .padding(.bottom, 24)
        }
        .background(Color.nx.bg)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task(id: email) { await load() }
        .onChange(of: filter) { shown = 25 }
        .taskPushHost()
    }

    private var title: String {
        guard let p = profile?.person else { return email == store.myEmail ? "You" : TaskPeople.displayName(for: email) }
        return p.displayName.isEmpty ? (p.name.isEmpty ? email : p.name) : p.displayName
    }

    private var header: some View {
        let p = profile?.person
        return HStack(alignment: .top, spacing: 14) {
            PersonAvatar(email: email, size: 64)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(NXType.title)
                        .foregroundStyle(Color.nx.ink)
                        .lineLimit(2)
                    if let kind = p?.identityType, kind == "guest" || kind == "external" {
                        Text(kind.capitalized)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(kind == "guest" ? Color.nx.orangeInk : Color.nx.dim)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.nx.cardRaised, in: Capsule())
                    }
                }
                if let p, !p.jobTitle.isEmpty {
                    Text([p.jobTitle, p.department].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 15))
                        .foregroundStyle(Color.nx.dim)
                }
                if let url = URL(string: "mailto:\(email)") {
                    Link(destination: url) {
                        Label(email, systemImage: "envelope")
                            .font(.system(size: 14))
                            .lineLimit(1)
                    }
                    .tint(Color.nx.brand)
                }
                if let location = p?.location, !location.isEmpty {
                    Label(location, systemImage: "mappin.and.ellipse")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.nx.faint)
                }
                if let p, !p.inDirectory {
                    Text("Not in the Nexus people directory. Their work still shows below.")
                        .font(NXType.caption)
                        .foregroundStyle(Color.nx.faint)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(NXSpace.cardPad)
        .nexusCard()
    }

    /// Open / Overdue / Completed of what they hold; a tap filters the list.
    private func statTiles(_ profile: PersonProfile) -> some View {
        let assigned = profile.tasks.assigned
        let today = TaskDay.today
        let tiles: [(PersonTaskFilter, Int, Color)] = [
            (.open, assigned.filter { !$0.completed }.count, Color.nx.ink),
            (.overdue, assigned.filter { $0.isOverdue(today: today) }.count, Color.nx.red),
            (.completed, assigned.filter(\.completed).count, Color.nx.greenInk),
        ]
        return HStack(spacing: 10) {
            ForEach(tiles, id: \.0) { kind, n, tint in
                Button {
                    withAnimation(.snappy) { filter = filter == kind ? .all : kind }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(n, format: .number)
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(n == 0 ? Color.nx.ink : tint)
                        Text(kind.title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.nx.dim)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color.nx.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(filter == kind ? Color.nx.brand : .clear, lineWidth: 2))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(n) \(kind.title)")
                .accessibilityAddTraits(filter == kind ? .isSelected : [])
            }
        }
    }

    private func deadlineCard(_ r: PersonProfile.DeadlineRecord) -> some View {
        let onTimeColor: Color = r.onTimePct.map { $0 >= 85 ? Color.nx.greenInk : $0 >= 70 ? Color.nx.orangeInk : Color.nx.red } ?? Color.nx.faint
        let stats: [(String, String, Color)] = [
            ("On time", r.onTimePct.map { "\($0)%" } ?? "–", onTimeColor),
            ("Finished late", "\(r.completedLate)", r.completedLate > 0 ? Color.nx.orangeInk : Color.nx.ink),
            ("Overdue now", "\(r.openOverdue)", r.openOverdue > 0 ? Color.nx.red : Color.nx.ink),
            ("Extensions", "\(r.totalExtensions)", r.totalExtensions > 0 ? Color.nx.orangeInk : Color.nx.ink),
        ]
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Deadline record", systemImage: "calendar.badge.clock")
                    .font(NXType.heading)
                    .foregroundStyle(Color.nx.ink)
                Spacer()
                Text("Last \(r.windowDays) days").font(NXType.caption).foregroundStyle(Color.nx.faint)
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 12) {
                ForEach(stats, id: \.0) { label, value, tint in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(value).font(.system(size: 20, weight: .bold)).foregroundStyle(tint)
                        Text(label).font(.system(size: 13)).foregroundStyle(Color.nx.dim)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if r.completedWithDueDate > 0 {
                Text("\(r.completedWithDueDate - r.completedLate) of \(r.completedWithDueDate) dated tasks finished by their due date. \(r.totalExtensions) extension\(r.totalExtensions == 1 ? "" : "s") across \(r.tasksExtended) task\(r.tasksExtended == 1 ? "" : "s").")
                    .font(NXType.caption)
                    .foregroundStyle(Color.nx.faint)
            }
            ForEach(r.flags, id: \.self) { flag in
                Label(flag, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.nx.orangeInk)
            }
        }
        .padding(NXSpace.cardPad)
        .nexusCard()
    }

    @ViewBuilder
    private func places(_ title: String, _ list: [PersonProfile.Place], systemImage: String, route: @escaping (String) -> TaskRoute) -> some View {
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(NXType.heading).foregroundStyle(Color.nx.ink)
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(list) { place in
                            NavigationLink(value: route(place.id)) {
                                HStack(spacing: 6) {
                                    Image(systemName: systemImage)
                                        .foregroundStyle(Color(cssHex: place.color) ?? Color.nx.blueInk)
                                    Text(place.name).foregroundStyle(Color.nx.ink)
                                }
                                .font(.system(size: 14, weight: .semibold))
                                .padding(.horizontal, 12)
                                .frame(height: 34)
                                .background(Color.nx.card, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private func taskList(_ profile: PersonProfile) -> some View {
        let rows = filter.rows(profile.tasks)
        let me = email.lowercased() == store.myEmail.lowercased()
        let filters = PersonTaskFilter.allCases.filter { !me || ($0 != .byYou && $0 != .collaborating) }
        return VStack(alignment: .leading, spacing: 10) {
            Text("Tasks").font(NXType.heading).foregroundStyle(Color.nx.ink).padding(.top, 4)
            ChipBar(items: filters, selection: $filter, label: \.title)
                .padding(.horizontal, -NXSpace.gutter)
            if rows.isEmpty {
                Text(emptyText)
                    .font(.system(size: 15))
                    .foregroundStyle(Color.nx.dim)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                    .nexusCard()
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(rows.prefix(shown).enumerated()), id: \.element.id) { n, task in
                        if n > 0 { Divider().overlay(Color.nx.line) }
                        PersonTaskRow(task: task)
                    }
                }
                .padding(.horizontal, NXSpace.cardPad)
                .nexusCard()
                if rows.count > shown {
                    Button("Show \(min(25, rows.count - shown)) more") { shown += 25 }
                        .font(.system(size: 15, weight: .semibold))
                        .tint(Color.nx.brand)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private var emptyText: String {
        switch filter {
        case .all: "No tasks assigned to them that you can see."
        case .open: "Nothing open."
        case .overdue: "Nothing overdue."
        case .completed: "Nothing completed yet."
        case .byThem: "They haven't handed out any tasks you can see."
        case .byYou: "You haven't assigned them anything."
        case .collaborating: "No tasks you're both on."
        }
    }

    private func load() async {
        do {
            profile = try await store.service.fetchPerson(email: email)
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }
}

/// One of the person's tasks: tappable when the workspace has it.
private struct PersonTaskRow: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.openTask) private var openTask
    let task: PersonTask

    var body: some View {
        let known = store.task(task.id) != nil
        Button {
            if known { openTask(task.id) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: task.completed ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(task.completed ? Color.nx.green : Color.nx.faint)
                VStack(alignment: .leading, spacing: 3) {
                    Text(task.title)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(task.completed ? Color.nx.dim : Color.nx.ink)
                        .strikethrough(task.completed)
                        .lineLimit(2)
                    HStack(spacing: 8) {
                        if !task.dueOn.isEmpty {
                            Text(TaskDay.label(for: task.dueOn))
                                .foregroundStyle(task.isOverdue() ? Color.nx.red : Color.nx.dim)
                        }
                        if task.dueExtensionCount > 0 {
                            Text("Extended \(task.dueExtensionCount)×").foregroundStyle(Color.nx.orangeInk)
                        }
                        if !task.projectName.isEmpty {
                            Text(task.projectName).foregroundStyle(Color.nx.faint).lineLimit(1)
                        }
                    }
                    .font(.system(size: 13))
                }
                Spacer(minLength: 0)
                if known {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color.nx.chevron)
                }
            }
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!known)
    }
}

#Preview {
    @Previewable @State var store = TasksStore(service: SampleTaskService())
    NavigationStack {
        PersonPageView(email: "alex.rivera@nexus.app")
    }
    .environment(store)
    .task { await store.load() }
}
