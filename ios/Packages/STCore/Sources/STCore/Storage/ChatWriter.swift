import Foundation

/// Orders saves of messages and chat metadata, including persona locks.
public actor ChatWriter {
    private let store: DataStore
    private var revisions: [String: Int] = [:]
    public init(store: DataStore) { self.store = store }

    public func save(_ file: ChatFile, avatar: String, chat: String, revision: Int) throws -> Data? {
        let key = avatar + "\0" + chat
        guard revision >= revisions[key, default: -1] else { return nil }
        let data = try store.saveChat(file, avatar: avatar, chat: chat, force: true)
        revisions[key] = revision
        return data
    }
}
