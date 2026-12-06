import Foundation
import SwiftData

@Model
final class Book {
    @Attribute(.unique) var id: UUID
    var title: String
    var filePath: String
    @Attribute(.externalStorage) var thumbnailData: Data?
    var bookmarkData: Data?
    var addedAt: Date
    var lastOpenedAt: Date?
    var totalPages: Int
    var typeRawValue: String
    var contentHash: String?

    @Relationship(deleteRule: .cascade, inverse: \ReadingProgress.book)
    var progress: ReadingProgress?

    @Relationship(deleteRule: .cascade, inverse: \Bookmark.book)
    var bookmarks: [Bookmark]

    @Relationship(inverse: \Tag.books)
    var tags: [Tag]

    /// False once the book is deleted. A delete marks it `isDeleted` until saved; after the save that flag
    /// is false again and the book only shows as detached from its context. Reading either kind traps.
    var isInLibrary: Bool {
        !isDeleted && modelContext != nil
    }

    var type: BookType {
        get { BookType(rawValue: typeRawValue) ?? .folder }
        set { typeRawValue = newValue.rawValue }
    }

    init(title: String, filePath: String, type: BookType, totalPages: Int) {
        id = UUID()
        self.title = title
        self.filePath = filePath
        typeRawValue = type.rawValue
        self.totalPages = totalPages
        addedAt = Date()
        bookmarks = []
        tags = []
    }
}
