import WebKit

/// JavaScript Wake injects into pages. Runs in `WKContentWorld.defaultClient`, isolated
/// from the page's own scripts: pages can't read or overwrite `__wake`, but it still
/// sees the DOM and its events.
@MainActor
enum WebScripts {
    static let world = WKContentWorld.defaultClient
    static let handlerName = "wake"

    private static let pageBridge = PageScriptBridge(route: .page)
    private static let developerBridge = PageScriptBridge(route: .developer)
    private static let devToolsBridge = PageScriptBridge(route: .devTools)
    private static var cachedBaseScript: WKUserScript?

    static func install(in controller: WKUserContentController) {
        controller.addUserScript(baseScript)
        controller.add(pageBridge, contentWorld: world, name: handlerName)
        // Developer-mode hooks run in the page world and report here. The handler is
        // always registered; the hooks themselves are only added in developer mode.
        controller.add(developerBridge, contentWorld: .page, name: DevScripts.handlerName)
        // Wake's DevTools column (element picker) reports here.
        controller.add(devToolsBridge, contentWorld: .page, name: DevToolsScripts.handlerName)
    }

    /// Drops the cached base script after site styles or extension store state change.
    static func invalidateBaseScript() {
        cachedBaseScript = nil
    }

    /// Link interception, the hovered link, the scroll probe, page state, scroll sync, live-chip
    /// reporters, password autofill and the extension stores' install button, in
    /// Wake's world. Cached across pages so new columns don't re-serialize JSON or
    /// rebuild the combined source string every time.
    static var baseScript: WKUserScript {
        if let cachedBaseScript { return cachedBaseScript }
        let channelParams: [String: Any] = ["channel": handlerName]
        var entries: [(SharedScript, [String: Any])] = [
            (.linkInterceptor, channelParams),
            (.linkHover, channelParams),
            (.scrollProbe, channelParams),
            (.pageState, channelParams),
            (.scrollSync, channelParams),
            (.live, channelParams),
            (.passwords, channelParams),
            (.siteStyles, ["styles": SiteStyles.shared.payload]),
        ]
        // "Add to Wake" on extension store pages; returns at once on every other site.
        if Extensions.isSupported {
            entries.append((.extensionStores, ["channel": handlerName, "state": Extensions.storeState]))
        }
        let script = WKUserScript(
            source: SharedScript.bundle(entries),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: world
        )
        cachedBaseScript = script
        return script
    }
}

/// Routes script messages to the page that sent them. Stateless, so sharing one
/// user-content controller between an opener and its popup is fine.
private final class PageScriptBridge: NSObject, WKScriptMessageHandler {
    enum Route { case page, developer, devTools }

    let route: Route

    init(route: Route = .page) {
        self.route = route
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated {
            guard let page = message.webView?.navigationDelegate as? BrowserPage else { return }
            switch route {
            case .page: page.receive(message.body)
            case .developer: page.receiveDeveloperMessage(message.body)
            case .devTools: page.receiveDevToolsMessage(message.body)
            }
        }
    }
}
