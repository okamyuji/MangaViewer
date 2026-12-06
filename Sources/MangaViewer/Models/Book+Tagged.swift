import Foundation

extension Book {
    /// Tags live in the synced store and point at content hashes, not at local `Book` rows.
    static func tagged(_ tag: SyncedTag, in books: [Book]) -> [Book] {
        let hashes = Set((tag.records ?? []).map(\.contentHash))
        return books.filter { $0.contentHash.map(hashes.contains) ?? false }
    }
}
