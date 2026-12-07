import Foundation
import SwiftUI

extension Notification.Name {
    static let watchedFolderRemoved = Notification.Name("MangaViewerWatchedFolderRemoved")
    static let watchedFolderAdded = Notification.Name("MangaViewerWatchedFolderAdded")
}

/// AppStorage inside an Observable class does not notify views, and each window holds its own
/// SettingsViewModel, so every settings write bumps a counter shared by all instances on that store.
@Observable
@MainActor
private final class SettingsRevision {
    private static var byStore: [ObjectIdentifier: SettingsRevision] = [:]
    var value = 0

    static func of(_ store: UserDefaults) -> SettingsRevision {
        if let existing = byStore[ObjectIdentifier(store)] {
            return existing
        }
        let created = SettingsRevision()
        byStore[ObjectIdentifier(store)] = created
        return created
    }
}

@Observable
@MainActor
final class SettingsViewModel {
    @ObservationIgnored
    @AppStorage("defaultReadingDirection")
    private var storedReadingDirection: String = ReadingDirection.rightToLeft.rawValue

    @ObservationIgnored
    @AppStorage("defaultZoomMode") private var storedZoomMode: String = ZoomMode.fitPage.rawValue

    @ObservationIgnored
    @AppStorage("watchedFolders") private var storedWatchedFolders: Data = .init()

    private let revision: SettingsRevision

    init(store: UserDefaults = AppEnvironment.settingsStore) {
        revision = SettingsRevision.of(store)
        _storedReadingDirection = AppStorage(
            wrappedValue: ReadingDirection.rightToLeft.rawValue, "defaultReadingDirection", store: store
        )
        _storedZoomMode = AppStorage(wrappedValue: ZoomMode.fitPage.rawValue, "defaultZoomMode", store: store)
        _storedWatchedFolders = AppStorage(wrappedValue: Data(), "watchedFolders", store: store)
    }

    var readingDirection: ReadingDirection {
        get {
            _ = revision.value
            return ReadingDirection(rawValue: storedReadingDirection) ?? .rightToLeft
        }
        set {
            storedReadingDirection = newValue.rawValue
            revision.value += 1
        }
    }

    var zoomMode: ZoomMode {
        get {
            _ = revision.value
            return ZoomMode(rawValue: storedZoomMode) ?? .fitPage
        }
        set {
            storedZoomMode = newValue.rawValue
            revision.value += 1
        }
    }

    var watchedFolders: [URL] {
        get {
            _ = revision.value
            return (try? JSONDecoder().decode([URL].self, from: storedWatchedFolders)) ?? []
        }
        set {
            storedWatchedFolders = (try? JSONEncoder().encode(newValue)) ?? Data()
            revision.value += 1
        }
    }

    /// Returns false without adding the folder when no bookmark can be saved for it: without one
    /// the folder could never be read again after the picker's access ends.
    @discardableResult
    func addWatchedFolder(_ url: URL) async -> Bool {
        guard await registerWatchedFolder(url) else { return false }
        NotificationCenter.default.post(name: .watchedFolderAdded, object: url)
        return true
    }

    /// Saves the folder's bookmark and lists it as watched without asking the library to scan it,
    /// for callers that scan the folder themselves.
    func registerWatchedFolder(_ url: URL) async -> Bool {
        let accessing = url.startAccessingSecurityScopedResource()
        let saved = await SecurityScopedBookmarkManager.shared.saveBookmark(for: url)
        if accessing {
            url.stopAccessingSecurityScopedResource()
        }
        guard saved else { return false }
        var folders = watchedFolders
        if !folders.contains(url) {
            folders.append(url)
            watchedFolders = folders
        }
        return true
    }

    func removeWatchedFolder(_ url: URL) async {
        await SecurityScopedBookmarkManager.shared.removeBookmark(for: url.path)
        await SecurityScopedBookmarkManager.shared.stopAccessing(url: url)
        var folders = watchedFolders
        folders.removeAll { $0 == url }
        watchedFolders = folders
        NotificationCenter.default.post(name: .watchedFolderRemoved, object: url)
    }

    /// Starts access to every watched folder; `inaccessible` lists those whose bookmark no longer resolves.
    func restoreWatchedFolderAccess() async -> (urls: [URL], inaccessible: [URL]) {
        var urls: [URL] = []
        var inaccessible: [URL] = []
        var folders = watchedFolders
        var updated = false
        for (index, folder) in folders.enumerated() {
            if let result = await SecurityScopedBookmarkManager.shared.startAccessing(
                path: folder.path
            ) {
                urls.append(result.url)
                if result.oldPath != nil {
                    folders[index] = result.url
                    updated = true
                }
            } else {
                inaccessible.append(folder)
            }
        }
        if updated {
            watchedFolders = folders
        }
        return (urls, inaccessible)
    }
}
