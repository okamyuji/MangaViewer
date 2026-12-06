import Foundation
import OSLog
import SwiftData

/// Moves reading data saved before sync into the synced store, one book at a time. A book's data can
/// only move once its content hash is known, so anything not yet hashed stays where it is.
@MainActor
enum LegacyMigrator {
    private static let logger = Logger(subsystem: "work.okamyuji.mangaviewer", category: "LegacyMigrator")

    static func migrateTags(context: ModelContext, store: MetadataStore) {
        let legacyTags = (try? context.fetch(FetchDescriptor<Tag>())) ?? []
        for legacy in legacyTags {
            let synced = store.tag(named: legacy.name, colorHex: legacy.colorHex)
            for book in legacy.books {
                link(book, to: synced, store: store)
            }
            deleteIfMoved(legacy, context: context)
        }
        save(context)
    }

    static func migrate(book: Book, context: ModelContext, store: MetadataStore) {
        guard let hash = book.contentHash else { return }
        if let progress = book.progress {
            store.importProgress(
                hash: hash, page: progress.currentPage, completed: progress.isCompleted, at: progress.updatedAt
            )
            book.progress = nil
            context.delete(progress)
        }
        for bookmark in book.bookmarks {
            store.importBookmark(
                hash: hash, page: bookmark.pageNumber, note: bookmark.note, createdAt: bookmark.createdAt
            )
            context.delete(bookmark)
        }
        book.bookmarks = []
        for legacy in book.tags {
            link(book, to: store.tag(named: legacy.name, colorHex: legacy.colorHex), store: store)
            deleteIfMoved(legacy, context: context)
        }
        save(context)
    }

    /// A failed save leaves the old rows in place, so the next launch retries the move.
    private static func save(_ context: ModelContext) {
        do {
            try context.save()
        } catch {
            logger.error("Migration save failed: \(error.localizedDescription)")
        }
    }

    private static func link(_ book: Book, to tag: SyncedTag, store: MetadataStore) {
        guard let hash = book.contentHash else { return }
        let record = store.record(for: hash)
        guard !(tag.records ?? []).contains(where: { $0.id == record.id }) else { return }
        tag.records = (tag.records ?? []) + [record]
    }

    private static func deleteIfMoved(_ legacy: Tag, context: ModelContext) {
        guard legacy.books.allSatisfy({ $0.contentHash != nil }) else { return }
        context.delete(legacy)
    }
}
