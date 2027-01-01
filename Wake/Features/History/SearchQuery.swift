import Foundation

/// Recognises a search engine's results page and pulls out what was searched for.
/// Matching the results URL (rather than hooking ⌘K) also catches searches typed
/// into the engine's own search box, and works on history imported from other browsers.
enum SearchQuery {
    struct Match: Equatable, Sendable {
        let engine: String
        let query: String
    }

    private struct Pattern: Sendable {
        let engine: String
        let bareHost: String
        let isGoogle: Bool
        let dotSuffix: String
        let path: String
        let parameter: String

        init(engine: String, host: String, path: String, parameter: String) {
            self.engine = engine
            let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            self.bareHost = bare
            self.isGoogle = bare == "google.com"
            self.dotSuffix = "." + bare
            self.path = path
            self.parameter = parameter
        }
    }

    /// Every built-in engine, plus a few other common ones.
    private static let builtIn: [Pattern] = SearchEngine.allCases.compactMap { pattern(engine: $0.name, template: $0.template) } + [
        Pattern(engine: "DuckDuckGo", host: "html.duckduckgo.com", path: "/html", parameter: "q"),
        Pattern(engine: "YouTube", host: "youtube.com", path: "/results", parameter: "search_query"),
        Pattern(engine: "GitHub", host: "github.com", path: "/search", parameter: "q"),
        Pattern(engine: "Wikipedia", host: "wikipedia.org", path: "/w/index.php", parameter: "search"),
        Pattern(engine: "Amazon", host: "amazon.com", path: "/s", parameter: "k"),
        Pattern(engine: "Baidu", host: "baidu.com", path: "/s", parameter: "wd"),
        Pattern(engine: "Yandex", host: "yandex.com", path: "/search", parameter: "text"),
    ]

    static func match(_ url: URL, customTemplate: String? = nil) -> Match? {
        // Fast reject: almost all browsing URLs have no query string or a non-search host/path.
        // Checking host and path before parsing URLComponents and decoding query items avoids
        // heavy work across 14,000+ history entries at startup.
        guard url.query() != nil, let rawHost = url.host() else { return nil }
        let host = rawHost.lowercased()
        let rawPath = url.path(percentEncoded: false)
        let path = rawPath.isEmpty ? "/" : rawPath

        var matched: Pattern?
        if let customTemplate, let custom = pattern(engine: "Custom", template: customTemplate),
           hostMatches(host, custom), path == custom.path {
            matched = custom
        } else {
            for candidate in builtIn where path == candidate.path && hostMatches(host, candidate) {
                matched = candidate
                break
            }
        }
        guard let pattern = matched else { return nil }

        // Percent-encoded items, decoded by hand: results pages encode spaces as "+",
        // which URLComponents' decoded items leave as literal pluses.
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let encoded = components.percentEncodedQueryItems, !encoded.isEmpty
        else { return nil }
        for item in encoded where item.name == pattern.parameter {
            guard let raw = item.value else { continue }
            let decoded = (raw.contains("+") ? raw.replacingOccurrences(of: "+", with: " ") : raw)
            let value = (decoded.removingPercentEncoding ?? decoded).trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { return Match(engine: pattern.engine, query: value) }
        }
        return nil
    }

    private static func pattern(engine: String, template: String) -> Pattern? {
        guard let components = URLComponents(string: template.replacingOccurrences(of: "%s", with: "__wake__")),
              let host = components.host?.lowercased(),
              let parameter = components.queryItems?.first(where: { $0.value == "__wake__" })?.name
        else { return nil }
        return Pattern(engine: engine, host: host, path: components.path.isEmpty ? "/" : components.path, parameter: parameter)
    }

    /// "www.google.com" also matches google.de, google.co.uk and friends; other hosts
    /// match themselves and their subdomains (en.wikipedia.org).
    private static func hostMatches(_ host: String, _ pattern: Pattern) -> Bool {
        if pattern.isGoogle {
            guard host.contains("google.") else { return false }
            let parts = host.split(separator: ".")
            return parts.contains("google") && (parts.first == "google" || parts.first == "www")
        }
        return host == pattern.bareHost || host.hasSuffix(pattern.dotSuffix)
    }
}
