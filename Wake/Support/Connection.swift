import Foundation
import Network

enum Connection {
    /// Returns once the Mac has a connection again, or when the task is cancelled.
    static func backOnline() async {
        let monitor = NWPathMonitor()
        let paths = AsyncStream<Bool> { stream in
            monitor.pathUpdateHandler = { stream.yield($0.status == .satisfied) }
            stream.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: .global(qos: .utility))
        }
        for await isOnline in paths where isOnline {
            // The network says it's up a little before names resolve.
            try? await Task.sleep(for: .seconds(1))
            return
        }
    }
}
