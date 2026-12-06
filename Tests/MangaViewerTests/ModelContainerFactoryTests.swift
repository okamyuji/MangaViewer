import Foundation
import SwiftData
import Testing
@testable import MangaViewer

@MainActor
struct ModelContainerFactoryTests {
    @Test func inMemoryContainerHoldsBothStores() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        context.insert(Book(title: "t", filePath: "/x", type: .folder, totalPages: 1))
        let record = BookRecord()
        record.contentHash = "v1:abc"
        context.insert(record)
        try context.save()

        #expect(try context.fetch(FetchDescriptor<Book>()).count == 1)
        #expect(try context.fetch(FetchDescriptor<BookRecord>()).map(\.contentHash) == ["v1:abc"])
    }

    @Test func storeWrittenByThePreviousVersionStillOpens() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("default.store")
        do {
            let oldSchema = Schema([Book.self, ReadingProgress.self, Bookmark.self, Tag.self])
            let old = try ModelContainer(
                for: oldSchema,
                configurations: [ModelConfiguration(schema: oldSchema, url: url, cloudKitDatabase: .none)]
            )
            let book = Book(title: "kept", filePath: "/old", type: .cbz, totalPages: 3)
            book.progress = ReadingProgress(currentPage: 2)
            old.mainContext.insert(book)
            try old.mainContext.save()
        }

        let container = try ModelContainerFactory.make(inMemory: false, localStoreURL: url)

        let books = try container.mainContext.fetch(FetchDescriptor<Book>())
        #expect(books.map(\.title) == ["kept"])
        #expect(books.first?.progress?.currentPage == 2)
        #expect(books.first?.contentHash == nil)
    }

    @Test func inMemoryConfigurationsNeverSync() {
        // `.automatic` would sync test data to the developer's real iCloud in a signed build.
        let configurations = ModelContainerFactory.configurations(inMemory: true, localStoreURL: URL(filePath: "/x"))
        #expect(configurations.count == 2)
        for configuration in configurations {
            #expect(configuration.cloudKitContainerIdentifier == nil)
        }
    }

    @Test func syncedModelsSatisfyCloudKitRules() {
        let schema = Schema([BookRecord.self, DeviceProgress.self, SyncedBookmark.self, SyncedTag.self])
        for entity in schema.entities {
            for attribute in entity.attributes {
                #expect(!attribute.isUnique, "\(entity.name).\(attribute.name) is unique")
                #expect(
                    attribute.isOptional || attribute.defaultValue != nil,
                    "\(entity.name).\(attribute.name) needs a default"
                )
            }
            for relationship in entity.relationships {
                #expect(relationship.isOptional, "\(entity.name).\(relationship.name) must be optional")
                #expect(relationship.deleteRule != .deny, "\(entity.name).\(relationship.name) uses deny")
            }
        }
    }

    /// Branches at run time: test targets do not read the app's xcconfig, so a compile flag here could
    /// disagree with the app module under test.
    @Test func localStoreURLFollowsTheBuildsSyncMode() {
        if ModelContainerFactory.usesCloudKit {
            #expect(ModelContainerFactory.localStoreURL == ModelConfiguration().url)
        } else {
            #expect(ModelContainerFactory.localStoreURL.path.contains("work.okamyuji.mangaviewer.dev/"))
            #expect(ModelContainerFactory.localStoreURL.lastPathComponent == "default.store")
        }
    }

    @Test func deviceIdentityIsStableAndPersisted() throws {
        let suite = "MangaViewerTests.DeviceIdentity.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let store = try #require(UserDefaults(suiteName: suite))

        let first = DeviceIdentity.current(store: store)
        let second = DeviceIdentity.current(store: store)

        #expect(!first.isEmpty)
        #expect(first == second)
        #expect(store.string(forKey: "metadataSyncDeviceID") == first)
    }
}
