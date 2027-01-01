import Foundation
import Observation

/// What you've let sites do: use the camera, microphone or location, and open other
/// apps. Only answers you asked Wake to remember are here; Settings ▸ Privacy lists
/// and removes them.
@MainActor
@Observable
final class SitePermissions {
    static let shared = SitePermissions()

    enum Kind: Hashable, Codable {
        case camera, microphone, location
        /// Opening links with this scheme in the app that handles them.
        case app(scheme: String)

        var label: String {
            switch self {
            case .camera: "Camera"
            case .microphone: "Microphone"
            case .location: "Location"
            case .app(let scheme): "Open \(scheme): links"
            }
        }
    }

    struct Rule: Codable, Identifiable, Hashable {
        let site: String
        let kind: Kind
        var isAllowed: Bool
        var id: String { "\(site)|\(kind.label)" }
    }

    private(set) var rules: [Rule] = [] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(rules), forKey: Self.key) }
    }

    private static let key = "privacy.sitePermissions"

    private init() {
        guard let data = UserDefaults.standard.data(forKey: Self.key) else { return }
        rules = (try? JSONDecoder().decode([Rule].self, from: data)) ?? []
    }

    /// The remembered answer, or nil to ask.
    func answer(for kind: Kind, on site: String) -> Bool? {
        rules.first { $0.site == site && $0.kind == kind }?.isAllowed
    }

    func remember(_ isAllowed: Bool, for kind: Kind, on site: String) {
        rules.removeAll { $0.site == site && $0.kind == kind }
        rules.append(Rule(site: site, kind: kind, isAllowed: isAllowed))
        rules.sort { ($0.site, $0.kind.label) < ($1.site, $1.kind.label) }
    }

    func forget(_ rule: Rule) {
        rules.removeAll { $0.id == rule.id }
    }
}
