import Foundation
import SwiftData

extension BookRecord {
    /// The fetches live here, outside the files under mutation testing: muter rewrites `==` into a runtime switch, which `#Predicate` cannot compile.
    static func matching(hash: String) -> FetchDescriptor<BookRecord> {
        FetchDescriptor(predicate: #Predicate { $0.contentHash == hash })
    }
}

extension DeviceProgress {
    static let detached = FetchDescriptor<DeviceProgress>(predicate: #Predicate { $0.record == nil })
}

extension SyncedBookmark {
    static let detached = FetchDescriptor<SyncedBookmark>(predicate: #Predicate { $0.record == nil })
}

extension Book {
    static let unhashed = FetchDescriptor<Book>(predicate: #Predicate { $0.contentHash == nil })
}
