import Foundation
import SwiftData
import Testing
@testable import MangaViewer

@MainActor
struct LegacyMigratorTests {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    /// A context does not keep its container alive, and SwiftData traps once the container is gone.
    private let container: ModelContainer
    private var context: ModelContext {
        container.mainContext
    }

    private var store: MetadataStore {
        MetadataStore(context: context, deviceID: "A")
    }

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
    }

    private func legacyBook(hash: String?, page: Int = 7, at date: Date? = nil, marks: [Int] = []) -> Book {
        let book = Book(title: "b", filePath: "/b", type: .cbz, totalPages: 20)
        book.contentHash = hash
        context.insert(book)
        let progress = ReadingProgress(currentPage: page)
        progress.updatedAt = date ?? t0
        book.progress = progress
        for page in marks {
            let mark = Bookmark(pageNumber: page, note: "n\(page)")
            mark.createdAt = t0
            book.bookmarks.append(mark)
        }
        try? context.save()
        return book
    }

    @Test func migratesProgressAsOwnDeviceProgress() throws {
        let book = legacyBook(hash: "v1:a", page: 7, at: t0)

        LegacyMigrator.migrate(book: book, context: context, store: store)

        let progress = try #require(store.progress(for: "v1:a"))
        #expect(progress.deviceID == "A")
        #expect(progress.currentPage == 7)
        #expect(progress.updatedAt == t0)
        #expect(book.progress == nil)
        #expect(try context.fetch(FetchDescriptor<ReadingProgress>()).isEmpty)
    }

    @Test func migratesBookmarksAndRemovesLegacy() throws {
        let book = legacyBook(hash: "v1:a", marks: [3, 9])

        LegacyMigrator.migrate(book: book, context: context, store: store)

        let marks = store.bookmarks(for: "v1:a")
        #expect(marks.map(\.pageNumber) == [3, 9])
        #expect(marks.map(\.note) == ["n3", "n9"])
        #expect(marks.map(\.createdAt) == [t0, t0])
        #expect(try context.fetch(FetchDescriptor<Bookmark>()).isEmpty)
    }

    @Test func mergesIntoExistingRecord() throws {
        _ = store.addBookmark(hash: "v1:a", page: 9, note: "synced")
        let book = legacyBook(hash: "v1:a", marks: [3, 9])

        LegacyMigrator.migrate(book: book, context: context, store: store)

        #expect(try context.fetch(FetchDescriptor<BookRecord>()).count == 1)
        #expect(store.bookmarks(for: "v1:a").map(\.pageNumber) == [3, 9])
    }

    @Test func doesNotOverwriteNewerOwnProgress() {
        store.saveProgress(hash: "v1:a", page: 15, completed: false, at: t0.addingTimeInterval(100))
        let book = legacyBook(hash: "v1:a", page: 7, at: t0)

        LegacyMigrator.migrate(book: book, context: context, store: store)

        #expect(store.progress(for: "v1:a")?.currentPage == 15)
        #expect(book.progress == nil)
    }

    @Test func unreachableBookKeepsLegacyData() throws {
        let book = legacyBook(hash: nil, page: 4, marks: [2])

        LegacyMigrator.migrate(book: book, context: context, store: store)

        #expect(book.progress?.currentPage == 4)
        #expect(book.bookmarks.map(\.pageNumber) == [2])
        #expect(try context.fetch(FetchDescriptor<BookRecord>()).isEmpty)
    }

    @Test func migratesTagsByNameAndBookLinks() throws {
        let hashed = legacyBook(hash: "v1:a")
        let unhashed = legacyBook(hash: nil)
        let tag = MangaViewer.Tag(name: "SF", colorHex: "#123456")
        context.insert(tag)
        hashed.tags = [tag]
        unhashed.tags = [tag]
        let empty = MangaViewer.Tag(name: "unused", colorHex: "#000000")
        context.insert(empty)
        try context.save()

        LegacyMigrator.migrateTags(context: context, store: store)

        let synced = store.tags()
        #expect(synced.map(\.name) == ["SF", "unused"])
        #expect(synced.first?.colorHex == "#123456")
        #expect(synced.first?.records?.map(\.contentHash) == ["v1:a"])
        // The tag stays until every book in it has a hash, so the unhashed book's link is not lost.
        #expect(try context.fetch(FetchDescriptor<MangaViewer.Tag>()).map(\.name) == ["SF"])
        #expect(unhashed.tags.map(\.name) == ["SF"])
    }

    @Test func migrateLinksBookToSyncedTagAndDropsEmptyLegacyTag() throws {
        let book = legacyBook(hash: nil)
        let tag = MangaViewer.Tag(name: "SF")
        context.insert(tag)
        book.tags = [tag]
        try context.save()
        LegacyMigrator.migrateTags(context: context, store: store)

        book.contentHash = "v1:late"
        LegacyMigrator.migrate(book: book, context: context, store: store)

        #expect(store.tags().first?.records?.map(\.contentHash) == ["v1:late"])
        #expect(try context.fetch(FetchDescriptor<MangaViewer.Tag>()).isEmpty)
    }

    @Test func migrationIsIdempotent() throws {
        let book = legacyBook(hash: "v1:a", marks: [3])

        LegacyMigrator.migrate(book: book, context: context, store: store)
        LegacyMigrator.migrate(book: book, context: context, store: store)

        #expect(try context.fetch(FetchDescriptor<BookRecord>()).count == 1)
        #expect(store.bookmarks(for: "v1:a").map(\.pageNumber) == [3])
        #expect(try context.fetch(FetchDescriptor<DeviceProgress>()).count == 1)
    }
}
