import SwiftUI

// The Outlook-style shell around the tab bar: a round glass Action button
// beside the bar (on every screen), and above it a two-button glass capsule
// whose actions belong to the module on screen (Tasks, Tickets, …).

// MARK: - Module actions

/// One button in the module capsule.
struct ModuleAction: Identifiable {
    let id: String
    let title: String
    let systemImage: String
    let perform: () -> Void
}

extension AppModule {
    /// The two things people do most in this module, or none.
    @MainActor
    func capsuleActions(router: AppRouter, tickets: TicketsStore) -> [ModuleAction] {
        switch self {
        case .tasks:
            return [
                ModuleAction(id: "myday", title: "My Day", systemImage: "sun.max") { router.open(TasksDestination.home) },
                ModuleAction(id: "newtask", title: "New task", systemImage: "square.and.pencil") { router.createRequest = .tasks },
            ]
        case .tickets:
            return [
                ModuleAction(id: "queue", title: "My queue", systemImage: "tray") {
                    // The desk's own work is Mine; anyone else's is My tickets.
                    tickets.queue = tickets.access.onDesk ? .mine : .yours
                    router.open(TicketsDestination.queue(tickets.queue.rawValue))
                },
                ModuleAction(id: "newticket", title: "New ticket", systemImage: "square.and.pencil") { router.createRequest = .tickets },
            ]
        case .home, .workday, .more:
            return []
        }
    }
}

/// The floating two-button glass capsule above the Action button.
struct ModuleActionCapsule: View {
    let actions: [ModuleAction]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(actions) { action in
                Button(action: action.perform) {
                    Image(systemName: action.systemImage)
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(Color.nx.ink)
                        .frame(width: 56, height: 52)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(action.title)
            }
        }
        .padding(.horizontal, 6)
        .glassEffect(.regular.interactive(), in: Capsule())
    }
}

/// Marks a pushed detail screen, so the module capsule steps aside and
/// can't cover its bottom controls (a reply box's Send button).
struct HidesModuleCapsule: ViewModifier {
    @Environment(AppRouter.self) private var router: AppRouter?

    func body(content: Content) -> some View {
        content
            .onAppear { router?.detailScreens += 1 }
            .onDisappear { if let router { router.detailScreens = max(0, router.detailScreens - 1) } }
    }
}

extension View {
    func hidesModuleCapsule() -> some View { modifier(HidesModuleCapsule()) }
}

// MARK: - Action button

/// The round glass button beside the tab bar: search and create from anywhere.
struct ActionGlassButton: View {
    @Binding var isPresented: Bool

    var body: some View {
        Button {
            isPresented = true
        } label: {
            Image(systemName: "bolt.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 62, height: 62)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(Color.nx.brand).interactive(), in: Circle())
        .accessibilityLabel("Action")
        .accessibilityHint("Search, or create a task or ticket")
    }
}

// MARK: - Action sheet

/// What the Action button opens: one search field over everything (screens,
/// tickets, tasks), and with nothing typed, the create actions and the
/// screens that aren't on the bar.
struct ActionSheet: View {
    @Environment(AppRouter.self) private var router
    @Environment(TicketsStore.self) private var tickets
    @Environment(TasksStore.self) private var tasks
    @Environment(\.dismiss) private var dismiss
    /// The tabs already on the bar, so Go to lists only the rest.
    let barModules: [AppModule]

    @State private var query = ""
    @FocusState private var searching: Bool

    private var trimmed: String { query.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        NavigationStack {
            List {
                if trimmed.isEmpty {
                    createSection
                    goToSection
                } else {
                    results
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search tickets, tasks and screens")
            .searchFocused($searching)
            .navigationTitle("Action")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", role: .close) { dismiss() } }
            }
            .onAppear { searching = true }
        }
        .presentationDetents([.medium, .large])
        .presentationCornerRadius(NXRadius.sheet)
        .tint(Color.nx.brand)
    }

    // MARK: Nothing typed

    private var createSection: some View {
        Section("Create") {
            if AppFeatures.isVisible(.tasks) {
                row("New task", "square.and.pencil", Color.nx.modTasks) { router.createRequest = .tasks; router.selectedModule = .tasks }
            }
            if AppFeatures.isVisible(.tickets) {
                row("New ticket", "ticket", Color.nx.modTickets) { router.createRequest = .tickets; router.selectedModule = .tickets }
            }
            if AppFeatures.isVisible(.workday) {
                row("Time clock", "clock", Color.nx.modWorkday) { router.open(WorkdayDestination.overview) }
                row("Request time off", "airplane", Color.nx.modWorkday) { router.open(WorkdayDestination.newTimeOff) }
            }
        }
    }

    @ViewBuilder
    private var goToSection: some View {
        let others = AppFeatures.visibleModules.filter { !barModules.contains($0) }
        if !others.isEmpty {
            Section("Go to") {
                ForEach(others) { module in
                    row(module.title, module.systemImage, module.tint) { router.selectedModule = module }
                }
            }
        }
    }

    // MARK: Results

    @ViewBuilder
    private var results: some View {
        let screens = AppFeatures.visibleModules.filter { $0.title.localizedStandardContains(trimmed) }
        let ticketHits = ticketMatches
        let taskHits = taskMatches
        if screens.isEmpty && ticketHits.isEmpty && taskHits.isEmpty {
            ContentUnavailableView.search(text: trimmed)
        }
        if !screens.isEmpty {
            Section("Screens") {
                ForEach(screens) { module in
                    row(module.title, module.systemImage, module.tint) { router.selectedModule = module }
                }
            }
        }
        if !ticketHits.isEmpty {
            Section("Tickets") {
                ForEach(ticketHits) { t in
                    row(t.subject.isEmpty ? "Untitled ticket" : t.subject, "ticket", TicketTypeMeta.tileColor(for: t.type),
                        detail: "\(t.codeLabel) · \(t.status.label)") { router.open(TicketsDestination.ticket(t.id)) }
                }
            }
        }
        if !taskHits.isEmpty {
            Section("Tasks") {
                ForEach(taskHits) { t in
                    row(t.title, "checklist", Color.nx.modTasks,
                        detail: [t.code, t.status.label].filter { !$0.isEmpty }.joined(separator: " · ")) {
                        router.open(TasksDestination.task(t.id))
                    }
                }
            }
        }
    }

    private var ticketMatches: [Ticket] {
        guard AppFeatures.isVisible(.tickets) else { return [] }
        let digits = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        return tickets.tickets.filter { t in
            t.subject.localizedStandardContains(trimmed) || t.codeLabel.contains(trimmed)
                || (!digits.isEmpty && digits.allSatisfy(\.isNumber) && t.code.contains(digits))
        }
        .sorted { $0.modifiedAt > $1.modifiedAt }
        .prefix(8).map { $0 }
    }

    private var taskMatches: [TaskItem] {
        guard AppFeatures.isVisible(.tasks) else { return [] }
        return tasks.tasks.filter { $0.title.localizedStandardContains(trimmed) || $0.code.localizedStandardContains(trimmed) }
            .prefix(8).map { $0 }
    }

    // MARK: Row

    /// Runs the action after the sheet starts closing, so navigation lands
    /// on the screen underneath.
    private func row(_ title: String, _ symbol: String, _ tint: Color, detail: String = "",
                     action: @escaping () -> Void) -> some View {
        Button {
            dismiss()
            action()
        } label: {
            HStack(spacing: 12) {
                IconChip(systemImage: symbol, tint: tint, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 16, weight: .medium)).foregroundStyle(Color.nx.ink).lineLimit(1)
                    if !detail.isEmpty {
                        Text(detail).font(NXType.caption).foregroundStyle(Color.nx.dim).lineLimit(1)
                    }
                }
            }
        }
    }
}
