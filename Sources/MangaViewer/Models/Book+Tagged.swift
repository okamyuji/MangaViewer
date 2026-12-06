import Foundation

extension Book {
    /// Tags live in the synced store and point at content hashes, not at local `Book` rows. A book not
    /// yet hashed (only in iCloud at launch) still carries its tags in the old store until it is opened.
    static func tagged(_ tag: SyncedTag, in books: [Book]) -> [Book] {
        let hashes = Set((tag.records ?? []).map(\.contentHash))
        return books.filter { book in
            book.contentHash.map(hashes.contains) ?? book.tags.contains { $0.name == tag.name }
        }
    }
}
