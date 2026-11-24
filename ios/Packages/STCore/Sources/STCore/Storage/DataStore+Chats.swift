import Foundation

/// Lightweight snapshot of the latest message in an active chat, read from the
/// tail of the `.jsonl` file so home and chat lists avoid parsing full histories.
public struct ChatPreview: Sendable, Equatable {
    public var chatID: String
    public var lastMessage: String
    public var senderName: String
    public var isUser: Bool
    public var date: Date

    public init(chatID: String, lastMessage: String, senderName: String, isUser: Bool, date: Date) {
        self.chatID = chatID
        self.lastMessage = lastMessage
        self.senderName = senderName
        self.isUser = isUser
        self.date = date
    }
}

extension DataStore {
    func chatFolder(forAvatar avatar: String) -> URL {
        directories.chats.appendingPathComponent(TavernCharacter.chatFolderName(forAvatar: avatar), isDirectory: true)
    }

    func chatURL(avatar: String, chat: String) -> URL {
        chatFolder(forAvatar: avatar).appendingPathComponent(STFormat.sanitizeFileName(chat + ".jsonl"))
    }

    /// A character's chats, like `/api/characters/chats`.
    public func listChats(avatar: String, includeMetadata: Bool = false) -> [ChatInfo] {
        let folder = chatFolder(forAvatar: avatar)
        return contents(of: folder, withExtension: "jsonl")
            .filter { $0.lastPathComponent.hasSuffix(".jsonl") }
            .compactMap { url in
                guard let data = try? Data(contentsOf: url) else {
                    return nil
                }
                let modified = attributes(of: url).modified ?? now()
                return ChatInfo.summarize(fileName: url.lastPathComponent, data: data, modificationDate: modified, includeMetadata: includeMetadata)
            }
    }

    /// The chat to open for a character: `preferred` (the card's `chat`) when
    /// that file exists, otherwise the most recently written one. Only names and
    /// dates are read, unlike `listChats`, which parses every file.
    public func chatToOpen(avatar: String, preferred: String?) -> String? {
        let files = contents(of: chatFolder(forAvatar: avatar), withExtension: "jsonl")
            .filter { $0.lastPathComponent.hasSuffix(".jsonl") }
        let ids = files.map { String($0.lastPathComponent.dropLast(6)) }
        if let preferred {
            let name = preferred.hasSuffix(".jsonl") ? String(preferred.dropLast(6)) : preferred
            if ids.contains(name) { return name }
        }
        let dated = zip(ids, files.map { attributes(of: $0).modified ?? .distantPast })
        return dated.max { $0.1 < $1.1 }?.0
    }

    /// Lightweight preview of a character's active chat, reading only the tail
    /// of its `.jsonl` file instead of parsing the whole conversation.
    public func latestChatPreview(avatar: String, preferred: String?) -> ChatPreview? {
        guard let chatID = chatToOpen(avatar: avatar, preferred: preferred) else { return nil }
        return readLastMessagePreview(at: chatURL(avatar: avatar, chat: chatID), chatID: chatID)
    }

    /// Lightweight preview of a group's active (or most recently modified) chat.
    public func latestGroupChatPreview(group: TavernGroup) -> ChatPreview? {
        if !group.chatID.isEmpty,
           let url = try? groupChatURL(forID: group.chatID),
           fileExists(url) {
            return readLastMessagePreview(at: url, chatID: stripJSONLExtension(group.chatID))
        }
        var best: (id: String, url: URL, modified: Date)?
        for id in group.chats where !id.isEmpty {
            let cleanID = stripJSONLExtension(id)
            guard let url = try? groupChatURL(forID: cleanID), fileExists(url) else { continue }
            let modified = attributes(of: url).modified ?? .distantPast
            if let current = best {
                if modified > current.modified {
                    best = (cleanID, url, modified)
                }
            } else {
                best = (cleanID, url, modified)
            }
        }
        guard let chosen = best else { return nil }
        return readLastMessagePreview(at: chosen.url, chatID: chosen.id)
    }

    private func readLastMessagePreview(at url: URL, chatID: String) -> ChatPreview? {
        guard fileExists(url) else { return nil }
        let attrs = attributes(of: url)
        guard attrs.size > 0 else { return nil }
        let modified = attrs.modified ?? now()

        let tailWindow: UInt64 = 24_576
        if let handle = try? FileHandle(forReadingFrom: url) {
            defer { try? handle.close() }
            do {
                let fileSize = try handle.seekToEnd()
                if fileSize > 0 {
                    let offset: UInt64 = fileSize > tailWindow ? fileSize - tailWindow : 0
                    try handle.seek(toOffset: offset)
                    if let tailData = try handle.readToEnd(), !tailData.isEmpty {
                        let lines = ChatInfo.readlineLines(tailData)
                        let startIndex = (offset > 0 && lines.count > 1) ? 1 : 0
                        if let preview = parseLastPreviewLine(lines[startIndex...], chatID: chatID, fallbackDate: modified) {
                            return preview
                        }
                        if offset == 0 {
                            return nil
                        }
                    }
                }
            } catch {}
        }

        // Fallback when the last single message exceeds the 24 KB tail window.
        guard let fullData = try? Data(contentsOf: url), !fullData.isEmpty else { return nil }
        let lines = ChatInfo.readlineLines(fullData)
        return parseLastPreviewLine(lines[...], chatID: chatID, fallbackDate: modified)
    }

    private func parseLastPreviewLine(_ lines: ArraySlice<[UInt8]>, chatID: String, fallbackDate: Date) -> ChatPreview? {
        var systemFallback: ChatPreview?
        for line in lines.reversed() {
            guard !line.isEmpty else { continue }
            guard case .object(let obj)? = JSON.tryParse(Data(line)) else { continue }
            guard let mesValue = obj["mes"], !mesValue.isNull else { continue }
            let text = mesValue.jsString
            let sender = obj["name"]?.stringValue ?? ""
            let isUser = obj["is_user"]?.isTruthy ?? false
            let date = STFormat.date(from: obj["send_date"]) ?? fallbackDate
            let preview = ChatPreview(
                chatID: chatID,
                lastMessage: text,
                senderName: sender,
                isUser: isUser,
                date: date
            )
            if obj["is_system"]?.isTruthy == true {
                if systemFallback == nil { systemFallback = preview }
                continue
            }
            return preview
        }
        return systemFallback
    }

    /// Loads a chat, like `/api/chats/get`. A chat that does not exist yet is empty.
    public func loadChat(avatar: String, chat: String) throws -> ChatFile {
        let url = chatURL(avatar: avatar, chat: chat)
        let folder = chatFolder(forAvatar: avatar)
        if !fileExists(folder) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        guard fileExists(url) else {
            return ChatFile(header: JSONObject(), messages: [])
        }
        return ChatFile.parse(try Data(contentsOf: url))
    }

    /// Saves a chat, like `/api/chats/save`.
    ///
    /// Unless `force` is set, the save is refused when the chat on disk carries a
    /// different integrity id than the one being saved: another device or a
    /// SillyTavern instance wrote it in the meantime, and overwriting would lose that.
    /// - Returns: the bytes written, for backups.
    @discardableResult
    public func saveChat(_ file: ChatFile, avatar: String, chat: String, force: Bool = false) throws -> Data {
        let url = chatURL(avatar: avatar, chat: chat)
        if !force, let integrity = file.integrity, !chatIntegrityMatches(at: url, expected: integrity) {
            throw DataStoreError.integrityMismatch(chat: chat)
        }
        let data = file.serialized()
        try write(data, to: url)
        return data
    }

    /// `checkChatIntegrity`.
    func chatIntegrityMatches(at url: URL, expected: String) -> Bool {
        guard fileExists(url) else {
            return true
        }
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            return true
        }
        let firstLine = data.prefix { $0 != 0x0A }
        guard case .object(let header)? = JSON.tryParse(Data(firstLine)) else {
            // Not a chat header: the file may be corrupted, so it is not silently replaced.
            return false
        }
        guard let stored = header["chat_metadata"]?["integrity"], stored.isTruthy else {
            return true // chats from before integrity ids existed
        }
        return stored == .string(expected)
    }

    public func renameChat(avatar: String, from oldName: String, to newName: String) throws -> String {
        let folder = chatFolder(forAvatar: avatar)
        let source = folder.appendingPathComponent(STFormat.sanitizeFileName(oldName + ".jsonl"))
        let target = folder.appendingPathComponent(STFormat.sanitizeFileName(newName + ".jsonl"))
        guard fileExists(source) else {
            throw DataStoreError.notFound(oldName)
        }
        guard !fileExists(target) else {
            throw DataStoreError.alreadyExists(newName)
        }
        try FileManager.default.moveItem(at: source, to: target)
        return target.deletingPathExtension().lastPathComponent
    }

    public func deleteChat(avatar: String, chat: String) throws {
        let url = chatURL(avatar: avatar, chat: chat)
        guard fileExists(url) else {
            throw DataStoreError.notFound(chat)
        }
        try FileManager.default.removeItem(at: url)
    }

    // MARK: Backups

    /// Writes a backup of a character's chat into `backups/`, then prunes old ones,
    /// like `backupChat`. Backups are grouped per character, not per chat.
    /// - Parameter maxPerCharacter: SillyTavern's `backups.common.numberOfBackups`.
    public func writeChatBackup(_ data: Data, avatar: String, maxPerCharacter: Int = 50) throws {
        let key = STFormat.backupKey(for: TavernCharacter.chatFolderName(forAvatar: avatar))
        let prefix = "chat_\(key)_"
        let url = directories.backups.appendingPathComponent("\(prefix)\(STFormat.timestamp(now(), timeZone: timeZone)).jsonl")
        try write(data, to: url)
        try removeOldBackups(prefix: prefix, keep: maxPerCharacter)
    }

    /// `removeOldBackups`: keeps the newest `keep` files starting with `prefix`.
    func removeOldBackups(prefix: String, keep: Int) throws {
        let files = ((try? FileManager.default.contentsOfDirectory(at: directories.backups, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(prefix) }
        guard files.count > keep else {
            return
        }
        let sorted = files.sorted {
            (attributes(of: $0).modified ?? .distantPast) < (attributes(of: $1).modified ?? .distantPast)
        }
        for file in sorted.prefix(files.count - keep) {
            try FileManager.default.removeItem(at: file)
        }
    }
}

/// Throttles chat backups like SillyTavern's `_.throttle(backupChat, 10s, {leading, trailing})`:
/// the first save backs up at once, later saves within the interval are folded into
/// one backup at the end of it.
public actor ChatBackupScheduler {
    public typealias Perform = @Sendable (_ avatar: String, _ data: Data) -> Void

    private let interval: Duration
    private let perform: Perform
    private var lastRun: [String: ContinuousClock.Instant] = [:]
    private var pending: [String: Data] = [:]
    private var timers: [String: Task<Void, Never>] = [:]

    public init(interval: Duration = .seconds(10), perform: @escaping Perform) {
        self.interval = interval
        self.perform = perform
    }

    public func submit(_ data: Data, avatar: String) {
        let now = ContinuousClock.now
        if let last = lastRun[avatar], last.duration(to: now) < interval {
            pending[avatar] = data
            if timers[avatar] == nil {
                let delay = interval - last.duration(to: now)
                timers[avatar] = Task { [weak self] in
                    try? await Task.sleep(for: delay)
                    await self?.fire(avatar)
                }
            }
            return
        }
        run(avatar, data)
    }

    /// Writes every pending backup now (e.g. when the app goes to the background).
    public func flush() {
        for (avatar, task) in timers {
            task.cancel()
            fire(avatar)
        }
    }

    private func fire(_ avatar: String) {
        timers[avatar] = nil
        if let data = pending.removeValue(forKey: avatar) {
            run(avatar, data)
        }
    }

    private func run(_ avatar: String, _ data: Data) {
        lastRun[avatar] = ContinuousClock.now
        perform(avatar, data)
    }
}
