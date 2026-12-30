import SwiftUI

/// One glass island: the thread (opens the switcher) and its trail of columns.
struct ThreadIsland: View {
    @Environment(BrowserModel.self) private var browser

    private enum ColumnDisplay {
        case strip(showsTitle: Bool)
        case count
        case none
    }

    var body: some View {
        @Bindable var browser = browser
        // Narrow windows: the island gives up detail, widest first, instead of running
        // under the address bar (the toolbar offers it only the room left of centre).
        ViewThatFits(in: .horizontal) {
            island(threadTitleWidth: 160, columns: .strip(showsTitle: true))
            island(threadTitleWidth: 110, columns: .strip(showsTitle: false))
            island(threadTitleWidth: nil, columns: .strip(showsTitle: false))
            island(threadTitleWidth: nil, columns: .count)
            island(threadTitleWidth: nil, columns: .none)
        }
        .popover(isPresented: $browser.isColumnListOpen, arrowEdge: .bottom) {
            ColumnList(
                columns: browser.trail.columns,
                focusedID: browser.page?.id,
                onSelect: { id in
                    browser.isColumnListOpen = false
                    browser.trail.focus(id: id)
                },
                onClose: { browser.trail.close($0) }
            )
        }
    }

    /// `threadTitleWidth` nil: the thread button is just its icon.
    private func island(threadTitleWidth: CGFloat?, columns: ColumnDisplay) -> some View {
        HStack(spacing: 4) {
            Button { browser.isThreadSwitcherOpen.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.stack")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    if let threadTitleWidth {
                        Text(browser.thread.title)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .frame(maxWidth: threadTitleWidth, alignment: .leading)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.leading, 10)
                .padding(.trailing, 6)
                .frame(height: 28)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(threadTitleWidth == nil ? "Threads · \(browser.thread.title)" : "Threads")
            .popover(isPresented: Bindable(browser).isThreadSwitcherOpen, arrowEdge: .bottom) {
                ThreadSwitcher(isPresented: Bindable(browser).isThreadSwitcherOpen)
                    .environment(browser)
            }

            if !browser.trail.columns.isEmpty {
                switch columns {
                case .strip(let showsColumnTitle):
                    Rectangle()
                        .fill(.separator)
                        .frame(width: 1, height: 16)
                        .padding(.horizontal, 2)
                    TrailStrip(
                        columns: browser.trail.columns,
                        focusedID: browser.page?.id,
                        onSelect: browser.trail.focus(id:),
                        onClose: browser.trail.close,
                        onPin: browser.pin,
                        showsFocusedTitle: showsColumnTitle,
                        onShowAll: browser.toggleColumnList,
                        onKeepWidth: browser.keepWidthForSite(of:)
                    )
                    .padding(.trailing, 3)
                case .count:
                    Rectangle()
                        .fill(.separator)
                        .frame(width: 1, height: 16)
                        .padding(.horizontal, 2)
                    Button(action: browser.toggleColumnList) {
                        Text("\(browser.trail.columns.count)")
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .frame(height: 24)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 3)
                    .help("Show all \(browser.trail.columns.count) columns (⇧⌘A)")
                    .accessibilityLabel("Show all \(browser.trail.columns.count) columns")
                case .none:
                    EmptyView()
                }
            }
        }
        .frame(height: Metrics.capsuleHeight)
        .fixedSize(horizontal: true, vertical: false)
        .glassSurface(Capsule(), interactive: true)
    }
}
