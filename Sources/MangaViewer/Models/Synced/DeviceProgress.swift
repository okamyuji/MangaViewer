import Foundation
import SwiftData

/// Each device writes only its own row, so two devices reading at once never overwrite each other.
@Model
final class DeviceProgress {
    var deviceID = ""
    var currentPage = 0
    var isCompleted = false
    var updatedAt = Date.distantPast
    /// Lets a row that arrives after its record was merged away find the surviving record.
    var contentHash = ""
    var record: BookRecord?

    init() {}
}
