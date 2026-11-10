import Foundation

extension DataStore {
    /// Avatar operations of `/api/avatars`, with PNG conversion done by STPlatform.
    public func savePersonaAvatar(_ data: Data, named avatar: String, overwrite: Bool) throws {
        guard !avatar.isEmpty, avatar == STFormat.sanitizeFileName(avatar) else { throw DataStoreError.invalidName(avatar) }
        let url = directories.avatars.appendingPathComponent(avatar)
        guard overwrite || !fileExists(url) else { throw DataStoreError.alreadyExists(avatar) }
        guard data.starts(with: PNGChunks.signature) else { throw DataStoreError.invalidFile(avatar) }
        try write(data, to: url)
    }

    public func deletePersonaAvatar(_ avatar: String) throws {
        guard !avatar.isEmpty, avatar == STFormat.sanitizeFileName(avatar) else { throw DataStoreError.invalidName(avatar) }
        let url = directories.avatars.appendingPathComponent(avatar)
        guard fileExists(url) else { throw DataStoreError.notFound(avatar) }
        try FileManager.default.removeItem(at: url)
    }
}
