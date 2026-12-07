import Foundation
import Observation
import Testing
@testable import MangaViewer

private final class Flag: @unchecked Sendable {
    var raised = false
}

@Suite("Settings view model Tests")
@MainActor
struct SettingsViewModelTests {
    private func makeSettings() -> SettingsViewModel {
        let suite = "SettingsViewModelTests-\(UUID().uuidString)"
        return SettingsViewModel(store: UserDefaults(suiteName: suite) ?? .standard)
    }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func removingAWatchedFolderNotifiesTheViewsThatListThem() async throws {
        let settings = makeSettings()
        let watched = try folder()
        await settings.addWatchedFolder(watched)
        let changed = Flag()
        withObservationTracking { _ = settings.watchedFolders } onChange: { changed.raised = true }

        await settings.removeWatchedFolder(watched)

        #expect(changed.raised)
        #expect(settings.watchedFolders.isEmpty)
    }

    @Test func removingAWatchedFolderTellsTheLibraryToStopWatchingIt() async throws {
        let settings = makeSettings()
        let watched = try folder()
        await settings.addWatchedFolder(watched)
        let posted = Flag()
        let observer = NotificationCenter.default.addObserver(
            forName: .watchedFolderRemoved, object: nil, queue: nil
        ) { note in
            if note.object as? URL == watched { posted.raised = true }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        await settings.removeWatchedFolder(watched)

        #expect(posted.raised)
    }

    @Test func addingAWatchedFolderNotifiesTheViewsThatListThem() async throws {
        let settings = makeSettings()
        let changed = Flag()
        withObservationTracking { _ = settings.watchedFolders } onChange: { changed.raised = true }

        try await settings.addWatchedFolder(folder())

        #expect(changed.raised)
    }
}
