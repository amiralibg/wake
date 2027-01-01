import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The toolbar's downloads button. It's only there when there's something to say:
/// while a download runs, until you've looked at what finished, and while its list
/// is open (⌥⌘L).
struct DownloadsCapsule: View {
    @Environment(BrowserModel.self) private var browser
    private let store = DownloadStore.shared

    var body: some View {
        @Bindable var browser = browser
        let running = store.running
        if !running.isEmpty || store.hasNews || browser.isDownloadsOpen {
            Button { browser.isDownloadsOpen.toggle() } label: {
                ZStack {
                    if !running.isEmpty {
                        ProgressRing(fraction: store.fraction)
                            .frame(width: 20, height: 20)
                    }
                    Image(systemName: running.isEmpty ? "arrow.down.circle" : "arrow.down")
                        .font(.system(size: running.isEmpty ? 14 : 9, weight: running.isEmpty ? .regular : .bold))
                        .foregroundStyle(store.hasNews && running.isEmpty ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                }
                .frame(width: 34, height: 28)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 2)
            .frame(height: Metrics.capsuleHeight)
            .glassSurface(Capsule())
            .help(help(running))
            .accessibilityLabel(help(running))
            .popover(isPresented: $browser.isDownloadsOpen, arrowEdge: .bottom) {
                DownloadsList()
                    .environment(browser)
                    .onAppear(perform: store.markSeen)
                    .onDisappear(perform: store.markSeen)
            }
            .transition(.scale(scale: 0.6).combined(with: .opacity))
        }
    }

    private func help(_ running: [DownloadItem]) -> String {
        switch running.count {
        case 0: "Downloads"
        case 1: "Downloading \(running[0].name)"
        default: "Downloading \(running.count) files"
        }
    }
}

/// Fills as the download goes; turns while the size isn't known.
private struct ProgressRing: View {
    let fraction: Double?
    @State private var turns = false

    var body: some View {
        ZStack {
            Circle().stroke(.primary.opacity(0.14), lineWidth: 2)
            Circle()
                .trim(from: 0, to: fraction.map { max(0.03, $0) } ?? 0.25)
                .stroke(.tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(fraction == nil && turns ? 270 : -90))
                .animation(fraction == nil ? .linear(duration: 1).repeatForever(autoreverses: false) : .linear(duration: 0.25), value: turns)
                .animation(.linear(duration: 0.25), value: fraction)
        }
        .onAppear { turns = true }
    }
}

struct DownloadsList: View {
    @Environment(BrowserModel.self) private var browser
    private let store = DownloadStore.shared

    var body: some View {
        VStack(spacing: 0) {
            if store.items.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("No downloads yet")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 110)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(store.items) { DownloadRow(item: $0) }
                    }
                    .padding(6)
                }
                .frame(maxHeight: 400)
                .fixedSize(horizontal: false, vertical: store.items.count <= 7)
            }
            Divider()
            HStack {
                Button("Open Downloads Folder", action: store.showFolder)
                Spacer()
                Button("Clear List", action: store.clear)
                    .disabled(store.items.allSatisfy(\.isRunning))
                    .help("Empties this list. The files stay.")
            }
            .buttonStyle(.borderless)
            .font(.system(size: 12))
            .padding(.horizontal, 14)
            .frame(height: 38)
        }
        .frame(width: 340)
    }
}

private struct DownloadRow: View {
    let item: DownloadItem
    private let store = DownloadStore.shared
    @State private var isHovering = false

    var body: some View {
        let isMissing = item.isMissing
        HStack(spacing: 10) {
            Image(nsImage: icon)
                .resizable()
                .frame(width: 28, height: 28)
                .opacity(item.state == .finished && !isMissing ? 1 : 0.55)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if item.isRunning {
                    ProgressView(value: item.fraction)
                        .progressViewStyle(.linear)
                        .controlSize(.small)
                }
                Text(status(isMissing))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(isFailed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            action(isMissing)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.primary.opacity(isHovering ? 0.06 : 0))
        }
        .contentShape(.rect)
        .onHover { isHovering = $0 }
        .onTapGesture(perform: item.open)
        .help(item.movedElsewhere ?? "")
        // Drag the file out to Finder, a message or a page's upload field.
        .onDrag {
            guard item.state == .finished, !isMissing, let file = item.file else { return NSItemProvider() }
            return NSItemProvider(contentsOf: file) ?? NSItemProvider()
        }
        .contextMenu {
            if item.state == .finished {
                Button("Open", action: item.open).disabled(isMissing)
                Button("Show in Finder", action: item.showInFinder).disabled(isMissing)
            }
            if let source = item.source {
                Button("Copy Link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(source.absoluteString, forType: .string)
                }
            }
            Divider()
            Button(item.isRunning ? "Cancel and Remove" : "Remove from List") { store.remove(item) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Open", item.open)
    }

    @ViewBuilder private func action(_ isMissing: Bool) -> some View {
        if item.isRunning {
            rowButton("xmark", "Cancel", item.cancel)
        } else if item.canRetry {
            rowButton("arrow.clockwise", "Try Again") { store.retry(item) }
        } else if item.state == .finished, !isMissing {
            rowButton("magnifyingglass", "Show in Finder", item.showInFinder)
        }
    }

    private func rowButton(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel("\(label): \(item.name)")
    }

    private var icon: NSImage {
        if item.state == .finished, let file = item.file, FileManager.default.fileExists(atPath: file.path) {
            return NSWorkspace.shared.icon(forFile: file.path)
        }
        let type = UTType(filenameExtension: (item.name as NSString).pathExtension) ?? .data
        return NSWorkspace.shared.icon(for: type)
    }

    private var isFailed: Bool {
        if case .failed = item.state { return true }
        return false
    }

    private func status(_ isMissing: Bool) -> String {
        switch item.state {
        case .running:
            let done = Self.size(item.received)
            guard item.total > 0 else { return item.received > 0 ? done : "Starting…" }
            let amount = "\(done) of \(Self.size(item.total))"
            guard item.speed > 1_000 else { return amount }
            let left = Double(item.total - item.received) / item.speed
            return "\(amount) · \(Self.time(left)) left"
        case .finished:
            if item.movedElsewhere != nil, !isMissing { return "In Downloads: couldn't save where you chose" }
            return isMissing ? "Moved or deleted" : [Self.size(item.received), item.source?.host()].compactMap(\.self).joined(separator: " · ")
        case .cancelled: return "Cancelled"
        case .failed(let reason): return reason
        }
    }

    private static func size(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file)) }

    private static func time(_ seconds: Double) -> String {
        Duration.seconds(max(1, seconds.rounded())).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 1))
    }
}
