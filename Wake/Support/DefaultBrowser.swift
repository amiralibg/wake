import AppKit

/// Whether links in other apps open in Wake, and asking macOS to make it so.
@MainActor
enum DefaultBrowser {
    static var isWake: Bool {
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!) else { return false }
        return Bundle(url: app)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    /// The app that opens links now.
    static var currentName: String? {
        NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!)
            .map { FileManager.default.displayName(atPath: $0.path).replacing(".app", with: "") }
    }

    /// macOS asks you to confirm; declining throws, which needs no message of ours.
    static func makeWake() async {
        for scheme in ["http", "https"] {
            try? await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: scheme)
        }
    }
}
