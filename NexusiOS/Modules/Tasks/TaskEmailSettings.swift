import SwiftUI

// My task emails and reminders (MyEmailSettings.jsx, GET/PUT /tasks/notify/me,
// backend task_notify_prefs.py). Each person's own layer over the company's
// settings: anything left on "Company default" follows them. The server
// normalises whatever is sent, so the form only offers valid choices.

/// The caller's preferences, in the server's own camelCase keys (the route
/// stores the object as sent, so it isn't snake_cased like other bodies).
struct NotifyPrefs: Codable, Equatable {
    var reminderHour = 8
    var timezone = "America/Los_Angeles"
    var skipWeekends = false
    /// "company", "off", or "0"..."7" (days before; 0 = the due date only).
    var dueSoon = "company"
    /// company · daily · every2 · every3 · weekly · once · off
    var overdueFrequency = "company"
    /// each (one email per task) · digest (one daily summary)
    var reminderDelivery = "each"
    var events: [String: Bool] = [:]
    var updateThrottleMinutes = 0
    var mutedTaskIds: [String] = []
    var mutedProjectIds: [String] = []
    var followedProjects = true

    enum CodingKeys: String, CodingKey {
        case reminderHour, timezone, skipWeekends, dueSoonDays, overdueFrequency, reminderDelivery
        case events, updateThrottleMinutes, mutedTaskIds, mutedProjectIds, followedProjects
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        reminderHour = c.integer(.reminderHour, 8)
        timezone = c.text(.timezone, "America/Los_Angeles")
        skipWeekends = c.value(.skipWeekends, false)
        dueSoon = c.text(.dueSoonDays, "company")
        overdueFrequency = c.text(.overdueFrequency, "company")
        reminderDelivery = c.text(.reminderDelivery, "each")
        events = c.value(.events, [:])
        updateThrottleMinutes = c.integer(.updateThrottleMinutes)
        mutedTaskIds = c.value(.mutedTaskIds, [])
        mutedProjectIds = c.value(.mutedProjectIds, [])
        followedProjects = c.value(.followedProjects, true)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(reminderHour, forKey: .reminderHour)
        try c.encode(timezone, forKey: .timezone)
        try c.encode(skipWeekends, forKey: .skipWeekends)
        // A number of days goes as a number; the two words as strings.
        if let n = Int(dueSoon) { try c.encode(n, forKey: .dueSoonDays) } else { try c.encode(dueSoon, forKey: .dueSoonDays) }
        try c.encode(overdueFrequency, forKey: .overdueFrequency)
        try c.encode(reminderDelivery, forKey: .reminderDelivery)
        try c.encode(events, forKey: .events)
        try c.encode(updateThrottleMinutes, forKey: .updateThrottleMinutes)
        try c.encode(mutedTaskIds, forKey: .mutedTaskIds)
        try c.encode(mutedProjectIds, forKey: .mutedProjectIds)
        try c.encode(followedProjects, forKey: .followedProjects)
    }
}

/// `GET /tasks/notify/me`: the prefs plus what "Company default" means.
struct NotifySettings: Decodable {
    struct Company: Decodable {
        var dueSoonDays = 0
        var overdueRepeatDays = 0
        var allowUserOverdueOff = false
        var enabledEvents: [String: Bool] = [:]

        enum CodingKeys: String, CodingKey { case dueSoonDays, overdueRepeatDays, allowUserOverdueOff, enabledEvents }

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            dueSoonDays = c.integer(.dueSoonDays)
            overdueRepeatDays = c.integer(.overdueRepeatDays)
            allowUserOverdueOff = c.value(.allowUserOverdueOff, false)
            enabledEvents = c.value(.enabledEvents, [:])
        }
    }

    struct Muted: Decodable, Hashable {
        var id: String
        var label: String
        enum CodingKeys: String, CodingKey { case id, title, name }
        init(id: String, label: String) {
            self.id = id
            self.label = label
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = c.text(.id)
            label = c.text(.title, c.text(.name))
        }
    }

    var prefs = NotifyPrefs()
    var company = Company()
    var lockedEvents: [String] = ["assigned", "mentioned"]
    var optionalEvents: [String] = []
    var mutedTasks: [Muted] = []
    var mutedProjects: [Muted] = []

    enum CodingKeys: String, CodingKey { case prefs, company, lockedEvents, optionalEvents, mutedTasks, mutedProjects }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        prefs = c.value(.prefs, NotifyPrefs())
        company = c.value(.company, Company())
        lockedEvents = c.value(.lockedEvents, ["assigned", "mentioned"])
        optionalEvents = c.value(.optionalEvents, [])
        mutedTasks = c.value(.mutedTasks, [])
        mutedProjects = c.value(.mutedProjects, [])
    }

    /// The instant emails' labels (MyEmailSettings.jsx EVENT_LABELS).
    static func label(forEvent key: String) -> String {
        switch key {
        case "assigned": "Assigned to me"
        case "mentioned": "Mentioned in a comment"
        case "created": "New task created for me"
        case "commented": "New comment on my task"
        case "modified": "Task details changed"
        case "follower_added": "Added as collaborator"
        case "completed": "Task completed"
        case "deleted": "Task deleted"
        case "recurring": "Recurring task due"
        case "automation": "Automation rule emails"
        default: key.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}

// MARK: - Routes

extension NexusTaskAPI {
    func fetchMyNotifySettings() async throws -> NotifySettings { try await client.get("/tasks/notify/me") }
    func saveMyNotifyPrefs(_ prefs: NotifyPrefs) async throws -> NotifySettings { try await client.put("/tasks/notify/me", body: prefs) }
}

extension SampleTaskService {
    private static let optionalEvents = ["created", "commented", "modified", "follower_added", "completed", "deleted", "recurring", "automation"]

    private func notifyPayload() -> NotifySettings {
        var s = NotifySettings()
        s.prefs = notifyPrefs
        s.company.dueSoonDays = 1
        s.company.overdueRepeatDays = 1
        s.optionalEvents = Self.optionalEvents
        s.mutedTasks = notifyPrefs.mutedTaskIds.map { id in .init(id: id, label: tasks.first { $0.id == id }?.title ?? "") }
        s.mutedProjects = notifyPrefs.mutedProjectIds.map { id in .init(id: id, label: projects.first { $0.id == id }?.name ?? "") }
        return s
    }

    func fetchMyNotifySettings() async throws -> NotifySettings {
        // Seeded once so Unmute has something to show.
        if notifyPrefs.events.isEmpty {
            notifyPrefs.events = Dictionary(uniqueKeysWithValues: Self.optionalEvents.map { ($0, true) })
            notifyPrefs.mutedTaskIds = ["t10"]
            notifyPrefs.mutedProjectIds = ["p-marketing"]
            notifyPrefs.timezone = TimeZone.current.identifier
        }
        return notifyPayload()
    }

    func saveMyNotifyPrefs(_ prefs: NotifyPrefs) async throws -> NotifySettings {
        var p = prefs
        // The server's normalize: unknown choices fall back to the default.
        if !(0...23).contains(p.reminderHour) { p.reminderHour = 8 }
        if TimeZone(identifier: p.timezone) == nil { p.timezone = "America/Los_Angeles" }
        if ![0, 15, 60].contains(p.updateThrottleMinutes) { p.updateThrottleMinutes = 0 }
        notifyPrefs = p
        return notifyPayload()
    }
}

// MARK: - Screen

/// More → Settings → Task emails & reminders.
struct TaskEmailSettingsView: View {
    let service: any TaskService

    @State private var data: NotifySettings?
    @State private var prefs = NotifyPrefs()
    @State private var loadError: String?
    @State private var saveError: String?
    @State private var saving = false
    @State private var saved = false
    @State private var projects: [TaskProject] = []
    @State private var pickingZone = false

    private var dirty: Bool { data.map { $0.prefs != prefs } ?? false }

    var body: some View {
        Group {
            if let data {
                form(data)
            } else if let loadError {
                LoadErrorView(message: loadError) { await load() }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.nx.bg)
        .navigationTitle("Task emails & reminders")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if saving {
                    ProgressView()
                } else {
                    Button(saved && !dirty ? "Saved" : "Save") { Task { await save() } }
                        .disabled(!dirty)
                }
            }
        }
        .task { if data == nil { await load() } }
    }

    private func form(_ data: NotifySettings) -> some View {
        let company = data.company
        return Form {
            if service.isSample {
                Section { SampleDataNotice() }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            Section {
                Picker("Reminder time", selection: $prefs.reminderHour) {
                    ForEach(0..<24, id: \.self) { Text(Self.hourLabel($0)).tag($0) }
                }
                Button {
                    pickingZone = true
                } label: {
                    LabeledContent("Time zone") {
                        Text(Self.zoneLabel(prefs.timezone)).foregroundStyle(Color.nx.dim).lineLimit(1)
                    }
                    .foregroundStyle(Color.nx.ink)
                }
                .sheet(isPresented: $pickingZone) { TimeZonePicker(selection: $prefs.timezone) }
                Toggle("Skip reminders on weekends", isOn: $prefs.skipWeekends)
            } header: {
                Text("Reminders")
            } footer: {
                Text("Due-soon and overdue reminders arrive once a day at this time.")
            }

            Section {
                Picker("Due soon", selection: $prefs.dueSoon) {
                    Text("Company default (\(company.dueSoonDays == 0 ? "on the due date" : "\(company.dueSoonDays) day\(company.dueSoonDays == 1 ? "" : "s") before"))").tag("company")
                    Text("On the due date only").tag("0")
                    ForEach([1, 2, 3, 5, 7], id: \.self) { n in Text("\(n) day\(n == 1 ? "" : "s") before").tag(String(n)) }
                    Text("Off").tag("off")
                }
                Picker("Overdue repeats", selection: $prefs.overdueFrequency) {
                    Text("Company default (\(company.overdueRepeatDays > 0 ? "every \(company.overdueRepeatDays) day\(company.overdueRepeatDays == 1 ? "" : "s")" : "only once"))").tag("company")
                    Text("Every day").tag("daily")
                    Text("Every 2 days").tag("every2")
                    Text("Every 3 days").tag("every3")
                    Text("Once a week").tag("weekly")
                    Text("Only once").tag("once")
                    if company.allowUserOverdueOff || prefs.overdueFrequency == "off" { Text("Off").tag("off") }
                }
                Picker("Delivery", selection: $prefs.reminderDelivery) {
                    Text("One email per task").tag("each")
                    Text("One daily summary").tag("digest")
                }
            } footer: {
                Text("You always get one reminder on the first day a task is overdue. A daily summary replaces a separate email for each due or overdue task.")
            }

            Section {
                ForEach(data.lockedEvents + data.optionalEvents, id: \.self) { key in
                    let locked = data.lockedEvents.contains(key)
                    let companyOff = company.enabledEvents[key] == false
                    Toggle(isOn: Binding(
                        get: { !companyOff && (locked || prefs.events[key] != false) },
                        set: { prefs.events[key] = $0 }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(NotifySettings.label(forEvent: key))
                            if locked {
                                Text("Always on").font(NXType.caption).foregroundStyle(Color.nx.faint)
                            } else if companyOff {
                                Text("Turned off for everyone by your company").font(NXType.caption).foregroundStyle(Color.nx.faint)
                            }
                        }
                    }
                    .disabled(locked || companyOff)
                }
                Toggle(isOn: $prefs.followedProjects) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Projects I follow")
                        Text("New tasks, completions and comments").font(NXType.caption).foregroundStyle(Color.nx.faint)
                    }
                }
                Picker("Combine update emails", selection: $prefs.updateThrottleMinutes) {
                    Text("Send every update").tag(0)
                    Text("At most one per task every 15 min").tag(15)
                    Text("At most one per task every hour").tag(60)
                }
            } header: {
                Text("Instant emails")
            } footer: {
                Text("Sent as things happen. Assignments and mentions are always sent.")
            }

            mutedSection(data)

            if let saveError {
                Section {
                    Label(saveError, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.nx.red)
                }
            }
        }
        .tint(Color.nx.brand)
        .onChange(of: prefs) { saved = false }
    }

    private func mutedSection(_ data: NotifySettings) -> some View {
        let open = projects.filter { !$0.archived && !prefs.mutedProjectIds.contains($0.id) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return Section {
            if prefs.mutedProjectIds.isEmpty && prefs.mutedTaskIds.isEmpty {
                Text("Nothing muted.").foregroundStyle(Color.nx.faint)
            }
            ForEach(prefs.mutedProjectIds, id: \.self) { id in
                mutedRow(icon: "folder", text: projectName(id, data)) {
                    prefs.mutedProjectIds.removeAll { $0 == id }
                }
            }
            ForEach(prefs.mutedTaskIds, id: \.self) { id in
                mutedRow(icon: "checkmark.circle", text: data.mutedTasks.first { $0.id == id }.map { $0.label.isEmpty ? "A task that no longer exists" : $0.label } ?? "A task that no longer exists") {
                    prefs.mutedTaskIds.removeAll { $0 == id }
                }
            }
            if !open.isEmpty {
                Menu {
                    ForEach(open) { p in Button(p.name) { prefs.mutedProjectIds.append(p.id) } }
                } label: {
                    Label("Mute a project", systemImage: "bell.slash")
                }
            }
        } header: {
            Text("Muted")
        } footer: {
            Text("No emails about these, except when someone mentions you. Mute a single task from the link at the bottom of any task email.")
        }
    }

    private func mutedRow(icon: String, text: String, unmute: @escaping () -> Void) -> some View {
        HStack {
            Label(text, systemImage: icon).lineLimit(1)
            Spacer()
            Button("Unmute", action: unmute)
                .buttonStyle(.borderless)
                .font(.subheadline.weight(.semibold))
        }
    }

    private func projectName(_ id: String, _ data: NotifySettings) -> String {
        if let m = data.mutedProjects.first(where: { $0.id == id }), !m.label.isEmpty { return m.label }
        return projects.first { $0.id == id }?.name ?? "A project that no longer exists"
    }

    private func load() async {
        do {
            let d = try await service.fetchMyNotifySettings()
            data = d
            prefs = d.prefs
            loadError = nil
        } catch let error as NexusAPIError where error.isForbidden {
            loadError = "Task emails aren't available on this account."
        } catch {
            loadError = error.localizedDescription
        }
        if let list = try? await service.fetchProjects() { projects = list }
    }

    private func save() async {
        saving = true
        saveError = nil
        do {
            let d = try await service.saveMyNotifyPrefs(prefs)
            data = d
            prefs = d.prefs
            saved = true
        } catch {
            saveError = error.localizedDescription
        }
        saving = false
    }

    static func hourLabel(_ h: Int) -> String {
        "\(h % 12 == 0 ? 12 : h % 12):00 \(h < 12 ? "AM" : "PM")"
    }

    /// "Los Angeles (GMT-8)"
    static func zoneLabel(_ id: String) -> String {
        guard let zone = TimeZone(identifier: id) else { return id }
        let city = id.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? id
        let offset = zone.secondsFromGMT() / 60
        let sign = offset < 0 ? "-" : "+"
        let h = abs(offset) / 60, m = abs(offset) % 60
        return "\(city) (GMT\(sign)\(h)\(m == 0 ? "" : String(format: ":%02d", m)))"
    }
}

/// A searchable list of time zones, this device's first.
private struct TimeZonePicker: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var selection: String
    @State private var search = ""

    private var zones: [String] {
        let all = TimeZone.knownTimeZoneIdentifiers.filter { $0.contains("/") && !$0.hasPrefix("Etc/") }
        let q = search.trimmingCharacters(in: .whitespaces)
        return all.filter { q.isEmpty || $0.replacingOccurrences(of: "_", with: " ").localizedStandardContains(q) }
    }

    var body: some View {
        NavigationStack {
            List {
                if search.isEmpty {
                    Section("This iPhone") { row(TimeZone.current.identifier) }
                }
                Section {
                    ForEach(zones, id: \.self) { row($0) }
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "City or region")
            .navigationTitle("Time zone")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .tint(Color.nx.brand)
    }

    private func row(_ id: String) -> some View {
        Button {
            selection = id
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(TaskEmailSettingsView.zoneLabel(id)).foregroundStyle(Color.nx.ink)
                    Text(id).font(NXType.caption).foregroundStyle(Color.nx.faint)
                }
                Spacer()
                if id == selection { Image(systemName: "checkmark").foregroundStyle(Color.nx.brand).fontWeight(.semibold) }
            }
        }
    }
}

#Preview {
    NavigationStack {
        TaskEmailSettingsView(service: SampleTaskService())
    }
}
