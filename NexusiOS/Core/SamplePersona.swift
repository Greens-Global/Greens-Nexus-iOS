import Foundation

/// Who the app pretends to be in sample mode, so each kind of user's screens
/// can be shown before real sign-in exists. Each is a person in the sample
/// data with a different role.
enum SamplePersona: String, CaseIterable, Identifiable {
    /// On the ticket desk: every queue, assigning, internal notes.
    case desk
    /// Works the tickets assigned to them (maintenance, IT in the field), no desk access.
    case fieldTech
    /// Raises tickets and follows them; the plainest view.
    case requester

    var id: String { rawValue }

    var label: String {
        switch self {
        case .desk: "Desk manager"
        case .fieldTech: "Field technician"
        case .requester: "Requester"
        }
    }

    var detail: String {
        switch self {
        case .desk: "Casey Morgan · every queue, assigns and routes tickets"
        case .fieldTech: "Alex Rivera · works the tickets assigned to them"
        case .requester: "Jordan Lee · raises tickets and follows them"
        }
    }

    var symbol: String {
        switch self {
        case .desk: "person.badge.shield.checkmark"
        case .fieldTech: "wrench.and.screwdriver"
        case .requester: "person"
        }
    }

    var email: String {
        switch self {
        case .desk: "me@nexus.app"
        case .fieldTech: "alex.rivera@nexus.app"
        case .requester: "jordan.lee@nexus.app"
        }
    }

    /// Names for sample addresses whose email doesn't read as a name
    /// (`me@nexus.app` would show as "Me" to everyone else).
    static let sampleNames = ["me@nexus.app": "Casey Morgan"]

    private static let key = "nexus.samplePersona"

    /// The last choice, kept across launches.
    static var saved: SamplePersona {
        get { UserDefaults.standard.string(forKey: key).flatMap(SamplePersona.init) ?? .desk }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
}
