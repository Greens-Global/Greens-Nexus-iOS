import SwiftUI

// Create and edit sheets for projects, a project's status, portfolios and
// teams. Same fields the web's modals send (ProjectBody, PortfolioBody,
// TeamBody); anything left alone isn't sent.

/// The palette the web's colour pickers offer.
private let nexusPalette = ["#579bfc", "#00a25b", "#fdab3d", "#e2445c", "#a25ddc", "#0F9D8A", "#5856D6", "#ff642e", "#784bd1", "#808080"]

/// A row of colour dots; tapping one picks it.
struct ColorSwatches: View {
    @Binding var hex: String

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                ForEach(nexusPalette, id: \.self) { color in
                    let on = color.caseInsensitiveCompare(hex) == .orderedSame
                    Button {
                        hex = color
                    } label: {
                        Circle()
                            .fill(Color(hex: color))
                            .frame(width: 30, height: 30)
                            .overlay { if on { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.white) } }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(on ? "\(color), selected" : color)
                }
            }
            .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden)
    }
}

/// Optional date with an on/off switch (blank when off).
private struct OptionalDateRow: View {
    let title: String
    @Binding var day: String

    var body: some View {
        Toggle(title, isOn: Binding(
            get: { !day.isEmpty },
            set: { day = $0 ? TaskDay.today : "" }
        ))
        if !day.isEmpty {
            DatePicker(title, selection: Binding(
                get: { TaskDay.date(from: day) ?? .now },
                set: { day = TaskDay.string(from: $0) }
            ), displayedComponents: .date)
            .labelsHidden()
        }
    }
}

// MARK: - Project

struct ProjectEditorSheet: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    /// Nil creates a new project.
    let project: TaskProject?
    var onCreated: (TaskProject) -> Void = { _ in }

    @State private var name = ""
    @State private var notes = ""
    @State private var color = nexusPalette[0]
    @State private var startOn = ""
    @State private var dueOn = ""
    @State private var members: [String] = []
    @State private var portfolioId = ""
    @State private var pickingMembers = false
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Project name", text: $name)
                        .font(.system(size: 17, weight: .semibold))
                    TextField("Description", text: $notes, axis: .vertical)
                        .lineLimit(2...6)
                }
                Section("Colour") { ColorSwatches(hex: $color) }
                Section("Dates") {
                    OptionalDateRow(title: "Start date", day: $startOn)
                    OptionalDateRow(title: "Due date", day: $dueOn)
                }
                Section("Members") {
                    Button {
                        pickingMembers = true
                    } label: {
                        HStack {
                            PeopleSummary(emails: members, placeholder: "Only you")
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(Color.nx.chevron)
                        }
                    }
                    .tint(Color.nx.ink)
                }
                if !store.portfolios.isEmpty {
                    Section("Portfolio") {
                        Picker("Portfolio", selection: $portfolioId) {
                            Text("None").tag("")
                            ForEach(store.portfolios.filter { !$0.archived }) { Text($0.name).tag($0.id) }
                        }
                    }
                }
            }
            .navigationTitle(project == nil ? "New project" : "Edit project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(project == nil ? "Create" : "Save") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || saving)
                }
            }
            .sheet(isPresented: $pickingMembers) {
                PeoplePickerSheet(title: "Members", selected: members) { members = $0 }
                    .environment(store)
            }
            .onAppear(perform: fill)
        }
    }

    private func fill() {
        guard let project else { return }
        name = project.name
        notes = project.description
        color = project.color.isEmpty ? nexusPalette[0] : project.color
        startOn = project.startOn
        dueOn = project.dueOn
        members = project.memberIds
        portfolioId = project.portfolioId
    }

    private func save() {
        saving = true
        let body = ProjectBody(name: name.trimmingCharacters(in: .whitespaces), description: notes, color: color,
                               memberIds: members, portfolioId: portfolioId, startOn: startOn, dueOn: dueOn)
        Task {
            if let project {
                await store.updateProject(project.id, body)
                dismiss()
            } else if let made = await store.createProject(body) {
                dismiss()
                onCreated(made)
            }
            saving = false
        }
    }
}

/// Sets the project's one status and its note (projectStatus.jsx).
struct ProjectStatusSheet: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let project: TaskProject
    @State private var status: ProjectHealth = .notStarted
    @State private var note = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(ProjectHealth.allCases) { option in
                        Button {
                            status = option
                        } label: {
                            HStack(spacing: 12) {
                                Circle().fill(option.color).frame(width: 12, height: 12)
                                Text(option.label).foregroundStyle(Color.nx.ink)
                                Spacer()
                                if option == status { Image(systemName: "checkmark").foregroundStyle(Color.nx.brand) }
                            }
                        }
                    }
                }
                Section {
                    TextField("What's the latest?", text: $note, axis: .vertical)
                        .lineLimit(3...6)
                        .onChange(of: note) { if note.count > 300 { note = String(note.prefix(300)) } }
                } header: {
                    Text("Note")
                } footer: {
                    if !project.statusSetAt.isEmpty, let when = TaskDay.timestamp(from: project.statusSetAt) {
                        Text("Last set by \(TaskPeople.displayName(for: project.statusSetBy)), \(when.formatted(.relative(presentation: .named))).")
                    } else {
                        Text("\(note.count)/300")
                    }
                }
            }
            .navigationTitle("Project status")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            await store.setStatus(project, status, note: note.trimmingCharacters(in: .whitespacesAndNewlines))
                            dismiss()
                        }
                    }
                }
            }
            .onAppear {
                status = project.status
                note = project.statusNote
            }
        }
        .presentationDetents([.large])
        .presentationBackground(Color.nx.bg)
    }
}

// MARK: - Portfolio

struct PortfolioEditorSheet: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let portfolio: TaskPortfolio?
    /// A new portfolio nested in this one.
    var parentId = ""

    @State private var name = ""
    @State private var notes = ""
    @State private var color = nexusPalette[6]
    @State private var parent = ""
    @State private var projectIds: [String] = []
    @State private var pickingProjects = false
    @State private var saving = false

    /// Portfolios it may sit under: not itself or anything inside it.
    private var parentChoices: [TaskPortfolio] {
        guard let portfolio else { return store.portfolios.filter { !$0.archived } }
        var blocked: Set<String> = [portfolio.id]
        var grew = true
        while grew {
            let more = store.portfolios.filter { blocked.contains($0.parentId) && !blocked.contains($0.id) }.map(\.id)
            grew = !more.isEmpty
            blocked.formUnion(more)
        }
        return store.portfolios.filter { !$0.archived && !blocked.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Portfolio name", text: $name)
                        .font(.system(size: 17, weight: .semibold))
                    TextField("Description", text: $notes, axis: .vertical)
                        .lineLimit(2...6)
                }
                Section("Colour") { ColorSwatches(hex: $color) }
                Section("Inside") {
                    Picker("Parent portfolio", selection: $parent) {
                        Text("Top level").tag("")
                        ForEach(parentChoices) { Text($0.name).tag($0.id) }
                    }
                }
                Section {
                    Button {
                        pickingProjects = true
                    } label: {
                        HStack {
                            Text(projectIds.isEmpty ? "No projects" : projectIds.compactMap { store.project($0)?.name }.joined(separator: ", "))
                                .foregroundStyle(projectIds.isEmpty ? Color.nx.faint : Color.nx.ink)
                                .lineLimit(2)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(Color.nx.chevron)
                        }
                    }
                } header: {
                    Text("Projects")
                } footer: {
                    Text("A project sits in one portfolio; adding it here takes it out of any other.")
                }
            }
            .navigationTitle(portfolio == nil ? "New portfolio" : "Edit portfolio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(portfolio == nil ? "Create" : "Save") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || saving)
                }
            }
            .sheet(isPresented: $pickingProjects) {
                ProjectsPickerSheet(selected: projectIds) { projectIds = $0 }
                    .environment(store)
            }
            .onAppear {
                parent = parentId
                guard let portfolio else { return }
                name = portfolio.name
                notes = portfolio.description
                color = portfolio.color.isEmpty ? nexusPalette[6] : portfolio.color
                parent = portfolio.parentId
                projectIds = portfolio.projectIds
            }
        }
    }

    private func save() {
        saving = true
        let body = PortfolioBody(name: name.trimmingCharacters(in: .whitespaces), description: notes, color: color,
                                 parentId: parent, projectIds: projectIds)
        Task {
            if let portfolio { await store.updatePortfolio(portfolio.id, body) } else { await store.createPortfolio(body) }
            saving = false
            dismiss()
        }
    }
}

// MARK: - Team

struct TeamEditorSheet: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let team: TaskTeam?

    @State private var name = ""
    @State private var color = nexusPalette[5]
    @State private var projectIds: [String] = []
    @State private var members: [String] = []
    @State private var pickingProjects = false
    @State private var pickingMembers = false
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Team name", text: $name)
                        .font(.system(size: 17, weight: .semibold))
                }
                Section("Colour") { ColorSwatches(hex: $color) }
                Section("Members") {
                    Button {
                        pickingMembers = true
                    } label: {
                        HStack {
                            PeopleSummary(emails: members, placeholder: "Only you")
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(Color.nx.chevron)
                        }
                    }
                    .tint(Color.nx.ink)
                }
                Section("Projects") {
                    Button {
                        pickingProjects = true
                    } label: {
                        HStack {
                            Text(projectIds.isEmpty ? "No projects" : projectIds.compactMap { store.project($0)?.name }.joined(separator: ", "))
                                .foregroundStyle(projectIds.isEmpty ? Color.nx.faint : Color.nx.ink)
                                .lineLimit(2)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(Color.nx.chevron)
                        }
                    }
                }
            }
            .navigationTitle(team == nil ? "New team" : "Edit team")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(team == nil ? "Create" : "Save") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || saving)
                }
            }
            .sheet(isPresented: $pickingMembers) {
                PeoplePickerSheet(title: "Members", selected: members) { members = $0 }
                    .environment(store)
            }
            .sheet(isPresented: $pickingProjects) {
                ProjectsPickerSheet(selected: projectIds) { projectIds = $0 }
                    .environment(store)
            }
            .onAppear {
                guard let team else { return }
                name = team.name
                color = team.color.isEmpty ? nexusPalette[5] : team.color
                projectIds = team.projectIds
                members = team.memberIds
            }
        }
    }

    private func save() {
        saving = true
        let body = TeamBody(name: name.trimmingCharacters(in: .whitespaces), color: color, projectIds: projectIds, memberIds: members)
        Task {
            if let team { await store.updateTeam(team.id, body) } else { await store.createTeam(body) }
            saving = false
            dismiss()
        }
    }
}
