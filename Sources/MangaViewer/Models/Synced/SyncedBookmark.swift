import Foundation
import SwiftData

@Model
final class SyncedBookmark {
    var pageNumber = 0
    var note: String?
    var createdAt = Date.now
    var record: BookRecord?

    init() {}
}
