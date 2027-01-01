import Foundation
import SwiftData

/// What history knows about the words in the address bar.
struct HistoryMatches {
    struct Best: Equatable {
        let url: URL
        /// The address as you'd type it, for completing it in the field.
        let text: String
    }

    var best: Best?
    var pages: [RecentPage] = []
}

/// The part of history the address bar searches on every key press, held in memory.
/// Asking the database took around 100 ms a key with 30,000 pages; this takes a few.
struct HistoryIndex: Sendable {
    struct Entry: Sendable {
        let url: URL
        var title: String
        var visits: Int
        var lastVisit: Date
        /// Lowercased, without the scheme and "www.".
        let address: String
        /// A results page is rarely what you want back; searching again is as quick.
        let isSearch: Bool
        fileprivate let addressBytes: [UInt8]
        fileprivate var titleBytes: [UInt8]

        init(url: URL, title: String, visits: Int, lastVisit: Date) {
            self.url = url
            self.title = title
            self.visits = visits
            self.lastVisit = lastVisit
            address = HistoryIndex.withoutPrefixes(url.absoluteString.lowercased())
            isSearch = SearchQuery.match(url) != nil
            addressBytes = Array((address.removingPercentEncoding ?? address).utf8)
            titleBytes = Array(HistoryIndex.fold(title).utf8)
        }

        mutating func visit(title: String) {
            visits += 1
            lastVisit = .now
            guard !title.isEmpty, title != self.title else { return }
            self.title = title
            titleBytes = Array(HistoryIndex.fold(title).utf8)
        }
    }

    private var entries: [Entry] = []
    private var positions: [URL: Int] = [:]
    private(set) var hosts: Set<String> = []

    /// The newest pages and the favourites: between them, anything that can rank high.
    private static let newest = 10_000
    private static let favourites = 4_000

    /// Reads the store away from the main thread.
    static func load(from container: ModelContainer) async -> HistoryIndex {
        await Task.detached(priority: .userInitiated) {
            let context = ModelContext(container)
            var index = HistoryIndex()
            let passes = [
                (SortDescriptor(\VisitRecord.visitedAt, order: .reverse), newest),
                (SortDescriptor(\VisitRecord.visitCount, order: .reverse), favourites),
            ]
            for (sort, limit) in passes {
                var descriptor = FetchDescriptor<VisitRecord>(sortBy: [sort])
                descriptor.fetchLimit = limit
                for visit in (try? context.fetch(descriptor)) ?? [] where index.positions[visit.url] == nil {
                    index.add(Entry(url: visit.url, title: visit.title, visits: visit.visitCount, lastVisit: visit.visitedAt))
                }
            }
            return index
        }.value
    }

    private mutating func add(_ entry: Entry) {
        positions[entry.url] = entries.count
        entries.append(entry)
        if let host = entry.url.host() { hosts.insert(host) }
    }

    mutating func visit(_ url: URL, title: String) {
        if let position = positions[url] {
            entries[position].visit(title: title)
        } else {
            add(Entry(url: url, title: title, visits: 1, lastVisit: .now))
        }
    }

    mutating func remove(_ url: URL) {
        guard let position = positions.removeValue(forKey: url) else { return }
        // Order doesn't matter, so the last one fills the gap.
        let last = entries.removeLast()
        guard last.url != url else { return }
        entries[position] = last
        positions[last.url] = position
    }

    /// Likeliest first: how often and how lately you go there, and whether the words
    /// start the address or the title. Every word has to be in one of them.
    func matches(for text: String, limit: Int = 6) -> HistoryMatches {
        let words = Self.fold(text).split(whereSeparator: \.isWhitespace).map { Self.withoutPrefixes(String($0)) }.filter { !$0.isEmpty }
        guard !words.isEmpty else { return HistoryMatches() }
        let needles = words.map { Array($0.utf8) }
        let now = Date.now
        var ranked: [(entry: Int, score: Double)] = []
        for (position, entry) in entries.enumerated() {
            guard needles.allSatisfy({ Self.find($0, in: entry.addressBytes) != nil || Self.find($0, in: entry.titleBytes) != nil }) else { continue }
            var quality = 1.0
            if Self.find(needles[0], in: entry.addressBytes) == 0 { quality += 3 }
            if let place = Self.find(needles[0], in: entry.titleBytes) {
                quality += place == 0 ? 1.5 : entry.titleBytes[place - 1] == UInt8(ascii: " ") ? 0.75 : 0
            }
            if entry.isSearch { quality *= 0.3 }
            ranked.append((position, quality * Self.frecency(entry, now: now)))
        }
        ranked.sort { $0.score > $1.score }
        return HistoryMatches(
            best: words.count == 1 ? best(for: words[0], in: ranked) : nil,
            pages: ranked.prefix(limit).map { entries[$0.entry] }.map { RecentPage(url: $0.url, title: $0.title, visitedAt: $0.lastVisit) }
        )
    }

    /// What ↩ should go to: the site whose name starts with what's typed ("gi" →
    /// github.com), or the page once the site is typed out ("github.com/am"). A site
    /// needs three visits, so one stray click never stands in for a search.
    private func best(for typed: String, in ranked: [(entry: Int, score: Double)]) -> HistoryMatches.Best? {
        let starting = ranked.filter { entries[$0.entry].address.hasPrefix(typed) && entries[$0.entry].url.scheme?.hasPrefix("http") == true }
        if typed.contains("/") {
            // Typed in full, an address means itself, however popular a longer one is.
            guard let top = starting.first, !starting.contains(where: { entries[$0.entry].address == typed }) else { return nil }
            return .init(url: entries[top.entry].url, text: entries[top.entry].address)
        }
        var sites: [String: (visits: Int, score: Double, url: URL)] = [:]
        for page in starting {
            let entry = entries[page.entry]
            let place = String(entry.address.prefix { $0 != "/" && $0 != "?" && $0 != "#" })
            let known = sites[place]
            sites[place] = ((known?.visits ?? 0) + entry.visits, (known?.score ?? 0) + page.score, known?.url ?? entry.url)
        }
        guard let top = sites.filter({ $0.value.visits >= 3 }).max(by: { $0.value.score < $1.value.score }),
              var home = URLComponents(url: top.value.url, resolvingAgainstBaseURL: false) else { return nil }
        home.path = "/"
        home.query = nil
        home.fragment = nil
        return home.url.map { .init(url: $0, text: top.key) }
    }

    /// Visits count, less the longer ago they were; the hundredth matters less than the second.
    private static func frecency(_ entry: Entry, now: Date) -> Double {
        let recency = switch now.timeIntervalSince(entry.lastVisit) / 86_400 {
        case ..<4: 1.0
        case ..<14: 0.7
        case ..<31: 0.5
        case ..<90: 0.3
        default: 0.15
        }
        return log2(1 + Double(entry.visits)) * recency
    }

    /// Where `needle` first appears, or nil. On bytes: both sides are folded already, and
    /// Swift's own string search is many times slower over thousands of pages.
    private static func find(_ needle: [UInt8], in bytes: [UInt8]) -> Int? {
        bytes.withUnsafeBytes { hay in
            needle.withUnsafeBytes { needle in
                guard let base = hay.baseAddress, let start = needle.baseAddress,
                      let hit = memmem(base, hay.count, start, needle.count) else { return nil }
                return UnsafeRawPointer(hit) - base
            }
        }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    private static func withoutPrefixes(_ address: String) -> String {
        var address = address[...]
        for prefix in ["https://", "http://", "www."] where address.hasPrefix(prefix) { address = address.dropFirst(prefix.count) }
        return String(address)
    }
}
