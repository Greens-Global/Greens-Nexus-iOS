import SwiftUI

/// Cross-module navigation, the app's version of the web's `nexus:navigate`
/// event: a screen in one tab asks for a screen in another (Help Center's
/// "Request time off" opens Workday > Time off). The target module picks up
/// its pending destination when it appears.
@Observable
final class AppRouter {
    var selectedModule: AppModule = .home {
        didSet {
            // The preview hides some modules; anything asking for one stays put.
            if !AppFeatures.isVisible(selectedModule) { selectedModule = oldValue }
        }
    }

    /// Set by the tab bar's Create button; the module it names opens its
    /// create sheet and clears it.
    var createRequest: AppModule?

    /// Detail screens on show; the module capsule hides while any is up
    /// (Outlook keeps it to the lists). A count, since the next screen
    /// appears before the last one disappears.
    var detailScreens = 0

    /// Set by `open(_:)`; the destination module reads and clears it.
    var pendingWorkday: WorkdayDestination?
    var pendingTasks: TasksDestination?
    var pendingTickets: TicketsDestination?
    /// Team and Help Center live under More; More pushes them when these are set.
    var pendingTeam: TeamDestination?
    var pendingHelp: HelpDestination?

    func open(_ destination: WorkdayDestination) {
        guard AppFeatures.isVisible(.workday) else { return }
        pendingWorkday = destination
        selectedModule = .workday
    }

    func open(_ destination: TasksDestination) {
        guard AppFeatures.isVisible(.tasks) else { return }
        pendingTasks = destination
        selectedModule = .tasks
    }

    func open(_ destination: TicketsDestination) {
        guard AppFeatures.isVisible(.tickets) else { return }
        pendingTickets = destination
        selectedModule = .tickets
    }

    func open(_ destination: TeamDestination) {
        guard AppFeatures.isVisible(.more) else { return }
        pendingTeam = destination
        selectedModule = .more
    }

    func open(_ destination: HelpDestination) {
        guard AppFeatures.isVisible(.more) else { return }
        pendingHelp = destination
        selectedModule = .more
    }
}

enum WorkdayDestination: Hashable {
    case overview
    case timeOff
    case newTimeOff
    case timesheet
    case shifts
}

enum TasksDestination: Hashable {
    case home
    case mine
    case task(String)
}

enum TeamDestination: Hashable {
    case shifts
    case requests
    case directory
}

enum TicketsDestination: Hashable {
    case queue(String)
    case ticket(String)
    /// Open the create sheet, optionally pre-filled.
    case create(subject: String = "", description: String = "", type: String = "")
}

enum HelpDestination: Hashable {
    case home
    case myTickets
}
