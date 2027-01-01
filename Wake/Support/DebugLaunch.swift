#if DEBUG
import AppKit
import WebKit

/// Debug builds only: `-WakeDebugShow <what>` opens one screen by itself after launch,
/// so it can be checked or screenshotted without driving the keyboard or mouse.
///
/// - `extensions`: Settings ▸ Extensions
/// - `appearance`: Settings ▸ Appearance
/// - `look:<setting>=<value>`: change one appearance setting live (`islands=solid`,
///   `opacity=0.8`, `transparency=0.6`, `backdrop=solid`, `theme=light`, `preset=midnight`)
/// - `theme`: the theme editor
/// - `palette`, `deck`, `find`, `close`: open ⌘K, the Deck or find in page; close them all
/// - `popup`: the first enabled extension's toolbar popup
/// - `open:<url>`: a new column
/// - `store:<chrome|edge|firefox>:<id>`: install from a store
/// - `import:<browser>`: import every extension a browser has
/// - `updates`: check for updates now
/// - `install:<path>`: the install sheet for a package or folder
/// - `menu`: the toolbar's extensions menu
/// - `access:<onClick|thisSite|allSites>`: the first extension's site access for the
///   focused page
/// - `wait:<seconds>`: pause before the next step
/// - `thread`, `closecolumn`, `reopen`, `location` (⌘L), `do:<command>`: run that command
/// - `type:<text>`: type in the open palette and log the list
/// - `snap:<name>`: draw the windows to files
/// - `state`, `downloads`: log the focused column, the downloads
/// - `reload`: reload the focused page
/// - `background`: start each extension's background and log errors
/// - `probe`: log whether the test fixture's content script ran in the focused page
@MainActor
enum DebugLaunch {
    /// When the last timed step started, for `elapsed(_:)`.
    static var debugMark: Date?

    /// Logs how long since the last timed step began.
    static func elapsed(_ what: String) {
        guard let mark = debugMark else { return }
        note("\(what) after \(Int(Date().timeIntervalSince(mark) * 1000)) ms")
    }

    /// Logs a line, also appended to `<container>/tmp/wake-debug.log`, which scripts read
    /// (the unified log hides NSLog lines from `log show` on some systems).
    static func note(_ line: String) {
        NSLog("Wake debug: %@", line)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("wake-debug.log")
        let data = Data("\(Date().formatted(.iso8601)) \(line)\n".utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }

    /// Several steps run in order when separated by `;;` (`open:<url>;;wait:4;;menu`).
    static func run() {
        guard let value = UserDefaults.standard.string(forKey: "WakeDebugShow") else { return }
        Task {
            // The window can come up after launch finishes; wait for it (up to 15 s).
            var browser = BrowserModel.active
            for _ in 0..<30 where browser == nil {
                try? await Task.sleep(for: .milliseconds(500))
                browser = BrowserModel.active
            }
            guard let browser else { return note("no window for \(value)") }
            for what in value.components(separatedBy: ";;") { await handle(what, browser) }
        }
    }

    private static func handle(_ what: String, _ browser: BrowserModel) async {
        switch what {
        case "extensions":
            debugMark = .now
            browser.showSettings(.extensions)
        case let value where value.hasPrefix("settings:"):
            // settings:<section>, timed like `extensions`.
            if let section = SettingsSection.allCases.first(where: { "\($0)" == value.dropFirst(9) }) {
                debugMark = .now
                browser.showSettings(section)
            }
        case "appearance":
            browser.showSettings(.appearance)
        case "theme":
            browser.showThemeEditor()
        case "practice":
            LearnGuide.shared.restart()
        case "palette":
            browser.showPalette()
        case "deck":
            browser.openDeck()
        case "find":
            browser.showFind()
        case "close":
            browser.hidePalette()
            browser.hideSettings()
            browser.hideFind()
        case let value where value.hasPrefix("look:"):
            let pair = value.dropFirst(5).split(separator: "=", maxSplits: 1).map(String.init)
            guard pair.count == 2, let look = AppearanceSettings.debugCurrent else { return note("look: bad step \(value)") }
            switch pair[0] {
            case "islands": IslandStyle(rawValue: pair[1]).map { look.islandStyle = $0 }
            case "opacity": Double(pair[1]).map { look.glassOpacity = $0 }
            case "transparency": Double(pair[1]).map { look.windowTransparency = $0 }
            case "backdrop": BackdropStyle(rawValue: pair[1]).map { look.backdrop = $0 }
            case "theme": ThemePreference(rawValue: pair[1]).map { look.theme = $0 }
            case "preset": ThemePreset(rawValue: pair[1]).map { look.apply($0) }
            default: note("look: unknown setting \(pair[0])")
            }
            note("look \(pair[0])=\(pair[1]): islands=\(look.islandStyle.rawValue) opacity=\(look.glassOpacity) transparency=\(look.windowTransparency) preset=\(look.preset?.rawValue ?? "custom")")
        case let value where value.hasPrefix("shot:"):
            // Marks a moment for an outside script to screenshot.
            note("shot \(value.dropFirst(5))")
        case "menu":
            browser.showsExtensionsMenu = true
        case let value where value.hasPrefix("wait:"):
            try? await Task.sleep(for: .seconds(Double(value.dropFirst(5)) ?? 1))
        case "background":
            // Starts every enabled extension's background content and logs what happens.
            if #available(macOS 15.4, *) {
                for item in ExtensionLibrary.shared.enabled {
                    guard let context = item.context else {
                        note("background \(item.name): not loaded \(item.problems)")
                        continue
                    }
                    let error: String? = await withCheckedContinuation { done in
                        context.loadBackgroundContent { done.resume(returning: $0?.localizedDescription) }
                    }
                    note("background \(item.name): \(error ?? "ok") problems=\(item.problems) mv=\(item.webExtension.manifestVersion)")
                }
            }
        case "swdata":
            // Service worker registrations and other data the page store keeps for extensions.
            let records = await WKWebsiteDataStore.default().dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
            for record in records {
                note("data \(record.displayName) \(record.dataTypes.sorted())")
            }
            note("data records: \(records.count)")
        case let value where value.hasPrefix("swclear:"):
            let host = String(value.dropFirst(8))
            let store = WKWebsiteDataStore.default()
            let records = await store.dataRecords(ofTypes: [WKWebsiteDataTypeServiceWorkerRegistrations])
            let matching = records.filter { $0.displayName.lowercased().contains(host.lowercased()) }
            await store.removeData(ofTypes: [WKWebsiteDataTypeServiceWorkerRegistrations], for: matching)
            note("swclear \(host): removed \(matching.count)")
        case let value where value.hasPrefix("toggle:"):
            // Turns the named extension off and on again.
            let name = String(value.dropFirst(7))
            if #available(macOS 15.4, *), let item = ExtensionLibrary.shared.items.first(where: { $0.name.hasPrefix(name) }) {
                ExtensionLibrary.shared.setEnabled(item, false)
                try? await Task.sleep(for: .seconds(1))
                ExtensionLibrary.shared.setEnabled(item, true)
                note("toggled \(item.name)")
            }
        case let value where value.hasPrefix("remove:"):
            // Removes every extension whose name starts with this.
            let name = String(value.dropFirst(7))
            if #available(macOS 15.4, *) {
                for item in ExtensionLibrary.shared.items where item.name.hasPrefix(name) {
                    ExtensionLibrary.shared.remove(item)
                    note("removed \(item.name)")
                }
            }
        case let value where value.hasPrefix("grants:"):
            // What WebKit has granted the named extension, and its status for the focused page.
            let name = String(value.dropFirst(7))
            if #available(macOS 15.4, *), let item = ExtensionLibrary.shared.items.first(where: { $0.name.hasPrefix(name) }), let context = item.context {
                let url = browser.webPage?.url
                note("grants \(item.name) mode=\(item.record.siteAccess) allowed=\(item.record.allowedSites) optional=\(item.record.grantedMatchPatterns): granted=\(context.grantedPermissionMatchPatterns.map { "\($0.key.string)" }.sorted()) denied=\(context.deniedPermissionMatchPatterns.map { "\($0.key.string)" }.sorted()) status(\(url?.absoluteString ?? "-"))=\(url.map { context.permissionStatus(for: $0).rawValue } ?? 99) allURLs=\(context.hasAccessToAllURLs) allHosts=\(context.hasAccessToAllHosts) requested=\(item.webExtension.allRequestedMatchPatterns.map(\.string).sorted())")
            }
        case "closepopups":
            if #available(macOS 15.4, *) {
                for item in ExtensionLibrary.shared.enabled {
                    ExtensionLibrary.shared.action(of: item, in: browser)?.closePopup()
                }
            }
        case "location":
            browser.showPalette(target: .currentColumn)
        case "thread":
            browser.newThread()
            browser.hidePalette()
        case "closecolumn":
            browser.trail.closeFocused()
        case "reopen":
            browser.trail.reopenClosed()
        case "state":
            // The focused column and the trail around it.
            let page = browser.webPage
            note("state columns=\(browser.trail.columns.count) address=\(page?.address?.absoluteString ?? "-") title=\(page?.displayTitle ?? "-") failure=\(page?.failure?.title ?? "none") back=\(page?.canGoBack ?? false) zoom=\(page?.zoom ?? 0) muted=\(page?.isMuted ?? false)")
        case let value where value.hasPrefix("sheet:"):
            // sheet:<button title>[|<field text>…]: logs the sheet on the window, fills its
            // fields in order and presses the button.
            let parts = value.dropFirst(6).split(separator: "|").map(String.init)
            // File and print panels draw in another process: there's nothing to press.
            if let panel = browser.window?.attachedSheet as? NSSavePanel { note("sheet: file panel"); return panel.cancel(nil) }
            guard let sheet = browser.window?.attachedSheet, let content = sheet.contentView else { return note("sheet: none") }
            func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
            let all = views(content)
            let fields = all.compactMap { $0 as? NSTextField }.filter(\.isEditable)
            note("sheet: \(all.compactMap { $0 as? NSTextField }.filter { !$0.isEditable && !$0.stringValue.isEmpty }.map(\.stringValue)) buttons=\(all.compactMap { $0 as? NSButton }.map(\.title)) fields=\(fields.count)")
            for (field, text) in zip(fields, parts.dropFirst()) { field.stringValue = text }
            all.compactMap { $0 as? NSButton }.first { $0.title == parts.first }?.performClick(nil)
        case let value where value.hasPrefix("js:"):
            // js:<statement>, without waiting for it: for calls that open a dialog.
            _ = try? await browser.webPage?.webView.evaluateJavaScript("setTimeout(() => { \(value.dropFirst(3)) }, 0); 0")
        case let value where value.hasPrefix("snap:"):
            // snap:<name>: draws every open window to <container>/tmp/<name>-<n>.png, on
            // screen or not. Glass and web pages come out blank.
            for (index, window) in NSApp.windows.filter({ $0.isVisible && $0.frame.height > 60 }).enumerated() {
                guard let view = window.contentView?.superview ?? window.contentView,
                      let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: image)
                let file = FileManager.default.temporaryDirectory.appending(path: "\(value.dropFirst(5))-\(index).png")
                try? image.representation(using: .png, properties: [:])?.write(to: file)
                note("snap \(file.lastPathComponent) \(Int(view.bounds.width))x\(Int(view.bounds.height))")
            }
        case let value where value.hasPrefix("seed:"):
            // seed:<n>: made-up history, to time the address bar against a big one.
            let count = Int(value.dropFirst(5)) ?? 1000
            let sites = ["github.com", "www.youtube.com", "gitlab.example", "news.ycombinator.com", "developer.apple.com", "www.wikipedia.org"]
            let visits = (0..<count).map { n in
                HistoryStore.ImportedVisit(url: URL(string: "https://\(sites[n % sites.count])/topic/\(n)")!, title: "Topic \(n) on \(sites[n % sites.count])",
                                           lastVisit: .now.addingTimeInterval(-Double(n) * 600), visitCount: n % sites.count == 0 ? 5 : 1)
            }
            note("seeded \(await HistoryStore.shared.importVisits(visits, source: "Seed"))")
        case "crash":
            // Takes the page's process down, as a crash would.
            _ = browser.webPage?.webView.perform(NSSelectorFromString("_killWebContentProcess"))
        case "canceldl":
            DownloadStore.shared.running.forEach(DownloadStore.shared.remove)
        case "trust":
            if case .certificate(let host)? = browser.webPage?.failure?.kind { browser.webPage?.trustCertificate(of: host) }
        case "printpdf":
            // The same operation as ⌘P, saved to <container>/tmp/print.pdf.
            guard let view = browser.webPage?.webView, let window = view.window else { return }
            let info = NSPrintInfo.shared.copy() as! NSPrintInfo
            info.jobDisposition = .save
            info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = FileManager.default.temporaryDirectory.appending(path: "print.pdf")
            let operation = view.printOperation(with: info)
            operation.view?.frame = view.bounds
            operation.showsPrintPanel = false
            operation.showsProgressPanel = false
            operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        case "downloads":
            for item in DownloadStore.shared.items.prefix(6) {
                note("download \(item.name) \(item.state) \(item.received)/\(item.total) file=\(item.file?.path ?? "-")")
            }
        case let value where value.hasPrefix("do:"):
            // do:<command>, as its menu item or ⌘K would run it.
            WakeCommand(rawValue: String(value.dropFirst(3)))?.perform(in: browser)
        case let value where value.hasPrefix("type:"):
            // type:<text>, into the open palette; logs the list and how long it took.
            debugMark = .now
            browser.palette.query = String(value.dropFirst(5))
            let items = browser.palette.sections.flatMap(\.items).map(\.id)
            elapsed("typed “\(browser.palette.query)” completion=\(browser.palette.completion ?? "-") \(items.prefix(6))")
        case "reload":
            browser.webPage?.reload()
        case let value where value.hasPrefix("pagejs:"):
            // pagejs:<async JS body returning a value>, run in the focused page's own world.
            do {
                let result = try await browser.webPage?.webView.callAsyncJavaScript(String(value.dropFirst(7)), contentWorld: .page)
                note("pagejs: \(result.map { "\($0)" } ?? "nil")")
            } catch {
                note("pagejs threw: \(error)")
            }
        case "probe":
            let state = try? await browser.webPage?.webView.evaluateJavaScript("document.documentElement.dataset.wakeTestExtension || 'absent'")
            note("probe \(browser.webPage?.url?.absoluteString ?? "-") content script \(state.map { "\($0)" } ?? "?")")
        case let value where value.hasPrefix("access:"):
            let choice = String(value.dropFirst("access:".count))
            if #available(macOS 15.4, *), let item = ExtensionLibrary.shared.enabled.first,
               let pick = ExtensionLibrary.SiteChoice.allCases.first(where: { "\($0)" == choice }) {
                let page = browser.webPage
                ExtensionLibrary.shared.setSiteChoice(pick, for: item, on: page?.url?.host() ?? "", page: page)
            }
        case let value where value == "popup" || value.hasPrefix("popup:"):
            // popup or popup:<name prefix>
            let name = value.hasPrefix("popup:") ? String(value.dropFirst(6)) : ""
            if #available(macOS 15.4, *),
               let item = ExtensionLibrary.shared.enabled.first(where: { name.isEmpty || $0.name.hasPrefix(name) }) {
                ExtensionLibrary.shared.performAction(item, in: browser)
            }
        case let value where value.hasPrefix("popupjs:"):
            // popupjs:<name>|<async JS body returning a value>, run in the open popup.
            let rest = String(value.dropFirst(8))
            let parts = rest.split(separator: "|", maxSplits: 1).map(String.init)
            if #available(macOS 15.4, *), parts.count == 2,
               let item = ExtensionLibrary.shared.enabled.first(where: { $0.name.hasPrefix(parts[0]) }),
               let webView = ExtensionLibrary.shared.action(of: item, in: browser)?.popupWebView {
                do {
                    let result = try await webView.callAsyncJavaScript(parts[1], contentWorld: .page)
                    note("popupjs \(item.name): \(result.map { "\($0)" } ?? "nil")")
                } catch {
                    note("popupjs \(item.name) threw: \(error)")
                }
            }
        case let value where value.hasPrefix("popupprobe:"):
            // What the named extension's open popup shows, and its size.
            let name = String(value.dropFirst(11))
            if #available(macOS 15.4, *), let item = ExtensionLibrary.shared.enabled.first(where: { $0.name.hasPrefix(name) }),
               let action = ExtensionLibrary.shared.action(of: item, in: browser) {
                let webView = action.popupWebView
                let text = try? await webView?.evaluateJavaScript("location.href + ' | ' + document.readyState + ' | ' + document.documentElement.outerHTML.length + ' | ' + (document.body ? document.body.innerText.slice(0, 200) : 'no body')")
                note("popupprobe \(item.name): view=\(webView.map { "\($0.frame.size)" } ?? "nil") loading=\(webView?.isLoading ?? false) \(text.map { "\($0)" } ?? "?")")
            }
        case let value where value.hasPrefix("store:"):
            // store:<chrome|edge|firefox>:<id>
            let parts = value.split(separator: ":", maxSplits: 2).map(String.init)
            if #available(macOS 15.4, *), parts.count == 3, let store = ExtensionStore(rawValue: parts[1]) {
                ExtensionLibrary.shared.beginInstall(.store(store, id: parts[2]))
            }
        case let value where value.hasPrefix("import:"):
            // import:<browser name>: everything that browser has
            let name = String(value.dropFirst("import:".count))
            if #available(macOS 15.4, *) {
                Task {
                    let found = await Task.detached { ExtensionImporter.scan() }.value
                    let count = await ExtensionLibrary.shared.importExtensions(found.filter { $0.browser == name })
                    note("imported \(count) from \(name)")
                    browser.showSettings(.extensions)
                }
            }
        case "updates":
            if #available(macOS 15.4, *) {
                Task {
                    await ExtensionLibrary.shared.checkForUpdates()
                    note(ExtensionLibrary.shared.lastUpdateSummary ?? "")
                    browser.showSettings(.extensions)
                }
            }
        case let value where value.hasPrefix("open:"):
            if let url = URL(string: String(value.dropFirst("open:".count))) {
                browser.hidePalette()
                browser.trail.open(url)
            }
        case let value where value.hasPrefix("install:"):
            if #available(macOS 15.4, *) {
                ExtensionLibrary.shared.beginInstall(.file(URL(fileURLWithPath: String(value.dropFirst("install:".count)))))
            }
        default:
            break
        }
    }
}
#endif
