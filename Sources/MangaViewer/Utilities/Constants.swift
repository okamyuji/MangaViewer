import Foundation

enum Constants {
    /// Bounds on untrusted archive input, so a decompression bomb cannot exhaust memory.
    enum Limits {
        /// Largest page an archive may inflate to; real manga pages are a few megabytes.
        static let maxPageBytes: Int64 = 128 * 1024 * 1024
        /// Images with more pixels are decoded downscaled (50 MP is about 8700 x 5800).
        static let maxImagePixels = 50_000_000
    }

    enum Thumbnail {
        static let width: CGFloat = 200
        static let height: CGFloat = 300
    }
}

enum AppEnvironment {
    /// XCTest is loaded both when Xcode hosts the unit tests in the app and under `swift test`, which sets
    /// no environment marker; UI tests drive a separate app process that never loads it.
    static let isRunningUnitTests = NSClassFromString("XCTestCase") != nil
    #if DEBUG
        /// UI tests launch the app with a `-UITest…` argument; they get a throwaway library too.
        static let isRunningUITests = ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("-UITest") }
    #else
        static let isRunningUITests = false
    #endif

    /// UI-test launches start from empty settings, so a developer's watched folders and reading
    /// direction neither leak into the tests nor get rescanned by them.
    /// `nonisolated(unsafe)`: UserDefaults is documented as thread-safe but is not marked Sendable.
    nonisolated(unsafe) static let settingsStore: UserDefaults = {
        guard isRunningUITests else { return .standard }
        let suite = "MangaViewerUITests"
        UserDefaults.standard.removePersistentDomain(forName: suite)
        return UserDefaults(suiteName: suite) ?? .standard
    }()
}
