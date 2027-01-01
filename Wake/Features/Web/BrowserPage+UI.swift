import AppKit
import WebKit

/// What a page asks the browser to show: new windows, dialogs, file pickers,
/// permissions and printing. On the Mac, WebKit shows none of these itself: without
/// these methods `confirm()` answers "no" at once and a file field does nothing.
extension BrowserPage: WKUIDelegate {
    /// `target=_blank` and `window.open` become a new column. WebKit loads the request
    /// into the returned web view itself.
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for action: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard action.targetFrame == nil else { return nil }
        // A new web view has no read access: local files go through `load(_:)` instead.
        if let url = action.request.url, url.isFileURL {
            if mayOpen(url) { onOpenLink?(url, false) }
            return nil
        }
        let popup = onOpenPopup?(configuration)
        let address = action.request.url?.absoluteString ?? ""
        (popup?.navigationDelegate as? BrowserPage)?.wasOpenedBlank = address.isEmpty || address == "about:blank"
        return popup
    }

    func webViewDidClose(_ webView: WKWebView) {
        onClose?()
    }

    // MARK: JavaScript dialogs

    /// Limitation: a page in a thread you've left has no window to show a sheet on,
    /// so its dialogs are answered at once, as if cancelled.
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        guard let window = windowForDialog else { return }
        let answer = await PageDialogs.ask(dialogTitle(for: frame), detail: message, checkbox: dialogCheckbox, in: window)
        noteDialog(answer.isChecked)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        guard let window = windowForDialog else { return false }
        let answer = await PageDialogs.ask(dialogTitle(for: frame), detail: message, cancel: "Cancel", checkbox: dialogCheckbox, in: window)
        noteDialog(answer.isChecked)
        return answer.isConfirmed
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo) async -> String? {
        guard let window = windowForDialog else { return nil }
        let answer = await PageDialogs.askForText(prompt, from: dialogTitle(for: frame), initial: defaultText ?? "", checkbox: dialogCheckbox, in: window)
        noteDialog(answer.isChecked)
        return answer.text
    }

    private var windowForDialog: NSWindow? { areDialogsBlocked ? nil : webView.window }

    /// A page that keeps asking can be told to stop, from its second dialog on.
    private var dialogCheckbox: String? { dialogCount > 0 ? "Don't show more from this page" : nil }

    private func noteDialog(_ blocksMore: Bool) {
        dialogCount += 1
        if blocksMore { areDialogsBlocked = true }
    }

    /// Who is asking: the frame's own host, so an ad can't speak as the page.
    private func dialogTitle(for frame: WKFrameInfo) -> String {
        let host = Self.site(of: frame.securityOrigin)
        return host.isEmpty ? "This page says" : "\(host) says"
    }

    static func site(of origin: WKSecurityOrigin) -> String {
        origin.port > 0 ? "\(origin.host):\(origin.port)" : origin.host
    }

    // MARK: Choosing files

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        guard let window = webView.window else { return nil }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        panel.prompt = "Choose"
        return await panel.beginSheetModal(for: window) == .OK ? panel.urls : nil
    }

    // MARK: Permissions

    func webView(
        _ webView: WKWebView,
        decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
        initiatedBy frame: WKFrameInfo,
        type: WKMediaCaptureType
    ) async -> WKPermissionDecision {
        let (kinds, what): ([SitePermissions.Kind], String) = switch type {
        case .camera: ([.camera], "camera")
        case .microphone: ([.microphone], "microphone")
        default: ([.camera, .microphone], "camera and microphone")
        }
        let site = Self.site(of: origin)
        guard refusals < 2 else { return .deny }
        let answer = await PageDialogs.permission(for: kinds, title: "Let \(site) use your \(what)?", on: site, in: webView.window)
        if answer == .refusedNow { refusals += 1 }
        return answer == .allowed ? .grant : .deny
    }

    /// Public from macOS 27. Declared by selector so Wake still builds with the
    /// macOS 26 SDK; earlier systems never call it, and pages there get no location.
    @objc(webView:requestGeolocationPermissionForOrigin:initiatedByFrame:decisionHandler:)
    func webView(
        _ webView: WKWebView,
        requestGeolocationPermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
        let site = Self.site(of: origin)
        guard refusals < 2 else { return decisionHandler(.deny) }
        Task {
            let answer = await PageDialogs.permission(for: [.location], title: "Let \(site) see your location?", on: site, in: webView.window)
            if answer == .refusedNow { refusals += 1 }
            decisionHandler(answer == .allowed ? .grant : .deny)
        }
    }

    // MARK: Printing

    /// ⌘P.
    func printPage() {
        guard let window = webView.window else { return }
        let operation = webView.printOperation(with: .shared)
        // WebKit lays the print view out from its frame; left at zero, it prints nothing.
        operation.view?.frame = webView.bounds
        operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    /// The page called `window.print()`. WebKit SPI, as in Safari; if it ever goes
    /// away, only the page's own Print buttons stop working.
    @objc(_webView:printFrame:)
    func printFrame(_ webView: WKWebView, frame: AnyObject) {
        printPage()
    }
}
