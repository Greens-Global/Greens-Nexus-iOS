import Foundation

/// Which Nexus this build is, decided by its bundle id so one codebase makes
/// all three apps (set in Config/*.xcconfig and scripts/testflight.sh):
///
/// | App        | Bundle id                  | Server     |
/// |------------|----------------------------|------------|
/// | Nexus      | com.greensglobal.nexus      | production |
/// | Nexus Beta | com.greensglobal.nexus.beta | dev        |
/// | Nexus Dev  | com.greensglobal.nexus.dev  | dev        |
enum AppEnvironment: String {
    case live, beta, dev

    static let current = AppEnvironment(bundleIdentifier: Bundle.main.bundleIdentifier ?? "")

    init(bundleIdentifier: String) {
        if bundleIdentifier.hasSuffix(".beta") {
            self = .beta
        } else if bundleIdentifier.hasSuffix(".dev") {
            self = .dev
        } else {
            self = .live
        }
    }

    var bundleIdentifier: String { Bundle.main.bundleIdentifier ?? "com.greensglobal.nexus" }

    /// Production for the live app only; testing never touches real data.
    var apiBaseURL: URL {
        switch self {
        case .live: URL(string: "https://greens-nexus-api-ejfxdjcbevfxb2ht.westus2-01.azurewebsites.net")!
        case .beta, .dev: URL(string: "https://greens-nexus-api-dev-a6fad4brawevg8de.westus2-01.azurewebsites.net")!
        }
    }

    var isLive: Bool { self == .live }
}
