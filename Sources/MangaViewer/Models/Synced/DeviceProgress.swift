import Foundation
import SwiftData

/// Each device writes only its own row, so two devices reading at once never overwrite each other.
@Model
final class DeviceProgress {
    var deviceID = ""
    var currentPage = 0
    var isCompleted = false
    var updatedAt = Date.distantPast
    var record: BookRecord?

    init() {}
}
