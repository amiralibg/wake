import Foundation
import Network

enum Connection {
    /// Returns once the Mac has a connection again, or when the task is cancelled.
    ///
    /// It may say it's online already: the connection just came back, or something
    /// other than the network is in the way (a firewall, a denied permission). Then it
    /// waits `patience` first, so a page that keeps failing isn't reloaded nonstop.
    static func backOnline(patience: Duration) async {
        let monitor = NWPathMonitor()
        let paths = AsyncStream<Bool> { stream in
            monitor.pathUpdateHandler = { stream.yield($0.status == .satisfied) }
            stream.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: .global(qos: .utility))
        }
        var wasOffline = false
        for await isOnline in paths {
            guard isOnline else { wasOffline = true; continue }
            // The network says it's up a little before names resolve.
            try? await Task.sleep(for: wasOffline ? .seconds(1) : patience)
            return
        }
    }
}
