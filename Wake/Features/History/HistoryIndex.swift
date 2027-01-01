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
        fileprivate let isHTTP: Bool
        /// Precomputed `log2(1 + visits)` so queries don't call `log2` thousands of times.
        fileprivate var logVisits: Double
        fileprivate let addressBytes: [UInt8]
        fileprivate var titleBytes: [UInt8]

        init(url: URL, title: String, visits: Int, lastVisit: Date) {
            self.url = url
            self.title = title
            self.visits = visits
            self.lastVisit = lastVisit
            self.logVisits = log2(1 + Double(visits))
            let raw = url.absoluteString
            self.isHTTP = raw.hasPrefix("https://") || raw.hasPrefix("http://") || url.scheme?.hasPrefix("http") == true
            let lowered = HistoryIndex.asciiLowercased(raw)
            let stripped = HistoryIndex.withoutPrefixes(lowered)
            address = stripped
            isSearch = SearchQuery.match(url) != nil
            let decoded = stripped.utf8.contains(UInt8(ascii: "%")) ? (stripped.removingPercentEncoding ?? stripped) : stripped
            addressBytes = Array(decoded.utf8)
            titleBytes = HistoryIndex.foldBytes(title)
        }

        mutating func visit(title: String) {
            visits += 1
            logVisits = log2(1 + Double(visits))
            lastVisit = .now
            guard !title.isEmpty, title != self.title else { return }
            self.title = title
            titleBytes = HistoryIndex.foldBytes(title)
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
        let firstNeedle = needles[0]
        let singleWord = words.count == 1
        let typed = words[0]
        let typedHasSlash = singleWord && typed.contains("/")
        let now = Date.now.timeIntervalSinceReferenceDate

        // Top-K buffer (descending by score) avoids sorting thousands of matches for 6 rows.
        var top: [(entry: Int, score: Double)] = []
        top.reserveCapacity(limit + 1)
        var minTopScore = -Double.infinity

        // Track best completion inline during the single pass.
        var bestPath: (entry: Int, score: Double)?
        var exactPathMatch = false
        var sites: [String: (visits: Int, score: Double, topScore: Double, url: URL)] = [:]

        for position in entries.indices {
            let entry = entries[position]
            let addrPos = Self.find(firstNeedle, in: entry.addressBytes)
            let titlePos: Int?
            if addrPos != nil {
                titlePos = Self.find(firstNeedle, in: entry.titleBytes)
            } else {
                titlePos = Self.find(firstNeedle, in: entry.titleBytes)
                guard titlePos != nil else { continue }
            }
            if !singleWord {
                var allMatched = true
                for i in 1..<needles.count {
                    if Self.find(needles[i], in: entry.addressBytes) == nil && Self.find(needles[i], in: entry.titleBytes) == nil {
                        allMatched = false
                        break
                    }
                }
                guard allMatched else { continue }
            }

            var quality = 1.0
            if addrPos == 0 { quality += 3 }
            if let place = titlePos {
                quality += place == 0 ? 1.5 : (entry.titleBytes[place - 1] == UInt8(ascii: " ") ? 0.75 : 0)
            }
            if entry.isSearch { quality *= 0.3 }
            let score = quality * Self.frecency(entry, now: now)

            if top.count < limit || score > minTopScore {
                var insertAt = top.count
                while insertAt > 0 && score > top[insertAt - 1].score { insertAt -= 1 }
                top.insert((position, score), at: insertAt)
                if top.count > limit { top.removeLast() }
                if top.count == limit { minTopScore = top[limit - 1].score }
            }

            if singleWord, entry.isHTTP, entry.address.hasPrefix(typed) {
                if typedHasSlash {
                    if entry.address == typed {
                        exactPathMatch = true
                    } else if bestPath == nil || score > bestPath!.score {
                        bestPath = (position, score)
                    }
                } else {
                    let place = String(entry.address.prefix { $0 != "/" && $0 != "?" && $0 != "#" })
                    if var known = sites[place] {
                        known.visits += entry.visits
                        known.score += score
                        if score > known.topScore {
                            known.topScore = score
                            known.url = entry.url
                        }
                        sites[place] = known
                    } else {
                        sites[place] = (entry.visits, score, score, entry.url)
                    }
                }
            }
        }

        let bestMatch: HistoryMatches.Best?
        if !singleWord {
            bestMatch = nil
        } else if typedHasSlash {
            if !exactPathMatch, let topPath = bestPath {
                bestMatch = .init(url: entries[topPath.entry].url, text: entries[topPath.entry].address)
            } else {
                bestMatch = nil
            }
        } else if let topSite = sites.filter({ $0.value.visits >= 3 }).max(by: { $0.value.score < $1.value.score }),
                  var home = URLComponents(url: topSite.value.url, resolvingAgainstBaseURL: false) {
            home.path = "/"
            home.query = nil
            home.fragment = nil
            bestMatch = home.url.map { .init(url: $0, text: topSite.key) }
        } else {
            bestMatch = nil
        }

        return HistoryMatches(
            best: bestMatch,
            pages: top.map {
                let e = entries[$0.entry]
                return RecentPage(url: e.url, title: e.title, visitedAt: e.lastVisit)
            }
        )
    }

    /// Visits count, less the longer ago they were; the hundredth matters less than the second.
    private static func frecency(_ entry: Entry, now: TimeInterval) -> Double {
        let days = (now - entry.lastVisit.timeIntervalSinceReferenceDate) / 86_400
        let recency: Double = if days < 4 { 1.0 }
            else if days < 14 { 0.7 }
            else if days < 31 { 0.5 }
            else if days < 90 { 0.3 }
            else { 0.15 }
        return entry.logVisits * recency
    }

    /// Where `needle` first appears, or nil. On bytes: both sides are folded already, and
    /// Swift's own string search is many times slower over thousands of pages.
    private static func find(_ needle: [UInt8], in bytes: [UInt8]) -> Int? {
        guard needle.count <= bytes.count else { return nil }
        if needle.count == 1 {
            let target = needle[0]
            return bytes.withUnsafeBufferPointer { buf in
                guard let base = buf.baseAddress, let hit = memchr(base, Int32(target), buf.count) else { return nil }
                return UnsafeRawPointer(hit) - UnsafeRawPointer(base)
            }
        }
        return bytes.withUnsafeBytes { hay in
            needle.withUnsafeBytes { needle in
                guard let base = hay.baseAddress, let start = needle.baseAddress,
                      let hit = memmem(base, hay.count, start, needle.count) else { return nil }
                return UnsafeRawPointer(hit) - base
            }
        }
    }

    /// Fast ASCII-only folding to UTF-8 bytes; falls back to ICU folding for non-ASCII text.
    private static func foldBytes(_ text: String) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(text.utf8.count)
        for b in text.utf8 {
            if b >= 128 {
                return Array(text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).utf8)
            }
            bytes.append((b >= 65 && b <= 90) ? (b &+ 32) : b)
        }
        return bytes
    }

    private static func asciiLowercased(_ text: String) -> String {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(text.utf8.count)
        var changed = false
        for b in text.utf8 {
            if b >= 128 { return text.lowercased() }
            if b >= 65 && b <= 90 {
                bytes.append(b &+ 32)
                changed = true
            } else {
                bytes.append(b)
            }
        }
        return changed ? String(decoding: bytes, as: UTF8.self) : text
    }

    private static func fold(_ text: String) -> String {
        if text.utf8.allSatisfy({ $0 < 128 }) { return asciiLowercased(text) }
        return text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    private static func withoutPrefixes(_ address: String) -> String {
        var address = address[...]
        for prefix in ["https://", "http://", "www."] where address.hasPrefix(prefix) { address = address.dropFirst(prefix.count) }
        return String(address)
    }
}
