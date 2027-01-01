import Foundation
import Observation
import SwiftData

/// Moments on disk (in the same SwiftData store as threads), shared by every window.
@MainActor
@Observable
final class MomentStore {
    static let shared = MomentStore()

    /// Bumps on every change, so views re-read.
    private(set) var version = 0

    @ObservationIgnored private var context: ModelContext { ThreadStore.shared.container.mainContext }
    /// Lightweight metadata cache for the left capsule badge, refreshed only when
    /// moments change so navigation and hover never fetch full MomentRecords (40KB blobs).
    @ObservationIgnored private var badgeCache: (version: Int, items: [BadgeMeta])?

    private struct BadgeMeta {
        let host: String
        let resurfaceAt: Date?
        let changedAt: Date?
        let lastOpenedAt: Date?
        let createdAt: Date
    }

    private init() {}

    /// Newest first. Archived ones only when asked for.
    func moments(includingArchived: Bool = false) -> [MomentRecord] {
        _ = version
        let descriptor = includingArchived
            ? FetchDescriptor<MomentRecord>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
            : FetchDescriptor<MomentRecord>(
                predicate: #Predicate { !$0.isArchived },
                sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
            )
        return (try? context.fetch(descriptor)) ?? []
    }

    /// Waiting (resurfacing or changed) and site-relevant counts for the capsule badge,
    /// served from an in-memory metadata snapshot invalidated on `version`.
    func badgeCounts(forHost host: String?, now: Date = .now) -> (waiting: Int, relevant: Int) {
        _ = version
        let items: [BadgeMeta]
        if let cached = badgeCache, cached.version == version {
            items = cached.items
        } else {
            let fresh = moments(includingArchived: false).map {
                BadgeMeta(host: $0.host, resurfaceAt: $0.resurfaceAt, changedAt: $0.changedAt,
                          lastOpenedAt: $0.lastOpenedAt, createdAt: $0.createdAt)
            }
            badgeCache = (version, fresh)
            items = fresh
        }
        let targetHost = host?.lowercased()
        var waiting = 0
        var relevant = 0
        for item in items {
            let isResurfacing: Bool
            if let due = item.resurfaceAt, due <= now {
                isResurfacing = item.lastOpenedAt.map { $0 < due } ?? true
            } else {
                isResurfacing = false
            }
            if isResurfacing || item.changedAt != nil { waiting += 1 }
            if let targetHost, !targetHost.isEmpty, item.host.lowercased() == targetHost { relevant += 1 }
        }
        return (waiting, relevant)
    }

    func moment(id: UUID) -> MomentRecord? {
        var descriptor = FetchDescriptor<MomentRecord>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    @discardableResult
    func save(url: URL, state: MomentPageState, threadID: UUID?, resurface: ResurfaceChoice) -> MomentRecord {
        let moment = MomentRecord(url: url, title: state.title)
        moment.selectedText = state.selection
        moment.selectionPrefix = state.selectionPrefix
        moment.scrollY = state.scrollY
        moment.scrollFraction = state.scrollFraction
        moment.contentText = state.text
        moment.contentHash = MomentDiff.hash(state.text)
        moment.resurfaceAt = resurface.date(from: .now)
        moment.threadID = threadID
        moment.lastCheckedAt = .now
        context.insert(moment)
        commit()
        return moment
    }

    func update(_ moment: MomentRecord, _ change: (MomentRecord) -> Void) {
        change(moment)
        commit()
    }

    /// Opened: it's fresh again, and what's on screen now becomes the new baseline.
    func markOpened(_ moment: MomentRecord) {
        moment.lastOpenedAt = .now
        moment.openCount += 1
        commit()
    }

    func rebaseline(_ moment: MomentRecord, text: String) {
        guard !text.isEmpty else { return }
        moment.contentText = String(text.prefix(MomentDiff.maxTextLength))
        moment.contentHash = MomentDiff.hash(text)
        moment.changedAt = nil
        moment.changeSummary = nil
        moment.lastCheckedAt = .now
        commit()
    }

    func delete(_ moment: MomentRecord) {
        ThumbnailStore.moments.remove(moment.id)
        context.delete(moment)
        commit()
    }

    /// Moments nobody opened for `MomentRules.archiveAfter` go to the archive.
    func archiveStale(now: Date = .now) {
        let stale = moments().filter { MomentRules.shouldArchive($0, now: now) }
        guard !stale.isEmpty else { return }
        stale.forEach { $0.isArchived = true }
        commit()
    }

    private func commit() {
        try? context.save()
        version += 1
    }
}
