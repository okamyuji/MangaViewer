import Foundation
import OSLog
import SwiftData

/// The only door to synced reading data. Views and view models never fetch `BookRecord` themselves,
/// because CloudKit can deliver duplicates that must be merged before anyone reads them.
@Observable
@MainActor
final class MetadataStore {
    private let context: ModelContext
    private let deviceID: String
    private let logger = Logger(subsystem: "work.okamyuji.mangaviewer", category: "MetadataStore")

    init(context: ModelContext, deviceID: String) {
        self.context = context
        self.deviceID = deviceID
    }

    func record(for hash: String) -> BookRecord {
        if let existing = merged(records(for: hash)) {
            return existing
        }
        let record = BookRecord()
        record.contentHash = hash
        context.insert(record)
        save()
        return record
    }

    /// Reads look across duplicates instead of merging them: they run while SwiftUI evaluates views,
    /// where a delete and save would be a side effect.
    func progress(for hash: String) -> DeviceProgress? {
        Self.latestProgress(in: records(for: hash))[hash]
    }

    static func latestProgress(in records: [BookRecord]) -> [String: DeviceProgress] {
        var latest: [String: DeviceProgress] = [:]
        for record in records {
            for progress in record.progresses ?? []
                where progress.updatedAt > (latest[record.contentHash]?.updatedAt ?? .distantPast) {
                latest[record.contentHash] = progress
            }
        }
        return latest
    }

    func saveProgress(hash: String, page: Int, completed: Bool, at date: Date = .now) {
        let record = record(for: hash)
        let own = record.progresses?.first { $0.deviceID == deviceID } ?? {
            let created = DeviceProgress()
            created.deviceID = deviceID
            created.contentHash = hash
            context.insert(created)
            created.record = record
            return created
        }()
        own.currentPage = page
        own.isCompleted = completed
        own.updatedAt = date
        save()
    }

    /// Data from before sync only replaces this device's position when it is the newer one.
    func importProgress(hash: String, page: Int, completed: Bool, at date: Date) {
        let own = record(for: hash).progresses?.first { $0.deviceID == deviceID }
        if let own, own.updatedAt >= date {
            return
        }
        saveProgress(hash: hash, page: page, completed: completed, at: date)
    }

    /// Of two bookmarks on one page the older is kept, as when duplicates merge.
    func importBookmark(hash: String, page: Int, note: String?, createdAt: Date) {
        let added = addBookmark(hash: hash, page: page, note: note)
        guard let mark = record(for: hash).bookmarks?.first(where: { $0.pageNumber == page }),
              added || createdAt < mark.createdAt
        else { return }
        mark.createdAt = createdAt
        mark.note = note
        save()
    }

    func tag(named name: String, colorHex: String) -> SyncedTag {
        tags().first { $0.name == name } ?? addTag(name: name, colorHex: colorHex)
    }

    func bookmarks(for hash: String) -> [SyncedBookmark] {
        var byPage: [Int: SyncedBookmark] = [:]
        for bookmark in records(for: hash).flatMap({ $0.bookmarks ?? [] })
            where bookmark.createdAt < (byPage[bookmark.pageNumber]?.createdAt ?? .distantFuture) {
            byPage[bookmark.pageNumber] = bookmark
        }
        return byPage.values.sorted { $0.pageNumber < $1.pageNumber }
    }

    func addBookmark(hash: String, page: Int, note: String?) -> Bool {
        let record = record(for: hash)
        guard !(record.bookmarks ?? []).contains(where: { $0.pageNumber == page }) else {
            return false
        }
        let bookmark = SyncedBookmark()
        bookmark.pageNumber = page
        bookmark.note = note
        bookmark.contentHash = hash
        context.insert(bookmark)
        bookmark.record = record
        save()
        return true
    }

    /// Until duplicates merge, the same page can be marked on more than one record of the book.
    func removeBookmark(_ bookmark: SyncedBookmark) {
        let page = bookmark.pageNumber
        if let hash = bookmark.record?.contentHash {
            for record in records(for: hash) {
                for copy in record.bookmarks ?? [] where copy.pageNumber == page {
                    context.delete(copy)
                }
            }
        } else {
            context.delete(bookmark)
        }
        save()
    }

    func tags() -> [SyncedTag] {
        mergeDuplicateTags()
        return fetch(FetchDescriptor<SyncedTag>(sortBy: [SortDescriptor(\.name)]))
    }

    func addTag(name: String, colorHex: String) -> SyncedTag {
        let tag = SyncedTag()
        tag.name = name
        tag.colorHex = colorHex
        context.insert(tag)
        save()
        return tag
    }

    func deleteTag(_ tag: SyncedTag) {
        context.delete(tag)
        save()
    }

    func deduplicate() {
        reattachOrphans()
        let all = fetch(FetchDescriptor<BookRecord>())
        for group in Dictionary(grouping: all, by: \.contentHash).values where group.count > 1 {
            _ = merged(group)
        }
        mergeDuplicateTags()
    }

    // MARK: - Merging

    /// Every device must keep the same record, or two devices merging at once delete each other's.
    private static func survivorFirst(_ lhs: BookRecord, _ rhs: BookRecord) -> Bool {
        (lhs.createdAt, lhs.id.uuidString) < (rhs.createdAt, rhs.id.uuidString)
    }

    private func merged(_ group: [BookRecord]) -> BookRecord? {
        let sorted = group.sorted(by: Self.survivorFirst)
        guard let survivor = sorted.first else { return nil }
        for duplicate in sorted.dropFirst() {
            absorb(duplicate, into: survivor)
        }
        save()
        return survivor
    }

    private func absorb(_ duplicate: BookRecord, into survivor: BookRecord) {
        for progress in duplicate.progresses ?? [] {
            adopt(progress, into: survivor)
        }
        for bookmark in duplicate.bookmarks ?? [] {
            adopt(bookmark, into: survivor)
        }
        let survivorTagIDs = Set((survivor.tags ?? []).map(\.id))
        for tag in duplicate.tags ?? [] where !survivorTagIDs.contains(tag.id) {
            survivor.tags = (survivor.tags ?? []) + [tag]
        }
        context.delete(duplicate)
    }

    /// CloudKit delivers a merged-away record's children in later batches; they arrive with no record.
    private func reattachOrphans() {
        for progress in fetch(DeviceProgress.detached)
            where !progress.contentHash.isEmpty {
            adopt(progress, into: record(for: progress.contentHash))
            // A row that loses to the record's own row has nowhere left to go.
            if progress.record == nil {
                context.delete(progress)
            }
        }
        for bookmark in fetch(SyncedBookmark.detached)
            where !bookmark.contentHash.isEmpty {
            adopt(bookmark, into: record(for: bookmark.contentHash))
            if bookmark.record == nil {
                context.delete(bookmark)
            }
        }
        save()
    }

    private func adopt(_ progress: DeviceProgress, into survivor: BookRecord) {
        if let existing = survivor.progresses?.first(where: { $0.deviceID == progress.deviceID }) {
            // The older row stays on the duplicate and goes with it through the cascade delete.
            guard progress.updatedAt > existing.updatedAt else { return }
            context.delete(existing)
        }
        progress.record = survivor
    }

    private func adopt(_ bookmark: SyncedBookmark, into survivor: BookRecord) {
        if let existing = survivor.bookmarks?.first(where: { $0.pageNumber == bookmark.pageNumber }) {
            guard bookmark.createdAt < existing.createdAt else { return }
            context.delete(existing)
        }
        bookmark.record = survivor
    }

    private func mergeDuplicateTags() {
        let all = fetch(FetchDescriptor<SyncedTag>())
        var changed = false
        for group in Dictionary(grouping: all, by: \.name).values where group.count > 1 {
            let sorted = group.sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
            let survivor = sorted[0]
            for duplicate in sorted.dropFirst() {
                let known = Set((survivor.records ?? []).map(\.id))
                for record in duplicate.records ?? [] where !known.contains(record.id) {
                    survivor.records = (survivor.records ?? []) + [record]
                }
                context.delete(duplicate)
            }
            changed = true
        }
        if changed {
            save()
        }
    }

    // MARK: - Fetch and save

    private func records(for hash: String) -> [BookRecord] {
        fetch(BookRecord.matching(hash: hash))
    }

    private func fetch<T: PersistentModel>(_ descriptor: FetchDescriptor<T>) -> [T] {
        do {
            return try context.fetch(descriptor)
        } catch {
            logger.error("Fetch failed: \(error.localizedDescription)")
            return []
        }
    }

    private func save() {
        do {
            try context.save()
        } catch {
            logger.error("Save failed: \(error.localizedDescription)")
        }
    }
}
