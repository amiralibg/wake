import SwiftUI

extension View {
    /// Right-click on the window itself (the gaps around and between pages): Wake's
    /// window-level actions, the way Zen and Arc offer theme and layout there.
    func windowContextMenu() -> some View {
        contextMenu { WindowMenu() }
    }
}

private struct WindowMenu: View {
    @Environment(BrowserModel.self) private var browser

    var body: some View {
        item(.newColumn)
        item(.newThread)
        item(.reopenColumn)
        Divider()
        item(.editTheme, "Edit Theme…")
        item(.zen, browser.isZen ? "Leave Zen" : "Enter Zen")
        item(.showAllColumns, "Show All Columns")
        Divider()
        item(.moments, "Show Moments")
        item(.history, "Show History")
        Divider()
        item(.extensions, "Extensions…")
        item(.settings, "Settings…")
    }

    @ViewBuilder
    private func item(_ command: WakeCommand, _ title: String? = nil) -> some View {
        Button(title ?? command.title) { command.perform(in: browser) }
            .keyboardShortcut(ShortcutStore.shared.combo(for: command)?.keyboardShortcut)
            .disabled(!command.isAvailable(in: browser))
    }
}
