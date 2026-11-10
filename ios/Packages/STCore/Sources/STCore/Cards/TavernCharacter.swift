import Foundation

/// A character as SillyTavern holds it in memory: the normalized card (spec V1
/// fields at the top level plus the V2 `data` object) and the file it came from.
///
/// The accessors read the same fields SillyTavern's interface reads. Anything else
/// in the card stays in `card` untouched.
public struct TavernCharacter: Sendable, Equatable, Identifiable {
    /// File name in `characters/`, e.g. `Seraphina.png`. Unique, so it is the id.
    public var avatar: String
    /// The normalized card.
    public var card: JSONObject
    /// The JSON exactly as stored in the PNG (`json_data`).
    public var rawJSON: String

    /// File creation time (`date_added`).
    public var dateAdded: Date?
    /// Total size of this character's chat files (`chat_size`).
    public var chatSize: Int = 0
    /// Most recent modification of any of its chats (`date_last_chat`).
    public var dateLastChat: Date?

    public var id: String { avatar }

    public init(avatar: String, card: JSONObject, rawJSON: String) {
        self.avatar = avatar
        self.card = card
        self.rawJSON = rawJSON
    }

    /// Folder of this character's chats inside `chats/`: the avatar without `.png`.
    public var chatFolderName: String {
        Self.chatFolderName(forAvatar: avatar)
    }

    public static func chatFolderName(forAvatar avatar: String) -> String {
        // ST uses String.replace('.png', ''), which removes the first occurrence only.
        guard let range = avatar.range(of: ".png") else {
            return avatar
        }
        return avatar.replacingCharacters(in: range, with: "")
    }

    // MARK: Card fields

    public var name: String {
        get { card["name"]?.jsString ?? "" }
        set {
            card["name"] = .string(newValue)
            card.setValue(.string(newValue), atPath: "data.name")
        }
    }

    public var description: String { text("description") }
    public var personality: String { text("personality") }
    public var scenario: String { text("scenario") }
    public var firstMessage: String { text("first_mes") }
    public var exampleMessages: String { text("mes_example") }
    public var creatorNotes: String { dataText("creator_notes") }
    public var systemPrompt: String { dataText("system_prompt") }
    public var postHistoryInstructions: String { dataText("post_history_instructions") }
    public var creator: String { dataText("creator") }
    public var characterVersion: String { dataText("character_version") }

    public var alternateGreetings: [String] {
        card.value(atPath: "data.alternate_greetings")?.arrayValue?.compactMap(\.stringValue) ?? []
    }

    /// Greetings that only apply in group chats (spec V3).
    public var groupOnlyGreetings: [String] {
        card.value(atPath: "data.group_only_greetings")?.arrayValue?.compactMap(\.stringValue) ?? []
    }

    public var tags: [String] {
        card["tags"]?.arrayValue?.map(\.jsString) ?? []
    }

    /// How likely the character is to speak in a group chat (`talkativeness`, 0...1).
    public var talkativeness: Double {
        let value = card["talkativeness"].jsNumber
        return value.isNaN ? 0.5 : value
    }

    public var isFavorite: Bool {
        card["fav"]?.isTruthy ?? false
    }

    /// Name of the World Info file linked to this character, if any.
    public var world: String? {
        let world = card.value(atPath: "data.extensions.world")?.stringValue ?? ""
        return world.isEmpty ? nil : world
    }

    /// The character's note injected at a chat depth (`depth_prompt`).
    public var depthPrompt: (prompt: String, depth: Int, role: String) {
        let prompt = card.value(atPath: "data.extensions.depth_prompt.prompt")?.stringValue ?? ""
        let depthValue = card.value(atPath: "data.extensions.depth_prompt.depth").jsNumber
        let depth = depthValue.isFinite ? Int(depthValue) : 4
        let role = card.value(atPath: "data.extensions.depth_prompt.role")?.stringValue ?? "system"
        return (prompt, depth, role)
    }

    /// The embedded lorebook (`data.character_book`).
    public var characterBook: JSONObject? {
        card.value(atPath: "data.character_book")?.objectValue
    }

    /// Name of the chat file (without `.jsonl`) that opens with this character.
    public var currentChat: String? {
        get { card["chat"]?.stringValue }
        set { card["chat"] = newValue.map(JSONValue.string) }
    }

    /// `create_date`, as stored (ISO string, or SillyTavern's older formats).
    public var createDate: String? {
        card["create_date"]?.stringValue
    }

    private func text(_ key: String) -> String {
        guard let value = card[key], !value.isNull else {
            return ""
        }
        return value.jsString
    }

    private func dataText(_ key: String) -> String {
        guard let value = card.value(atPath: "data.\(key)"), !value.isNull else {
            return ""
        }
        return value.jsString
    }
}
