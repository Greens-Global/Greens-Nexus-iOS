import SwiftUI

/// The five tabs, in order (Design/README.md: Home · Workday · Tasks ·
/// Tickets · More). Team and Help Center are pushed from More, not tabs.
enum AppModule: String, CaseIterable, Identifiable {
    case home
    case workday
    case tasks
    case tickets
    case more

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: "Home"
        case .workday: "Workday"
        case .tasks: "Tasks"
        case .tickets: "Tickets"
        case .more: "Apps"
        }
    }

    var systemImage: String {
        switch self {
        case .home: "house"
        case .workday: "clock"
        case .tasks: "checkmark.square"
        case .tickets: "ticket"
        case .more: "square.grid.2x2"
        }
    }

    /// The canvas's tab icon (Assets.xcassets, from Design/Source <nav> SVGs).
    var icon: String { "tab.\(rawValue)" }
    /// Filled (Home, More) or heavier-stroke variant for the selected tab.
    var iconSelected: String { "tab.\(rawValue).fill" }

    /// Module icon fill (DesignTokens "Module icon fills").
    var tint: Color {
        switch self {
        case .home: Color.nx.brand
        case .workday: Color.nx.modWorkday
        case .tasks: Color.nx.modTasks
        case .tickets: Color.nx.modTickets
        case .more: Color.nx.dim
        }
    }
}
