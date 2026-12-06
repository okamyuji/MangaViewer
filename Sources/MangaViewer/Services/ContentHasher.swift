import CryptoKit
import Foundation

/// Identifies the same book on every device, whatever its file name or location, so synced reading
/// data can follow it. Reads at most the head of an archive and only names and sizes of a folder's
/// pages, so hashing a large library stays cheap.
enum ContentHasher {
    static let headBytes = 1_048_576

    /// Empty input throws instead of hashing: every empty book would share one hash and pull other
    /// books' reading data together.
    static func hash(of link: URL, type: BookType) throws -> String {
        // A symlinked archive must hash like its target, whose bytes FileHandle reads anyway.
        let url = link.resolvingSymlinksInPath()
        var hasher = SHA256()
        switch type {
        case .folder:
            try hasher.update(data: Data(folderManifest(of: url).utf8))
        case .cbz, .cbr:
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size > 0 else { throw MangaViewerError.extractionFailed("Empty file") }
            withUnsafeBytes(of: UInt64(size).bigEndian) { hasher.update(bufferPointer: $0) }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            try hasher.update(data: handle.read(upToCount: headBytes) ?? Data())
        }
        return "v1:" + hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func folderManifest(of folder: URL) throws -> String {
        _ = try folder.checkResourceIsReachable()
        let root = folder.resolvingSymlinksInPath().path + "/"
        // A folder that cannot be listed in full would hash to a different identity on each device.
        var listingError: (any Error)?
        guard let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles],
            errorHandler: { _, error in
                listingError = error
                return false
            }
        ) else {
            throw MangaViewerError.archiveNotFound
        }
        var lines: [String] = []
        for case let url as URL in enumerator where ImageFileFilter.isPageFile(url) {
            // The page's own path, not its symlink target's, which may sit outside the book.
            let directory = url.deletingLastPathComponent().resolvingSymlinksInPath().path + "/"
            let relative = String((directory + url.lastPathComponent).dropFirst(root.count))
            // A symlinked page reports the link's own size, which depends on where its target sits.
            let size = try url.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            // The byte count keeps a name holding a tab or newline from reading as two entries.
            lines.append("\(relative.utf8.count):\(relative)\t\(size)\n")
        }
        if let listingError {
            throw listingError
        }
        guard !lines.isEmpty else { throw MangaViewerError.extractionFailed("No pages in folder") }
        return lines.sorted().joined()
    }
}
