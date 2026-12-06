import Foundation
import SwiftData

enum ModelContainerFactory {
    static let containerID = "iCloud.work.okamyuji.mangaviewer"

    /// Builds without iCloud entitlements (`swift run`, build-app.sh, CI) define NO_CLOUDKIT: CloudKit
    /// traps at start-up when the entitlement is missing.
    static let usesCloudKit: Bool = {
        #if NO_CLOUDKIT
            false
        #else
            true
        #endif
    }()

    /// The sandboxed app keeps the store SwiftData has always used, so existing libraries carry over.
    /// Unsandboxed builds (`swift run`, build-app.sh, CI) share `~/Library/Application Support` with
    /// every other unsandboxed SwiftData app, so they get a folder of their own.
    static var localStoreURL: URL {
        guard usesCloudKit else {
            return URL.applicationSupportDirectory
                .appending(path: "work.okamyuji.mangaviewer.dev", directoryHint: .isDirectory)
                .appending(path: "default.store")
        }
        return ModelConfiguration().url
    }

    static func make(inMemory: Bool, localStoreURL: URL = localStoreURL) throws -> ModelContainer {
        let localSchema = Schema([Book.self, ReadingProgress.self, Bookmark.self, Tag.self])
        let syncedSchema = Schema([BookRecord.self, DeviceProgress.self, SyncedBookmark.self, SyncedTag.self])
        let local: ModelConfiguration
        let synced: ModelConfiguration
        if inMemory {
            local = ModelConfiguration("Local", schema: localSchema, isStoredInMemoryOnly: true)
            synced = ModelConfiguration("Synced", schema: syncedSchema, isStoredInMemoryOnly: true)
        } else {
            try FileManager.default.createDirectory(
                at: localStoreURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            local = ModelConfiguration("Local", schema: localSchema, url: localStoreURL, cloudKitDatabase: .none)
            synced = ModelConfiguration(
                "Synced",
                schema: syncedSchema,
                url: localStoreURL.deletingLastPathComponent().appending(path: "synced.store"),
                cloudKitDatabase: syncedDatabase
            )
        }
        return try ModelContainer(
            for: Schema([
                Book.self, ReadingProgress.self, Bookmark.self, Tag.self,
                BookRecord.self, DeviceProgress.self, SyncedBookmark.self, SyncedTag.self
            ]),
            configurations: [local, synced]
        )
    }

    private static var syncedDatabase: ModelConfiguration.CloudKitDatabase {
        usesCloudKit ? .private(containerID) : .none
    }
}
