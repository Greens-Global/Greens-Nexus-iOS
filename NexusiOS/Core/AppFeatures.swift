import Foundation

/// Preview switch for showing a trimmed app (e.g. a team demo).
///
/// While `previewMode` is on, only `previewModules` appear in the tab bar and
/// every link into a hidden module is dropped, so nothing else can be reached.
/// The hidden modules' code is untouched.
///
/// It follows where the app runs: the Simulator (what gets screen-shared in
/// a demo) shows the preview; a real iPhone gets the whole app. Change the
/// line below to `true` / `false` to force one or the other everywhere.
enum AppFeatures {
    #if targetEnvironment(simulator)
    static let previewMode = true
    #else
    static let previewMode = false
    #endif

    /// What the preview shows. Home, Tasks and Tickets for now; add a module to show it.
    static let previewModules: Set<AppModule> = [.home, .tasks, .tickets, .more]

    static func isVisible(_ module: AppModule) -> Bool {
        !previewMode || previewModules.contains(module)
    }

    /// The tabs in order, minus anything the preview hides.
    static var visibleModules: [AppModule] { AppModule.allCases.filter { isVisible($0) } }

    /// The four tabs on the glass bar (the Outlook layout): Home, Tasks,
    /// Tickets and Apps. Everything else opens from Apps, or from the Action
    /// button's Go to list and search.
    static let barCandidates: [AppModule] = [.home, .tasks, .tickets, .more]
    static var barModules: [AppModule] { barCandidates.filter { isVisible($0) } }
}
