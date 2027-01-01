import Foundation

/// Why a page couldn't load, in words that say what to do about it.
struct PageFailure: Equatable {
    enum Kind: Equatable {
        case other
        /// Tried again by itself once the Mac is back online.
        case offline
        /// The site's certificate can't be trusted: "Continue Anyway" is offered.
        case certificate(host: String)
    }

    var kind: Kind = .other
    var symbol = "exclamationmark.triangle"
    let title: String
    let detail: String

    init(kind: Kind = .other, symbol: String = "exclamationmark.triangle", title: String, detail: String) {
        self.kind = kind
        self.symbol = symbol
        self.title = title
        self.detail = detail
    }

    init(_ error: NSError, url: URL?) {
        let host = url.map(Self.place) ?? "the site"
        switch (error.domain, error.code) {
        case (NSURLErrorDomain, NSURLErrorNotConnectedToInternet) where Self.isOnLocalNetwork(url):
            // What macOS answers when Wake may not use the local network.
            self.init(symbol: "network.slash", title: "Can't reach \(host) on your network",
                      detail: "If you're connected, allow Wake in System Settings ▸ Privacy & Security ▸ Local Network.")
        case (NSURLErrorDomain, NSURLErrorNotConnectedToInternet), (NSURLErrorDomain, NSURLErrorDataNotAllowed):
            self.init(kind: .offline, symbol: "wifi.slash", title: "You're offline",
                      detail: "This page loads by itself when the connection is back.")
        case (NSURLErrorDomain, NSURLErrorCannotFindHost), (NSURLErrorDomain, NSURLErrorDNSLookupFailed):
            self.init(symbol: "questionmark.circle", title: "Can't find \(host)",
                      detail: "Check the address for a typo. If it's right, the site or your DNS may be down.")
        case (NSURLErrorDomain, NSURLErrorCannotConnectToHost) where BrowserPage.isLocal(url):
            self.init(symbol: "powerplug", title: "Nothing is running at \(host)",
                      detail: "Start the server, then try again.")
        case (NSURLErrorDomain, NSURLErrorCannotConnectToHost):
            self.init(symbol: "powerplug", title: "\(host) didn't answer",
                      detail: "The site refused the connection. It may be down, or blocked on this network.")
        case (NSURLErrorDomain, NSURLErrorTimedOut):
            self.init(symbol: "hourglass", title: "\(host) took too long",
                      detail: "The site may be busy, or the connection slow.")
        case (NSURLErrorDomain, NSURLErrorNetworkConnectionLost):
            self.init(symbol: "wifi.exclamationmark", title: "The connection dropped",
                      detail: "It was lost while \(host) was loading.")
        case (NSURLErrorDomain, NSURLErrorHTTPTooManyRedirects):
            self.init(symbol: "arrow.triangle.2.circlepath", title: "\(host) keeps redirecting",
                      detail: "Clearing the site's cookies sometimes helps.")
        case (NSURLErrorDomain, NSURLErrorServerCertificateUntrusted), (NSURLErrorDomain, NSURLErrorServerCertificateHasBadDate),
             (NSURLErrorDomain, NSURLErrorServerCertificateHasUnknownRoot), (NSURLErrorDomain, NSURLErrorServerCertificateNotYetValid):
            // WebKit reports an expired certificate as untrusted too, so this can't say which.
            self.init(kind: url?.host().map { .certificate(host: $0) } ?? .other, symbol: "lock.trianglebadge.exclamationmark",
                      title: "The connection to \(host) isn't private",
                      detail: "Its certificate has expired, is for another site, or isn't from an authority this Mac trusts. Someone could be reading what you send, so don't enter passwords here.")
        case (NSURLErrorDomain, NSURLErrorSecureConnectionFailed):
            self.init(symbol: "lock.trianglebadge.exclamationmark", title: "No secure connection to \(host)",
                      detail: "The site's security settings don't work with this Mac, or something on the network is in the way.")
        default:
            self.init(title: "This page couldn't load", detail: error.localizedDescription)
        }
    }

    private static func isOnLocalNetwork(_ url: URL?) -> Bool {
        guard let host = url?.host() else { return false }
        if host.hasSuffix(".local") || host.hasPrefix("192.168.") || host.hasPrefix("10.") { return true }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        return parts.count == 4 && parts[0] == 172 && (16...31).contains(parts[1])
    }

    /// The host as people read it, with a port when it has one (localhost:3000).
    static func place(_ url: URL) -> String {
        guard let host = url.host() else { return url.lastPathComponent }
        let name = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        return url.port.map { "\(name):\($0)" } ?? name
    }
}
