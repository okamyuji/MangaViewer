import Foundation
import SwiftData
import Testing
@testable import MangaViewer

@MainActor
private func insertRecord(
    _ context: ModelContext, hash: String, createdAt: Date, id: UUID = UUID()
) -> BookRecord {
    let record = BookRecord()
    record.contentHash = hash
    record.createdAt = createdAt
    record.id = id
    context.insert(record)
    return record
}

@MainActor
private func insertProgress(
    _ context: ModelContext, to record: BookRecord, device: String, page: Int, at date: Date
) {
    let progress = DeviceProgress()
    progress.deviceID = device
    progress.currentPage = page
    progress.updatedAt = date
    context.insert(progress)
    progress.record = record
}

@MainActor
private func insertBookmark(_ context: ModelContext, to record: BookRecord, page: Int, createdAt: Date) {
    let bookmark = SyncedBookmark()
    bookmark.pageNumber = page
    bookmark.createdAt = createdAt
    context.insert(bookmark)
    bookmark.record = record
}

@MainActor
struct MetadataStoreTests {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    /// A context does not keep its container alive, and SwiftData traps once the container is gone.
    private let container: ModelContainer

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
    }

    private func makeStore(device: String = "A") -> (MetadataStore, ModelContext) {
        (MetadataStore(context: container.mainContext, deviceID: device), container.mainContext)
    }

    @Test func recordIsCreatedOnce() throws {
        let (store, context) = makeStore()
        let first = store.record(for: "v1:a")
        let second = store.record(for: "v1:a")
        #expect(first.id == second.id)
        #expect(try context.fetch(FetchDescriptor<BookRecord>()).count == 1)
    }

    @Test func saveProgressWritesOnlyOwnDevice() {
        let (store, context) = makeStore(device: "A")
        let record = store.record(for: "v1:a")
        insertProgress(context, to: record, device: "B", page: 30, at: t0)

        store.saveProgress(hash: "v1:a", page: 5, completed: false, at: t0.addingTimeInterval(10))
        store.saveProgress(hash: "v1:a", page: 6, completed: true, at: t0.addingTimeInterval(20))

        let rows = (record.progresses ?? []).sorted { $0.deviceID < $1.deviceID }
        #expect(rows.map(\.deviceID) == ["A", "B"])
        #expect(rows.map(\.currentPage) == [6, 30])
        #expect(rows.map(\.isCompleted) == [true, false])
    }

    @Test func progressReturnsNewestAcrossDevices() {
        let (store, context) = makeStore(device: "A")
        let record = store.record(for: "v1:a")
        insertProgress(context, to: record, device: "A", page: 10, at: t0)
        insertProgress(context, to: record, device: "B", page: 20, at: t0.addingTimeInterval(1))
        #expect(store.progress(for: "v1:a")?.currentPage == 20)
    }

    @Test func progressIsNilWithoutRecord() {
        let (store, _) = makeStore()
        #expect(store.progress(for: "v1:none") == nil)
    }

    @Test func dedupKeepsOldestAndMergesChildren() throws {
        let (store, context) = makeStore()
        let older = insertRecord(context, hash: "v1:a", createdAt: t0)
        let newer = insertRecord(context, hash: "v1:a", createdAt: t0.addingTimeInterval(5))
        insertBookmark(context, to: older, page: 3, createdAt: t0.addingTimeInterval(2))
        insertBookmark(context, to: newer, page: 3, createdAt: t0.addingTimeInterval(1))
        insertBookmark(context, to: newer, page: 8, createdAt: t0)
        insertProgress(context, to: newer, device: "B", page: 40, at: t0)
        let olderID = older.id

        store.deduplicate()

        let records = try context.fetch(FetchDescriptor<BookRecord>())
        #expect(records.map(\.id) == [olderID])
        let marks = store.bookmarks(for: "v1:a")
        #expect(marks.map(\.pageNumber) == [3, 8])
        #expect(marks.first?.createdAt == t0.addingTimeInterval(1))
        #expect(store.progress(for: "v1:a")?.currentPage == 40)
    }

    @Test func dedupIsDeterministicRegardlessOfFetchOrder() throws {
        let (store, context) = makeStore()
        let low = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
        let high = try #require(UUID(uuidString: "FFFFFFFF-0000-0000-0000-000000000001"))
        _ = insertRecord(context, hash: "v1:a", createdAt: t0, id: high)
        _ = insertRecord(context, hash: "v1:a", createdAt: t0, id: low)

        store.deduplicate()

        #expect(try context.fetch(FetchDescriptor<BookRecord>()).map(\.id) == [low])
    }

    @Test func dedupKeepsNewerProgressForSameDevice() throws {
        let (store, context) = makeStore()
        let older = insertRecord(context, hash: "v1:a", createdAt: t0)
        let newer = insertRecord(context, hash: "v1:a", createdAt: t0.addingTimeInterval(5))
        insertProgress(context, to: older, device: "A", page: 1, at: t0)
        insertProgress(context, to: newer, device: "A", page: 9, at: t0.addingTimeInterval(3))

        store.deduplicate()

        let rows = try context.fetch(FetchDescriptor<DeviceProgress>())
        #expect(rows.map(\.currentPage) == [9])
        #expect(rows.first?.record?.id == older.id)
    }

    @Test func dedupLeavesDistinctHashesAlone() throws {
        let (store, context) = makeStore()
        _ = insertRecord(context, hash: "v1:a", createdAt: t0)
        _ = insertRecord(context, hash: "v1:b", createdAt: t0)
        store.deduplicate()
        #expect(try context.fetch(FetchDescriptor<BookRecord>()).count == 2)
    }

    @Test func dedupMergesTagsByNameAndMovesRecords() {
        let (store, context) = makeStore()
        let record = insertRecord(context, hash: "v1:a", createdAt: t0)
        let keep = SyncedTag()
        keep.name = "SF"
        keep.createdAt = t0
        let dupe = SyncedTag()
        dupe.name = "SF"
        dupe.createdAt = t0.addingTimeInterval(1)
        context.insert(keep)
        context.insert(dupe)
        dupe.records = [record]

        store.deduplicate()

        let tags = store.tags()
        #expect(tags.map(\.id) == [keep.id])
        #expect(tags.first?.records?.map(\.id) == [record.id])
    }

    @Test func dedupMovesTagsOfDuplicateRecord() throws {
        let (store, context) = makeStore()
        let older = insertRecord(context, hash: "v1:a", createdAt: t0)
        let newer = insertRecord(context, hash: "v1:a", createdAt: t0.addingTimeInterval(5))
        let shared = store.addTag(name: "shared", colorHex: "#000000")
        let onlyNewer = store.addTag(name: "only", colorHex: "#000000")
        older.tags = [shared]
        newer.tags = [shared, onlyNewer]

        store.deduplicate()

        let survivor = try #require(try context.fetch(FetchDescriptor<BookRecord>()).first)
        #expect(Set((survivor.tags ?? []).map(\.name)) == ["shared", "only"])
        #expect(survivor.tags?.count == 2)
    }

    @Test func dedupKeepsBookmarksOnDifferentPages() {
        let (store, context) = makeStore()
        let older = insertRecord(context, hash: "v1:a", createdAt: t0)
        let newer = insertRecord(context, hash: "v1:a", createdAt: t0.addingTimeInterval(5))
        insertBookmark(context, to: older, page: 3, createdAt: t0.addingTimeInterval(9))
        insertBookmark(context, to: newer, page: 8, createdAt: t0)

        store.deduplicate()

        #expect(store.bookmarks(for: "v1:a").map(\.pageNumber) == [3, 8])
    }

    @Test func tagsMergesDuplicatesBeforeReturning() throws {
        let (store, context) = makeStore()
        for offset in [0.0, 1.0] {
            let tag = SyncedTag()
            tag.name = "SF"
            tag.createdAt = t0.addingTimeInterval(offset)
            context.insert(tag)
        }

        #expect(store.tags().map(\.name) == ["SF"])
        #expect(try context.fetch(FetchDescriptor<SyncedTag>()).count == 1)
    }

    @Test func changesAreSavedForOtherContexts() throws {
        let (store, _) = makeStore()
        _ = store.record(for: "v1:created")
        let fresh = { ModelContext(container) }
        #expect(try fresh().fetch(FetchDescriptor<BookRecord>()).map(\.contentHash) == ["v1:created"])

        store.saveProgress(hash: "v1:created", page: 4, completed: false, at: t0)
        #expect(try fresh().fetch(FetchDescriptor<DeviceProgress>()).map(\.currentPage) == [4])

        let kept = store.addTag(name: "kept", colorHex: "#000000")
        let dropped = store.addTag(name: "dropped", colorHex: "#000000")
        #expect(try fresh().fetch(FetchDescriptor<SyncedTag>()).count == 2)
        store.deleteTag(dropped)
        #expect(try fresh().fetch(FetchDescriptor<SyncedTag>()).map(\.name) == [kept.name])
    }

    @Test func importBookmarkKeepsTheOlderOfTheSamePage() throws {
        let (store, _) = makeStore()
        _ = store.addBookmark(hash: "v1:a", page: 2, note: nil)

        store.importBookmark(hash: "v1:a", page: 2, note: "legacy", createdAt: t0)

        let mark = try #require(store.bookmarks(for: "v1:a").first)
        #expect(mark.createdAt == t0)
        #expect(mark.note == "legacy")
        #expect(store.bookmarks(for: "v1:a").count == 1)
    }

    @Test func readsSpanDuplicatesWithoutChangingTheStore() throws {
        let (store, context) = makeStore()
        let older = insertRecord(context, hash: "v1:a", createdAt: t0)
        let newer = insertRecord(context, hash: "v1:a", createdAt: t0.addingTimeInterval(5))
        insertProgress(context, to: older, device: "A", page: 1, at: t0)
        insertProgress(context, to: newer, device: "B", page: 9, at: t0.addingTimeInterval(1))
        insertBookmark(context, to: older, page: 3, createdAt: t0)
        insertBookmark(context, to: newer, page: 3, createdAt: t0.addingTimeInterval(1))
        insertBookmark(context, to: newer, page: 8, createdAt: t0)
        try context.save()

        #expect(store.progress(for: "v1:a")?.currentPage == 9)
        #expect(store.bookmarks(for: "v1:a").map(\.pageNumber) == [3, 8])
        // Reads run while SwiftUI evaluates a view, so they must not delete or save.
        #expect(try context.fetch(FetchDescriptor<BookRecord>()).count == 2)
        #expect(!context.hasChanges)
    }

    @Test func latestProgressByHashPicksNewestAcrossRecordsAndDevices() {
        let (_, context) = makeStore()
        let first = insertRecord(context, hash: "v1:a", createdAt: t0)
        let duplicate = insertRecord(context, hash: "v1:a", createdAt: t0.addingTimeInterval(5))
        let other = insertRecord(context, hash: "v1:b", createdAt: t0)
        insertProgress(context, to: first, device: "A", page: 1, at: t0)
        insertProgress(context, to: duplicate, device: "B", page: 6, at: t0.addingTimeInterval(2))
        insertProgress(context, to: other, device: "A", page: 4, at: t0)

        let latest = MetadataStore.latestProgress(in: [first, duplicate, other])

        #expect(latest["v1:a"]?.currentPage == 6)
        #expect(latest["v1:b"]?.currentPage == 4)
        #expect(latest.count == 2)
    }

    @Test func booksTaggedFiltersByTheTagsHashes() {
        let (store, _) = makeStore()
        let tag = store.addTag(name: "SF", colorHex: "#000000")
        tag.records = [store.record(for: "v1:in")]
        let tagged = Book(title: "in", filePath: "/in", type: .cbz, totalPages: 1)
        tagged.contentHash = "v1:in"
        let untagged = Book(title: "out", filePath: "/out", type: .cbz, totalPages: 1)
        untagged.contentHash = "v1:out"
        let unhashed = Book(title: "none", filePath: "/none", type: .cbz, totalPages: 1)

        #expect(Book.tagged(tag, in: [tagged, untagged, unhashed]).map(\.title) == ["in"])
    }

    @Test func addBookmarkRejectsDuplicatePage() {
        let (store, _) = makeStore()
        #expect(store.addBookmark(hash: "v1:a", page: 4, note: nil))
        #expect(!store.addBookmark(hash: "v1:a", page: 4, note: "again"))
        #expect(store.bookmarks(for: "v1:a").map(\.pageNumber) == [4])
    }

    @Test func removeBookmarkDeletesIt() throws {
        let (store, _) = makeStore()
        _ = store.addBookmark(hash: "v1:a", page: 4, note: nil)
        let mark = try #require(store.bookmarks(for: "v1:a").first)
        store.removeBookmark(mark)
        #expect(store.bookmarks(for: "v1:a").isEmpty)
    }

    @Test func tagsAreSortedByName() {
        let (store, _) = makeStore()
        _ = store.addTag(name: "b", colorHex: "#000000")
        _ = store.addTag(name: "a", colorHex: "#FFFFFF")
        #expect(store.tags().map(\.name) == ["a", "b"])
    }

    @Test func deleteTagKeepsRecords() throws {
        let (store, context) = makeStore()
        let record = store.record(for: "v1:a")
        let tag = store.addTag(name: "x", colorHex: "#000000")
        tag.records = [record]
        store.deleteTag(tag)
        #expect(store.tags().isEmpty)
        #expect(try context.fetch(FetchDescriptor<BookRecord>()).count == 1)
    }

    @Test func lateProgressOfAMergedDuplicateIsReattached() {
        let (store, context) = makeStore()
        store.saveProgress(hash: "v1:a", page: 2, completed: false, at: t0)
        let late = DeviceProgress()
        late.deviceID = "B"
        late.currentPage = 9
        late.updatedAt = t0.addingTimeInterval(60)
        late.contentHash = "v1:a"
        context.insert(late)

        store.deduplicate()

        #expect(late.record?.contentHash == "v1:a")
        #expect(store.progress(for: "v1:a")?.currentPage == 9)
    }

    @Test func lateProgressOlderThanTheSameDevicesRowIsDropped() throws {
        let (store, context) = makeStore(device: "B")
        store.saveProgress(hash: "v1:a", page: 5, completed: false, at: t0.addingTimeInterval(60))
        let late = DeviceProgress()
        late.deviceID = "B"
        late.currentPage = 1
        late.updatedAt = t0
        late.contentHash = "v1:a"
        context.insert(late)

        store.deduplicate()

        #expect(store.progress(for: "v1:a")?.currentPage == 5)
        #expect(try context.fetch(FetchDescriptor<DeviceProgress>()).count == 1)
    }

    @Test func lateBookmarkOfAMergedDuplicateIsReattached() {
        let (store, context) = makeStore()
        _ = store.addBookmark(hash: "v1:a", page: 1, note: nil)
        let late = SyncedBookmark()
        late.pageNumber = 7
        late.contentHash = "v1:a"
        context.insert(late)

        store.deduplicate()

        #expect(store.bookmarks(for: "v1:a").map(\.pageNumber) == [1, 7])
    }

    @Test func newRowsCarryTheirBooksHash() {
        let (store, _) = makeStore()
        store.saveProgress(hash: "v1:a", page: 1, completed: false)
        _ = store.addBookmark(hash: "v1:a", page: 2, note: nil)
        #expect(store.record(for: "v1:a").progresses?.map(\.contentHash) == ["v1:a"])
        #expect(store.bookmarks(for: "v1:a").map(\.contentHash) == ["v1:a"])
    }

    @Test func removeBookmarkRemovesThePageFromEveryDuplicate() throws {
        let (store, context) = makeStore()
        let first = insertRecord(context, hash: "v1:a", createdAt: t0)
        let second = insertRecord(context, hash: "v1:a", createdAt: t0.addingTimeInterval(1))
        insertBookmark(context, to: first, page: 4, createdAt: t0)
        insertBookmark(context, to: second, page: 4, createdAt: t0)
        insertBookmark(context, to: second, page: 6, createdAt: t0)
        let shown = try #require(store.bookmarks(for: "v1:a").first { $0.pageNumber == 4 })

        store.removeBookmark(shown)

        #expect(store.bookmarks(for: "v1:a").map(\.pageNumber) == [6])
    }

    @Test func unhashedBookKeepsItsLegacyTagUntilIdentified() {
        let (store, context) = makeStore()
        let tag = store.addTag(name: "SF", colorHex: "#000000")
        let legacy = MangaViewer.Tag(name: "SF", colorHex: "#000000")
        context.insert(legacy)
        let unhashed = Book(title: "cloud", filePath: "/cloud", type: .cbz, totalPages: 1)
        context.insert(unhashed)
        unhashed.tags = [legacy]
        let other = Book(title: "plain", filePath: "/plain", type: .cbz, totalPages: 1)
        context.insert(other)

        #expect(Book.tagged(tag, in: [unhashed, other]).map(\.title) == ["cloud"])
    }
}
