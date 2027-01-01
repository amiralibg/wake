import SwiftUI

/// Pages as columns laid left to right (Niri-style). One column fills the stage,
/// two split it, and more scroll. The strip slides so the focused column is in view.
struct TrailView: View {
    let trail: TrailModel
    let isInteractive: Bool
    /// Vertical scrolling in a page (the reader is reading).
    var onPageScroll: () -> Void = {}

    @Environment(AppearanceSettings.self) private var appearance
    @Environment(\.isZen) private var isZen

    var body: some View {
        GeometryReader { proxy in
            let usable = max(1, proxy.size.width - outerInset * 2)
            let fractions = computeFractions(usable: usable, stageHeight: proxy.size.height)
            let geometry = TrailGeometry(
                stageWidth: proxy.size.width,
                gap: appearance.gap,
                inset: outerInset,
                columnsPerScreen: appearance.pageWidth.columnsPerScreen,
                customFractions: fractions,
                minimums: trail.columns.map { trail.siteMinimumWidth(of: $0) }
            )
            TrailStage(
                trail: trail,
                geometry: geometry,
                stageHeight: proxy.size.height,
                outerInset: outerInset,
                gap: appearance.gap
            )
            .onChange(of: geometry, initial: true) { _, new in trail.geometry = new }
            // While an edge is dragged the columns track the pointer exactly.
            .animation(trail.isResizing ? nil : .trail, value: geometry)
        }
        .background(TrailGestureRouter(trail: trail, isEnabled: isInteractive, onPageScroll: onPageScroll))
        .padding(.top, isZen ? outerInset : 4)
        .padding(.bottom, outerInset)
    }

    /// Computes each column's width fraction in O(N) instead of scanning for companions per column.
    private func computeFractions(usable: CGFloat, stageHeight: CGFloat) -> [CGFloat?] {
        let columns = trail.columns
        var raw: [CGFloat?] = columns.map { page in
            if let device = page.device {
                let room = max(DeviceFrame.minColumnWidth, usable - Metrics.minColumnWidth - appearance.gap)
                return device.columnWidth(stageHeight: stageHeight, maxWidth: room) / usable
            }
            return trail.widthFraction(of: page)
        }
        // A page with DevTools or a preview right after it takes the rest of the stage.
        for index in columns.indices where raw[index] == nil {
            let page = columns[index]
            var next = index + 1
            var taken: CGFloat = 0
            while next < columns.count, trail.isCompanion(columns[next], of: page) {
                taken += (raw[next] ?? 0.5) * usable + appearance.gap
                next += 1
            }
            if taken > 0 {
                let rest = usable - taken
                if rest >= Metrics.minColumnWidth { raw[index] = rest / usable }
            }
        }
        return raw
    }

    /// Zen drops the chrome margins: pages sit half a gap from the window edge.
    private var outerInset: CGFloat {
        isZen ? appearance.gap / 2 : Metrics.stageInset
    }
}

/// Renders the columns at the current scroll offset. Separated from `TrailView` so
/// 60–120 Hz trackpad drag offsets don't rebuild `TrailGeometry` or re-run site width rules.
private struct TrailStage: View {
    let trail: TrailModel
    let geometry: TrailGeometry
    let stageHeight: CGFloat
    let outerInset: CGFloat
    let gap: CGFloat

    var body: some View {
        let columns = trail.columns
        let offset = trail.dragOffset
            ?? trail.restingOffset.map(geometry.clamped)
            ?? geometry.targetOffset(focusing: trail.focusedIndex, span: trail.focusSpan)
        let isResizable = columns.count > 1
        let stageIDs = onStage(columns: columns, offset: offset)
        ZStack(alignment: .topLeading) {
            ForEach(Array(columns.enumerated()), id: \.element.id) { index, page in
                TrailColumn(
                    page: page,
                    isFocused: index == trail.focusedIndex,
                    onFocus: { trail.focus(index) },
                    onClose: { trail.close(page) }
                )
                .frame(width: geometry.width(of: index), height: stageHeight)
                .overlay(alignment: .leading) {
                    if isResizable, page.device == nil {
                        edgeHandle(page, .leading, outside: index == 0 ? outerInset : gap / 2)
                    }
                }
                .overlay(alignment: .trailing) {
                    if isResizable, page.device == nil {
                        edgeHandle(page, .trailing, outside: index == columns.count - 1 ? outerInset : gap / 2)
                    }
                }
                .offset(x: geometry.x(of: index) - offset)
                .transition(.asymmetric(
                    insertion: .scale(scale: 0.92, anchor: .leading).combined(with: .opacity),
                    removal: .scale(scale: 0.9).combined(with: .opacity)
                ))
            }
        }
        .frame(width: geometry.stageWidth, height: stageHeight, alignment: .topLeading)
        .onChange(of: stageIDs, initial: true) { _, ids in trail.setOnStage(ids) }
    }

    /// Columns on the stage, or within a quarter stage of it (the next one to slide
    /// in). Everything else is off to the side and can let WebKit throttle it.
    private func onStage(columns: [BrowserPage], offset: CGFloat) -> Set<BrowserPage.ID> {
        let indices = geometry.indices(onStageAt: offset, margin: geometry.stageWidth / 4)
        var ids = Set<BrowserPage.ID>()
        ids.reserveCapacity(indices.count)
        for index in indices where columns.indices.contains(index) {
            ids.insert(columns[index].id)
        }
        return ids
    }

    private func edgeHandle(_ page: BrowserPage, _ edge: TrailModel.Edge, outside: CGFloat) -> some View {
        ColumnEdgeHandle(edge: edge, outside: outside) {
            trail.beginResize(page, edge: edge)
        } onDrag: { delta in
            trail.resize(by: delta)
        } onEnd: {
            trail.endResize()
        } onReset: {
            trail.resetWidth(of: page)
        }
    }
}

/// One edge of a column, like the edge of a window: drag it to make just this
/// column wider or narrower (its neighbours slide, the trail scrolls if needed);
/// double-click to go back to the default width. The zone reaches a few points
/// into the card and out to the middle of the gap, so each side of a gap belongs
/// to the column it touches. A pill hugging the edge shows what will move.
private struct ColumnEdgeHandle: View {
    let edge: TrailModel.Edge
    /// How far the zone reaches outside the card (half the gap, or the stage margin).
    let outside: CGFloat
    let onBegin: () -> Void
    let onDrag: (CGFloat) -> Void
    let onEnd: () -> Void
    let onReset: () -> Void

    @State private var isHovering = false
    @State private var isDragging = false

    /// Inside the card: small, so the page keeps its own edge clicks.
    private let inside: CGFloat = 4
    /// Keeps clear of the window's own resize zone at the stage ends.
    private var reach: CGFloat { max(3, min(outside, 12) - 3) }

    var body: some View {
        let width = inside + reach
        ZStack(alignment: edge == .leading ? .trailing : .leading) {
            Color.clear
            Capsule()
                .fill(isDragging ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.45)))
                .frame(width: 4, height: isDragging ? 72 : 48)
                .shadow(color: .black.opacity(0.2), radius: 3)
                // Hugs the card, a little way into the gap.
                .offset(x: pillOffset)
                .opacity(isHovering || isDragging ? 1 : 0)
        }
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .contentShape(.rect)
        .offset(x: edge == .leading ? -reach : reach)
        .onHover { inside in
            withAnimation(.hover) { isHovering = inside }
            if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    if !isDragging {
                        withAnimation(.hover) { isDragging = true }
                        onBegin()
                    }
                    onDrag(value.translation.width)
                }
                .onEnded { _ in
                    withAnimation(.hover) { isDragging = false }
                    onEnd()
                }
        )
        .onTapGesture(count: 2, perform: onReset)
        // The gap between pages is the window: right-click there gives the window menu.
        .windowContextMenu()
        .help("Drag to resize this column · double-click to reset")
        .accessibilityLabel(edge == .leading ? "Column left edge" : "Column right edge")
    }

    /// The pill starts flush with the card edge on the inside; move it just past
    /// the edge into the gap.
    private var pillOffset: CGFloat {
        let gapSide = min(reach, 5) - 2
        return edge == .leading ? -(inside + gapSide) : inside + gapSide
    }
}
