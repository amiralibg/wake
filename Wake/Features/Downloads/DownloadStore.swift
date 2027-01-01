import AppKit
import Observation
import WebKit

/// Every download of every window, newest first. Finished ones are remembered
/// between launches, as a list: the files themselves are yours to move or delete.
@MainActor
@Observable
final class DownloadStore {
    static let shared = DownloadStore()

    private(set) var items: [DownloadItem] = []
    /// Something ended since the list was last looked at: the toolbar keeps its button.
    private(set) var hasNews = false
    var asksWhereToSave: Bool { didSet { UserDefaults.standard.set(asksWhereToSave, forKey: "downloads.ask") } }

    struct Saved: Codable {
        let name: String
        let file: URL
        let source: URL?
        let date: Date
        let size: Int64
    }

    private static let savedKey = "downloads.finished"
    private static let maxSaved = 40

    private init() {
        asksWhereToSave = UserDefaults.standard.bool(forKey: "downloads.ask")
        if let data = UserDefaults.standard.data(forKey: Self.savedKey), let saved = try? JSONDecoder().decode([Saved].self, from: data) {
            items = saved.map(DownloadItem.init(saved:))
        }
        // Half files from a launch that ended mid-download; they can't be resumed.
        for path in Self.partials where path.hasSuffix(Self.partialSuffix) { try? FileManager.default.removeItem(atPath: path) }
        Self.partials = []
    }

    static let partialSuffix = ".wakedownload"

    /// The half files being written now, kept on disk so the next launch can clear them.
    private static var partials: [String] {
        get { UserDefaults.standard.stringArray(forKey: "downloads.partials") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "downloads.partials") }
    }

    func partialChanged(from old: URL?, to new: URL?) {
        guard old != new else { return }
        Self.partials = Self.partials.filter { $0 != old?.path } + [new?.path].compactMap(\.self)
        release(old)
    }

    var running: [DownloadItem] { items.filter(\.isRunning) }

    /// Progress over everything running, or nil while any size isn't known.
    var fraction: Double? {
        let running = running
        guard !running.isEmpty, running.allSatisfy({ $0.total > 0 }) else { return nil }
        return Double(running.reduce(0) { $0 + $1.received }) / Double(running.reduce(0) { $0 + $1.total })
    }

    func begin(_ download: WKDownload, from window: NSWindow?) {
        let item = DownloadItem(download, from: window)
        item.onEnd = { [weak self] in self?.ended($0) }
        item.onAbandon = { [weak self] item in
            self?.release(item.file)
            self?.items.removeAll { $0 === item }
        }
        items.insert(item, at: 0)
        (BrowserModel.model(for: window) ?? BrowserModel.active)?.glanceAtToolbar()
    }

    func retry(_ item: DownloadItem) {
        item.retry(in: retryView, window: NSApp.keyWindow)
    }

    /// Downloads need a web view to start from; this one never shows a page.
    @ObservationIgnored private lazy var retryView = WKWebView(frame: .zero, configuration: .wake())

    private func ended(_ item: DownloadItem) {
        release(item.file)
        if item.state != .cancelled { hasNews = true }
        // The same file again, after the first was moved or deleted: one row is enough.
        if item.state == .finished { items.removeAll { $0 !== item && $0.state == .finished && $0.file == item.file } }
        save()
        if item.state == .finished { (BrowserModel.active)?.glanceAtToolbar() }
    }

    func markSeen() { hasNews = false }

    func remove(_ item: DownloadItem) {
        item.discard()
        release(item.file)
        items.removeAll { $0 === item }
        save()
    }

    /// Empties the list. The files stay.
    func clear() {
        items.filter { !$0.isRunning }.forEach { $0.discard() }
        items.removeAll { !$0.isRunning }
        hasNews = false
        save()
    }

    func showFolder() { NSWorkspace.shared.open(Self.folder) }

    private func save() {
        let saved = items.filter { $0.state == .finished }.prefix(Self.maxSaved).compactMap { item in
            item.file.map { Saved(name: item.name, file: $0, source: item.source, date: item.startedAt, size: item.received) }
        }
        UserDefaults.standard.set(try? JSONEncoder().encode(Array(saved)), forKey: Self.savedKey)
    }

    // MARK: Files

    /// Your Downloads folder. In the sandbox it's reached through a link in Wake's
    /// container, which the downloads entitlement makes writable.
    static var folder: URL {
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        return folder.resolvingSymlinksInPath()
    }

    /// Names given out to downloads that haven't made their files yet. Several started
    /// together would otherwise all find the same name free.
    @ObservationIgnored private var reserved: Set<String> = []

    func release(_ url: URL?) { if let url { reserved.remove(url.path) } }

    /// "report.pdf", or "report 2.pdf" when that's taken, and keeps it for the caller
    /// until `release(_:)`.
    func reserveURL(for name: String) -> URL {
        let url = freeURL(for: name)
        reserved.insert(url.path)
        return url
    }

    private func freeURL(for name: String) -> URL {
        let folder = Self.folder
        func isFree(_ url: URL) -> Bool { !reserved.contains(url.path) && !FileManager.default.fileExists(atPath: url.path) }
        let wanted = folder.appending(path: name, directoryHint: .notDirectory)
        if isFree(wanted) { return wanted }
        let base = wanted.deletingPathExtension().lastPathComponent
        let suffix = wanted.pathExtension.isEmpty ? "" : "." + wanted.pathExtension
        for number in 2...999 {
            let next = folder.appending(path: "\(base) \(number)\(suffix)", directoryHint: .notDirectory)
            if isFree(next) { return next }
        }
        return folder.appending(path: "\(base) \(UUID().uuidString)\(suffix)", directoryHint: .notDirectory)
    }

    /// The name comes from the site: no folders, no hidden files, not endless.
    static func safeName(_ suggested: String) -> String {
        var name = suggested.components(separatedBy: CharacterSet(charactersIn: "/:\0").union(.newlines).union(.controlCharacters)).joined(separator: "-")
        while name.hasPrefix(".") { name.removeFirst() }
        name = name.trimmingCharacters(in: .whitespaces)
        if name.utf8.count > 200 {
            let type = (name as NSString).pathExtension
            name = String(name.prefix(80)) + (type.isEmpty || type.count > 10 ? "" : "." + type)
        }
        return name.isEmpty ? "Download" : name
    }
}
