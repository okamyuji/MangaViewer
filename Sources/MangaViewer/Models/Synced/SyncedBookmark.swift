import Foundation
import SwiftData

@Model
final class SyncedBookmark {
    var pageNumber = 0
    var note: String?
    var createdAt = Date.now
    /// Lets a row that arrives after its record was merged away find the surviving record.
    var contentHash = ""
    var record: BookRecord?

    init() {}
}
