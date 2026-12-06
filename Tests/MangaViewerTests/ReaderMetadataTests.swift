import Foundation
import SwiftData
import Testing
@testable import MangaViewer

@MainActor
struct ReaderMetadataTests {
    private let context: ModelContext
    private let metadata: MetadataStore
    private let book: Book
    private let hash: String
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    init() throws {
        context = try ModelContext(ModelContainerFactory.make(inMemory: true))
        metadata = MetadataStore(context: context, deviceID: "here")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("Vol 1.cbz")
        try SampleBook.writeCBZ(to: url, pageCount: 6)
        hash = try ContentHasher.hash(of: url, type: .cbz)
        book = Book(title: "Vol 1", filePath: url.path, type: .cbz, totalPages: 6)
        book.contentHash = hash
        context.insert(book)
    }

    private func makeReader() -> ReaderViewModel {
        ReaderViewModel(settings: SettingsViewModel(store: UserDefaults(suiteName: "ReaderMetadataTests.\(UUID())")!))
    }

    @Test func openBookStartsAtSyncedProgress() async {
        let record = metadata.record(for: hash)
        let other = DeviceProgress()
        other.deviceID = "elsewhere"
        other.currentPage = 4
        other.updatedAt = t0
        context.insert(other)
        other.record = record
        let reader = makeReader()

        await reader.openBook(book, modelContext: context, metadata: metadata)

        #expect(reader.currentPage == 4)
        reader.closeBook()
    }

    @Test func pageTurnSavesOwnDeviceProgress() async throws {
        let reader = makeReader()
        await reader.openBook(book, modelContext: context, metadata: metadata, startPage: 1)

        reader.goToPage(3)
        for _ in 0 ..< 100 where metadata.progress(for: hash)?.currentPage != 3 {
            try await Task.sleep(for: .milliseconds(20))
        }

        let rows = metadata.record(for: hash).progresses ?? []
        #expect(rows.map(\.deviceID) == ["here"])
        #expect(rows.first?.currentPage == 3)
        #expect(book.progress == nil)
        reader.closeBook()
    }

    @Test func toggleBookmarkUsesSyncedBookmarks() async {
        let reader = makeReader()
        await reader.openBook(book, modelContext: context, metadata: metadata, startPage: 2)

        reader.toggleBookmark()
        #expect(reader.hasBookmarkOnCurrentPage)
        #expect(reader.sortedBookmarks.map(\.pageNumber) == [2])
        #expect(metadata.bookmarks(for: hash).map(\.pageNumber) == [2])

        reader.toggleBookmark()
        #expect(!reader.hasBookmarkOnCurrentPage)
        #expect(metadata.bookmarks(for: hash).isEmpty)
        reader.closeBook()
    }

    @Test func unhashedBookOpensAtItsSyncedProgressOnceIdentified() async throws {
        book.contentHash = nil
        let other = DeviceProgress()
        other.deviceID = "elsewhere"
        other.currentPage = 4
        other.updatedAt = t0
        context.insert(other)
        other.record = metadata.record(for: hash)
        let reader = makeReader()

        await reader.openBook(book, modelContext: context, metadata: metadata)
        try await Task.sleep(for: .milliseconds(200))

        #expect(reader.currentPage == 4)
        #expect(metadata.progress(for: hash)?.currentPage == 4)
        reader.closeBook()
    }

    @Test func bookmarkingWaitsForTheBooksHash() async {
        let reader = makeReader()
        await reader.openBook(book, modelContext: context)

        #expect(!reader.canBookmark)
        reader.closeBook()
    }

    @Test func openBookComputesMissingHashAndMigrates() async {
        book.contentHash = nil
        let legacy = ReadingProgress(currentPage: 5)
        legacy.updatedAt = t0
        book.progress = legacy
        let reader = makeReader()

        await reader.openBook(book, modelContext: context, metadata: metadata)

        #expect(reader.currentPage == 5)
        #expect(book.contentHash == hash)
        #expect(book.progress == nil)
        #expect(metadata.progress(for: hash)?.currentPage == 5)
        reader.closeBook()
    }
}
