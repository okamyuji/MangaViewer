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
            if note.object as? URL == watched {
                posted.raised = true
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        await settings.removeWatchedFolder(watched)

        #expect(posted.raised)
    }

    @Test func aChangeMadeThroughAnotherInstanceNotifiesTheViewsToo() async throws {
        let store = UserDefaults(suiteName: "SettingsViewModelTests-\(UUID().uuidString)") ?? .standard
        let shown = SettingsViewModel(store: store)
        let other = SettingsViewModel(store: store)
        let changed = Flag()
        withObservationTracking { _ = shown.watchedFolders } onChange: { changed.raised = true }

        try await other.addWatchedFolder(folder())

        #expect(changed.raised)
        #expect(shown.watchedFolders.count == 1)
    }

    @Test func changingTheReadingDirectionNotifiesTheViews() {
        let settings = makeSettings()
        let changed = Flag()
        withObservationTracking { _ = settings.readingDirection } onChange: { changed.raised = true }

        settings.readingDirection = .leftToRight

        #expect(changed.raised)
        #expect(settings.readingDirection == .leftToRight)
    }

    @Test func changingTheZoomModeNotifiesTheViews() {
        let settings = makeSettings()
        let changed = Flag()
        withObservationTracking { _ = settings.zoomMode } onChange: { changed.raised = true }

        settings.zoomMode = .fitWidth

        #expect(changed.raised)
        #expect(settings.zoomMode == .fitWidth)
    }

    @Test func addingAWatchedFolderNotifiesTheViewsThatListThem() async throws {
        let settings = makeSettings()
        let changed = Flag()
        withObservationTracking { _ = settings.watchedFolders } onChange: { changed.raised = true }

        try await settings.addWatchedFolder(folder())

        #expect(changed.raised)
    }
}
