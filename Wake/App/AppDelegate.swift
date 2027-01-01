import AppKit

/// Makes sure there's always a browser window.
///
/// Limitation: SwiftUI restores windows under a name built from the root view's
/// modifier chain. When that chain changes between builds, or on a first launch,
/// nothing restores and the WindowGroup opens no window. SwiftUI has no pre-macOS 15
/// API for "present a window at launch" (`defaultLaunchBehavior` is 15+), so we
/// trigger the File ▸ New Window command ourselves when no window is up.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppUpdater.shared.start()
            MemoryPressure.start()
            Extensions.start()
            ContentBlocker.shared.start()
            _ = DownloadStore.shared
        }
        #if BENCH
        MainActor.assumeIsolated { Benchmark.startIfRequested() }
        #endif
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            MainActor.assumeIsolated { Self.openWindowIfNeeded() }
        }
        #if DEBUG
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            MainActor.assumeIsolated { DebugLaunch.run() }
        }
        #endif
        // History's one-off upkeep (e.g. giving old visits a searchable address) and the
        // address bar's index start once the first window is up.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            MainActor.assumeIsolated { _ = HistoryStore.shared }
        }
    }

    /// Links from other apps when Wake is the default browser, Finder's Open With, or
    /// a file dropped on the Dock icon. At launch there may be
    /// no window yet, so this waits for one (and asks for one if none comes).
    func application(_ application: NSApplication, open urls: [URL]) {
        let urls = urls.filter { $0.isFileURL || ["http", "https"].contains($0.scheme?.lowercased()) }
        guard !urls.isEmpty else { return }
        Task { @MainActor in
            for attempt in 0..<50 {
                if let browser = BrowserModel.active {
                    browser.openFromOutside(urls)
                    NSApp.activate(ignoringOtherApps: true)
                    return
                }
                if attempt == 8 { Self.openWindowIfNeeded() }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    /// Quitting stops downloads, so it asks while any are running.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let running = DownloadStore.shared.running
        guard !running.isEmpty else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = running.count == 1 ? "“\(running[0].name)” is still downloading" : "\(running.count) files are still downloading"
        alert.informativeText = "Quitting stops \(running.count == 1 ? "it" : "them")."
        alert.addButton(withTitle: "Keep Downloading")
        alert.addButton(withTitle: "Quit Anyway")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { Self.openWindowIfNeeded() }
        return true
    }

    @MainActor
    private static func openWindowIfNeeded() {
        guard !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) else { return }
        let fileMenu = NSApp.mainMenu?.items.first { $0.submenu?.items.contains { $0.keyEquivalent == "n" } == true }?.submenu
        guard let newWindow = fileMenu?.items.first(where: { $0.keyEquivalent == "n" && $0.keyEquivalentModifierMask == .command }),
              let action = newWindow.action else { return }
        NSApp.sendAction(action, to: newWindow.target, from: newWindow)
    }
}
