import Foundation
import Observation

/// One site's minimum column width.
struct SiteWidthRule: Codable, Identifiable, Hashable {
    var id = UUID()
    /// `github.com/*`: host and path, with `*` for anything.
    var pattern: String
    var minWidth: Double
}

/// Matching an address against a rule. Mirrored by `desktop/ui/src/model/site-pattern.ts`.
enum SitePattern {
    /// Pre-normalized, pre-split pattern for fast matching without per-call allocations.
    struct Compiled: Sendable {
        let normalized: String
        let specificity: Int
        private let parts: [String]

        init(_ pattern: String) {
            let norm = SitePattern.normalized(pattern)
            normalized = norm
            specificity = norm.count { $0 != "*" }
            parts = norm.split(separator: "*", omittingEmptySubsequences: false).map(String.init)
        }

        func matches(subject: String) -> Bool {
            guard parts.count > 1 else { return normalized == subject }
            guard subject.hasPrefix(parts[0]) else { return false }
            var rest = subject.dropFirst(parts[0].count)
            for i in 1..<(parts.count - 1) {
                let part = parts[i]
                if part.isEmpty { continue }
                guard let range = rest.range(of: part) else { return false }
                rest = rest[range.upperBound...]
            }
            return rest.hasSuffix(parts[parts.count - 1])
        }
    }

    /// Scheme and a leading `www.` don't count; a pattern with no path covers the whole site.
    static func matches(_ pattern: String, url: URL) -> Bool {
        guard let subject = subject(of: url) else { return false }
        return glob(normalized(pattern), subject)
    }

    /// `https://www.GitHub.com` and `github.com` are the same rule: `github.com/*`.
    static func normalized(_ pattern: String) -> String {
        var text = pattern.trimmingCharacters(in: .whitespaces)
        if let scheme = text.range(of: "://") { text = String(text[scheme.upperBound...]) }
        let slash = text.firstIndex(of: "/") ?? text.endIndex
        var host = text[..<slash].lowercased()
        if host.hasPrefix("www.") { host.removeFirst(4) }
        let path = String(text[slash...])
        return host + (path.isEmpty || path == "/" ? "/*" : path)
    }

    /// How specific a pattern is: the longest match wins when several apply.
    static func specificity(_ pattern: String) -> Int {
        normalized(pattern).count { $0 != "*" }
    }

    static func subject(of url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var host = url.host()?.lowercased() else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        if let port = url.port { host += ":\(port)" }
        let path = url.path(percentEncoded: true)
        return host + (path.isEmpty ? "/" : path)
    }

    /// `*` matches any run of characters, slashes included.
    private static func glob(_ pattern: String, _ text: String) -> Bool {
        let parts = pattern.split(separator: "*", omittingEmptySubsequences: false)
        guard parts.count > 1 else { return pattern == text }
        guard text.hasPrefix(parts[0]) else { return false }
        var rest = text.dropFirst(parts[0].count)
        for i in 1..<(parts.count - 1) {
            let part = parts[i]
            if part.isEmpty { continue }
            guard let range = rest.range(of: part) else { return false }
            rest = rest[range.upperBound...]
        }
        return rest.hasSuffix(parts[parts.count - 1])
    }
}

/// Minimum column widths by address pattern. Shared, because every trail reads them.
@MainActor
@Observable
final class SiteWidthRules {
    static let shared = SiteWidthRules()

    var rules: [SiteWidthRule] {
        didSet {
            rebuildCompiled()
            save()
        }
    }

    @ObservationIgnored private let defaultsKey = "browsing.siteWidths"
    /// Compiled rules sorted by descending specificity so the first match wins.
    @ObservationIgnored private var compiled: [(pattern: SitePattern.Compiled, minWidth: CGFloat)] = []

    private init() {
        let data = UserDefaults.standard.data(forKey: defaultsKey)
        rules = data.flatMap { try? JSONDecoder().decode([SiteWidthRule].self, from: $0) } ?? []
        rebuildCompiled()
    }

    private func rebuildCompiled() {
        compiled = rules
            .filter { $0.minWidth > 0 && !$0.pattern.isEmpty }
            .map { (SitePattern.Compiled($0.pattern), CGFloat($0.minWidth)) }
            .sorted { $0.pattern.specificity > $1.pattern.specificity }
    }

    /// Only web addresses have a site to remember.
    nonisolated static func canHaveRule(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "") && url.host() != nil
    }

    func minimumWidth(for url: URL) -> CGFloat? {
        // Touch `rules` so SwiftUI views observing SiteWidthRules re-evaluate when edited.
        guard !rules.isEmpty, let subject = SitePattern.subject(of: url) else { return nil }
        for entry in compiled where entry.pattern.matches(subject: subject) {
            return entry.minWidth
        }
        return nil
    }

    /// Whole-site rule for the address, replacing what's there.
    func remember(width: CGFloat, for url: URL) {
        guard Self.canHaveRule(url), let host = url.host() else { return }
        let port = url.port.map { ":\($0)" } ?? ""
        let pattern = SitePattern.normalized(host + port)
        rules.removeAll { SitePattern.normalized($0.pattern) == pattern }
        rules.append(SiteWidthRule(pattern: pattern, minWidth: Double(width.rounded())))
    }

    /// Removes every rule that applies to the address.
    func forget(_ url: URL) {
        rules.removeAll { SitePattern.matches($0.pattern, url: url) }
    }

    func add() {
        rules.append(SiteWidthRule(pattern: "", minWidth: 800))
    }

    func remove(_ rule: SiteWidthRule) {
        rules.removeAll { $0.id == rule.id }
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(rules), forKey: defaultsKey)
    }
}
