// Extension matrix: installs popular Chrome Web Store extensions the way Wake does
// (CRX download, unpacked by ZipExtractor, WKWebExtension + context, permissions
// granted as after the install prompt) and checks each one in a real web view:
//
//   loads    WebKit accepts the manifest and loads the context
//   errors   what WebKit reports about it (unsupported keys, background failures)
//   page     an extension-specific check on a test page, where one exists
//   popup    its toolbar popup renders something
//
// Each extension gets its own controller, so they can't affect each other.
// Usage: Scripts/extension-matrix/run.sh [id …]   (writes docs/EXTENSION_MATRIX.md)
import AppKit
import WebKit

struct Candidate {
    let id: String
    let name: String
    /// JavaScript run in the test page (page world) that returns true when the
    /// extension visibly did its job there, or nil when there's nothing to check.
    var probe: String?
    var note: String?
}

let candidates: [Candidate] = [
    // Wake's own fixture: a control for content scripts, background and popup.
    Candidate(id: "local:Scripts/extension-test/wake-test-extension", name: "Wake test extension",
              probe: "document.documentElement.dataset.wakeTestExtension === 'injected'", note: "Control: content script marks the page"),
    Candidate(id: "ddkjiahejlhfcafbddmgiahcphecmpfh", name: "uBlock Origin Lite",
              probe: "window.__adScript === 'blocked'", note: "Ad script request blocked"),
    Candidate(id: "eimadpbcbfnmbkopoojfekhnkhdbieeh", name: "Dark Reader",
              probe: "!!document.querySelector('style.darkreader, meta[name=\"darkreader\"]')", note: "Dark theme style injected"),
    Candidate(id: "nngceckbapebfimnlniiiahkandclblb", name: "Bitwarden"),
    Candidate(id: "aeblfdkhhhdcdjpifhhbdiojplfjncoa", name: "1Password",
              probe: "!!document.querySelector('com-1password-button, com-1password-menu, [data-com-onepassword-filled], com-1password-op-button')", note: "Inline button on the login form"),
    Candidate(id: "ghmbeldphafepmbegfdlkpapadhbakde", name: "Proton Pass"),
    Candidate(id: "hdokiejnpimakedhajhdlcegeplioahd", name: "LastPass"),
    Candidate(id: "kbfnbcaeplbcioakkpcpgfkobkghlhen", name: "Grammarly",
              probe: "!!document.querySelector('grammarly-desktop-integration, grammarly-extension')", note: "Grammarly element added"),
    Candidate(id: "dbepggeogbaibhgnhhndojpepiihcmeb", name: "Vimium"),
    Candidate(id: "fmkadmapgofadopljbjfkapdkoienihi", name: "React Developer Tools"),
    Candidate(id: "dhdgffkkebhmkfjojejmpbldmpobfkfo", name: "Tampermonkey"),
    Candidate(id: "jinjaccalgkegednnccohejagnlnfdag", name: "Violentmonkey"),
    Candidate(id: "clngdbkpkpeebahjckkjfobafhncgmne", name: "Stylus"),
    Candidate(id: "aapbdbdomjkkjkaonfhkkikfgjllcleb", name: "Google Translate"),
    Candidate(id: "pkehgijcmpdhfbdbbnkijodmdjhbjlgp", name: "Privacy Badger"),
    Candidate(id: "mlomiejdfkolichcflejclcbmpeaniij", name: "Ghostery"),
    Candidate(id: "fihnjjcciajhdojfnbdddfaoknhalnja", name: "I don't care about cookies"),
    Candidate(id: "lckanjgmijmafbedllaakclkaicjfnnk", name: "ClearURLs"),
    Candidate(id: "mnjggcdmjocbbbhaepdhchncahnbgone", name: "SponsorBlock"),
    Candidate(id: "gebbhagfogifgggkldgodflihgfeippi", name: "Return YouTube Dislike"),
    Candidate(id: "nffaoalbilbmmfgbnbgppjihopabppdk", name: "Video Speed Controller",
              probe: "!!document.querySelector('.vsc-controller, vsc-controller')", note: "Speed overlay on the video"),
    Candidate(id: "gppongmhjkpfnbhagpmjfkannfbllamg", name: "Wappalyzer"),
    Candidate(id: "bcjindcccaagfpapjjmafapmmgkkhgoa", name: "JSON Formatter"),
    Candidate(id: "ldgfbffkinooeloadekpmfoklnobpien", name: "Raindrop.io"),
    Candidate(id: "knheggckgoiihginacbkhaalnibhilkk", name: "Notion Web Clipper"),
    Candidate(id: "liecbddmkiiihnedobmlmillhodjkdmb", name: "Loom"),
    Candidate(id: "hlepfoohegkhhmjieoechaddaejaokhf", name: "Refined GitHub"),
    Candidate(id: "bkhaagjahfmjljalopjnoealnfndnagc", name: "Octotree"),
    Candidate(id: "cjpalhdlnbpafiamejdnhcphjbkeiagm", name: "uBlock Origin (MV2)",
              note: "Chrome no longer serves MV2; expected to fail"),
]

/// A page with what extensions look for: a login form, a textarea, an ad slot, a video.
let testPage = """
<!doctype html><html><head><title>Extension matrix</title></head>
<body style="font: 16px system-ui; background: #fff; color: #111">
<h1>Extension matrix test page</h1>
<p>Plain text for translators and readers. The quick brown fox jumps over the lazy dog.</p>
<form id="login"><input name="username" autocomplete="username" placeholder="Email">
<input type="password" name="password" autocomplete="current-password" placeholder="Password">
<button>Sign in</button></form>
<textarea style="width: 400px; height: 80px">Ths sentense has a eror.</textarea>
<div class="adsbygoogle ad-banner" style="width: 300px; height: 250px; background: #eee">Ad</div>
<video src="https://www.w3schools.com/html/mov_bbb.mp4" width="240" muted></video>
<script>
window.__adScript = 'pending';
const s = document.createElement('script');
s.src = 'https://pagead2.googlesyndication.com/pagead/js/adsbygoogle.js';
s.onload = () => { window.__adScript = 'loaded'; };
s.onerror = () => { window.__adScript = 'blocked'; };
document.head.appendChild(s);
</script>
</body></html>
"""

struct Result {
    var name: String
    var id: String
    var version = ""
    var manifestVersion = ""
    var downloaded = false
    var loads = false
    var errors: [String] = []
    var page: Bool?
    var popup: Bool?
    var note: String?
}

final class Loader: NSObject, WKNavigationDelegate {
    var done = false
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done = true }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { done = true }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { done = true }
}

/// One window with the test page as its only, selected tab: enough of a tab model
/// that `tabs.query` and `runtime.sendMessage` from content scripts work, as in Wake.
final class MatrixWindow: NSObject, WKWebExtensionWindow {
    var tabs: [MatrixTab] = []
    weak var nsWindow: NSWindow?
    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] { tabs }
    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? { tabs.first }
    func windowType(for context: WKWebExtensionContext) -> WKWebExtension.WindowType { .normal }
    func windowState(for context: WKWebExtensionContext) -> WKWebExtension.WindowState { .normal }
    func isPrivate(for context: WKWebExtensionContext) -> Bool { false }
    func frame(for context: WKWebExtensionContext) -> CGRect { nsWindow?.frame ?? .zero }
}

final class MatrixTab: NSObject, WKWebExtensionTab {
    weak var owner: MatrixWindow?
    weak var view: WKWebView?
    init(owner: MatrixWindow, view: WKWebView) {
        self.owner = owner
        self.view = view
    }
    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { owner }
    func webView(for context: WKWebExtensionContext) -> WKWebView? { view }
    func title(for context: WKWebExtensionContext) -> String? { view?.title }
    func url(for context: WKWebExtensionContext) -> URL? { view?.url }
    func isSelected(for context: WKWebExtensionContext) -> Bool { true }
    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool { !(view?.isLoading ?? false) }
    func shouldGrantPermissionsOnUserGesture(for context: WKWebExtensionContext) -> Bool { true }
}

final class MatrixDelegate: NSObject, WKWebExtensionControllerDelegate {
    let window: MatrixWindow
    init(window: MatrixWindow) { self.window = window }
    func webExtensionController(_ controller: WKWebExtensionController, openWindowsFor extensionContext: WKWebExtensionContext) -> [any WKWebExtensionWindow] { [window] }
    func webExtensionController(_ controller: WKWebExtensionController, focusedWindowFor extensionContext: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { window }
    /// Onboarding pages and the like: accepted, not shown (Wake opens a column).
    func webExtensionController(_ controller: WKWebExtensionController, openNewTabUsing configuration: WKWebExtension.TabConfiguration, for extensionContext: WKWebExtensionContext, completionHandler: @escaping ((any WKWebExtensionTab)?, (any Error)?) -> Void) {
        completionHandler(nil, nil)
    }
}

@MainActor
func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

@MainActor
func waitUntil(_ timeout: Double, _ condition: () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while !condition(), Date() < end { await wait(0.05) }
    return condition()
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true).appendingPathComponent("build/extension-matrix", isDirectory: true).standardizedFileURL

func zipPayload(of data: Data) -> Data? {
    let bytes = [UInt8](data.prefix(16))
    if bytes.starts(with: [0x50, 0x4B, 0x03, 0x04]) { return data }
    guard bytes.count >= 12, bytes.starts(with: Array("Cr24".utf8)) else { return nil }
    func uint32(at offset: Int) -> Int {
        Int(bytes[offset]) | Int(bytes[offset + 1]) << 8 | Int(bytes[offset + 2]) << 16 | Int(bytes[offset + 3]) << 24
    }
    let start: Int
    switch uint32(at: 4) {
    case 3: start = 12 + uint32(at: 8)
    case 2 where bytes.count >= 16: start = 16 + uint32(at: 8) + uint32(at: 12)
    default: return nil
    }
    guard start < data.count else { return nil }
    let zip = data.subdata(in: data.startIndex + start ..< data.endIndex)
    return zip.starts(with: [0x50, 0x4B]) ? zip : nil
}

/// The CRX from Chrome's update service (cached), unpacked into a folder.
func fetch(_ candidate: Candidate) async -> URL? {
    if candidate.id.hasPrefix("local:") {
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(String(candidate.id.dropFirst(6)), isDirectory: true)
    }
    let cache = root.appendingPathComponent("cache", isDirectory: true)
    try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
    let crx = cache.appendingPathComponent("\(candidate.id).crx")
    if !FileManager.default.fileExists(atPath: crx.path) {
        var components = URLComponents(string: "https://clients2.google.com/service/update2/crx")!
        components.queryItems = [
            URLQueryItem(name: "response", value: "redirect"),
            URLQueryItem(name: "prodversion", value: "140.0.0.0"),
            URLQueryItem(name: "acceptformat", value: "crx2,crx3"),
            URLQueryItem(name: "x", value: "id=\(candidate.id)&uc"),
        ]
        guard let (data, response) = try? await URLSession.shared.data(from: components.url!),
              (response as? HTTPURLResponse)?.statusCode == 200, zipPayload(of: data) != nil else { return nil }
        try? data.write(to: crx)
    }
    guard let data = try? Data(contentsOf: crx), let zip = zipPayload(of: data) else { return nil }
    let folder = root.appendingPathComponent("unpacked/\(candidate.id)", isDirectory: true)
    try? FileManager.default.removeItem(at: folder)
    do {
        try ZipExtractor.extract(zip, to: folder)
    } catch {
        return nil
    }
    return folder
}

func step(_ text: String) {
    if ProcessInfo.processInfo.environment["MATRIX_DEBUG"] != nil { FileHandle.standardError.write(Data("  · \(text)\n".utf8)) }
}

@MainActor
func test(_ candidate: Candidate, window: NSWindow) async -> Result {
    var result = Result(name: candidate.name, id: candidate.id, note: candidate.note)
    guard let folder = await fetch(candidate) else { return result }
    result.downloaded = true
    if ProcessInfo.processInfo.environment["MATRIX_NOCOMPAT"] == nil {
        let scripts = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("shared/scripts")
        let background = (try? String(contentsOf: scripts.appendingPathComponent("extension-compat.js"), encoding: .utf8)) ?? ""
        let content = (try? String(contentsOf: scripts.appendingPathComponent("extension-compat-content.js"), encoding: .utf8)) ?? ""
        if !candidate.id.hasPrefix("local:") { ExtensionCompat.apply(to: folder, background: background, content: content) }
    }
    step("unpacked")
    let webExtension: WKWebExtension
    do {
        webExtension = try await WKWebExtension(resourceBaseURL: folder)
    } catch {
        result.errors.append("Manifest: \(error.localizedDescription)")
        return result
    }
    result.version = webExtension.version ?? ""
    step("parsed")
    result.manifestVersion = "\(Int(webExtension.manifestVersion))"
    result.errors += webExtension.errors.map { "Extension: \($0.localizedDescription)" }

    let configuration = WKWebExtensionController.Configuration.nonPersistent()
    if ProcessInfo.processInfo.environment["MATRIX_NOCOMPAT"] == nil {
        configuration.webViewConfiguration.applicationNameForUserAgent = ExtensionCompat.userAgentSuffix
    }
    let controller = WKWebExtensionController(configuration: configuration)
    let matrixWindow = MatrixWindow()
    matrixWindow.nsWindow = window
    let delegate = MatrixDelegate(window: matrixWindow)
    controller.delegate = delegate
    let context = WKWebExtensionContext(for: webExtension)
    step("controller made")
    for permission in webExtension.requestedPermissions {
        context.setPermissionStatus(.grantedExplicitly, for: permission)
    }
    for pattern in webExtension.allRequestedMatchPatterns {
        context.setPermissionStatus(.grantedExplicitly, for: pattern)
    }
    do {
        try controller.load(context)
        result.loads = true
    step("loaded")
    step("granted patterns: \(context.grantedPermissionMatchPatterns.keys.map(\.string)), all urls: \(context.hasAccessToAllURLs), injected content: \(context.hasInjectedContent), example.com: \(context.hasAccess(to: URL(string: "https://example.com/")!))")
    } catch {
        result.errors.append("Load: \(error.localizedDescription)")
        return result
    }

    // The test page, with the extension attached.
    let pageConfiguration = WKWebViewConfiguration()
    pageConfiguration.webExtensionController = controller
    // The controller's own store: WebKit only injects into pages that share it.
    if let store = controller.configuration.defaultWebsiteDataStore { pageConfiguration.websiteDataStore = store }
    pageConfiguration.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15"
    let view = WKWebView(frame: window.contentView!.bounds, configuration: pageConfiguration)
    window.contentView = view
    let tab = MatrixTab(owner: matrixWindow, view: view)
    matrixWindow.tabs = [tab]
    controller.didOpenWindow(matrixWindow)
    controller.didOpenTab(tab)
    controller.didActivateTab(tab, previousActiveTab: nil)
    controller.didFocusWindow(matrixWindow)
    let loader = Loader()
    view.navigationDelegate = loader
    if ProcessInfo.processInfo.environment["MATRIX_REAL"] != nil { view.load(URLRequest(url: URL(string: "https://example.com/")!)) } else { view.loadHTMLString(testPage, baseURL: URL(string: "https://example.com/extension-matrix")!) }
    _ = await waitUntil(15) { loader.done }
    step("page loaded")
    // Background workers start, content scripts settle, network rules apply.
    await wait(5)
    step("page: \(view.url?.absoluteString ?? "nil"), ad script: \((try? await view.evaluateJavaScript("String(window.__adScript)")) as? String ?? "?"), title: \((try? await view.evaluateJavaScript("document.title")) as? String ?? "?")")
    if let probe = candidate.probe {
        // The video check needs a playing video.
        _ = try? await view.evaluateJavaScript("document.querySelector('video')?.play()")
        await wait(1)
        result.page = (try? await view.evaluateJavaScript(probe)) as? Bool ?? false
        if candidate.name.hasPrefix("uBlock"), result.page == false {
            // Rule sets compile on first use; give them a moment and load again.
            await wait(8)
            loader.done = false
            view.loadHTMLString(testPage, baseURL: URL(string: "https://example.com/extension-matrix?again")!)
            _ = await waitUntil(15) { loader.done }
            await wait(3)
            step("ad script: \((try? await view.evaluateJavaScript("window.__adScript")) as? String ?? "?")")
            result.page = (try? await view.evaluateJavaScript(probe)) as? Bool ?? false
        }
    }

    // The toolbar popup, in the extension's own configuration.
    let manifest = webExtension.manifest
    let action = (manifest["action"] ?? manifest["browser_action"]) as? [String: Any]
    if let popup = action?["default_popup"] as? String, let base = context.webViewConfiguration {
        let popupView = WKWebView(frame: NSRect(x: 0, y: 0, width: 380, height: 560), configuration: base)
        window.contentView = popupView
        let popupLoader = Loader()
        popupView.navigationDelegate = popupLoader
        popupView.load(URLRequest(url: URL(string: popup.hasPrefix("/") ? String(popup.dropFirst()) : popup, relativeTo: context.baseURL)!.absoluteURL))
        _ = await waitUntil(10) { popupLoader.done }
        await wait(3)
        let rendered = try? await popupView.evaluateJavaScript(
            "(() => { const b = document.body; if (!b) return false; const r = b.getBoundingClientRect(); return (b.innerText.trim().length > 0 || b.querySelector('img, svg, canvas, input, button') !== null) && r.height > 10; })()"
        ) as? Bool
        result.popup = rendered ?? false
    }

    result.errors += context.errors.map { "Context: \($0.localizedDescription)" }
    controller.didCloseTab(tab, windowIsClosing: true)
    controller.didCloseWindow(matrixWindow)
    try? controller.unload(context)
    withExtendedLifetime(delegate) {}
    window.contentView = NSView()
    return result
}

func cell(_ value: Bool?) -> String {
    switch value {
    case true?: "✅"
    case false?: "❌"
    case nil: "—"
    }
}

/// Written after the table; keep it in step with what the run finds.
let notes = """

## What Wake adds for these to work

Without Wake's compatibility layer (`Wake/Features/Extensions/ExtensionCompat.swift`, `shared/scripts/extension-compat*.js`), the same run had 9 extensions whose background stopped at startup on an API WebKit lacks or checks more strictly than Chrome. The layer is added to the unpacked copy at install, update and launch, and only fills gaps:

- `chrome.notifications`, `chrome.idle`, `storage.managed`, `runtime.onUpdateAvailable`, `webNavigation.onHistoryStateUpdated` / `onCreatedNavigationTarget`, `scripting.ExecutionWorld`, `webRequest.*Options`, `action.setBadgeTextColor` / `getUserSettings` as harmless stand-ins (notifications don't show).
- `permissions.contains` answers false for permissions WebKit doesn't know instead of throwing; `ws://` filters are dropped from `webRequest` listeners; redirect and header fields Chrome always fills are filled.
- `declarativeNetRequest` updates run one at a time, remove before add, and drop single rules WebKit rejects instead of failing the whole update.
- `requestIdleCallback` in backgrounds, pages and content scripts (Safari has none).
- Extension pages and backgrounds identify as Chrome in the user agent: Bitwarden picks its code path by browser and stopped without one.

Two runner details that also apply to Wake: WebKit only injects into pages that share the extension controller's website data store (Wake uses `.default()` for both), and an extension's declarativeNetRequest rules start blocking a few seconds after it loads, so the very first page after launch can slip through.

## Known limits

- **1Password**: its background needs WebAssembly, which WebKit doesn't run in an extension's background here ("WASM is not initialized"). 1Password's own Safari app works with WebKit browsers that support native messaging; Wake doesn't yet.
- **Tampermonkey**: adds `tabs.onUpdated` after startup, which WebKit refuses for non-persistent backgrounds. Violentmonkey works.
- **Stylus, Violentmonkey, Raindrop**: WebKit rejects an empty `commands` entry in their manifests (a warning; the rest works). Stylus and Violentmonkey also ask for files missing from their own packages.
- **Grammarly**: works on the page; its errors are its own logging while signed out.
- **Loom**: its popup renders nothing until you sign in.
- **ClearURLs, uBlock Origin (MV2)**: not served by the Chrome Web Store any more.
"""

@MainActor
func run() async {
    let only = Set(CommandLine.arguments.dropFirst())
    let list = only.isEmpty ? candidates : candidates.filter { only.contains($0.id) || only.contains($0.name) }
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 760), styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = NSView()
    window.orderFrontRegardless()

    var results: [Result] = []
    for candidate in list {
        print("…  \(candidate.name)", terminator: "")
        fflush(stdout)
        let result = await test(candidate, window: window)
        results.append(result)
        let summary = !result.downloaded ? "not downloaded" : !result.loads ? "doesn't load" : "loads"
        if ProcessInfo.processInfo.environment["MATRIX_DEBUG"] != nil { result.errors.forEach { print("     \($0)") } }
        print("\r\(result.loads ? "ok" : "--")  \(candidate.name) \(result.version): \(summary), page \(cell(result.page)), popup \(cell(result.popup)), \(result.errors.count) error(s)")
    }

    var lines = [
        "# Extension matrix",
        "",
        "Generated by `Scripts/extension-matrix/run.sh` on \(Date().formatted(date: .abbreviated, time: .omitted)), macOS \(ProcessInfo.processInfo.operatingSystemVersionString).",
        "Each extension is the current Chrome Web Store version, loaded the way Wake loads it, in its own controller.",
        "",
        "Loads: WebKit accepted the manifest and started it. Page: an extension-specific check on a test page (— where there's no visible effect to check). Popup: its toolbar popup rendered content.",
        "",
        "| Extension | Version | MV | Loads | Page | Popup | Notes |",
        "|---|---|---|---|---|---|---|",
    ]
    for result in results {
        let loads = result.downloaded ? cell(result.loads) : "not served"
        let notes = ([result.note].compactMap(\.self) + result.errors.prefix(3).map { $0.replacingOccurrences(of: "|", with: "/") }).joined(separator: "<br>")
        lines.append("| \(result.name) | \(result.version) | \(result.manifestVersion) | \(loads) | \(cell(result.page)) | \(cell(result.popup)) | \(notes) |")
    }
    let report = lines.joined(separator: "\n") + "\n" + notes
    if only.isEmpty {
        try? report.write(to: URL(fileURLWithPath: "docs/EXTENSION_MATRIX.md"), atomically: true, encoding: .utf8)
        print("Wrote docs/EXTENSION_MATRIX.md")
    } else {
        print(report)
    }
    exit(0)
}

Task { @MainActor in await run() }
NSApplication.shared.run()
