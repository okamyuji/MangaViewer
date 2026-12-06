import Foundation

enum DeviceIdentity {
    private static let key = "metadataSyncDeviceID"

    static func current(store: UserDefaults) -> String {
        if let existing = store.string(forKey: key), !existing.isEmpty {
            return existing
        }
        let created = UUID().uuidString
        store.set(created, forKey: key)
        return created
    }
}
