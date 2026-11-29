import AppKit
import SwiftUI

/// Empty toolbar space that drags the window and zooms on double-click,
/// since the titlebar is replaced by our own toolbar. Floating panels, which
/// have no size to zoom to, turn the double-click off.
struct WindowDragArea: NSViewRepresentable {
    var zoomsOnDoubleClick = true
    /// Right-click shows the window menu (new column, theme, Zen…). Off for pop-outs.
    var showsWindowMenu = true

    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {
        view.zoomsOnDoubleClick = zoomsOnDoubleClick
        view.showsWindowMenu = showsWindowMenu
    }

    final class DragView: NSView {
        var zoomsOnDoubleClick = true
        var showsWindowMenu = true

        @MainActor override func menu(for event: NSEvent) -> NSMenu? {
            showsWindowMenu ? CommandMenuItem.windowMenu() : nil
        }

        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 && zoomsOnDoubleClick {
                window?.performZoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }
}
