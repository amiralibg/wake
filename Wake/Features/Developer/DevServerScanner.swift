import AppKit
import Darwin
import Observation

/// A local dev server found on one of the usual ports.
struct DevServer: Identifiable, Equatable, Sendable {
    enum Framework: String, Sendable {
        case vite = "Vite", next = "Next.js", storybook = "Storybook", angular = "Angular"
        case django = "Django", rails = "Rails", express = "Express", unknown = "Server"

        /// SF Symbol for the capsule.
        var symbol: String {
            switch self {
            case .vite: "bolt.fill"
            case .next: "triangle.fill"
            case .storybook: "book.closed.fill"
            case .angular: "a.circle.fill"
            case .django, .rails: "server.rack"
            case .express, .unknown: "network"
            }
        }
    }

    let port: Int
    var framework: Framework
    var title: String
    var isRunning: Bool

    var id: Int { port }
    var url: URL { URL(string: "http://localhost:\(port)/")! }
}

/// Polls the usual dev-server ports on localhost and identifies what answers from
/// response headers and the start of the HTML. Servers seen this session stay listed
/// (with a grey dot) after they stop, so restarting one doesn't reshuffle the capsule.
@MainActor
@Observable
final class DevServerScanner {
    static let shared = DevServerScanner()

    static let ports: [Int] = Array(3000...3010) + [4200] + Array(5173...5180) + [6006, 8000, 8080]

    private(set) var servers: [DevServer] = []

    @ObservationIgnored private var task: Task<Void, Never>?
    /// When each open port was last HTTP-fingerprinted, so running dev servers aren't
    /// hit with a `GET /` (which can trigger SSR renders) every 5 seconds.
    @ObservationIgnored private var lastInspected: [Int: ContinuousClock.Instant] = [:]
    @ObservationIgnored private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 0.6
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    private static let reinspectInterval: Duration = .seconds(60)

    private init() {}

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            // Let window creation settle before first scan.
            try? await Task.sleep(for: .milliseconds(600))
            while !Task.isCancelled {
                await self?.scan()
                // Every 5 seconds while you're in Wake; in the background a server
                // appearing can wait.
                try? await Task.sleep(for: .seconds(NSApp.isActive ? 5 : 30))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    private func scan() async {
        // Fast non-blocking TCP check on loopback (127.0.0.1 / ::1) takes <1 ms for all
        // ports with zero CFNetwork/mDNS/HTTP overhead on closed ports.
        let ports = Self.ports
        let openPorts = await Task.detached(priority: .utility) {
            Self.openLoopbackPorts(ports)
        }.value

        let now = ContinuousClock.now
        let knownByPort = Dictionary(uniqueKeysWithValues: servers.map { ($0.port, $0) })
        let portsToInspect = openPorts.filter { port in
            guard let existing = knownByPort[port], existing.isRunning,
                  let inspected = lastInspected[port] else { return true }
            return (now - inspected) >= Self.reinspectInterval
        }

        let session = session
        let freshlyInspected: [Int: DevServer]
        if portsToInspect.isEmpty {
            freshlyInspected = [:]
        } else {
            freshlyInspected = await withTaskGroup(of: DevServer?.self) { group in
                for port in portsToInspect {
                    group.addTask { await Self.probe(port: port, session: session) }
                }
                var found: [Int: DevServer] = [:]
                for await server in group { if let server { found[server.port] = server } }
                return found
            }
        }

        var found: [Int: DevServer] = freshlyInspected
        for port in openPorts {
            if freshlyInspected[port] != nil {
                lastInspected[port] = now
            } else if var existing = knownByPort[port], existing.isRunning {
                existing.isRunning = true
                found[port] = existing
            }
        }
        for port in lastInspected.keys where !openPorts.contains(port) {
            lastInspected[port] = nil
        }

        var next = servers.map { server in
            var server = server
            server.isRunning = false
            return found[server.port] ?? server
        }
        for server in found.values where !next.contains(where: { $0.port == server.port }) {
            next.append(server)
        }
        next.sort { $0.port < $1.port }
        if next != servers { servers = next }
    }

    /// Checks all candidate ports concurrently with non-blocking loopback sockets.
    private nonisolated static func openLoopbackPorts(_ ports: [Int]) -> Set<Int> {
        var fds: [(port: Int, fd: Int32)] = []
        fds.reserveCapacity(ports.count * 2)
        var open = Set<Int>()

        func startConnect(port: Int, ipv6: Bool) {
            let fd = Darwin.socket(ipv6 ? AF_INET6 : AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { return }
            let flags = fcntl(fd, F_GETFL, 0)
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
            let result: Int32
            if ipv6 {
                var addr = sockaddr_in6()
                addr.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
                addr.sin6_family = sa_family_t(AF_INET6)
                addr.sin6_port = UInt16(port).bigEndian
                addr.sin6_addr = in6addr_loopback
                result = withUnsafePointer(to: &addr) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
                    }
                }
            } else {
                var addr = sockaddr_in()
                addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                addr.sin_family = sa_family_t(AF_INET)
                addr.sin_port = UInt16(port).bigEndian
                addr.sin_addr = in_addr(s_addr: UInt32(0x7F000001).bigEndian)
                result = withUnsafePointer(to: &addr) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
            if result == 0 {
                open.insert(port)
                Darwin.close(fd)
            } else if errno == EINPROGRESS {
                fds.append((port, fd))
            } else {
                Darwin.close(fd)
            }
        }

        for port in ports {
            startConnect(port: port, ipv6: false)
            if !open.contains(port) { startConnect(port: port, ipv6: true) }
        }

        if !fds.isEmpty {
            var pollFds = fds.map { pollfd(fd: $0.fd, events: Int16(POLLOUT), revents: 0) }
            // Loopback connections resolve in microseconds; 40 ms is plenty.
            let ready = pollFds.withUnsafeMutableBufferPointer { buf in
                Darwin.poll(buf.baseAddress, nfds_t(buf.count), 40)
            }
            if ready > 0 {
                for i in pollFds.indices where (pollFds[i].revents & Int16(POLLOUT)) != 0 {
                    var err: Int32 = 0
                    var len = socklen_t(MemoryLayout<Int32>.size)
                    if getsockopt(pollFds[i].fd, SOL_SOCKET, SO_ERROR, &err, &len) == 0, err == 0 {
                        open.insert(fds[i].port)
                    }
                }
            }
            for item in fds { Darwin.close(item.fd) }
        }
        return open
    }

    private nonisolated static func probe(port: Int, session: URLSession) async -> DevServer? {
        let url = URL(string: "http://localhost:\(port)/")!
        guard let (bytes, response) = try? await session.bytes(from: url),
              let http = response as? HTTPURLResponse else { return nil }
        // Read at most 16 KB so large dev HTML bundles aren't downloaded in full.
        var head = Data()
        head.reserveCapacity(16_384)
        do {
            for try await byte in bytes {
                head.append(byte)
                if head.count >= 16_384 { break }
            }
        } catch {}
        let html = String(decoding: head, as: UTF8.self)
        let framework = identify(http, html: html)
        let title = html.firstMatch(of: #/<title[^>]*>([^<]{1,80})</title>/#).map { String($0.1) } ?? framework.rawValue
        return DevServer(port: port, framework: framework, title: title, isRunning: true)
    }

    private nonisolated static func identify(_ response: HTTPURLResponse, html: String) -> DevServer.Framework {
        let poweredBy = (response.value(forHTTPHeaderField: "X-Powered-By") ?? "").lowercased()
        let server = (response.value(forHTTPHeaderField: "Server") ?? "").lowercased()
        if poweredBy.contains("next") || html.contains("/_next/") || html.contains("__NEXT_DATA__") { return .next }
        if html.contains("/@vite/client") { return .vite }
        if html.lowercased().contains("storybook") { return .storybook }
        if html.contains("ng-version") || html.contains("<app-root") { return .angular }
        if server.contains("wsgiserver") || html.contains("csrfmiddlewaretoken") { return .django }
        if server.contains("puma") || response.value(forHTTPHeaderField: "X-Runtime") != nil { return .rails }
        if poweredBy.contains("express") { return .express }
        return .unknown
    }
}
