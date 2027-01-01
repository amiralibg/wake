import SwiftUI

struct PaletteRow: View {
    let item: PaletteItem
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 12) {
            icon
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(item.isPage ? 1 : 2)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            if let combo = shortcut {
                Keycaps(combo: combo)
            }
            if isSelected {
                KeyHint(item.isRefinement && SearchKeyStore.hasBraveAPIKey ? "tab" : "↩")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.tint.opacity(0.16))
            }
        }
        .contentShape(.rect)
    }

    @ViewBuilder private var icon: some View {
        switch item {
        case .open(let url):
            // Only for sites you've been to: asking for the icon of every half-typed name
            // would tell strangers what you're typing.
            let host = url.host() ?? ""
            Favicon(url: HistoryStore.shared.hasVisited(host) ? URL(string: "https://\(host)/favicon.ico") : nil, host: host, size: 22)
        case .result(let result):
            Favicon(url: URL(string: "https://\(result.url.host() ?? "")/favicon.ico"), host: result.host, size: 22)
        case .recent(let page):
            Favicon(url: URL(string: "https://\(page.url.host() ?? "")/favicon.ico"), host: page.url.host() ?? "", size: 22)
        case .openPage(let page):
            Favicon(url: page.url.isFileURL ? nil : URL(string: "https://\(page.url.host() ?? "")/favicon.ico"), host: page.url.host() ?? "", size: 22)
        case .command(let command):
            symbol(command.category.symbol)
        case .setting(let entry):
            Image(systemName: entry.section.symbol)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(entry.section.tint, in: .rect(cornerRadius: 5, style: .continuous))
        case .suggestion:
            symbol("magnifyingglass")
        case .searchOnWeb:
            let host = BrowsingSettings.shared.searchHost
            Favicon(url: URL(string: "https://\(host)/favicon.ico"), host: host, size: 22)
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.secondary)
    }

    private var title: String {
        switch item {
        case .open(let url): "Open \(url.isFileURL || url.host() != nil ? PageFailure.place(url) : url.absoluteString)"
        case .result(let result): result.title
        case .suggestion(let text): text
        case .recent(let page): page.title.isEmpty ? (page.url.host() ?? "") : page.title
        case .openPage(let page): page.title.isEmpty ? (page.url.isFileURL ? page.url.lastPathComponent : page.url.host() ?? "") : page.title
        case .searchOnWeb(let query): "Search \(BrowsingSettings.shared.searchName) for “\(query)”"
        case .command(let command): command.title(in: BrowserModel.active)
        case .setting(let entry): entry.label
        }
    }

    /// A command's keys, so the palette teaches them.
    private var shortcut: KeyCombo? {
        guard case .command(let command) = item else { return nil }
        return ShortcutStore.shared.combo(for: command)
    }

    /// Site and path: several pages of one site need telling apart.
    private static func address(_ url: URL) -> String {
        guard url.scheme?.hasPrefix("http") == true else { return url.absoluteString }
        let path = url.path(percentEncoded: false)
        return PageFailure.place(url) + (path == "/" ? "" : path)
    }

    private var subtitle: String? {
        switch item {
        case .open(let url): url.absoluteString
        case .result(let result): result.snippet.isEmpty ? result.host : "\(result.host) — \(result.snippet)"
        case .recent(let page): Self.address(page.url)
        case .openPage(let page):
            page.threadTitle.map { "\($0) · \(page.url.absoluteString)" } ?? page.url.absoluteString
        case .command(let command): command.category.title
        case .setting(let entry): "Settings › \(entry.path)"
        case .suggestion, .searchOnWeb: nil
        }
    }
}

extension PaletteItem {
    var isPage: Bool {
        switch self {
        case .open, .recent, .openPage: true
        default: false
        }
    }

    var isRefinement: Bool {
        if case .suggestion = self { return true }
        return false
    }
}
