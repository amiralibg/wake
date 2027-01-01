import AppKit
import WebKit

/// The web view every page column uses. Fills in WebKit's right-click menu with Wake's
/// own page actions, names "window" items for what Wake does (a new column), and adds
/// extensions' items (`contextMenus` / `menus`) above Inspect Element as in Chrome.
final class BrowserWebView: WKWebView {
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        renameWindowItems(in: menu)
        if isPageMenu(menu) { addPageItems(to: menu) }
        addExtensionItems(to: menu)
    }

    private func identifier(_ item: NSMenuItem) -> String { item.identifier?.rawValue ?? "" }

    /// Wake has no windows per page: links and images open in a new column.
    private func renameWindowItems(in menu: NSMenu) {
        let titles = [
            "WKMenuItemIdentifierOpenLinkInNewWindow": "Open Link in New Column",
            "WKMenuItemIdentifierOpenImageInNewWindow": "Open Image in New Column",
            "WKMenuItemIdentifierOpenMediaInNewWindow": "Open Video in New Column",
            "WKMenuItemIdentifierOpenFrameInNewWindow": "Open Frame in New Column",
        ]
        for item in menu.items {
            if let title = titles[identifier(item)] { item.title = title }
        }
    }

    /// The menu for the page itself (a click on empty page, not a link, image,
    /// selection or field): WebKit gives it Back, Forward and Reload, little else.
    private func isPageMenu(_ menu: NSMenu) -> Bool {
        let ids = Set(menu.items.map(identifier))
        let pageOnly: Set<String> = ["WKMenuItemIdentifierReload", "WKMenuItemIdentifierGoBack", "WKMenuItemIdentifierGoForward"]
        let specific = ids.contains { $0.contains("Link") || $0.contains("Image") || $0.contains("Media") || $0.contains("Copy") || $0.contains("Paste") || $0.contains("Cut") }
        return !ids.isDisjoint(with: pageOnly) && !specific
    }

    private func addPageItems(to menu: NSMenu) {
        let reload = menu.items.lastIndex { identifier($0) == "WKMenuItemIdentifierReload" }
        var index = (reload ?? menu.items.count - 1) + 1
        func add(_ item: NSMenuItem) {
            menu.insertItem(item, at: index)
            index += 1
        }
        add(.separator())
        let browser = BrowserModel.active
        for command in [WakeCommand.saveMoment, .copyAddress, .findInPage, .printPage, .popOut] where command.isAvailable(in: browser) {
            add(CommandMenuItem(command))
        }
        add(.separator())
        for command in [WakeCommand.styleSite, .allowAdsOnSite, .editTheme] where command.isAvailable(in: browser) {
            add(CommandMenuItem(command))
        }
        if index < menu.items.count, !menu.items[index].isSeparatorItem { add(.separator()) }
    }

    private func addExtensionItems(to menu: NSMenu) {
        guard let page = navigationDelegate as? BrowserPage else { return }
        let items = Extensions.menuItems(for: page)
        guard !items.isEmpty else { return }
        let inspect = menu.items.firstIndex { identifier($0) == "WKMenuItemIdentifierInspectElement" }
        var index = inspect ?? menu.items.count
        if index > 0, !menu.items[index - 1].isSeparatorItem {
            menu.insertItem(.separator(), at: index)
            index += 1
        }
        for item in items {
            menu.insertItem(item, at: index)
            index += 1
        }
        if inspect != nil { menu.insertItem(.separator(), at: index) }
    }
}

/// A menu item that runs a Wake command in the key window, titled as the command
/// reads right now and showing its shortcut.
@MainActor
final class CommandMenuItem: NSMenuItem {
    private let command: WakeCommand

    init(_ command: WakeCommand) {
        self.command = command
        let browser = BrowserModel.active
        let opensSomething: Set<WakeCommand> = [.styleSite, .editTheme, .extensions, .settings, .printPage]
        super.init(title: command.title(in: browser) + (opensSomething.contains(command) ? "…" : ""), action: #selector(run), keyEquivalent: "")
        target = self
        if let combo = ShortcutStore.shared.combo(for: command), combo.key.count == 1 {
            keyEquivalent = combo.key
            var mask: NSEvent.ModifierFlags = []
            if combo.modifiers.contains(.command) { mask.insert(.command) }
            if combo.modifiers.contains(.option) { mask.insert(.option) }
            if combo.modifiers.contains(.shift) { mask.insert(.shift) }
            if combo.modifiers.contains(.control) { mask.insert(.control) }
            keyEquivalentModifierMask = mask
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    @objc private func run() { command.perform(in: BrowserModel.active) }

    /// The window menu as an AppKit menu, for AppKit views (the toolbar's empty space).
    /// Matches `WindowMenu`, the SwiftUI one for the gaps between pages.
    static func windowMenu() -> NSMenu {
        let menu = NSMenu()
        let browser = BrowserModel.active
        let groups: [[WakeCommand]] = [
            [.newColumn, .newThread, .reopenColumn],
            [.editTheme, .zen, .showAllColumns],
            [.moments, .history],
            [.extensions, .settings],
        ]
        for (index, group) in groups.enumerated() {
            if index > 0 { menu.addItem(.separator()) }
            for command in group where command.isAvailable(in: browser) {
                menu.addItem(CommandMenuItem(command))
            }
        }
        return menu
    }
}
