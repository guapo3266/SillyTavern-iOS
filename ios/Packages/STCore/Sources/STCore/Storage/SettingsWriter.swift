import Foundation

/// Serializes settings writes; a delayed task cannot overwrite a newer snapshot.
public actor SettingsWriter {
    private let store: DataStore
    private var latestRevision = -1
    public init(store: DataStore) { self.store = store }

    public func save(_ settings: JSONObject, revision: Int) throws {
        guard revision >= latestRevision else { return }
        try store.saveSettings(settings)
        latestRevision = revision
    }
}
