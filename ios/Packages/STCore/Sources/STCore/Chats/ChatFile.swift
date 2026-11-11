import Foundation

/// One message of a chat file, as a typed view over its JSON object.
///
/// Fields the app does not model (extension data, tool invocations, media, ...)
/// stay in `raw` and are written back unchanged.
public struct ChatMessage: Sendable, Equatable {
    public var raw: JSONObject

    public init(raw: JSONObject) {
        self.raw = raw
    }

    public init(name: String, isUser: Bool, text: String, sendDate: Date = Date()) {
        raw = [
            "name": .string(name),
            "is_user": .bool(isUser),
            "is_system": false,
            "send_date": .string(STFormat.isoString(sendDate)),
            "mes": .string(text),
            "extra": .object(JSONObject()),
        ]
    }

    public var name: String {
        get { raw["name"]?.stringValue ?? "" }
        set { raw["name"] = .string(newValue) }
    }

    /// The message text (`mes`).
    public var text: String {
        get {
            guard let value = raw["mes"], !value.isNull else {
                return ""
            }
            return value.jsString
        }
        set { raw["mes"] = .string(newValue) }
    }

    public var isUser: Bool {
        get { raw["is_user"]?.isTruthy ?? false }
        set { raw["is_user"] = .bool(newValue) }
    }

    /// Hidden from the prompt ("ghost" messages and system notes).
    public var isSystem: Bool {
        get { raw["is_system"]?.isTruthy ?? false }
        set { raw["is_system"] = .bool(newValue) }
    }

    public var sendDate: Date? {
        STFormat.date(from: raw["send_date"])
    }

    public var swipes: [String]? {
        get { raw["swipes"]?.arrayValue?.map(\.jsString) }
        set { raw["swipes"] = newValue.map { .array($0.map(JSONValue.string)) } }
    }

    /// The swipe shown. Imported chats can hold anything here: a negative id
    /// reads as none, and one past the swipe being generated (`swipes.count`)
    /// is held there, so indexing or padding the swipes with it stays in range.
    public var swipeID: Int? {
        get {
            guard let id = raw["swipe_id"]?.intValue, id >= 0 else { return nil }
            return min(id, raw["swipes"]?.arrayValue?.count ?? 0)
        }
        set { raw["swipe_id"] = newValue.map { .number(Double($0)) } }
    }

    public var extra: JSONObject {
        get { raw["extra"]?.objectValue ?? JSONObject() }
        set { raw["extra"] = .object(newValue) }
    }

    /// Reasoning ("thinking") shown above the message.
    public var reasoning: String? {
        get { extra["reasoning"]?.stringValue }
        set {
            var extra = self.extra
            extra["reasoning"] = newValue.map(JSONValue.string)
            self.extra = extra
        }
    }

    /// Avatar file used for this message in group chats.
    public var forceAvatar: String? {
        raw["force_avatar"]?.stringValue
    }

    /// Original avatar file of the character who wrote it (group chats).
    public var originalAvatar: String? {
        raw["original_avatar"]?.stringValue
    }
}

/// A chat file: a header line followed by one message per line (JSON Lines).
///
/// The header holds `chat_metadata`. SillyTavern always treats the first line as the
/// header, whatever it contains, and so does this.
public struct ChatFile: Sendable, Equatable {
    public var header: JSONObject
    public var messages: [ChatMessage]

    public init(metadata: JSONObject = JSONObject(), messages: [ChatMessage] = []) {
        header = [
            "chat_metadata": .object(metadata),
            "user_name": "unused",
            "character_name": "unused",
        ]
        self.messages = messages
    }

    public init(header: JSONObject, messages: [ChatMessage]) {
        self.header = header
        self.messages = messages
    }

    public var metadata: JSONObject {
        get { header["chat_metadata"]?.objectValue ?? JSONObject() }
        set { header["chat_metadata"] = .object(newValue) }
    }

    /// Guards against two writers overwriting each other's chat (see `ChatStore.save`).
    public var integrity: String? {
        get {
            guard let value = metadata["integrity"], value.isTruthy else {
                return nil
            }
            return value.jsString
        }
        set {
            var metadata = self.metadata
            metadata["integrity"] = newValue.map(JSONValue.string)
            self.metadata = metadata
        }
    }

    /// Parses a `.jsonl` file the way `/api/chats/get` and `getChat` do: lines that do
    /// not parse, or parse to a falsy value, are dropped; the first remaining line is
    /// the header.
    public static func parse(_ data: Data) -> ChatFile {
        var lines = JSON.parseLines(data).compactMap { $0 }.filter(\.isTruthy)
        guard !lines.isEmpty else {
            return ChatFile(header: JSONObject(), messages: [])
        }
        let first = lines.removeFirst()
        var header = first.objectValue ?? JSONObject()
        if header["chat_metadata"]?.objectValue == nil {
            header["chat_metadata"] = .object(JSONObject())
        }
        let messages = lines.compactMap { line in
            line.objectValue.map(ChatMessage.init(raw:))
        }
        return ChatFile(header: header, messages: messages)
    }

    /// The file contents: one compact JSON object per line, no trailing newline.
    public func serialized() -> Data {
        var output: [UInt8] = JSON.stringifyBytes(.object(header), indent: nil)
        for message in messages {
            output.append(0x0A)
            output.append(contentsOf: JSON.stringifyBytes(.object(message.raw), indent: nil))
        }
        return Data(output)
    }
}

/// An entry of a character's chat list (`getChatInfo` in `src/endpoints/chats.js`).
public struct ChatInfo: Sendable, Equatable, Identifiable {
    /// File name without `.jsonl`.
    public var fileID: String
    public var fileName: String
    public var fileSize: Int
    /// Number of messages.
    public var messageCount: Int
    /// Text of the last message, or a placeholder.
    public var lastMessage: String
    /// `send_date` of the last message, or the file's modification time.
    public var lastMessageDate: JSONValue
    public var metadata: JSONObject?

    public var id: String { fileID }

    public var formattedSize: String {
        STFormat.formatBytes(fileSize)
    }

    public static let emptyChatPlaceholder = "[The chat is empty]"
    public static let emptyMessagePlaceholder = "[The message is empty]"

    /// Summarizes a chat file's contents.
    /// - Parameters:
    ///   - modificationDate: the file's modification time, used when the last message has no date.
    public static func summarize(fileName: String, data: Data, modificationDate: Date, includeMetadata: Bool) -> ChatInfo {
        let fileID = fileName.hasSuffix(".jsonl") ? String(fileName.dropLast(6)) : fileName
        var info = ChatInfo(
            fileID: fileID,
            fileName: fileName,
            fileSize: data.count,
            messageCount: 0,
            lastMessage: emptyChatPlaceholder,
            lastMessageDate: .number(Double(STFormat.milliseconds(of: modificationDate))),
            metadata: nil
        )
        guard !data.isEmpty else {
            return info
        }

        let lines = readlineLines(data)
        guard let lastLine = lines.last, !lastLine.isEmpty else {
            return info
        }

        if includeMetadata, let first = lines.first, let header = try? JSON.parse(Data(first)),
           let metadata = header["chat_metadata"]?.objectValue {
            info.metadata = metadata
        }

        if let last = try? JSON.parse(Data(lastLine)),
           last["name"].isTruthy || last["character_name"].isTruthy || last["chat_metadata"].isTruthy {
            info.messageCount = lines.count - 1
            info.lastMessage = last["mes"].isTruthy ? last["mes"].jsString : emptyMessagePlaceholder
            if let date = last["send_date"], date.isTruthy {
                info.lastMessageDate = date
            } else {
                info.lastMessageDate = .string(STFormat.isoString(modificationDate))
            }
        } else {
            // A truncated or hand-edited last line: keep the chat listed with a degraded preview.
            info.messageCount = max(lines.count - 2, 0)
            info.lastMessage = emptyMessagePlaceholder
        }
        return info
    }

    /// Splits like Node's `readline`: `\n`, `\r\n` and `\r` end a line, and a final
    /// line break does not start a new, empty line.
    static func readlineLines(_ data: Data) -> [[UInt8]] {
        var lines: [[UInt8]] = []
        var current: [UInt8] = []
        var previousWasCarriageReturn = false
        for byte in data {
            switch byte {
            case 0x0A:
                if previousWasCarriageReturn {
                    previousWasCarriageReturn = false
                    continue
                }
                lines.append(current)
                current.removeAll(keepingCapacity: true)
            case 0x0D:
                lines.append(current)
                current.removeAll(keepingCapacity: true)
                previousWasCarriageReturn = true
                continue
            default:
                current.append(byte)
            }
            previousWasCarriageReturn = false
        }
        if !current.isEmpty {
            lines.append(current)
        }
        return lines
    }
}
