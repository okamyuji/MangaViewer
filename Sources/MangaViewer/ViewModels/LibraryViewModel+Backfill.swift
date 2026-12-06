import Foundation
import SwiftData

extension LibraryViewModel {
    /// Books imported before sync have no content hash, so their reading data cannot move yet.
    /// Books whose files cannot be reached now are skipped and retried on the next launch.
    func backfillContentHashes(metadata: MetadataStore) async {
        await backfill((try? modelContext.fetch(Book.unhashed)) ?? [], metadata: metadata)
    }

    /// The user can delete books while this runs, and reading a deleted book traps.
    func backfill(_ pending: [Book], metadata: MetadataStore) async {
        for book in pending where book.isInLibrary {
            guard let hash = await Self.hashReachableFile(of: book), book.isInLibrary else { continue }
            book.contentHash = hash
            LegacyMigrator.migrate(book: book, context: modelContext, store: metadata)
        }
    }

    /// Reading an iCloud Drive file that is not on this Mac downloads all of it, so a launch-time pass
    /// over a cloud library would pull every book. Those are hashed when the reader opens them instead.
    nonisolated static func isLocallyAvailable(downloadStatus: URLUbiquitousItemDownloadingStatus?) -> Bool {
        downloadStatus == nil || downloadStatus == .current
    }

    nonisolated static func hashIfLocal(
        _ url: URL, type: BookType, downloadStatus: URLUbiquitousItemDownloadingStatus?
    ) -> String? {
        guard isLocallyAvailable(downloadStatus: downloadStatus) else { return nil }
        return try? ContentHasher.hash(of: url, type: type)
    }

    private static func hashReachableFile(of book: Book) async -> String? {
        var url = URL(fileURLWithPath: book.filePath)
        let type = book.type
        var scopedURL: URL?
        if let bookmarkData = book.bookmarkData,
           let resolved = await SecurityScopedBookmarkManager.shared.resolveAndAccess(bookmarkData: bookmarkData) {
            url = resolved.url
            scopedURL = resolved.url
        }
        let hash = await Task.detached { () -> String? in
            let status = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
                .ubiquitousItemDownloadingStatus
            return hashIfLocal(url, type: type, downloadStatus: status)
        }.value
        if let scopedURL {
            await SecurityScopedBookmarkManager.shared.stopAccessing(url: scopedURL)
        }
        return hash
    }
}
