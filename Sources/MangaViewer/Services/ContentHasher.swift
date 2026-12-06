import CryptoKit
import Foundation

/// Identifies the same book on every device, whatever its file name or location, so synced reading
/// data can follow it. Reads at most the head of an archive and only names and sizes of a folder's
/// pages, so hashing a large library stays cheap.
enum ContentHasher {
    static let headBytes = 1_048_576

    static func hash(of url: URL, type: BookType) throws -> String {
        var hasher = SHA256()
        switch type {
        case .folder:
            try hasher.update(data: Data(folderManifest(of: url).utf8))
        case .cbz, .cbr:
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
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
        guard let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]
        ) else {
            throw MangaViewerError.archiveNotFound
        }
        var lines: [String] = []
        for case let url as URL in enumerator where ImageFileFilter.isPageFile(url) {
            let relative = String(url.resolvingSymlinksInPath().path.dropFirst(root.count))
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            lines.append("\(relative)\t\(size)\n")
        }
        return lines.sorted().joined()
    }
}
