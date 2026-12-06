import Foundation
import Testing
@testable import MangaViewer

private func tempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func writeFile(_ bytes: [UInt8], named name: String, in dir: URL) throws -> URL {
    let url = dir.appendingPathComponent(name)
    try Data(bytes).write(to: url)
    return url
}

struct ContentHasherTests {
    @Test func sameBytesSameHashEvenAfterRename() throws {
        let dir = try tempDir()
        let lhs = try writeFile(Array(repeating: 7, count: 5000), named: "lhs.cbz", in: dir)
        let rhs = try writeFile(Array(repeating: 7, count: 5000), named: "renamed.cbz", in: dir)
        #expect(try ContentHasher.hash(of: lhs, type: .cbz) == ContentHasher.hash(of: rhs, type: .cbz))
    }

    @Test func oneByteDifferenceChangesHash() throws {
        let dir = try tempDir()
        var bytes = [UInt8](repeating: 1, count: 4096)
        let lhs = try writeFile(bytes, named: "lhs.cbz", in: dir)
        bytes[100] = 2
        let rhs = try writeFile(bytes, named: "rhs.cbz", in: dir)
        #expect(try ContentHasher.hash(of: lhs, type: .cbz) != ContentHasher.hash(of: rhs, type: .cbz))
    }

    @Test func emptyFileHashes() throws {
        let url = try writeFile([], named: "empty.cbz", in: tempDir())
        let hash = try ContentHasher.hash(of: url, type: .cbz)
        #expect(hash.hasPrefix("v1:"))
        #expect(hash.count == 67)
        #expect(hash.dropFirst(3).allSatisfy { $0.isHexDigit && !$0.isUppercase })
    }

    @Test func exactlyOneMiBAndOneMiBPlusOneDiffer() throws {
        let dir = try tempDir()
        let head = [UInt8](repeating: 9, count: ContentHasher.headBytes)
        let exact = try writeFile(head, named: "exact.cbz", in: dir)
        let longer = try writeFile(head + [9], named: "longer.cbz", in: dir)
        let alsoLonger = try writeFile(head + [3], named: "also.cbz", in: dir)
        #expect(try ContentHasher.hash(of: exact, type: .cbz) != ContentHasher.hash(of: longer, type: .cbz))
        // Bytes past the head are not read, so lhs difference only there does not change the hash.
        #expect(try ContentHasher.hash(of: longer, type: .cbz) == ContentHasher.hash(of: alsoLonger, type: .cbz))
    }

    @Test func folderHashDependsOnNamesAndSizesNotOrderOnDisk() throws {
        let first = try tempDir()
        _ = try writeFile([1, 2, 3], named: "002.png", in: first)
        _ = try writeFile([1, 2], named: "001.png", in: first)
        _ = try writeFile([1], named: "notes.txt", in: first)
        let second = try tempDir()
        _ = try writeFile([1, 2], named: "001.png", in: second)
        _ = try writeFile([1, 2, 3], named: "002.png", in: second)
        let renamed = try tempDir()
        _ = try writeFile([1, 2], named: "001.png", in: renamed)
        _ = try writeFile([1, 2, 3], named: "003.png", in: renamed)
        let lhs = try ContentHasher.hash(of: first, type: .folder)
        #expect(try lhs == (ContentHasher.hash(of: second, type: .folder)))
        #expect(try lhs != (ContentHasher.hash(of: renamed, type: .folder)))
    }

    @Test func folderHashChangesWhenAPageSizeChanges() throws {
        let lhs = try tempDir()
        _ = try writeFile([1, 2], named: "001.png", in: lhs)
        let rhs = try tempDir()
        _ = try writeFile([1, 2, 3], named: "001.png", in: rhs)
        #expect(try ContentHasher.hash(of: lhs, type: .folder) != ContentHasher.hash(of: rhs, type: .folder))
    }

    @Test func folderHashIncludesPagesInSubfolders() throws {
        let lhs = try tempDir()
        let chapter = lhs.appendingPathComponent("ch1")
        try FileManager.default.createDirectory(at: chapter, withIntermediateDirectories: true)
        _ = try writeFile([1], named: "ch1/001.png", in: lhs)
        let rhs = try tempDir()
        let otherChapter = rhs.appendingPathComponent("ch2")
        try FileManager.default.createDirectory(at: otherChapter, withIntermediateDirectories: true)
        _ = try writeFile([1], named: "ch2/001.png", in: rhs)
        #expect(try ContentHasher.hash(of: lhs, type: .folder) != ContentHasher.hash(of: rhs, type: .folder))
    }

    @Test func missingFolderThrows() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString)")
        #expect(throws: (any Error).self) { try ContentHasher.hash(of: url, type: .folder) }
    }

    @Test func missingFileThrows() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString).cbz")
        #expect(throws: (any Error).self) { try ContentHasher.hash(of: url, type: .cbz) }
    }
}
