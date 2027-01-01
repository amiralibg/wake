import Foundation

/// The zoom you chose for a site, kept like other browsers do.
@MainActor
enum SiteZoom {
    private static let key = "browsing.siteZoom"
    private static var levels = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]

    /// The host, with its port: two local servers are two sites.
    static func site(of url: URL?) -> String? {
        guard let url, url.host() != nil else { return nil }
        return PageFailure.place(url).lowercased()
    }

    static func zoom(for url: URL?) -> CGFloat {
        site(of: url).flatMap { levels[$0] }.map { CGFloat($0) } ?? 1
    }

    static func remember(_ zoom: CGFloat, for site: String) {
        levels[site] = abs(zoom - 1) < 0.001 ? nil : Double(zoom)
        UserDefaults.standard.set(levels, forKey: key)
    }
}
