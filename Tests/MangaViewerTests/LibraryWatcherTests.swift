import Foundation
import Testing
@testable import MangaViewer

@Suite("Library watcher Tests", .serialized)
@MainActor
struct LibraryWatcherTests {
    private func notified(_ watcher: LibraryWatcher, afterWritingInto folder: URL) async throws -> Bool {
        var changed = false
        watcher.onFilesChanged = { changed = true }
        try Data("x".utf8).write(to: folder.appendingPathComponent("\(UUID().uuidString).cbz"))
        for _ in 0 ..< 60 where !changed {
            try await Task.sleep(for: .milliseconds(100))
        }
        return changed
    }

    @Test func unwatchingAFolderKeepsWatchingAWatchedFolderInsideIt() async throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let child = parent.appendingPathComponent("Empty")
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        let watcher = LibraryWatcher()
        defer { watcher.unwatchAll() }
        watcher.watch(folder: parent)
        watcher.watch(folder: child)

        watcher.unwatch(folder: parent)

        #expect(try await notified(watcher, afterWritingInto: child))
    }

    @Test func unwatchingAFolderStopsWatchingIt() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let watcher = LibraryWatcher()
        defer { watcher.unwatchAll() }
        watcher.watch(folder: folder)

        watcher.unwatch(folder: folder)

        #expect(try await !notified(watcher, afterWritingInto: folder))
    }
}
