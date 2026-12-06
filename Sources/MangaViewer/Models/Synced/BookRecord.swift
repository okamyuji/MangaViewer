import Foundation
import SwiftData

/// Reading data for one book, shared through iCloud and matched to local files by `contentHash`.
/// CloudKit cannot enforce uniqueness, so two devices may each create one; `MetadataStore` merges them.
@Model
final class BookRecord {
    var id = UUID()
    var createdAt = Date.now
    var contentHash = ""

    @Relationship(deleteRule: .cascade, inverse: \DeviceProgress.record)
    var progresses: [DeviceProgress]?

    @Relationship(deleteRule: .cascade, inverse: \SyncedBookmark.record)
    var bookmarks: [SyncedBookmark]?

    @Relationship(inverse: \SyncedTag.records)
    var tags: [SyncedTag]?

    init() {}
}
