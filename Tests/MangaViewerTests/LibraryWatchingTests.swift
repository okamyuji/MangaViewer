import Foundation
import SwiftData
import Testing
@testable import MangaViewer

/// A context does not keep its container alive, and SwiftData traps once the container is gone.
@MainActor private var keptContainers: [ModelContainer] = []

@MainActor
private func makeContext() throws -> ModelContext {
    let schema = Schema([Book.self, ReadingProgress.self, Bookmark.self, Tag.self])
    let container = try ModelContainer(
        for: schema,
        configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)]
    )
    keptContainers.append(container)
    return ModelContext(container)
}

/// An emptied settings suite that no other live store shares, though tests in other suites run
/// alongside. Names are numbered slots handed back on release: a fresh name per test would leave a
/// preferences file behind on every run, since the preferences daemon keeps or rewrites the file.
private final class IsolatedDefaults: UserDefaults {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var slotsInUse = Set<Int>()
    private let slot: Int

    init() {
        let slot = Self.lock.withLock {
            let free = (0...).first { !Self.slotsInUse.contains($0) }!
            Self.slotsInUse.insert(free)
            return free
        }
        self.slot = slot
        let name = "MangaViewerTests.\(slot)"
        UserDefaults().removePersistentDomain(forName: name)
        super.init(suiteName: name)!
    }

    deinit {
        Self.lock.withLock { _ = Self.slotsInUse.remove(slot) }
    }
}

private func makeIsolatedSettingsStore() -> UserDefaults {
    IsolatedDefaults()
}

private func makeFolderWithSampleBook(pages: Int) throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try SampleBook.writeCBZ(to: folder.appendingPathComponent("sample.cbz"), pageCount: pages)
    return folder
}

@Suite("Library watching Tests", .serialized)
@MainActor
struct LibraryWatchingTests {
    @Test("rescanning watched folders imports each archive once")
    func rescanImportsOnce() async throws {
        let context = try makeContext()
        let settings = SettingsViewModel(store: makeIsolatedSettingsStore())
        try await settings.addWatchedFolder(makeFolderWithSampleBook(pages: 3))
        let library = LibraryViewModel(modelContext: context, startWatching: false, settings: settings)

        await library.rescanWatchedFolders()
        await library.rescanWatchedFolders()

        let books = try context.fetch(FetchDescriptor<Book>())
        #expect(books.count == 1)
        #expect(books.first?.title == "sample")
        #expect(books.first?.totalPages == 3)
        #expect(books.first?.thumbnailData != nil)
    }

    @Test("overlapping rescans (launch scan plus pull-to-refresh) import each archive once")
    func overlappingRescansImportOnce() async throws {
        let context = try makeContext()
        let settings = SettingsViewModel(store: makeIsolatedSettingsStore())
        let folder = try makeFolderWithSampleBook(pages: 2)
        for index in 1 ... 5 {
            try SampleBook.writeCBZ(to: folder.appendingPathComponent("extra\(index).cbz"), pageCount: 2)
        }
        await settings.addWatchedFolder(folder)
        let library = LibraryViewModel(modelContext: context, startWatching: false, settings: settings)

        async let first: Void = library.rescanWatchedFolders()
        async let second: Void = library.rescanWatchedFolders()
        _ = await (first, second)

        #expect(try context.fetchCount(FetchDescriptor<Book>()) == 6)
    }

    @Test("a launch rescan overlapping a manual import of the same folder imports each archive once")
    func rescanAndManualImportImportOnce() async throws {
        let context = try makeContext()
        let settings = SettingsViewModel(store: makeIsolatedSettingsStore())
        let folder = try makeFolderWithSampleBook(pages: 2)
        for index in 1 ... 5 {
            try SampleBook.writeCBZ(to: folder.appendingPathComponent("extra\(index).cbz"), pageCount: 2)
        }
        await settings.addWatchedFolder(folder)
        let library = LibraryViewModel(modelContext: context, startWatching: false, settings: settings)

        async let rescan: Void = library.rescanWatchedFolders()
        async let manual: Void = library.addFolder(folder)
        _ = await (rescan, manual)

        #expect(try context.fetchCount(FetchDescriptor<Book>()) == 6)
    }

    @Test("a folder picked with Add Books is watched, so books added to it later are imported on rescan")
    func addedBooksFolderIsRescanned() async throws {
        let context = try makeContext()
        let settings = SettingsViewModel(store: makeIsolatedSettingsStore())
        let folder = try makeFolderWithSampleBook(pages: 2)
        let library = LibraryViewModel(modelContext: context, startWatching: false, settings: settings)

        await library.addFolder(folder)
        try SampleBook.writeCBZ(to: folder.appendingPathComponent("later.cbz"), pageCount: 2)
        await library.rescanWatchedFolders()

        #expect(settings.watchedFolders == [folder])
        #expect(try context.fetchCount(FetchDescriptor<Book>()) == 2)
    }

    @Test("a folder added in Settings is imported without restarting the app")
    func addedFolderIsImported() async throws {
        let context = try makeContext()
        let settings = SettingsViewModel(store: makeIsolatedSettingsStore())
        let library = LibraryViewModel(modelContext: context, startWatching: true, settings: settings)

        try await settings.addWatchedFolder(makeFolderWithSampleBook(pages: 2))

        var count = 0
        for _ in 0 ..< 50 where count == 0 {
            try await Task.sleep(for: .milliseconds(100))
            count = try context.fetchCount(FetchDescriptor<Book>())
        }
        #expect(count == 1)
        _ = library
    }

    @Test("a folder whose bookmark cannot be created is not added to the watched folders")
    func unbookmarkableFolderIsRejected() async {
        let settings = SettingsViewModel(store: makeIsolatedSettingsStore())
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

        let added = await settings.addWatchedFolder(missing)

        #expect(added == false)
        #expect(settings.watchedFolders.isEmpty)
    }

    @Test("a watched folder the app can no longer access is reported instead of skipped silently")
    func inaccessibleWatchedFolderIsReported() async throws {
        let context = try makeContext()
        let settings = SettingsViewModel(store: makeIsolatedSettingsStore())
        let name = "Gone-\(UUID().uuidString)"
        settings.watchedFolders = [FileManager.default.temporaryDirectory.appendingPathComponent(name)]
        let library = LibraryViewModel(modelContext: context, startWatching: false, settings: settings)
        AppState.shared.openError = nil
        AppState.shared.showError = false
        defer {
            AppState.shared.openError = nil
            AppState.shared.showError = false
        }

        await library.rescanWatchedFolders()

        #expect(AppState.shared.showError)
        #expect(AppState.shared.openError?.contains(name) == true)

        // macOS rescans on every file change; the same folder is reported only once
        AppState.shared.showError = false
        await library.rescanWatchedFolders()
        #expect(AppState.shared.showError == false)
    }

    @Test("a reader whose open was cancelled does not keep the book it finished opening")
    func cancelledOpenIsDropped() async throws {
        let context = try makeContext()
        let folder = try makeFolderWithSampleBook(pages: 3)
        let book = Book(
            title: "sample", filePath: folder.appendingPathComponent("sample.cbz").path, type: .cbz, totalPages: 3
        )
        context.insert(book)
        let reader = makeIsolatedReader()

        let open = Task { await reader.openBook(book, modelContext: context) }
        open.cancel()
        await open.value

        #expect(reader.totalPages == 0)
    }

    @Test("a reader reopened before its previous open finished keeps only the latest book")
    func staleOpenDoesNotOverwriteNewerOpen() async throws {
        let context = try makeContext()
        // Listing thousands of files makes the first open finish after the second one
        let slowFolder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: slowFolder, withIntermediateDirectories: true)
        for index in 0 ..< 3000 {
            FileManager.default.createFile(
                atPath: slowFolder.appendingPathComponent(String(format: "p%04d.png", index)).path, contents: nil
            )
        }
        let slowBook = Book(title: "slow", filePath: slowFolder.path, type: .folder, totalPages: 3000)
        let fastFolder = try makeFolderWithSampleBook(pages: 3)
        let fastBook = Book(
            title: "sample", filePath: fastFolder.appendingPathComponent("sample.cbz").path, type: .cbz, totalPages: 3
        )
        context.insert(slowBook)
        context.insert(fastBook)
        let reader = makeIsolatedReader()

        let stale = Task { await reader.openBook(slowBook, modelContext: context) }
        await Task.yield()
        reader.closeBook()
        let latest = Task { await reader.openBook(fastBook, modelContext: context) }
        await stale.value
        await latest.value

        #expect(reader.totalPages == 3)
        #expect(reader.currentBook === fastBook)
        #expect(reader.errorMessage == nil)
        #expect(reader.isLoading == false)
    }

    @Test("a book whose bookmark no longer resolves asks the user to add it again")
    func lostAccessAsksToReAdd() async throws {
        let context = try makeContext()
        let folder = try makeFolderWithSampleBook(pages: 2)
        let book = Book(
            title: "sample", filePath: folder.appendingPathComponent("sample.cbz").path, type: .cbz, totalPages: 2
        )
        book.bookmarkData = Data("not-a-bookmark".utf8)
        context.insert(book)
        let reader = makeIsolatedReader()

        await reader.openBook(book, modelContext: context)

        #expect(reader.errorMessage?.contains("Add it to the library again") == true)
    }

    @Test("only folders that hold pages become books; their parents and subfolders do not")
    func nestedFoldersImportOnlyPageFolders() async throws {
        let context = try makeContext()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let png = TestImages.pngData(width: 6, height: 9)
        func writePage(_ path: String) throws {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try png.write(to: url)
        }
        try writePage("Series/Vol1/001.png")
        try writePage("Series/Vol2/001.png")
        try writePage("Vol3/001.png")
        try writePage("Vol3/Extras/001.png")
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Loose"), withIntermediateDirectories: true
        )
        try SampleBook.writeCBZ(to: root.appendingPathComponent("Loose/book.cbz"), pageCount: 2)
        let settings = SettingsViewModel(store: makeIsolatedSettingsStore())
        await settings.addWatchedFolder(root)
        let library = LibraryViewModel(modelContext: context, startWatching: false, settings: settings)

        await library.rescanWatchedFolders()

        let titles = try context.fetch(FetchDescriptor<Book>()).map(\.title).sorted()
        #expect(titles == ["Vol1", "Vol2", "Vol3", "book"])
    }

    @Test("a folder of pages picked with Add Books becomes one book, and a rescan does not import it again")
    func pickedPageFolderIsOneBook() async throws {
        let context = try makeContext()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("Vol1")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try TestImages.pngData(width: 6, height: 9).write(to: folder.appendingPathComponent("001.png"))
        let settings = SettingsViewModel(store: makeIsolatedSettingsStore())
        let library = LibraryViewModel(modelContext: context, startWatching: false, settings: settings)

        await library.addFolder(folder)
        await library.rescanWatchedFolders()

        let books = try context.fetch(FetchDescriptor<Book>())
        #expect(books.map(\.title) == ["Vol1"])
        #expect(books.map(\.type) == [.folder])
    }

    @Test("a folder named like an image does not turn its parent into a book")
    func imageNamedFolderIsNotAPage() async throws {
        let context = try makeContext()
        let folder = try makeFolderWithSampleBook(pages: 2)
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("cover.jpg"), withIntermediateDirectories: true
        )
        let settings = SettingsViewModel(store: makeIsolatedSettingsStore())
        let library = LibraryViewModel(modelContext: context, startWatching: false, settings: settings)

        await library.addFolder(folder)

        #expect(try context.fetch(FetchDescriptor<Book>()).map(\.title) == ["sample"])
    }

    @Test("a watched folder without archives imports nothing")
    func emptyFolderImportsNothing() async throws {
        let context = try makeContext()
        let settings = SettingsViewModel(store: makeIsolatedSettingsStore())
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("text".utf8).write(to: folder.appendingPathComponent("readme.txt"))
        await settings.addWatchedFolder(folder)
        let library = LibraryViewModel(modelContext: context, startWatching: false, settings: settings)

        await library.rescanWatchedFolders()

        #expect(try context.fetchCount(FetchDescriptor<Book>()) == 0)
    }
}

@Suite("Reader defaults Tests")
@MainActor
struct ReaderDefaultsTests {
    @Test("a new reader starts with the reading direction and zoom chosen in Settings")
    func readerUsesSettingsDefaults() {
        let settings = SettingsViewModel(store: makeIsolatedSettingsStore())
        settings.readingDirection = .leftToRight
        settings.zoomMode = .fitWidth

        let reader = ReaderViewModel(settings: settings)

        #expect(reader.readingDirection == .leftToRight)
        #expect(reader.zoomMode == .fitWidth)
    }

    @Test("without saved settings the reader starts right-to-left and fit-page")
    func readerFallsBackToBuiltInDefaults() {
        let reader = ReaderViewModel(settings: SettingsViewModel(store: makeIsolatedSettingsStore()))

        #expect(reader.readingDirection == .rightToLeft)
        #expect(reader.zoomMode == .fitPage)
    }
}

/// A reader whose defaults come from an empty, per-test settings store.
@MainActor
func makeIsolatedReader() -> ReaderViewModel {
    ReaderViewModel(settings: SettingsViewModel(store: makeIsolatedSettingsStore()))
}

@MainActor
struct AddBookContentHashTests {
    @Test func addBookStoresContentHash() async throws {
        let context = try makeContext()
        let folder = try makeFolderWithSampleBook(pages: 2)
        let library = LibraryViewModel(
            modelContext: context, startWatching: false, settings: SettingsViewModel(store: makeIsolatedSettingsStore())
        )

        await library.addFolder(folder)

        let book = try #require(try context.fetch(FetchDescriptor<Book>()).first)
        let expected = try ContentHasher.hash(of: folder.appendingPathComponent("sample.cbz"), type: .cbz)
        #expect(book.contentHash == expected)
    }
}

@MainActor
struct LegacyAliasPathTests {
    @Test func bookSavedUnderASymlinkedPathIsNotAddedAgain() async throws {
        let context = try makeContext()
        let real = try makeFolderWithSampleBook(pages: 1)
        let alias = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: real)
        let aliasFile = alias.appendingPathComponent("sample.cbz")
        context.insert(Book(title: "sample", filePath: aliasFile.path, type: .cbz, totalPages: 1))
        try context.save()
        let library = LibraryViewModel(
            modelContext: context, startWatching: false, settings: SettingsViewModel(store: makeIsolatedSettingsStore())
        )

        await library.addFolder(aliasFile)

        #expect(try context.fetchCount(FetchDescriptor<Book>()) == 1)
    }
}

@MainActor
struct BackfillContentHashTests {
    @Test func backfillSkipsUnreachableFilesAndHashesOthers() async throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let folder = try makeFolderWithSampleBook(pages: 2)
        let file = folder.appendingPathComponent("sample.cbz")
        let reachable = Book(title: "here", filePath: file.path, type: .cbz, totalPages: 2)
        reachable.progress = ReadingProgress(currentPage: 1)
        let gonePath = folder.appendingPathComponent("gone.cbz").path
        let missing = Book(title: "gone", filePath: gonePath, type: .cbz, totalPages: 2)
        missing.progress = ReadingProgress(currentPage: 1)
        context.insert(reachable)
        context.insert(missing)
        try context.save()
        let metadata = MetadataStore(context: context, deviceID: "A")
        let library = LibraryViewModel(
            modelContext: context, startWatching: false, settings: SettingsViewModel(store: makeIsolatedSettingsStore())
        )

        await library.backfillContentHashes(metadata: metadata)

        let expected = try ContentHasher.hash(of: file, type: .cbz)
        #expect(reachable.contentHash == expected)
        #expect(reachable.progress == nil)
        #expect(metadata.progress(for: expected)?.currentPage == 1)
        #expect(missing.contentHash == nil)
        #expect(missing.progress?.currentPage == 1)
    }

    @Test func backfillSkipsABookDeletedBeforeItsTurn() async throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let file = try makeFolderWithSampleBook(pages: 2).appendingPathComponent("sample.cbz")
        let deletedFile = try makeFolderWithSampleBook(pages: 3).appendingPathComponent("sample.cbz")
        let deleted = Book(title: "deleted", filePath: deletedFile.path, type: .cbz, totalPages: 3)
        let kept = Book(title: "kept", filePath: file.path, type: .cbz, totalPages: 2)
        context.insert(deleted)
        context.insert(kept)
        // Migrating a tagged book writes a synced record, so a deleted book that backfill touched leaves one.
        let legacy = MangaViewer.Tag(name: "SF", colorHex: "#000000")
        context.insert(legacy)
        deleted.tags = [legacy]
        try context.save()
        context.delete(deleted)
        try context.save()
        let metadata = MetadataStore(context: context, deviceID: "A")
        let library = LibraryViewModel(
            modelContext: context, startWatching: false, settings: SettingsViewModel(store: makeIsolatedSettingsStore())
        )

        await library.backfill([deleted, kept], metadata: metadata)

        #expect(try kept.contentHash == (ContentHasher.hash(of: file, type: .cbz)))
        let deletedHash = try ContentHasher.hash(of: deletedFile, type: .cbz)
        #expect(try context.fetch(FetchDescriptor<BookRecord>()).allSatisfy { $0.contentHash != deletedHash })
    }
}

struct BackfillDownloadPolicyTests {
    @Test func onlyLocalOrFullyDownloadedFilesAreHashedInBackground() {
        #expect(LibraryViewModel.isLocallyAvailable(downloadStatus: nil))
        #expect(LibraryViewModel.isLocallyAvailable(downloadStatus: .current))
        #expect(!LibraryViewModel.isLocallyAvailable(downloadStatus: .notDownloaded))
        #expect(!LibraryViewModel.isLocallyAvailable(downloadStatus: .downloaded))
    }

    @Test func cloudOnlyFileIsNotHashedEvenWhenReadable() throws {
        let folder = try makeFolderWithSampleBook(pages: 1)
        let file = folder.appendingPathComponent("sample.cbz")
        #expect(LibraryViewModel.hashIfLocal(file, type: .cbz, downloadStatus: .notDownloaded) == nil)
        #expect(LibraryViewModel.hashIfLocal(file, type: .cbz, downloadStatus: nil) != nil)
    }
}

@Suite("Deleting books Tests", .serialized)
@MainActor
struct DeletingBooksTests {
    @Test func deletingTheLastBookOfAnAddedFolderStopsWatchingIt() async throws {
        let context = try makeContext()
        let settings = SettingsViewModel(store: makeIsolatedSettingsStore())
        let folder = try makeFolderWithSampleBook(pages: 2)
        let library = LibraryViewModel(modelContext: context, startWatching: false, settings: settings)
        await library.addFolder(folder)

        try await library.deleteBooks(context.fetch(FetchDescriptor<Book>())).value

        #expect(try context.fetchCount(FetchDescriptor<Book>()) == 0)
        #expect(settings.watchedFolders.isEmpty)
    }

    @Test func deletingOneOfTwoBooksKeepsWatchingTheFolder() async throws {
        let context = try makeContext()
        let settings = SettingsViewModel(store: makeIsolatedSettingsStore())
        let folder = try makeFolderWithSampleBook(pages: 2)
        try SampleBook.writeCBZ(to: folder.appendingPathComponent("second.cbz"), pageCount: 2)
        let library = LibraryViewModel(modelContext: context, startWatching: false, settings: settings)
        await library.addFolder(folder)

        let first = try #require(try context.fetch(FetchDescriptor<Book>()).first)
        await library.deleteBooks([first]).value

        #expect(try context.fetchCount(FetchDescriptor<Book>()) == 1)
        #expect(settings.watchedFolders == [folder])
    }

    @Test func deletingAPageFolderBookStopsWatchingThatFolder() async throws {
        let context = try makeContext()
        let settings = SettingsViewModel(store: makeIsolatedSettingsStore())
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("Vol1")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try TestImages.pngData(width: 6, height: 9).write(to: folder.appendingPathComponent("001.png"))
        let library = LibraryViewModel(modelContext: context, startWatching: false, settings: settings)
        await library.addFolder(folder)

        try await library.deleteBooks(context.fetch(FetchDescriptor<Book>())).value

        #expect(settings.watchedFolders.isEmpty)
    }

    @Test func deletingBooksOfOneFolderKeepsWatchingAFolderWhoseNameStartsTheSame() async throws {
        let context = try makeContext()
        let settings = SettingsViewModel(store: makeIsolatedSettingsStore())
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let manga = parent.appendingPathComponent("Manga")
        let manga2 = parent.appendingPathComponent("Manga2")
        for folder in [manga, manga2] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try SampleBook.writeCBZ(to: folder.appendingPathComponent("sample.cbz"), pageCount: 2)
        }
        let library = LibraryViewModel(modelContext: context, startWatching: false, settings: settings)
        await library.addFolder(manga)
        await library.addFolder(manga2)

        let inManga2 = try context.fetch(FetchDescriptor<Book>()).filter { $0.filePath.contains("/Manga2/") }
        try await library.deleteBooks(context.fetch(FetchDescriptor<Book>()).filter { !inManga2.contains($0) }).value

        #expect(settings.watchedFolders.map(\.lastPathComponent) == ["Manga2"])
    }

    @Test func deletingBooksLeavesAnUnrelatedEmptyWatchedFolderAlone() async throws {
        let context = try makeContext()
        let settings = SettingsViewModel(store: makeIsolatedSettingsStore())
        let folder = try makeFolderWithSampleBook(pages: 2)
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        await settings.addWatchedFolder(empty)
        let library = LibraryViewModel(modelContext: context, startWatching: false, settings: settings)
        await library.addFolder(folder)

        try await library.deleteBooks(context.fetch(FetchDescriptor<Book>())).value

        #expect(settings.watchedFolders == [empty])
    }
}
