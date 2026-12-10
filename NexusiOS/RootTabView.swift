import SwiftUI

/// The app shell, Outlook-style: the system tab bar (real Liquid Glass with
/// its own lens) holding three tabs, a round green Action button beside it on
/// every screen, and above that a two-button capsule with the actions of the
/// module on screen. TabView's own bar is hidden, since it always spans the
/// screen; `NativeTabBar` draws the same UIKit bar at a narrower width.
struct RootTabView: View {
    @State private var services: AppServices
    @State private var router: AppRouter
    @State private var workday: WorkdayStore
    @State private var tasks: TasksStore
    @State private var tickets: TicketsStore
    /// Height of everything floating at the bottom, for content clearance.
    @State private var chromeHeight: CGFloat = 0
    @State private var showingAction = false
    @State private var keyboardUp = false
    @Environment(\.scenePhase) private var scenePhase
    /// Gap between UITabBar's frame and the glass capsule it draws.
    private static let barMargin: CGFloat = 21

    /// `services` is live once signed in, sample data otherwise.
    init(start: AppModule = .home, services: AppServices = .sample()) {
        let router = AppRouter()
        router.selectedModule = start
        _router = State(initialValue: router)
        _services = State(initialValue: services)
        _workday = State(initialValue: WorkdayStore(service: services.workday))
        _tasks = State(initialValue: TasksStore(service: services.tasks))
        _tickets = State(initialValue: TicketsStore(service: services.tickets))
    }

    private var capsuleActions: [ModuleAction] {
        // Lists only: not over a detail screen or a keyboard.
        guard router.detailScreens == 0, !keyboardUp else { return [] }
        return router.selectedModule.capsuleActions(router: router, tickets: tickets)
    }

    var body: some View {
        TabView(selection: $router.selectedModule) {
            ForEach(AppFeatures.visibleModules) { module in
                Tab(value: module) {
                    tabContent(module)
                        // Room for the bar drawn over the content below.
                        .toolbarVisibility(.hidden, for: .tabBar)
                } label: {
                    Label(module.title, image: router.selectedModule == module ? module.iconSelected : module.icon)
                }
            }
        }
        .tint(Color.nx.brand)
        .overlay(alignment: .bottom) {
            // UITabBar draws its glass capsule ~21pt inside its own frame, so
            // the Action button pulls into that margin and lines up with the
            // capsule's top; its trailing gap then matches the bar's leading one.
            VStack(alignment: .trailing, spacing: 10) {
                if !capsuleActions.isEmpty {
                    ModuleActionCapsule(actions: capsuleActions)
                        .id(router.selectedModule)
                        .padding(.trailing, Self.barMargin)
                        .transition(.scale(scale: 0.8, anchor: .bottomTrailing).combined(with: .opacity))
                }
                HStack(alignment: .top, spacing: 10) {
                    NativeTabBar(modules: AppFeatures.barModules, selection: $router.selectedModule)
                        .padding(.trailing, -Self.barMargin)
                    ActionGlassButton(isPresented: $showingAction)
                        .padding(.trailing, Self.barMargin)
                }
            }
            .animation(.smooth(duration: 0.3), value: router.selectedModule)
            .animation(.smooth(duration: 0.25), value: capsuleActions.isEmpty)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { chromeHeight = $0 }
            .background { TabBarClearance(height: chromeHeight).allowsHitTesting(false) }
            // Down into the home-indicator area, where the system bar sits.
            .ignoresSafeArea(.container, edges: .bottom)
        }
        .task {
            for await _ in NotificationCenter.default.notifications(named: UIResponder.keyboardWillShowNotification) {
                keyboardUp = true
            }
        }
        .task {
            for await _ in NotificationCenter.default.notifications(named: UIResponder.keyboardWillHideNotification) {
                keyboardUp = false
            }
        }
        .sheet(isPresented: $showingAction) {
            ActionSheet(barModules: AppFeatures.barModules)
        }
        .environment(services)
        .environment(router)
        .environment(workday)
        .environment(tasks)
        .environment(tickets)
        // Tasks keep themselves fresh while the app is in front (live data
        // only); leaving the foreground cancels the loop.
        .task(id: scenePhase) {
            if scenePhase == .active { await tasks.pollWhileActive() }
        }
    }

    @ViewBuilder
    private func tabContent(_ module: AppModule) -> some View {
        switch module {
        case .home:
            HomeView()
        case .workday:
            NavigationStack {
                WorkdayModuleView(store: workday).navigationTitle("Workday")
            }
        case .tasks:
            NavigationStack {
                TasksModuleView(store: tasks).navigationTitle("Tasks")
            }
        case .tickets:
            NavigationStack {
                TicketsModuleView(store: tickets).navigationTitle("Tickets")
            }
        case .more:
            MoreView()
        }
    }
}

#Preview {
    RootTabView()
        .environment(MicrosoftAuth())
}

#Preview("Tasks") {
    RootTabView(start: .tasks)
        .environment(MicrosoftAuth())
}
