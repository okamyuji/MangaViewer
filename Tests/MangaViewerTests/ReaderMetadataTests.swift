import Foundation
import SwiftData
import Testing
@testable import MangaViewer

@MainActor
struct ReaderMetadataTests {
    /// A context does not keep its container alive, and SwiftData traps once the container is gone.
    private let container: ModelContainer
    private let context: ModelContext
    private let metadata: MetadataStore
    private let book: Book
    private let hash: String
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        context = ModelContext(container)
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

    @Test func toggleDuringOpenKeepsTheNewBooksBookmark() async throws {
        let (other, otherHash) = try makeOtherBook()
        _ = metadata.addBookmark(hash: otherHash, page: 4, note: nil)

        try await whileOpeningAfterPage4(other) { reader in
            #expect(!reader.canBookmark)
            reader.toggleBookmark()
        }

        #expect(metadata.bookmarks(for: otherHash).map(\.pageNumber) == [4])
    }

    @Test func addDuringOpenDoesNotMarkThePreviousBooksPage() async throws {
        let (other, otherHash) = try makeOtherBook()

        try await whileOpeningAfterPage4(other) { reader in
            reader.addBookmark(note: "x")
        }

        #expect(metadata.bookmarks(for: otherHash).isEmpty)
    }

    private func makeOtherBook() throws -> (Book, String) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("Other.cbz")
        try SampleBook.writeCBZ(to: url, pageCount: 8)
        let otherHash = try ContentHasher.hash(of: url, type: .cbz)
        let other = Book(title: "Other", filePath: url.path, type: .cbz, totalPages: 8)
        other.contentHash = otherHash
        context.insert(other)
        return (other, otherHash)
    }

    /// Runs `act` while `other` is opening and page 4 of the previous book is still current.
    private func whileOpeningAfterPage4(_ other: Book, act: (ReaderViewModel) -> Void) async throws {
        let reader = makeReader()
        await reader.openBook(book, modelContext: context, metadata: metadata, startPage: 4)
        let gate = IdentifyGate()
        reader.beforePagesOpen = { await gate.hold() }

        let opening = Task { await reader.openBook(other, modelContext: context, metadata: metadata) }
        for _ in 0 ..< 250 where !gate.reached {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(gate.reached)
        act(reader)
        gate.release()
        await opening.value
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

    @Test func closingWhileTheHashIsComputedKeepsTheSyncedPosition() async throws {
        book.contentHash = nil
        let other = DeviceProgress()
        other.deviceID = "elsewhere"
        other.currentPage = 4
        other.updatedAt = t0
        context.insert(other)
        other.record = metadata.record(for: hash)
        let reader = makeReader()

        let gate = IdentifyGate()
        reader.beforeIdentify = { await gate.hold() }

        let opening = Task { await reader.openBook(book, modelContext: context, metadata: metadata) }
        for _ in 0 ..< 250 where !gate.reached {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(gate.reached)
        #expect(book.contentHash == nil)
        reader.closeBook()
        gate.release()
        await opening.value

        #expect(metadata.progress(for: hash)?.currentPage == 4)
    }

    @Test func pagesAreCountedOnlyAfterTheBookIsIdentified() async {
        book.contentHash = nil
        let reader = makeReader()

        let opening = Task { await reader.openBook(book, modelContext: context, metadata: metadata) }
        var turns = 0
        while reader.totalPages == 0, turns < 100_000 {
            await Task.yield()
            turns += 1
        }
        // Page turns and saves need a page count, so none can act on a guessed position.
        #expect(reader.totalPages > 0)
        #expect(book.contentHash != nil)
        await opening.value
        reader.closeBook()
    }

    @Test func reachingTheLastStepMarksTheBookCompletedAndOneStepBeforeDoesNot() async {
        let reader = makeReader()
        await reader.openBook(book, modelContext: context, metadata: metadata, startPage: 0)
        // No view lays the reader out in tests, so it shows two-page spreads: the last spread starts two from the end.
        let lastStart = reader.totalPages - 2

        reader.goToPage(lastStart - 1)
        reader.closeBook()
        #expect(metadata.progress(for: hash)?.isCompleted == false)

        await reader.openBook(book, modelContext: context, metadata: metadata, startPage: lastStart)
        reader.closeBook()
        #expect(metadata.progress(for: hash)?.isCompleted == true)
    }

    @Test func aBookWhoseHashFailsStillKeepsItsPositionInTheOldStore() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for index in 1 ... 4 {
            let page = folder.appendingPathComponent(String(format: "%03d.png", index))
            try TestImages.pngData(width: 8, height: 8).write(to: page)
        }
        let locked = folder.appendingPathComponent("extra")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        let unhashable = Book(title: "pages", filePath: folder.path, type: .folder, totalPages: 4)
        context.insert(unhashable)
        let reader = makeReader()

        await reader.openBook(unhashable, modelContext: context, metadata: metadata, startPage: 2)
        reader.closeBook()

        #expect(unhashable.contentHash == nil)
        #expect(unhashable.progress?.currentPage == 2)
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

/// Holds the reader just before it computes a book's hash, until `release` runs.
@MainActor
final class IdentifyGate {
    private(set) var reached = false
    private let (released, continuation) = AsyncStream<Void>.makeStream()

    func hold() async {
        reached = true
        for await _ in released {
            break
        }
    }

    func release() {
        continuation.yield()
    }
}
