import Foundation
import SwiftData

extension BookRecord {
    /// Kept out of MetadataStore.swift: muter rewrites `==` into a runtime switch, which `#Predicate` cannot compile.
    static func matching(hash: String) -> FetchDescriptor<BookRecord> {
        FetchDescriptor(predicate: #Predicate { $0.contentHash == hash })
    }
}
