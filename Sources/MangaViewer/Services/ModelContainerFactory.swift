import Foundation
import SwiftData

enum ModelContainerFactory {
    static let containerID = "iCloud.work.okamyuji.mangaviewer"

    /// Builds without iCloud entitlements (`swift run`, build-app.sh, no signing team) define NO_CLOUDKIT: CloudKit
    /// traps at start-up when the entitlement is missing.
    static let usesCloudKit: Bool = {
        #if NO_CLOUDKIT
            false
        #else
            true
        #endif
    }()

    /// The sandboxed app keeps the store SwiftData has always used, so existing libraries carry over.
    /// Unsandboxed builds (`swift run`, build-app.sh) share `~/Library/Application Support` with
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
        if !inMemory {
            try FileManager.default.createDirectory(
                at: localStoreURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
        }
        return try ModelContainer(
            for: Schema(localModels + syncedModels),
            configurations: configurations(inMemory: inMemory, localStoreURL: localStoreURL)
        )
    }

    static var syncedStoreURL: URL {
        syncedStoreURL(besides: localStoreURL)
    }

    private static func syncedStoreURL(besides localStoreURL: URL) -> URL {
        localStoreURL.deletingLastPathComponent().appending(path: "synced.store")
    }

    static let localModels: [any PersistentModel.Type] = [Book.self, ReadingProgress.self, Bookmark.self, Tag.self]
    static let syncedModels: [any PersistentModel.Type] = [
        BookRecord.self, DeviceProgress.self, SyncedBookmark.self, SyncedTag.self
    ]

    /// In-memory stores (tests, UI tests) say `.none` outright: the default `.automatic` would sync
    /// them to the developer's real iCloud in a signed build.
    static func configurations(inMemory: Bool, localStoreURL: URL) -> [ModelConfiguration] {
        let localSchema = Schema(localModels)
        let syncedSchema = Schema(syncedModels)
        if inMemory {
            return [
                ModelConfiguration("Local", schema: localSchema, isStoredInMemoryOnly: true, cloudKitDatabase: .none),
                ModelConfiguration("Synced", schema: syncedSchema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
            ]
        }
        return [
            ModelConfiguration("Local", schema: localSchema, url: localStoreURL, cloudKitDatabase: .none),
            ModelConfiguration(
                "Synced",
                schema: syncedSchema,
                url: syncedStoreURL(besides: localStoreURL),
                cloudKitDatabase: syncedDatabase
            )
        ]
    }

    private static var syncedDatabase: ModelConfiguration.CloudKitDatabase {
        usesCloudKit ? .private(containerID) : .none
    }
}
