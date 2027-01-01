import Foundation
import Observation

@MainActor
@Observable
final class PaletteModel {
    /// Where a chosen page opens.
    enum Target { case newColumn, currentColumn }

    var target: Target = .newColumn
    /// In the Deck the cards already show what's recent, so the list waits for typing.
    var showsRecentsWhenEmpty = true { didSet { if showsRecentsWhenEmpty != oldValue { rebuild() } } }
    var query = "" {
        didSet { if !isResetting, query != oldValue { refresh() } }
    }
    var selection = 0
    private(set) var results: [SearchResult] = []
    private(set) var suggestions: [String] = []
    private(set) var isSearching = false

    /// Supplied by the browser; recents live there because pages report them.
    @ObservationIgnored var recents: () -> [RecentPage] = { [] }
    /// Every column open anywhere except the one in focus, nearest first.
    @ObservationIgnored var openPages: () -> [OpenPage] = { [] }
    /// History ranked for the typed words.
    @ObservationIgnored var history: (String) -> HistoryMatches = { _ in HistoryMatches() }
    @ObservationIgnored private var matches = HistoryMatches()
    /// Snapshot of open pages captured when the palette opens so keystrokes and remote
    /// search replies don't re-query SwiftData threads on every character.
    @ObservationIgnored private var cachedOpenPages: [OpenPage]?
    /// Settings entries excluding duplicate shortcut rows, filtered once.
    private static let paletteSettings: [SettingsEntry] = SettingsEntry.all.filter { $0.section != .shortcuts || $0.id == "columnMode" }
    /// The page's own address, filled in by ⌘L. Until you type, the list treats the
    /// field as empty.
    @ObservationIgnored private var prefilled: (url: URL, text: String)?
    @ObservationIgnored private let service = SearchService()
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var isResetting = false

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// `>` first lists only commands and settings, like a code editor's palette.
    static let commandPrefix = ">"

    /// Whether a command can run in the palette's window, for leaving out ones that can't.
    @ObservationIgnored var isAvailable: (WakeCommand) -> Bool = { _ in true }

    private var isUntouched: Bool { prefilled.map { $0.text == query } ?? false }

    /// The rest of the address ↩ would go to, shown dimmed after what's typed.
    var completion: String? {
        guard let best = matches.best, case .open(best.url)? = selectedItem else { return nil }
        let typed = query.lowercased()
        return best.text.hasPrefix(typed) ? String(best.text.dropFirst(typed.count)) : nil
    }

    /// Tab: take the completion, or a suggestion to refine.
    func completeSelection() {
        if case .suggestion(let text) = selectedItem { query = text } else if let completion { query += completion }
    }

    /// ⌘L: starts from where the page is, ready to edit or type over.
    func prefill(_ url: URL) {
        let text = url.isFileURL ? url.path(percentEncoded: false) : url.absoluteString
        prefilled = (url, text)
        query = text
    }

    var isCommandMode: Bool { trimmedQuery.hasPrefix(Self.commandPrefix) }

    private func commandSections(for query: String, commandLimit: Int, settingLimit: Int) -> [PaletteSection] {
        let commands = SettingsSearch.rankedCommands(query, limit: commandLimit + 4)
            .filter { $0.command.isInPalette && isAvailable($0.command) }
            .prefix(commandLimit)
        // Shortcut entries would repeat the commands above.
        let settings = SettingsSearch.ranked(query, in: Self.paletteSettings, limit: settingLimit)
        var sections: [(score: Int, section: PaletteSection)] = []
        if let best = commands.first?.score {
            sections.append((best, PaletteSection(title: "Commands", items: commands.map { PaletteItem.command($0.command) })))
        }
        if let best = settings.first?.score {
            sections.append((best, PaletteSection(title: "Settings", items: settings.map { PaletteItem.setting($0.entry) })))
        }
        // The section with the closer match goes first, so ↩ picks it ("block ads"
        // is the setting, not "Allow Ads on This Site"). Commands win a tie.
        return sections.sorted { $0.score > $1.score }.map(\.section)
    }

    /// The list. Built once per change of the words or what's fetched for them: the view
    /// reads it several times per redraw, and building it goes through every open page.
    private(set) var sections: [PaletteSection] = []

    private func rebuild() { sections = makeSections() }

    private func makeSections() -> [PaletteSection] {
        let query = isUntouched ? "" : trimmedQuery
        if isCommandMode, !isUntouched {
            let rest = String(query.dropFirst(Self.commandPrefix.count)).trimmingCharacters(in: .whitespaces)
            if rest.isEmpty {
                let all = WakeCommand.allCases.filter { $0.isInPalette && isAvailable($0) }
                return [PaletteSection(title: "Commands", items: all.map(PaletteItem.command))]
            }
            return commandSections(for: rest, commandLimit: 12, settingLimit: 6)
        }
        let allOpen = cachedOpenPages ?? {
            let pages = openPages()
            cachedOpenPages = pages
            return pages
        }()
        let matchingPages = query.isEmpty ? [] : allOpen.filter { Self.matches(query, title: $0.title, url: $0.url) }
        let openURLs = Set(matchingPages.map(\.url))
        let matchingRecents = (query.isEmpty ? recents() : matches.pages)
            // Already listed as open: going back to it beats opening it twice.
            .filter { !openURLs.contains($0.url) }
            .prefix(query.isEmpty ? 8 : 5)
            .map(PaletteItem.recent)

        if query.isEmpty {
            guard showsRecentsWhenEmpty else { return [] }
            // ↩ on the address as it stands loads it again.
            let here = isUntouched ? prefilled.map { [PaletteSection(title: nil, items: [.open($0.url)])] } ?? [] : []
            return matchingRecents.isEmpty ? here : here + [PaletteSection(title: "Recent", items: matchingRecents)]
        }

        var sections: [PaletteSection] = []
        let address = URLInput.url(from: query)
        // A site you go to often, from its first letters. Not when it's already open:
        // then going back to that column wins.
        if let best = matches.best, best.url != address, !matchingPages.contains(where: { $0.url.host() == best.url.host() }) {
            sections.append(PaletteSection(title: nil, items: [.open(best.url)]))
        }
        if let address {
            sections.append(PaletteSection(title: nil, items: [.open(address)]))
        }
        // Words that match an open page go to it on ↩; the web search is one row down.
        if !matchingPages.isEmpty {
            sections.append(PaletteSection(title: "Open pages", items: matchingPages.prefix(6).map(PaletteItem.openPage)))
        }
        if address == nil, results.isEmpty {
            // ↩ on typed words searches, as in every browser's address bar.
            sections.append(PaletteSection(title: nil, items: [.searchOnWeb(query)]))
        }
        // Typed words that name a command ("reload", "zen") list it below the search,
        // so ↩ still searches; ↓ reaches it. Not for addresses.
        // Settings match loosely, so the pages you go to come before them.
        let wake = address == nil && query.count >= 2 ? commandSections(for: query, commandLimit: 3, settingLimit: 2) : []
        sections += wake.filter { $0.title == "Commands" }
        if !matchingRecents.isEmpty {
            sections.append(PaletteSection(title: "History", items: matchingRecents))
        }
        sections += wake.filter { $0.title != "Commands" }
        if !results.isEmpty {
            sections.append(PaletteSection(title: "Top results", items: results.map(PaletteItem.result)))
        }
        if !suggestions.isEmpty {
            sections.append(PaletteSection(title: "Refine", items: suggestions.prefix(4).map(PaletteItem.suggestion)))
        }
        if address != nil || !results.isEmpty {
            sections.append(PaletteSection(title: nil, items: [.searchOnWeb(query)]))
        }
        return sections
    }

    var items: [PaletteItem] { sections.flatMap(\.items) }

    var selectedItem: PaletteItem? {
        let items = items
        return items.indices.contains(selection) ? items[selection] : items.first
    }

    func moveSelection(by delta: Int) {
        let count = items.count
        guard count > 0 else { return }
        selection = (selection + delta + count) % count
    }

    func reset() {
        searchTask?.cancel()
        isResetting = true
        prefilled = nil
        cachedOpenPages = nil
        query = ""
        matches = HistoryMatches()
        results = []
        suggestions = []
        selection = 0
        isSearching = false
        isResetting = false
        // Even with the same (empty) words: what's recent has changed since last time.
        rebuild()
    }

    /// Every word has to appear in the title or the address.
    private static func matches(_ query: String, title: String, url: URL) -> Bool {
        let address = url.absoluteString.removingPercentEncoding ?? url.absoluteString
        return query.split(whereSeparator: \.isWhitespace).allSatisfy {
            title.localizedCaseInsensitiveContains($0) || address.localizedCaseInsensitiveContains($0)
        }
    }

    private func refresh() {
        searchTask?.cancel()
        selection = 0
        let query = trimmedQuery
        let settings = BrowsingSettings.shared
        matches = query.isEmpty || isUntouched || isCommandMode ? HistoryMatches() : history(query)
        defer { rebuild() }
        guard !query.isEmpty, !isUntouched, !query.hasPrefix(Self.commandPrefix), URLInput.url(from: query) == nil,
              settings.showsSearchSuggestions || SearchKeyStore.hasBraveAPIKey else {
            results = []
            suggestions = []
            isSearching = false
            return
        }
        isSearching = true
        let engine = settings.effectiveEngine
        let wantsSuggestions = settings.showsSearchSuggestions
        let key = SearchKeyStore.braveAPIKey
        searchTask = Task { [service] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            async let suggestions = wantsSuggestions ? service.suggestions(for: query, from: engine) : []
            async let results = service.results(for: query, key: key)
            let fetched = ((try? await suggestions) ?? [], (try? await results) ?? [])
            guard !Task.isCancelled else { return }
            self.suggestions = fetched.0
            self.results = fetched.1
            self.isSearching = false
            self.rebuild()
        }
    }
}
