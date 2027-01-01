import AppKit
import Observation
import WebKit

/// One download, running or finished.
@MainActor
@Observable
final class DownloadItem: NSObject, Identifiable {
    enum State: Equatable {
        case running
        case finished
        case cancelled
        case failed(String)
    }

    let id: UUID
    let startedAt: Date
    /// Where it came from, for trying again. Empty for files a page made itself (blob:).
    let source: URL?
    private(set) var name: String
    private(set) var state: State
    private(set) var received: Int64 = 0
    /// 0 while the server hasn't said.
    private(set) var total: Int64 = 0
    /// Bytes a second over the last few seconds; 0 until there's enough to tell.
    private(set) var speed: Double = 0
    /// The finished file, or where it will be.
    private(set) var file: URL?

    /// The state changed for good: finished, failed or cancelled.
    @ObservationIgnored var onEnd: (DownloadItem) -> Void = { _ in }
    /// Cancelled in the save panel: it never was a download.
    @ObservationIgnored var onAbandon: (DownloadItem) -> Void = { _ in }

    @ObservationIgnored private var download: WKDownload?
    @ObservationIgnored private weak var window: NSWindow?
    /// What's written to until the download is whole, so a half file never looks done.
    @ObservationIgnored private var partial: URL? {
        didSet { DownloadStore.shared.partialChanged(from: oldValue, to: partial) }
    }
    /// The file is whole and being put in its place.
    @ObservationIgnored private var isMoving = false
    @ObservationIgnored private var isDiscarded = false
    /// Why it isn't where you asked: it's in Downloads instead.
    private(set) var movedElsewhere: String?
    /// You chose the name and place, and agreed to replace what was there.
    @ObservationIgnored private var replacesFile = false
    @ObservationIgnored private var isChosenPlace = false
    @ObservationIgnored private(set) var resumeData: Data?
    @ObservationIgnored private var samples: [(at: ContinuousClock.Instant, bytes: Int64)] = []
    @ObservationIgnored private var ticker: Task<Void, Never>?

    init(_ download: WKDownload, from window: NSWindow?, name: String? = nil) {
        id = UUID()
        startedAt = .now
        let url = download.originalRequest?.url
        source = url?.scheme?.hasPrefix("http") == true ? url : nil
        self.name = name ?? url?.lastPathComponent ?? "Download"
        state = .running
        super.init()
        attach(download, from: window)
    }

    /// A finished download from an earlier launch.
    init(saved: DownloadStore.Saved) {
        id = UUID()
        startedAt = saved.date
        source = saved.source
        name = saved.name
        state = .finished
        file = saved.file
        received = saved.size
        total = saved.size
    }

    private func attach(_ download: WKDownload, from window: NSWindow?) {
        self.download = download
        self.window = window
        download.delegate = self
        samples = []
        ticker = Task { [weak self] in
            // Polled, not observed: WebKit reports every chunk, hundreds a second on a
            // fast connection, and each would redraw the ring.
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, self.isRunning else { return }
                self.readProgress()
            }
        }
    }

    private func readProgress() {
        guard let progress = download?.progress else { return }
        let now = progress.completedUnitCount
        if now != received { received = now }
        // WebKit reports in bursts with quiet gaps between, so the speed is what
        // arrived over several seconds, by the clock: a sleeping app's timers run late.
        let clock = ContinuousClock.now
        samples.append((clock, now))
        samples.removeAll { clock - $0.at > .seconds(8) }
        if let first = samples.first, clock - first.at > .seconds(2) {
            speed = Double(now - first.bytes) / ((clock - first.at) / .seconds(1))
        }
        if progress.totalUnitCount != total { total = max(0, progress.totalUnitCount) }
    }

    var isRunning: Bool { state == .running }

    /// 0…1, or nil while the size isn't known.
    var fraction: Double? { total > 0 ? min(1, Double(received) / Double(total)) : nil }

    /// Finished, but since moved or thrown away.
    var isMissing: Bool {
        guard state == .finished, let file else { return false }
        return !FileManager.default.fileExists(atPath: file.path)
    }

    /// Files a page made itself can't be fetched again.
    var canRetry: Bool {
        switch state {
        case .failed, .cancelled: source != nil || resumeData != nil
        default: false
        }
    }

    func cancel() {
        // Whole already, and on its way to its place.
        guard isRunning, !isMoving else { return }
        state = .cancelled
        ticker?.cancel()
        // Holds on to itself until WebKit answers: off the list, nobody else does, and
        // the half file would stay.
        download?.cancel { data in
            self.resumeData = self.isDiscarded ? nil : data
            if self.resumeData == nil { self.removePartial() }
            self.onEnd(self)
        }
    }

    /// Goes on from where it stopped when the server allows that, or starts over.
    func retry(in webView: WKWebView, window: NSWindow?) {
        guard canRetry else { return }
        let data = resumeData
        resumeData = nil
        speed = 0
        state = .running
        let take: @MainActor (WKDownload) -> Void = { [weak self] in self?.attach($0, from: window) }
        if let data {
            webView.resumeDownload(fromResumeData: data, completionHandler: take)
        } else if let source {
            received = 0
            removePartial()
            webView.startDownload(using: URLRequest(url: source), completionHandler: take)
        }
    }

    func open() {
        if let file, state == .finished, !isMissing { NSWorkspace.shared.open(file) }
    }

    func showInFinder() {
        if let file, !isMissing { NSWorkspace.shared.activateFileViewerSelecting([file]) }
    }

    fileprivate func end(_ state: State) {
        ticker?.cancel()
        readProgress()
        self.state = state
        download = nil
        DownloadStore.shared.release(file)
        onEnd(self)
    }

    private func removePartial() {
        if let partial { try? FileManager.default.removeItem(at: partial) }
        partial = nil
    }

    /// Taken off the list: a half file kept for resuming has no use any more.
    func discard() {
        isDiscarded = true
        // Still running: the file goes once WebKit has let go of it, or it could be
        // made again just after.
        if isRunning, !isMoving { return cancel() }
        resumeData = nil
        if !isMoving { removePartial() }
    }
}

extension DownloadItem: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        name = DownloadStore.safeName(suggestedFilename)
        if response.expectedContentLength > 0 { total = response.expectedContentLength }
        if DownloadStore.shared.asksWhereToSave {
            guard let chosen = await chooseDestination() else {
                ticker?.cancel()
                state = .cancelled
                onAbandon(self)
                return nil
            }
            // Into Downloads first, like any other: a file you said to replace stays until
            // the new one is whole, and macOS marks files from a container's temporary
            // folder so that programs among them can't run.
            name = chosen.lastPathComponent
            file = chosen
            // Only what was there when you agreed. Another download may take the same place
            // meanwhile, and nobody agreed to replacing that one.
            replacesFile = FileManager.default.fileExists(atPath: chosen.path)
            isChosenPlace = true
        } else {
            isChosenPlace = false
            replacesFile = false
            file = DownloadStore.shared.reserveURL(for: name)
        }
        partial = DownloadStore.shared.reserveURL(for: name + DownloadStore.partialSuffix)
        return partial
    }

    private func chooseDestination() async -> URL? {
        #if DEBUG
        // The panel belongs to the system, so a test can't press its buttons.
        if let path = UserDefaults.standard.string(forKey: "WakeDebugSaveTo") { return URL(filePath: path) }
        #endif
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.directoryURL = DownloadStore.folder
        let response = if let window { await panel.beginSheetModal(for: window) } else { await panel.begin() }
        return response == .OK ? panel.url : nil
    }

    func download(_ download: WKDownload, respondTo challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let methods = [NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest, NSURLAuthenticationMethodNTLM]
        guard methods.contains(challenge.protectionSpace.authenticationMethod) else { return (.performDefaultHandling, nil) }
        guard let window else { return (challenge.previousFailureCount == 0 ? .performDefaultHandling : .rejectProtectionSpace, nil) }
        guard let credential = await PageDialogs.askForSignIn(challenge, in: window) else { return (.rejectProtectionSpace, nil) }
        return (.useCredential, credential)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let written = partial, let file else { return end(.finished) }
        isMoving = true
        let replaces = replacesFile
        // WebKit marks its files so that programs among them can't run; a rename on the
        // same disk turns that into the ordinary "downloaded" mark, a copy to another
        // disk keeps it. So the file is renamed here first.
        var source = written
        let renamed = DownloadStore.shared.reserveURL(for: UUID().uuidString + DownloadStore.partialSuffix)
        if (try? FileManager.default.moveItem(at: written, to: renamed)) != nil {
            source = renamed
            partial = renamed
        } else {
            DownloadStore.shared.release(renamed)
        }
        Task { [source] in
            // Off the main thread: to another disk, moving is copying.
            var problem = await Task.detached { Self.place(source, at: file, replacing: replaces) }.value
            var target = file
            if problem != nil {
                // Never lose a file that arrived: it stays in Downloads, under a free name.
                target = DownloadStore.shared.reserveURL(for: file.lastPathComponent)
                if Self.place(source, at: target, replacing: false) == nil {
                    if isChosenPlace { movedElsewhere = problem }
                    problem = nil
                } else {
                    target = source
                }
            }
            isMoving = false
            self.file = target
            name = target.lastPathComponent
            self.partial = nil
            end(.finished)
        }
    }

    /// Puts a whole file where it belongs. What was there is only replaced once the new
    /// file is next to it, and never unless you said so. Returns what went wrong.
    private nonisolated static func place(_ partial: URL, at target: URL, replacing: Bool) -> String? {
        let files = FileManager.default
        do {
            guard replacing, files.fileExists(atPath: target.path) else {
                try files.moveItem(at: partial, to: target)
                return nil
            }
            // A folder on the target's own disk, which the sandbox allows for this.
            let folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
            defer { try? files.removeItem(at: folder) }
            let staged = folder.appending(path: target.lastPathComponent)
            try files.copyItem(at: partial, to: staged)
            _ = try files.replaceItemAt(target, withItemAt: staged)
            try? files.removeItem(at: partial)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        // Cancelling reports a failure too.
        guard isRunning else { return }
        self.resumeData = resumeData
        if resumeData == nil { removePartial() }
        end(.failed(error.localizedDescription))
    }
}
