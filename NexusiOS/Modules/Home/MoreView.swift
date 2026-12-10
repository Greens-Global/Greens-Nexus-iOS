import SwiftUI

// More tab (Design/Screens/More.png): profile card, the app grid, settings.
// Team and Help Center are pushed from here rather than having tabs.

enum MoreRoute: Hashable {
    case team
    case help
    case taskEmails
}

/// Light / dark / system, remembered across launches.
enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

struct MoreView: View {
    @Environment(AppRouter.self) private var router
    @Environment(AppServices.self) private var services
    @Environment(WorkdayStore.self) private var workday
    @AppStorage("nx.appearance") private var appearance: AppAppearance = .system
    @AppStorage("nx.sampleMode") private var sampleMode = false
    @Environment(MicrosoftAuth.self) private var auth
    @State private var path: [MoreRoute] = []

    private struct AppEntry: Identifiable {
        let id: String
        let label: String
        let systemImage: String
        let fill: Color
        let route: MoreRoute?
        /// A module with its own tab, switched to instead of pushed.
        var module: AppModule? = nil

        var isAvailable: Bool { route != nil || module != nil }
    }

    /// The modules that live on the phone besides the bar's tabs (Neil's
    /// Dec 4 scope: no Files, Marketing, Accounting and the like). Items is
    /// shown dimmed until it's built.
    private var apps: [AppEntry] {
        var list: [AppEntry] = []
        if AppFeatures.isVisible(.workday) {
            list.append(AppEntry(id: "workday", label: "Workday", systemImage: "clock", fill: Color.nx.modWorkday, route: nil, module: .workday))
        }
        list.append(AppEntry(id: "team", label: "Team", systemImage: "person.2", fill: Color.nx.blueInk, route: .team))
        list.append(AppEntry(id: "items", label: "Items", systemImage: "shippingbox", fill: Color.nx.modItems, route: nil))
        list.append(AppEntry(id: "help", label: "Help Center", systemImage: "questionmark.circle", fill: Color.nx.faint, route: .help))
        return list
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: NXSpace.section) {
                    profileCard
                    appsGrid
                    settings
                }
                .padding(.horizontal, NXSpace.gutter)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(Color.nx.bg)
            .toolbarVisibility(.hidden, for: .navigationBar)
            .navigationDestination(for: MoreRoute.self) { route in
                switch route {
                case .team:
                    TeamModuleView(service: services.team)
                        .navigationTitle("")
                        .navigationBarTitleDisplayMode(.inline)
                case .help:
                    HelpModuleView(service: services.help, tickets: services.tickets)
                        .navigationTitle("")
                        .navigationBarTitleDisplayMode(.inline)
                case .taskEmails:
                    TaskEmailSettingsView(service: services.tasks)
                }
            }
            .task {
                if !workday.profileLoaded { await workday.loadProfile() }
                if workday.status == nil { await workday.refreshStatus() }
            }
            .onChange(of: router.pendingTeam, initial: true) { _, pending in
                // The Team module consumes the destination itself once pushed.
                if pending != nil, path.last != .team { path.append(.team) }
            }
            .onChange(of: router.pendingHelp, initial: true) { _, pending in
                if pending != nil, path.last != .help { path.append(.help) }
            }
        }
    }

    // MARK: Profile

    private var profileCard: some View {
        let profile = workday.profile
        let name = profile.map { "\($0.firstName) \($0.lastName)".trimmingCharacters(in: .whitespaces) } ?? ""
        let meta = [profile?.jobTitle, profile?.department, profile?.location].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        let initials = (profile?.firstName.prefix(1) ?? "") + (profile?.lastName.prefix(1) ?? "")

        return Button {
            router.open(WorkdayDestination.overview)
        } label: {
            HStack(spacing: 16) {
                Text(initials.isEmpty ? TaskPeople.initials(for: workday.myEmail) : String(initials).uppercased())
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 68, height: 68)
                    .background(Color.white.opacity(0.25), in: Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.5), lineWidth: 2))
                VStack(alignment: .leading, spacing: 4) {
                    Text(name.isEmpty ? TaskPeople.displayName(for: workday.myEmail) : name)
                        .font(NXType.title)
                        .foregroundStyle(.white)
                    if !meta.isEmpty {
                        Text(meta)
                            .font(.system(size: 14))
                            .foregroundStyle(Color.white.opacity(0.8))
                            .lineLimit(2)
                    }
                    clockLine
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.8))
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack(alignment: .topTrailing) {
                    LinearGradient.nxHero
                    Circle().fill(Color.white.opacity(0.1)).frame(width: 220, height: 220).offset(x: 60, y: -90)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: NXRadius.hero, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var clockLine: some View {
        if let status = workday.status, status.isClockedIn, let start = status.sessionStart {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                HStack(spacing: 6) {
                    Circle().fill(status.isOnBreak ? Color.nx.orange : Color(hex: "#7CF2A0")).frame(width: 8, height: 8)
                    Text("\(status.isOnBreak ? "On break" : "Clocked in") · \(ClockHeroCard.sessionText(from: start, to: context.date))")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
        }
    }

    // MARK: Apps

    private var appsGrid: some View {
        VStack(alignment: .leading, spacing: NXSpace.gap) {
            Text("Apps")
                .font(NXType.title)
                .tracking(-0.4)
                .foregroundStyle(Color.nx.ink)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 18) {
                ForEach(apps) { app in
                    Button {
                        if let route = app.route { path.append(route) } else if let module = app.module { router.selectedModule = module }
                    } label: {
                        VStack(spacing: 8) {
                            Image(systemName: app.systemImage)
                                .font(.system(size: 26, weight: .medium))
                                .foregroundStyle(.white)
                                .frame(width: 72, height: 72)
                                .background(app.fill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                            Text(app.label)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(Color.nx.ink)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        // Modules not in the app yet are shown dimmed, not hidden,
                        // so the grid reads like the web's and they're easy to add.
                        .opacity(app.isAvailable ? 1 : 0.45)
                    }
                    .buttonStyle(.plain)
                    .disabled(!app.isAvailable)
                    .accessibilityLabel(app.isAvailable ? app.label : "\(app.label), coming soon")
                }
            }
        }
    }

    // MARK: Settings

    private var signedIn: Bool {
        if case .signedIn = auth.state { return true }
        return false
    }

    /// Who's signed in, and on what data.
    private var accountLine: String {
        guard signedIn else { return "You're looking at sample data." }
        return auth.isLocal ? "\(auth.email) · signed in on this phone, sample data" : auth.email
    }

    private func settingsLink(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).font(NXType.bodyRegular).foregroundStyle(Color.nx.ink)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.nx.chevron)
            }
            .padding(.vertical, 14)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: NXSpace.gap) {
            Text("Settings")
                .font(NXType.title)
                .tracking(-0.4)
                .foregroundStyle(Color.nx.ink)
            VStack(spacing: 0) {
                HStack {
                    Text("Appearance").font(NXType.bodyRegular).foregroundStyle(Color.nx.ink)
                    Spacer()
                    Picker("Appearance", selection: $appearance) {
                        ForEach(AppAppearance.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .tint(Color.nx.dim)
                }
                .padding(.vertical, 10)
                Divider().overlay(Color.nx.line)
                settingsLink("Task emails & reminders") { path.append(.taskEmails) }
                Divider().overlay(Color.nx.line)
                Button {
                    path.append(.help)
                } label: {
                    HStack {
                        Text("Help Center").font(NXType.bodyRegular).foregroundStyle(Color.nx.ink)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color.nx.chevron)
                    }
                    .padding(.vertical, 14)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                Divider().overlay(Color.nx.line)
                Button {
                    if case .signedIn = auth.state {
                        auth.signOut()
                    } else {
                        // Sample data without signing in: back to the sign-in screen.
                        sampleMode = false
                    }
                } label: {
                    VStack(spacing: 4) {
                        Text(signedIn ? "Sign out" : "Sign in")
                            .font(NXType.body)
                            .foregroundStyle(signedIn ? Color.nx.red : Color.nx.brand)
                        Text(accountLine)
                            .font(NXType.caption)
                            .foregroundStyle(Color.nx.faint)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(!signedIn && AppFeatures.previewMode)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 4)
            .background(Color.nx.card, in: RoundedRectangle(cornerRadius: NXRadius.card, style: .continuous))
        }
    }
}

#Preview {
    let services = AppServices.sample()
    MoreView()
        .environment(MicrosoftAuth())
        .environment(services)
        .environment(AppRouter())
        .environment(WorkdayStore(service: services.workday))
}
