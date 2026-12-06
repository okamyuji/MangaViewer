import Foundation
import SwiftData

@Model
final class SyncedTag {
    var id = UUID()
    var name = ""
    var colorHex = "#007AFF"
    var createdAt = Date.now
    var records: [BookRecord]?

    init() {}
}
