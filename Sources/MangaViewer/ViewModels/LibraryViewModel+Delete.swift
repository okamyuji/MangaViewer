import Foundation
import SwiftData

extension LibraryViewModel {
    /// Deletes the books at once and then stops watching each watched folder they came from that has no
    /// books left; a folder kept watched would bring the books back on the next rescan.
    @discardableResult
    func deleteBooks(_ books: [Book]) -> Task<Void, Never> {
        let deletedPaths = books.map { Self.canonicalPath(URL(fileURLWithPath: $0.filePath)) }
        for book in books {
            modelContext.delete(book)
        }
        try? modelContext.save()
        let remainingPaths = ((try? modelContext.fetch(FetchDescriptor<Book>())) ?? [])
            .map { Self.canonicalPath(URL(fileURLWithPath: $0.filePath)) }
        let emptied = settingsViewModel.watchedFolders.filter { folder in
            let root = Self.canonicalPath(folder)
            let inside = { (path: String) in path == root || path.hasPrefix(root + "/") }
            return deletedPaths.contains(where: inside) && !remainingPaths.contains(where: inside)
        }
        return Task {
            for folder in emptied {
                await settingsViewModel.removeWatchedFolder(folder)
            }
        }
    }
}
