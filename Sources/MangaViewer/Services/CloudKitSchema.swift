import CoreData
import OSLog
import SwiftData

/// Creates every record type and field in the CloudKit development environment, including ones the
/// app has not written yet (a field never written there cannot be written in production after the
/// schema is deployed). Steps follow Apple's "Syncing model data across a person's devices".
enum CloudKitSchema {
    static let launchArgument = "-InitializeCloudKitSchema"

    static func initializeIfRequested() {
        #if DEBUG
            guard ModelContainerFactory.usesCloudKit,
                  ProcessInfo.processInfo.arguments.contains(launchArgument)
            else { return }
            let logger = Logger(subsystem: "work.okamyuji.mangaviewer", category: "CloudKitSchema")
            do {
                try autoreleasepool {
                    let description = NSPersistentStoreDescription(url: ModelContainerFactory.syncedStoreURL)
                    description.cloudKitContainerOptions = NSPersistentCloudKitContainerOptions(
                        containerIdentifier: ModelContainerFactory.containerID
                    )
                    description.shouldAddStoreAsynchronously = false
                    guard let model = NSManagedObjectModel.makeManagedObjectModel(
                        for: ModelContainerFactory.syncedModels
                    ) else { throw MangaViewerError.extractionFailed("No managed object model for the synced store") }
                    let container = NSPersistentCloudKitContainer(name: "Synced", managedObjectModel: model)
                    container.persistentStoreDescriptions = [description]
                    var loadError: (any Error)?
                    container.loadPersistentStores { _, error in loadError = error }
                    if let loadError {
                        throw loadError
                    }
                    try container.initializeCloudKitSchema()
                    // Unloaded so Core Data and SwiftData never sync the same store at once.
                    if let store = container.persistentStoreCoordinator.persistentStores.first {
                        try container.persistentStoreCoordinator.remove(store)
                    }
                }
                logger.info("CloudKit development schema initialized")
            } catch {
                logger.error("CloudKit schema initialization failed: \(error.localizedDescription)")
            }
        #endif
    }
}
