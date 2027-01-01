import AppKit
import CryptoKit
import Observation
import WebKit

/// One live page: owns a WKWebView and mirrors its state for SwiftUI.
/// (Named to avoid WebKit's own `WebPage` type on macOS 26.)
@MainActor
@Observable
final class BrowserPage: NSObject, Identifiable {
    let id = UUID()
    /// Replaced by an empty placeholder once the page is closed (see `close()`).
    @ObservationIgnored private(set) var webView: WKWebView
    @ObservationIgnored private(set) var isClosed = false

    private(set) var title = ""
    private(set) var url: URL?
    private(set) var progress: Double = 0
    private(set) var isLoading = false
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var isSecure = false
    private(set) var faviconURL: URL?
    private(set) var failure: PageFailure?
    /// The address that failed. WebKit forgets it, but it's still where you were going.
    private(set) var failedURL: URL?
    /// The address of the link under the pointer.
    private(set) var hoveredLink: URL?
    private(set) var isMuted = false
    /// JavaScript dialogs since this document loaded, and whether you've had enough.
    @ObservationIgnored var dialogCount = 0
    @ObservationIgnored var areDialogsBlocked = false
    @ObservationIgnored private var crashes: [Date] = []
    /// Opened by `window.open()` without an address.
    @ObservationIgnored var wasOpenedBlank = false
    /// A question about opening another app is up: a page can ask one at a time.
    @ObservationIgnored private var isAskingToOpenApp = false
    /// "Don't Allow" answers since this document loaded; after two it isn't asked about.
    @ObservationIgnored var refusals = 0
    /// Automatic reloads after "offline" that failed again, for waiting longer each time.
    @ObservationIgnored private(set) var offlineRetries = 0
    /// The certificate each host last showed.
    @ObservationIgnored private var shownCertificates: [String: Data] = [:]
    /// Reported by the page: audio or video is playing.
    private(set) var isPlayingMedia = false
    /// Reported by the page: a form has input that hasn't been submitted.
    private(set) var hasUnsavedInput = false
    /// Media time, price, CI, content changes and HTTP status, for live chips.
    private(set) var live = LiveState()
    @ObservationIgnored private var pendingHTTPStatus: Int?

    // MARK: Developer mode

    /// Console, network and HMR observed while in developer mode.
    let devtools = DevToolsLog()
    /// Set from DevTools ▸ Tools: the next documents load with their scripts off.
    var isJavaScriptDisabled = false
    @ObservationIgnored private var session: DevToolsSession?
    /// Elements, storage, performance and page overrides for the DevTools column.
    /// Made on first use: most pages are never inspected.
    var inspector: DevToolsSession {
        if let session { return session }
        let made = DevToolsSession(page: self)
        session = made
        return made
    }
    private(set) var isDeveloperMode = false
    /// The thread's choice; `nil` means automatic (on for localhost).
    var developerModeOverride: Bool? {
        didSet { updateDeveloperMode(for: url, applyNow: true) }
    }
    private(set) var isInspectingComponents = false
    /// The Pop Out picker is outlining elements under the pointer.
    private(set) var isPickingPopOut = false
    /// The document is JSON and is shown with the viewer.
    private(set) var isJSONDocument = false
    /// A DevTools column shows this page's log instead of a web page.
    @ObservationIgnored private(set) weak var inspectedPage: BrowserPage?
    let isDevTools: Bool
    /// Not saved with the thread (DevTools and responsive previews).
    @ObservationIgnored var isEphemeral = false
    /// Set on a responsive preview column: the device it lays the page out for.
    var device: DeviceFrame? {
        didSet {
            guard device?.preset.userAgent != oldValue?.preset.userAgent else { return }
            webView.customUserAgent = device?.preset.userAgent
            if oldValue != nil, url != nil { webView.reload() }
        }
    }
    /// Linked to a responsive preview: report scroll position after each load.
    @ObservationIgnored var syncsScroll = false

    /// The component inspector picked something.
    @ObservationIgnored var onInspect: ((ComponentPick) -> Void)?
    /// A linked page reports its scroll position (0…1).
    @ObservationIgnored var onScroll: ((Double) -> Void)?

    /// A moment to take the next loaded document back to (scroll and highlight).
    @ObservationIgnored var pendingRestore: MomentRestore?
    /// Where to scroll once the next document has loaded (a discarded thread coming back).
    @ObservationIgnored var pendingScrollY: Double?
    /// Called once a restore has been applied, e.g. to refresh the moment's baseline.
    @ObservationIgnored var onRestored: ((BrowserPage) -> Void)?

    /// Called after each committed main-frame load finishes.
    @ObservationIgnored var onDidFinish: ((BrowserPage) -> Void)?
    /// You're at a new address and it has had a moment to get its title: one for History.
    @ObservationIgnored var onVisit: ((URL, String) -> Void)?
    @ObservationIgnored private var visitTask: Task<Void, Never>?
    @ObservationIgnored private var visitedPath: String?
    /// Set while a restored column loads its saved page: bringing a thread back isn't
    /// a new visit, so History skips that first load.
    @ObservationIgnored var isRestoring = false
    /// A link was clicked: open it as a new column (`background` = don't focus it).
    @ObservationIgnored var onOpenLink: ((URL, _ background: Bool) -> Void)?
    /// `target=_blank` / `window.open`: return the web view that hosts the popup.
    @ObservationIgnored var onOpenPopup: ((WKWebViewConfiguration) -> WKWebView?)?
    /// The page called `window.close()`.
    @ObservationIgnored var onClose: (() -> Void)?
    /// URL or title changed: time to persist.
    @ObservationIgnored var onStateChange: (() -> Void)?
    /// What was last asked for, before WebKit reports a committed URL.
    private(set) var requestedURL: URL?

    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    /// Restored off-stage column: holds its URL/state without starting a WebContent
    /// process until the column comes on stage.
    @ObservationIgnored private var deferredLoad: (url: URL, state: Any?)?
    /// WebContent process terminated while hidden/offscreen; reload when visible again.
    @ObservationIgnored private var needsReloadWhenVisible = false

    init(configuration: WKWebViewConfiguration = .wake()) {
        webView = BrowserWebView(frame: .zero, configuration: configuration)
        isDevTools = false
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        // Horizontal swipes belong to the trail, so WebKit's back/forward swipe is off.
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsMagnification = true
        webView.isInspectable = true
        observeWebView()
        #if BENCH
        Benchmark.track(self)
        #endif
    }

    /// A DevTools column for `target`. It never loads anything itself.
    init(devToolsFor target: BrowserPage) {
        webView = WKWebView(frame: .zero, configuration: Self.closedConfiguration)
        isDevTools = true
        inspectedPage = target
        super.init()
        isEphemeral = true
    }

    var displayTitle: String {
        if isDevTools { return "DevTools · \(inspectedPage?.host ?? "")" }
        let base = failure == nil && !title.isEmpty ? title : (address?.isFileURL == true ? address?.lastPathComponent : address?.host()) ?? "New page"
        return device.map { "\($0.preset.name) · \(base)" } ?? base
    }

    var host: String {
        let url = address
        if url?.isFileURL == true { return url?.lastPathComponent ?? "" }
        guard let host = url?.host() else { return url?.absoluteString ?? "" }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Where the column is, or was trying to go: what the address bar shows.
    var address: URL? { failedURL ?? url ?? requestedURL }

    func load(_ url: URL) {
        deferredLoad = nil
        needsReloadWhenVisible = false
        clearFailure()
        requestedURL = url
        if url.isFileURL {
            // WebKit refuses `load(_:)` for file URLs ("outside the sandbox"): the web
            // content process needs the read access this call hands it.
            webView.loadFileURL(url, allowingReadAccessTo: LocalFileAccess.readAccessRoot(for: url))
        } else {
            webView.load(URLRequest(url: url))
        }
    }

    /// Defers navigation for a restored off-stage column so restoring a large thread
    /// doesn't spawn dozens of WebContent processes at once. Loads when scrolled on stage.
    func deferLoad(_ url: URL, title: String, state: Any? = nil) {
        clearFailure()
        requestedURL = url
        if !title.isEmpty { self.title = title }
        deferredLoad = (url, state)
        webView.isHidden = true
    }

    /// Starts a deferred navigation if one is waiting.
    @discardableResult
    func loadDeferredIfNeeded() -> Bool {
        guard let pending = deferredLoad else { return false }
        deferredLoad = nil
        if let state = pending.state {
            resume(state, at: pending.url)
        } else {
            load(pending.url)
        }
        return true
    }

    /// Shows `url` as the page's address without loading it: a column waiting for
    /// its extension to load (see `TrailModel.awaitingExtension`).
    func hold(_ url: URL) {
        requestedURL = url
    }

    /// A page that can't load at all, e.g. one from an extension that was removed.
    func showFailure(_ message: String) {
        failure = PageFailure(title: "This page couldn't load", detail: message)
    }

    private func clearFailure() {
        failure = nil
        failedURL = nil
    }

    func reload() {
        needsReloadWhenVisible = false
        if loadDeferredIfNeeded() { return }
        // After a failed load there's no document for WebKit to reload, or it's the
        // one from before.
        if failure != nil, let target = failedURL ?? requestedURL {
            load(target)
        } else {
            webView.reload()
        }
    }

    /// Whether there's a document under the failure to go back to.
    var canDismissFailure: Bool { webView.backForwardList.currentItem != nil }

    func dismissFailure() { clearFailure() }

    /// "Continue Anyway": trusts this very certificate for the host until Wake quits.
    /// Another one (on another network, say) is a new question.
    func trustCertificate(of host: String) {
        if let shown = shownCertificates[host] { Self.trustedCertificates[host, default: []].insert(shown) }
        reload()
    }

    /// The page's certificate was accepted by you, not by macOS.
    var usesTrustedCertificate: Bool {
        url?.scheme == "https" && (url?.host()).map { Self.trustedCertificates[$0] != nil } ?? false
    }

    /// Several for one host: local servers on different ports each have their own.
    private static var trustedCertificates: [String: Set<Data>] = [:]

    private static func fingerprint(of trust: SecTrust) -> Data? {
        (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first.map { Data(SHA256.hash(data: SecCertificateCopyData($0) as Data)) }
    }

    /// The Mac is online again, or may be: try the page.
    func retryAfterOffline() {
        offlineRetries += 1
        reload()
    }

    /// Back and forward history and scroll position, to hand to `resume(_:at:)`.
    /// nil where it can't be used again: local files need read access granted anew.
    var interactionState: Any? {
        if let pending = deferredLoad { return pending.state }
        guard let url, url.scheme?.hasPrefix("http") == true else { return nil }
        return webView.interactionState
    }

    /// Loads the page as it was left, history and all.
    func resume(_ state: Any, at url: URL) {
        deferredLoad = nil
        needsReloadWhenVisible = false
        clearFailure()
        requestedURL = url
        webView.interactionState = state
    }

    /// The navigation turned into a download or another app's link. A column opened
    /// just for it has nothing to show, so it goes, without a trace in Reopen Closed.
    ///
    /// A pop-up opened blank is different: its opener may have written a page into it,
    /// which WebKit doesn't count as one.
    func closeIfEmpty() {
        guard failure == nil, !wasOpenedBlank, webView.backForwardList.currentItem == nil, let onClose else { return }
        isEphemeral = true
        onClose()
    }

    /// The document's vertical scroll position, or nil if it can't be read.
    func scrollY() async -> Double? {
        if deferredLoad != nil { return pendingScrollY }
        return try? await webView.evaluateJavaScript("window.scrollY") as? Double
    }

    /// Reloads without the cache (⌥⌘R).
    func reloadFromOrigin() { webView.reloadFromOrigin() }

    func stopLoading() { webView.stopLoading() }

    /// Columns scrolled well off the stage are hidden from WebKit, which then treats
    /// the page like a background tab: timers are throttled, requestAnimationFrame
    /// and CSS animations stop, and nothing is painted. Audio keeps playing.
    ///
    /// Limitation: WebKit only learns visibility from the view (hidden, or out of a
    /// window) and the window's occlusion; a view that is merely clipped or scrolled
    /// away still counts as visible, hence the explicit hiding.
    func setOnStage(_ onStage: Bool) {
        hideTask?.cancel()
        hideTask = nil
        if onStage {
            if webView.isHidden { webView.isHidden = false }
            if !loadDeferredIfNeeded(), needsReloadWhenVisible {
                needsReloadWhenVisible = false
                webView.reload()
            }
        } else if !webView.isHidden {
            // After the trail has finished sliding it out of view.
            hideTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled, let self, self.webView.window?.firstResponder !== self.webView else { return }
                self.webView.isHidden = true
            }
        }
    }

    @ObservationIgnored private var hideTask: Task<Void, Never>?

    /// The column is gone for good: let its web view, and the WebContent process
    /// behind it, go now.
    ///
    /// SwiftUI can keep a removed view's values (and through them this page) until
    /// that part of the window next updates: the toolbar's trail chips, a context
    /// menu, a hover callback. Measured, closed pages kept 100–500 MB each for as
    /// long as the window sat idle. Swapping in an empty web view that never loads
    /// (WebKit starts a WebContent process on first load) frees the real one no
    /// matter who still holds the page.
    func close() {
        guard !isClosed else { return }
        isClosed = true
        hideTask?.cancel()
        visitTask?.cancel()
        PasswordAutofill.shared.pageClosed(self)
        observations.forEach { $0.invalidate() }
        observations = []
        let old = webView
        old.stopLoading()
        old.navigationDelegate = nil
        old.uiDelegate = nil
        old.removeFromSuperview()
        webView = WKWebView(frame: .zero, configuration: Self.closedConfiguration)
        session = nil
    }

    private static let closedConfiguration: WKWebViewConfiguration = {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        return configuration
    }()

    // MARK: Zoom

    static let zoomSteps: [CGFloat] = [0.5, 0.67, 0.75, 0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2, 2.5, 3]

    /// Page zoom (⌘+ / ⌘−), like Safari's: text and layout scale together.
    private(set) var zoom: CGFloat = 1

    func zoomIn() { chooseZoom(Self.zoomSteps.first { $0 > zoom + 0.001 } ?? zoom) }
    func zoomOut() { chooseZoom(Self.zoomSteps.last { $0 < zoom - 0.001 } ?? zoom) }
    func resetZoom() { chooseZoom(1) }

    /// Your choice, so the site keeps it: here, in its other columns and next time.
    private func chooseZoom(_ value: CGFloat) {
        setZoom(value)
        guard device == nil, let site = SiteZoom.site(of: url) else { return }
        SiteZoom.remember(value, for: site)
        for page in BrowserModel.everyPage where page !== self && page.device == nil && SiteZoom.site(of: page.url) == site {
            page.setZoom(value)
        }
    }

    /// A new document: the zoom its site had last time.
    private func applySiteZoom() {
        guard !isDevTools, device == nil else { return }
        let value = SiteZoom.zoom(for: url)
        if abs(value - zoom) > 0.001 { setZoom(value) }
    }

    /// A device preview sets its own zoom to fit the device in the column, so it
    /// isn't touched by the page zoom commands.
    func setZoom(_ value: CGFloat) {
        zoom = value
        webView.pageZoom = value
        Extensions.pageChanged(self, .zoom)
    }

    // MARK: Sound

    /// Limitation: WebKit has no public way to mute a page. `_setPageMuted:` is what
    /// Safari's own tab mute uses (1 = audio); without it the command does nothing.
    func setMuted(_ muted: Bool) {
        let selector = NSSelectorFromString("_setPageMuted:")
        guard webView.responds(to: selector), let method = webView.method(for: selector) else { return }
        typealias SetPageMuted = @convention(c) (AnyObject, Selector, UInt) -> Void
        unsafeBitCast(method, to: SetPageMuted.self)(webView, selector, muted ? 1 : 0)
        isMuted = muted
    }

    /// Asks the page whether a horizontal scroll at `point` (in web view coordinates)
    /// would move something, in the direction of `direction` (+1 right, -1 left).
    func canScrollHorizontally(at point: CGPoint, direction: Int) async -> Bool {
        let scale = webView.pageZoom * webView.magnification
        let js = "__wake.canScrollX(\(point.x / scale), \(point.y / scale), \(direction))"
        let result = try? await webView.evaluateJavaScript(js, in: nil, contentWorld: WebScripts.world)
        return result as? Bool ?? false
    }

    func receive(_ body: Any) {
        guard let message = body as? [String: Any], let type = message["type"] as? String else { return }
        switch type {
        case "scroll":
            if let fraction = message["fraction"] as? Double { onScroll?(fraction) }
        case "openLink":
            guard let href = message["href"] as? String, let url = URL(string: href), mayOpen(url) else { return }
            onOpenLink?(url, message["background"] as? Bool ?? false)
        case "state":
            let wasPlaying = isPlayingMedia
            isPlayingMedia = message["playing"] as? Bool ?? false
            if wasPlaying != isPlayingMedia { Extensions.pageChanged(self, .audio) }
            hasUnsavedInput = message["unsaved"] as? Bool ?? false
        case "hover":
            hoveredLink = (message["href"] as? String).flatMap(URL.init(string:))
        case "popOutPick":
            isPickingPopOut = false
            guard let url, let selector = message["selector"] as? String else { return }
            let pick = PopOutPick(
                url: url,
                title: displayTitle,
                selector: selector,
                label: message["label"] as? String ?? "",
                rect: CGRect(x: message["x"] as? Double ?? 0, y: message["y"] as? Double ?? 0,
                             width: message["w"] as? Double ?? 320, height: message["h"] as? Double ?? 200),
                layoutWidth: message["layoutWidth"] as? Double ?? webView.bounds.width
            )
            PopOutController.shared.open(pick, near: webView.window)
        case "storeInstall", "storeRemove":
            // Only from the store's own pages: no other site can ask Wake to install.
            guard let url, ExtensionStore.item(in: url) != nil else { return }
            Extensions.storeButtonPressed(message)
        case "popOutCancel":
            isPickingPopOut = false
        case "passwords":
            PasswordAutofill.shared.receive(message, from: self)
        case "live":
            if message["reset"] as? Bool == true {
                live = LiveState(media: live.media, httpStatus: live.httpStatus)
                return
            }
            var next = live
            next.merge(message)
            if next != live { live = next }
            if let price = live.price, let url { PriceWatch.shared.observe(price.amount, at: url) }
        default:
            break
        }
    }

    // MARK: Developer mode

    func receiveDeveloperMessage(_ body: Any) {
        guard isDeveloperMode || isInspectingComponents, let message = body as? [String: Any] else { return }
        switch message["type"] as? String {
        case "inspect":
            onInspect?(ComponentPick(
                framework: message["framework"] as? String,
                name: message["name"] as? String,
                file: message["file"] as? String,
                line: message["line"] as? Int,
                pageURL: url
            ))
        case "inspectEnd":
            isInspectingComponents = false
        default:
            devtools.receive(message)
        }
    }

    func receiveDevToolsMessage(_ body: Any) {
        guard let message = body as? [String: Any] else { return }
        session?.receive(message)
    }

    nonisolated static func isLocal(_ url: URL?) -> Bool {
        guard let host = url?.host()?.lowercased() else { return false }
        return ["localhost", "127.0.0.1", "0.0.0.0", "::1", "[::1]"].contains(host)
            || host.hasSuffix(".localhost") || host.hasSuffix(".local") || host.hasSuffix(".test")
    }

    /// Adds or removes the page-world hooks so the next document matches the mode.
    /// `applyNow` also installs them into the current document (without a reload).
    private func updateDeveloperMode(for url: URL?, applyNow: Bool = false) {
        guard !isDevTools else { return }
        let wanted = developerModeOverride ?? (DeveloperSettings.shared.autoEnableForLocalhost && Self.isLocal(url))
        guard wanted != isDeveloperMode else { return }
        isDeveloperMode = wanted
        let controller = webView.configuration.userContentController
        if wanted {
            controller.addUserScript(DevScripts.hooks)
            if applyNow { webView.evaluateJavaScript(DevScripts.hooksSource, in: nil, in: .page) { _ in } }
        } else {
            controller.removeAllUserScripts()
            controller.addUserScript(WebScripts.baseScript)
        }
    }

    func setMock(_ body: String?, for path: String) {
        devtools.setMock(body, for: path)
        pushMocks()
    }

    private func pushMocks() {
        guard isDeveloperMode else { return }
        webView.evaluateJavaScript(DevScripts.setMocks(devtools.mocks), in: nil, in: .page) { _ in }
    }

    func replay(_ entry: NetworkEntry) {
        webView.evaluateJavaScript(DevScripts.replay(entry), in: nil, in: .page) { _ in }
    }

    func setInspectingComponents(_ on: Bool) {
        isInspectingComponents = on
        let script = on ? DevOverlayScripts.inspector + "window.__wakeInspect.start();" : "window.__wakeInspect && window.__wakeInspect.stop();"
        webView.evaluateJavaScript(script, in: nil, in: .page) { _ in }
    }

    /// Starts or stops the Pop Out picker in this page.
    func setPickingPopOut(_ on: Bool) {
        isPickingPopOut = on
        let script = on ? PopOutScripts.picker(handler: WebScripts.handlerName) : PopOutScripts.stopPicker
        webView.evaluateJavaScript(script, in: nil, in: WebScripts.world) { _ in }
        // The picker listens for Esc and arrow keys in the page.
        if on { webView.window?.makeFirstResponder(webView) }
    }

    /// Linked responsive previews report and follow each other's scroll position.
    func setScrollSync(_ on: Bool) {
        webView.evaluateJavaScript("window.__wake && (window.__wake.syncScroll = \(on));", in: nil, in: WebScripts.world) { _ in }
    }

    func scroll(toFraction fraction: Double) {
        webView.evaluateJavaScript("window.__wake && window.__wake.scrollToFraction(\(fraction));", in: nil, in: WebScripts.world) { _ in }
    }

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }

    private func observeWebView() {
        observations = [
            webView.observe(\.title, options: [.initial, .new]) { [weak self] view, _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let next = view.title ?? ""
                    // Keep a deferred column's saved title until its real document loads.
                    if next.isEmpty, self.deferredLoad != nil { return }
                    guard next != self.title else { return }
                    self.title = next
                    self.onStateChange?()
                    Extensions.pageChanged(self, .title)
                }
            },
            webView.observe(\.url, options: [.initial, .new]) { [weak self] view, _ in
                MainActor.assumeIsolated {
                    guard let self, view.url != self.url else { return }
                    self.url = view.url
                    self.noteInPageNavigation()
                    self.onStateChange?()
                    Extensions.pageChanged(self, .url)
                    PasswordAutofill.shared.pageNavigated(self)
                    SiteStyles.shared.pageNavigated(self)
                }
            },
            webView.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
                MainActor.assumeIsolated {
                    // WebKit reports progress in tiny steps; each published change
                    // re-renders the loading line, so only steps of 2% or the ends count.
                    guard let self else { return }
                    let value = view.estimatedProgress
                    if abs(value - self.progress) >= 0.02 || value >= 1 || value < self.progress {
                        self.progress = value
                    }
                }
            },
            webView.observe(\.isLoading, options: [.new]) { [weak self] view, _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isLoading = view.isLoading
                    Extensions.pageChanged(self, .loading)
                }
            },
            webView.observe(\.canGoBack, options: [.new]) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.canGoBack = view.canGoBack }
            },
            webView.observe(\.canGoForward, options: [.new]) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.canGoForward = view.canGoForward }
            },
            webView.observe(\.hasOnlySecureContent, options: [.new]) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.isSecure = view.hasOnlySecureContent }
            },
        ]
    }

    /// Counts the address as visited once it has settled. Titles often arrive after the
    /// load ends, and a page you only passed through isn't worth keeping.
    func noteVisit() {
        guard let url, url.scheme?.hasPrefix("http") == true else { return }
        visitedPath = url.path()
        visitTask?.cancel()
        visitTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self, self.url == url, self.failure == nil else { return }
            self.onVisit?(url, self.webView.title ?? "")
        }
    }

    /// Single-page apps change the address without loading anything, so WebKit never
    /// reports a finished load. Only a new path counts: maps and filters rewrite the
    /// query as you use them.
    private func noteInPageNavigation() {
        guard !isRestoring, !webView.isLoading, let url, let visitedPath, url.path() != visitedPath else { return }
        noteVisit()
    }

    fileprivate func resolveFavicon() async {
        let href = try? await webView.evaluateJavaScript(SharedScript.favicon.source(), in: nil, contentWorld: WebScripts.world) as? String
        faviconURL = href.flatMap(URL.init(string:))
    }

    fileprivate func fail(_ error: Error) {
        let nsError = error as NSError
        guard nsError.code != NSURLErrorCancelled, nsError.code != NSUserCancelledError else { return }
        // WebKit reports "Frame load interrupted" (102) when a navigation becomes a
        // download, and "Plug-in handled load" (204) when its media player shows a
        // video or audio file itself. Neither is a failure.
        guard !(nsError.domain == "WebKitErrorDomain" && [102, 204].contains(nsError.code)) else { return }
        let target = nsError.userInfo[NSURLErrorFailingURLErrorKey] as? URL ?? requestedURL
        failedURL = target
        failure = PageFailure(nsError, url: target)
    }

    /// A website can't open local files, however it asks; a local page can.
    func mayOpen(_ url: URL) -> Bool {
        !url.isFileURL || webView.url?.isFileURL == true
    }
}

extension BrowserPage: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor action: WKNavigationAction,
        preferences: WKWebpagePreferences
    ) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
        preferences.allowsContentJavaScript = !isJavaScriptDisabled
        guard let url = action.request.url, let scheme = url.scheme?.lowercased() else { return (.allow, preferences) }
        if action.navigationType == .linkActivated, !mayOpen(url) { return (.cancel, preferences) }
        if ["http", "https", "about", "blob", "data", "file", "webkit-extension", LearnPages.scheme].contains(scheme) {
            // `<a download>`, and links a page's script saves (blob:, data:).
            if action.shouldPerformDownload { return (.download, preferences) }
            if interceptsAsColumn(action, url: url) { return (.cancel, preferences) }
            // Before the document loads, so developer hooks are in place from its start.
            if action.targetFrame?.isMainFrame != false { updateDeveloperMode(for: url) }
            return (.allow, preferences)
        }
        // mailto:, facetime:, app deep links… belong to other apps.
        let site = Self.site(of: action.sourceFrame.securityOrigin)
        let wasClicked = action.navigationType == .linkActivated && Self.isByHand(action)
        Task {
            await openInAnotherApp(url, scheme: scheme, from: site, wasClicked: wasClicked)
            closeIfEmpty()
        }
        return (.cancel, preferences)
    }

    /// Whether a person did it. A script's `link.click()` also counts as an activated
    /// link; WebKit knows the difference but only says so privately. Without an answer
    /// it's taken for a script, which means Wake asks.
    private static func isByHand(_ action: WKNavigationAction) -> Bool {
        guard action.responds(to: NSSelectorFromString("_isUserInitiated")) else { return false }
        return action.value(forKey: "_isUserInitiated") as? Bool ?? false
    }

    /// A click on a mail or phone link just opens it. Anything else asks first, or any
    /// page could start any app on the Mac.
    private func openInAnotherApp(_ url: URL, scheme: String, from site: String, wasClicked: Bool) async {
        // The page's scripts go on while a sheet is up and could pile up dozens.
        // A link you clicked yourself is never ignored because of what the page did.
        guard !isAskingToOpenApp, wasClicked || (!areDialogsBlocked && refusals < 2) else { return }
        isAskingToOpenApp = true
        defer { isAskingToOpenApp = false }
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: url) else {
            if wasClicked, let window = webView.window {
                _ = await PageDialogs.ask("No app opens \(scheme): links", detail: "The app this link is for isn't on this Mac.", in: window)
            }
            return
        }
        let everyday = ["mailto", "tel", "sms", "facetime", "facetime-audio"]
        if !(wasClicked && everyday.contains(scheme)) {
            let name = FileManager.default.displayName(atPath: app.path).replacing(".app", with: "")
            let asker = site.isEmpty ? "This page" : site
            let answer = await PageDialogs.permission(
                for: [.app(scheme: scheme)], title: "Open \(name)?", detail: "\(asker) wants to open a link in \(name).",
                confirm: "Open", on: site, in: webView.window
            )
            if answer == .refusedNow { refusals += 1 }
            guard answer == .allowed else { return }
        }
        NSWorkspace.shared.open(url)
    }

    // MARK: Downloads

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        DownloadStore.shared.begin(download, from: webView.window)
        closeIfEmpty()
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        DownloadStore.shared.begin(download, from: webView.window)
        closeIfEmpty()
    }

    /// "Download Linked File" and "Download Image" in the page's right-click menu.
    /// WebKit SPI: there's no public callback, and without this they do nothing.
    @objc(_webView:contextMenuDidCreateDownload:)
    func contextMenuDidCreate(_ webView: WKWebView, download: WKDownload) {
        DownloadStore.shared.begin(download, from: webView.window)
    }

    // MARK: Signing in and certificates

    func webView(_ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        switch space.authenticationMethod {
        case NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest, NSURLAuthenticationMethodNTLM:
            // Default handling answers with the last credentials used, right or wrong. After
            // a failure that repeats the same request forever, so it's only for the first try.
            guard let window = webView.window else {
                return (challenge.previousFailureCount == 0 ? .performDefaultHandling : .rejectProtectionSpace, nil)
            }
            // Cancelled: the site's own "401" page shows, as in other browsers.
            guard let credential = await PageDialogs.askForSignIn(challenge, in: window) else { return (.rejectProtectionSpace, nil) }
            return (.useCredential, credential)
        case NSURLAuthenticationMethodServerTrust:
            guard let trust = space.serverTrust else { return (.performDefaultHandling, nil) }
            let shown = Self.fingerprint(of: trust)
            shownCertificates[space.host] = shown
            guard let shown, Self.trustedCertificates[space.host]?.contains(shown) == true else { return (.performDefaultHandling, nil) }
            return (.useCredential, URLCredential(trust: trust))
        default:
            return (.performDefaultHandling, nil)
        }
    }

    /// Backstop for link clicks the injected script didn't see (links in iframes that
    /// target the top frame, pages with JavaScript off). ⌥-click stays in place.
    private func interceptsAsColumn(_ action: WKNavigationAction, url: URL) -> Bool {
        guard action.navigationType == .linkActivated,
              action.targetFrame?.isMainFrame == true,
              !action.modifierFlags.contains(.option),
              !isSameDocument(url),
              let onOpenLink
        else { return false }
        onOpenLink(url, action.modifierFlags.contains(.command))
        return true
    }

    private func isSameDocument(_ url: URL) -> Bool {
        guard let current = webView.url else { return false }
        var a = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var b = URLComponents(url: current, resolvingAgainstBaseURL: false)
        a?.fragment = nil
        b?.fragment = nil
        return a == b
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        clearFailure()
        hoveredLink = nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        // An extension package (AMO's "Download file", a .crx link): install, don't download.
        if response.isForMainFrame, Extensions.isPackageResponse(response.response), let url = response.response.url {
            Extensions.installFromWeb(url)
            return .cancel
        }
        let disposition = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased() ?? ""
        if !response.canShowMIMEType || disposition.hasPrefix("attachment") {
            // "404" for a file is an answer, not the file.
            let status = (response.response as? HTTPURLResponse)?.statusCode ?? 200
            guard status >= 400 else { return .download }
            if response.isForMainFrame {
                failedURL = response.response.url
                failure = PageFailure(title: "The file isn't there", detail: "\(response.response.url.map(PageFailure.place) ?? "The site") answered with an error (\(status)).")
            }
            return .cancel
        }
        if response.isForMainFrame {
            let type = response.response.mimeType?.lowercased() ?? ""
            isJSONDocument = type.contains("json")
            pendingHTTPStatus = (response.response as? HTTPURLResponse)?.statusCode
        }
        return .allow
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        // A new document: whatever the old one was playing or holding is gone.
        faviconURL = nil
        dialogCount = 0
        refusals = 0
        areDialogsBlocked = false
        applySiteZoom()
        isPlayingMedia = false
        hasUnsavedInput = false
        isInspectingComponents = false
        isPickingPopOut = false
        live = LiveState(httpStatus: pendingHTTPStatus)
        pendingHTTPStatus = nil
        devtools.reset()
        session?.documentChanged()
        pushMocks()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if isJSONDocument {
            webView.evaluateJavaScript(DevOverlayScripts.jsonViewer, in: nil, in: WebScripts.world) { _ in }
        }
        if syncsScroll { setScrollSync(true) }
        if let y = pendingScrollY {
            pendingScrollY = nil
            if y > 0 {
                // Pages that build themselves after the load event get a second try.
                let script = "window.scrollTo(0, \(y))"
                webView.evaluateJavaScript(script) { _, _ in }
                Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(600))
                    guard let self, abs((await self.scrollY() ?? y) - y) > 4 else { return }
                    _ = try? await self.webView.evaluateJavaScript(script)
                }
            }
        }
        if let restore = pendingRestore {
            pendingRestore = nil
            Task {
                await applyRestore(restore)
                onRestored?(self)
                onRestored = nil
            }
        }
        Task { await resolveFavicon() }
        offlineRetries = 0
        session?.documentFinished()
        onDidFinish?(self)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        fail(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        fail(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // Off-stage or background columns terminated by Jetsam shouldn't fight macOS
        // memory reclamation by immediately reloading out of sight; reload on return.
        if webView.isHidden || webView.window == nil {
            needsReloadWhenVisible = true
            return
        }
        // Once is bad luck. A page that takes its process down every time would
        // otherwise reload and crash forever.
        crashes = crashes.filter { $0.timeIntervalSinceNow > -60 } + [.now]
        if crashes.count < 3 {
            webView.reload()
        } else {
            crashes = []
            failedURL = url
            failure = PageFailure(title: "This page keeps crashing", detail: "It stopped three times in a minute. An extension or a heavy page can do this.")
        }
    }
}
