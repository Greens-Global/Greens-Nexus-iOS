import SwiftUI

// Editors for the task fields that need more than a menu: people, projects,
// labels, the repeat rule, estimated time and blockers. Shared by the task
// detail and the Create Task sheet, so both offer the same choices as the web.

// MARK: - People

/// Pick one or many people. The app has no directory picker yet, so the list
/// is everyone already on a task or project, plus any email typed in.
struct PeoplePickerSheet: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let title: String
    var single = false
    var allowNone = false
    /// People to offer beyond the task directory (a ticket's participants).
    var extraPeople: [String] = []
    /// People who may not be picked (a ticket's requester as its approver).
    var excluding: [String] = []
    @State var selected: [String]
    let onDone: ([String]) -> Void
    @State private var search = ""

    private var people: [String] {
        let blocked = Set(excluding.map { $0.lowercased() })
        let all = Array(Set(store.knownPeople + extraPeople.map { $0.lowercased() } + selected)).filter { !blocked.contains($0.lowercased()) && !$0.isEmpty }
        let q = search.trimmingCharacters(in: .whitespaces)
        return all.filter { q.isEmpty || TaskPeople.displayName(for: $0).localizedStandardContains(q) || $0.localizedStandardContains(q) }
            .sorted { a, b in
                if (a == store.myEmail) != (b == store.myEmail) { return a == store.myEmail }
                return TaskPeople.displayName(for: a).localizedStandardCompare(TaskPeople.displayName(for: b)) == .orderedAscending
            }
    }

    /// A typed address that isn't in the list yet, offered as "Add …".
    private var typedEmail: String? {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard q.contains("@"), q.contains("."), !people.contains(q), !excluding.map({ $0.lowercased() }).contains(q) else { return nil }
        return q
    }

    var body: some View {
        NavigationStack {
            List {
                if allowNone {
                    row(nil)
                }
                if let typedEmail {
                    Button {
                        toggle(typedEmail)
                        search = ""
                    } label: {
                        Label("Add \(typedEmail)", systemImage: "person.badge.plus")
                    }
                }
                ForEach(people, id: \.self) { row($0) }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Name or email")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if !single {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { onDone(selected); dismiss() }
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationCornerRadius(NXRadius.sheet)
        .tint(Color.nx.brand)
    }

    private func row(_ email: String?) -> some View {
        let on = email.map { selected.contains($0) } ?? selected.isEmpty
        return Button {
            if let email { toggle(email) } else { selected = [] }
            if single { onDone(selected); dismiss() }
        } label: {
            HStack(spacing: 12) {
                if let email {
                    PersonAvatar(email: email, size: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(email == store.myEmail ? "You" : TaskPeople.displayName(for: email))
                            .font(.system(size: 16, weight: .medium)).foregroundStyle(Color.nx.ink)
                        Text(email).font(NXType.caption).foregroundStyle(Color.nx.dim)
                    }
                } else {
                    Image(systemName: "person.slash").frame(width: 32).foregroundStyle(Color.nx.dim)
                    Text("No one").foregroundStyle(Color.nx.ink)
                }
                Spacer()
                if on { Image(systemName: "checkmark").foregroundStyle(Color.nx.brand).fontWeight(.semibold) }
            }
        }
    }

    private func toggle(_ email: String) {
        if single {
            selected = [email]
        } else if let i = selected.firstIndex(of: email) {
            selected.remove(at: i)
        } else {
            selected.append(email)
        }
    }
}

/// Avatars and names for a people field, or a placeholder.
struct PeopleSummary: View {
    @Environment(TasksStore.self) private var store
    let emails: [String]
    var placeholder = "Unassigned"

    var body: some View {
        if emails.isEmpty {
            Text(placeholder).foregroundStyle(Color.nx.faint)
        } else {
            HStack(spacing: 6) {
                HStack(spacing: -6) {
                    ForEach(emails.prefix(3), id: \.self) {
                        PersonAvatar(email: $0, size: 24).overlay(Circle().stroke(Color.nx.card, lineWidth: 1.5))
                    }
                }
                Text(emails.count == 1 ? (emails[0] == store.myEmail ? "You" : TaskPeople.displayName(for: emails[0])) : "\(emails.count) people")
                    .foregroundStyle(Color.nx.ink)
                    .lineLimit(1)
            }
        }
    }
}

// MARK: - Projects

/// The web's one "Projects" field: the first is the home project, the rest
/// are "also in".
struct ProjectsPickerSheet: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var selected: [String]
    let onDone: ([String]) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(store.activeProjects) { project in
                        let index = selected.firstIndex(of: project.id)
                        Button {
                            if let index { selected.remove(at: index) } else { selected.append(project.id) }
                        } label: {
                            HStack(spacing: 12) {
                                IconChip(systemImage: "folder.fill", tint: project.tint, size: 30, filled: true)
                                Text(project.name).foregroundStyle(Color.nx.ink)
                                Spacer()
                                if index == 0 {
                                    Text("Home").font(NXType.caption).foregroundStyle(Color.nx.dim)
                                }
                                if index != nil { Image(systemName: "checkmark").foregroundStyle(Color.nx.brand).fontWeight(.semibold) }
                            }
                        }
                    }
                } footer: {
                    Text("The first project you pick is the task's home; it also shows in the others.")
                }
            }
            .navigationTitle("Projects")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { onDone(selected); dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationCornerRadius(NXRadius.sheet)
        .tint(Color.nx.brand)
    }
}

// MARK: - Labels

/// Chips for each label with a remove button, plus "Add label".
struct LabelsField: View {
    @Environment(TasksStore.self) private var store
    let labels: [String]
    let onChange: ([String]) -> Void
    @State private var adding = false
    @State private var newLabel = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FlowLayout(spacing: 6) {
                ForEach(labels, id: \.self) { label in
                    HStack(spacing: 4) {
                        Text(label).font(.system(size: 13, weight: .semibold))
                        Button("Remove \(label)", systemImage: "xmark") { onChange(labels.filter { $0 != label }) }
                            .labelStyle(.iconOnly)
                            .font(.system(size: 9, weight: .bold))
                            .buttonStyle(.borderless)
                    }
                    .foregroundStyle(Color.nx.blueInk)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Color.nx.blueBg, in: Capsule())
                }
                Menu {
                    ForEach(store.labelsInUse.filter { !labels.contains($0) }, id: \.self) { l in
                        Button(l) { onChange(labels + [l]) }
                    }
                    Button("New label…", systemImage: "plus") { adding = true }
                } label: {
                    Label("Add label", systemImage: "plus")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.nx.dim)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .overlay(Capsule().strokeBorder(Color.nx.gray4, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3])))
                }
                .buttonStyle(.borderless)
            }
        }
        .alert("New label", isPresented: $adding) {
            TextField("Label", text: $newLabel)
            Button("Add") {
                let l = newLabel.trimmingCharacters(in: .whitespaces)
                if !l.isEmpty, !labels.contains(where: { $0.caseInsensitiveCompare(l) == .orderedSame }) { onChange(labels + [l]) }
                newLabel = ""
            }
            Button("Cancel", role: .cancel) { newLabel = "" }
        }
    }
}

/// Wraps chips onto as many lines as they need.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > width { x = 0; y += row + spacing; row = 0 }
            x += s.width + spacing
            row = max(row, s.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            row = max(row, s.height)
        }
    }
}

// MARK: - Recurrence

/// The web's repeat editor (CreateTaskModal / RecurrencePicker): frequency,
/// its day options, and how it ends.
struct RecurrenceEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let seedDue: String
    let onDone: (TaskRecurrence?) -> Void

    @State private var freq: TaskRecurrence.Freq?
    @State private var rule: TaskRecurrence
    @State private var monthMode: MonthMode
    @State private var ends: Ends
    @State private var untilDate: Date
    @State private var count: Int

    enum MonthMode: String, CaseIterable { case day, weekday }
    enum Ends: String, CaseIterable, Identifiable {
        case never, on, after
        var id: String { rawValue }
        var label: String { switch self { case .never: "Never"; case .on: "On date"; case .after: "After" } }
    }

    init(value: TaskRecurrence?, seedDue: String, onDone: @escaping (TaskRecurrence?) -> Void) {
        self.seedDue = seedDue
        self.onDone = onDone
        let start = value ?? TaskRecurrence.starting(.weekly, due: seedDue)
        _freq = State(initialValue: value?.freq)
        _rule = State(initialValue: start)
        _monthMode = State(initialValue: start.weekOfMonth != nil ? .weekday : .day)
        _ends = State(initialValue: start.until != nil ? .on : (start.count != nil ? .after : .never))
        _untilDate = State(initialValue: TaskDay.date(from: start.until ?? "") ?? Calendar.current.date(byAdding: .month, value: 3, to: .now) ?? .now)
        _count = State(initialValue: start.count ?? 10)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Repeats", selection: Binding(get: { freq }, set: { new in
                        freq = new
                        if let new { rule = TaskRecurrence.starting(new, due: seedDue); monthMode = .day }
                    })) {
                        Text("Does not repeat").tag(TaskRecurrence.Freq?.none)
                        ForEach(TaskRecurrence.Freq.allCases) { Text($0.label).tag(Optional($0)) }
                    }
                }
                if let freq {
                    options(freq)
                    Section("Ends") {
                        Picker("Ends", selection: $ends) {
                            ForEach(Ends.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        if ends == .on {
                            DatePicker("End date", selection: $untilDate, displayedComponents: .date)
                        } else if ends == .after {
                            Stepper("\(count) occurrence\(count == 1 ? "" : "s")", value: $count, in: 1...999)
                        }
                    }
                    Section {
                        Text(built?.label ?? "Does not repeat").foregroundStyle(Color.nx.dim)
                    } header: { Text("Summary") }
                }
            }
            .navigationTitle("Recurrence")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { onDone(built); dismiss() } }
            }
        }
        .presentationDetents([.large])
        .presentationCornerRadius(NXRadius.sheet)
        .tint(Color.nx.brand)
    }

    /// The rule as it will be saved, with the "Ends" choice applied.
    private var built: TaskRecurrence? {
        guard freq != nil else { return nil }
        var r = rule
        r.until = ends == .on ? TaskDay.string(from: untilDate) : nil
        r.count = ends == .after ? count : nil
        if monthMode == .day { r.weekOfMonth = nil; r.weekday = nil } else { r.dayOfMonth = nil }
        return r
    }

    @ViewBuilder
    private func options(_ freq: TaskRecurrence.Freq) -> some View {
        switch freq {
        case .daily:
            EmptyView()
        case .weekly:
            Section("On these days") { weekdayToggles }
        case .monthly:
            Section("Repeat on") { monthOptions }
        case .yearly:
            Section("Repeat on") {
                Toggle("A weekday of a month", isOn: Binding(get: { monthMode == .weekday }, set: { on in
                    monthMode = on ? .weekday : .day
                    if on { rule.weekOfMonth = rule.weekOfMonth ?? 1; rule.weekday = rule.weekday ?? 1; rule.monthOfYear = rule.monthOfYear ?? 1 }
                }))
                if monthMode == .weekday { weekdayRule; monthPicker }
            }
        case .periodic:
            Section {
                Picker("Days after completion", selection: Binding(get: { rule.daysAfterCompletion ?? 7 }, set: { rule.daysAfterCompletion = $0 })) {
                    ForEach(TaskRecurrence.periodicPresets, id: \.self) { Text("\($0) day\($0 == 1 ? "" : "s")").tag($0) }
                }
                Stepper("Or exactly \(rule.daysAfterCompletion ?? 7) days", value: Binding(get: { rule.daysAfterCompletion ?? 7 }, set: { rule.daysAfterCompletion = $0 }), in: 1...3650)
            } footer: {
                Text("The next one is due that many days after this one is completed.")
            }
        case .custom:
            Section("Every") {
                Stepper("\(rule.interval ?? 1)", value: Binding(get: { rule.interval ?? 1 }, set: { rule.interval = $0 }), in: 1...99)
                Picker("Unit", selection: Binding(get: { rule.unit ?? .week }, set: { rule.unit = $0 })) {
                    ForEach(TaskRecurrence.Unit.allCases) { Text("\($0.rawValue.capitalized)s").tag($0) }
                }
                .pickerStyle(.segmented)
            }
            switch rule.unit ?? .week {
            case .week: Section("On these days") { weekdayToggles }
            case .month: Section("Repeat on") { monthOptions }
            case .year: Section("Repeat on") { weekdayRule; monthPicker }
            case .day: EmptyView()
            }
        }
    }

    private var weekdayToggles: some View {
        HStack(spacing: 6) {
            ForEach(0..<7, id: \.self) { d in
                let on = rule.daysOfWeek?.contains(d) ?? false
                Button {
                    var days = rule.daysOfWeek ?? []
                    if on { days.removeAll { $0 == d } } else { days.append(d) }
                    // At least one day stays on.
                    rule.daysOfWeek = days.isEmpty ? [d] : days.sorted()
                } label: {
                    Text(String(TaskRecurrence.dayAbbr[d].prefix(1)))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(on ? Color.nx.selectedInk : Color.nx.ink)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(on ? Color.nx.selected : Color.nx.cardRaised, in: Circle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(TaskRecurrence.days[d])
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    @ViewBuilder
    private var monthOptions: some View {
        Picker("By", selection: Binding(get: { monthMode }, set: { m in
            monthMode = m
            if m == .weekday { rule.weekOfMonth = rule.weekOfMonth ?? 1; rule.weekday = rule.weekday ?? 1 } else { rule.dayOfMonth = rule.dayOfMonth ?? 1 }
        })) {
            Text("Day of month").tag(MonthMode.day)
            Text("Weekday").tag(MonthMode.weekday)
        }
        .pickerStyle(.segmented)
        if monthMode == .day {
            Picker("Day", selection: Binding(get: { rule.dayOfMonth ?? 1 }, set: { rule.dayOfMonth = $0 })) {
                ForEach(1...31, id: \.self) { Text("\($0)").tag($0) }
                Text("Last day").tag(-1)
            }
        } else {
            weekdayRule
        }
    }

    @ViewBuilder
    private var weekdayRule: some View {
        Picker("Which", selection: Binding(get: { rule.weekOfMonth ?? 1 }, set: { rule.weekOfMonth = $0 })) {
            ForEach(TaskRecurrence.weeksOfMonth, id: \.value) { Text($0.label).tag($0.value) }
        }
        Picker("Weekday", selection: Binding(get: { rule.weekday ?? 1 }, set: { rule.weekday = $0 })) {
            ForEach(0..<7, id: \.self) { Text(TaskRecurrence.days[$0]).tag($0) }
        }
    }

    private var monthPicker: some View {
        Picker("Month", selection: Binding(get: { rule.monthOfYear ?? 1 }, set: { rule.monthOfYear = $0 })) {
            ForEach(1...12, id: \.self) { Text(TaskRecurrence.months[$0 - 1]).tag($0) }
        }
    }
}

// MARK: - Estimated time

/// Hours + minutes (5-minute steps), as the web's Estimated Time inputs.
struct EstimateField: View {
    let hours: Double?
    let onChange: (Double?) -> Void

    var body: some View {
        let total = Int(((hours ?? 0) * 60).rounded())
        HStack(spacing: 8) {
            Stepper(value: Binding(get: { total / 60 }, set: { set($0 * 60 + total % 60) }), in: 0...999) {
                Text("\(total / 60) h").monospacedDigit()
            }
            Stepper(value: Binding(get: { total % 60 }, set: { set((total / 60) * 60 + $0) }), in: 0...55, step: 5) {
                Text("\(total % 60) m").monospacedDigit()
            }
        }
        .font(.system(size: 15))
    }

    private func set(_ minutes: Int) {
        onChange(minutes <= 0 ? nil : Double(minutes) / 60)
    }
}

// MARK: - Blockers

/// Pick a task this one waits on (DependencyPickerBody on the web).
struct DependencyPickerSheet: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let task: TaskItem
    let onPick: (TaskItem) -> Void
    @State private var search = ""

    private var candidates: [TaskItem] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return store.tasks
            .filter { !$0.isSection && $0.id != task.id && !task.blockedByIds.contains($0.id) && $0.parentTaskId != task.id }
            .filter { q.isEmpty || $0.title.localizedStandardContains(q) }
            .sorted { TasksStore.byDueThenPriority($0, $1) }
    }

    var body: some View {
        NavigationStack {
            List(candidates) { t in
                Button {
                    onPick(t)
                    dismiss()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: t.completed ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(t.completed ? Color.nx.green : Color.nx.faint)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.title).foregroundStyle(Color.nx.ink).lineLimit(2)
                            if let p = store.project(t.projectId) {
                                Text(p.name).font(NXType.caption).foregroundStyle(Color.nx.dim)
                            }
                        }
                        Spacer()
                        if !t.dueOn.isEmpty { Text(TaskDay.label(for: t.dueOn)).font(NXType.caption).foregroundStyle(Color.nx.dim) }
                    }
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a task")
            .navigationTitle("Blocked by")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.large])
        .presentationCornerRadius(NXRadius.sheet)
        .tint(Color.nx.brand)
    }
}
