import Foundation

/// Author's Note settings (`extension_settings.note`).
public struct AuthorsNoteSettings: Sendable, Equatable {
    public struct CharacterNote: Sendable, Equatable {
        public var name: String
        public var prompt: String
        public var useChara: Bool
        /// 0 replace, 1 before, 2 after.
        public var position: Int
    }

    /// Text for new chats.
    public var defaultPrompt = ""
    public var defaultInterval = 1.0
    public var defaultPosition = 1.0
    public var defaultDepth = 4.0
    public var defaultRole = 0.0
    public var allowWIScan = false
    public var characterNotes: [CharacterNote] = []

    public init() {}

    public init(settings: JSONObject) {
        let note = settings["extension_settings"]?["note"]?.objectValue ?? JSONObject()
        func number(_ key: String, _ fallback: Double) -> Double {
            guard let value = note[key], !value.isNull else { return fallback }
            return value.jsNumber
        }
        defaultPrompt = note["default"].map { $0.isNull ? "" : $0.jsString } ?? ""
        defaultInterval = number("defaultInterval", 1)
        defaultPosition = number("defaultPosition", 1)
        defaultDepth = number("defaultDepth", 4)
        defaultRole = number("defaultRole", 0)
        allowWIScan = note["allowWIScan"].isTruthy
        characterNotes = (note["chara"]?.arrayValue ?? []).compactMap { item in
            guard let object = item.objectValue else { return nil }
            return CharacterNote(
                name: object["name"].jsString,
                prompt: object["prompt"].map { $0.isNull ? "" : $0.jsString } ?? "",
                useChara: object["useChara"].isTruthy,
                position: object["position"].coalesce(0).jsNumber.finiteOr(0).boundedInt ?? 0
            )
        }
    }
}

/// Author's Note (`public/scripts/authors-note.js`).
public enum AuthorsNote {
    public enum Key {
        public static let prompt = "note_prompt"
        public static let interval = "note_interval"
        public static let depth = "note_depth"
        public static let position = "note_position"
        public static let role = "note_role"
    }

    /// Fills missing note fields in `chat_metadata` (`loadSettings`).
    public static func applyDefaults(to metadata: inout JSONObject, settings: AuthorsNoteSettings) {
        func fill(_ key: String, _ value: JSONValue) {
            if metadata[key] == nil || metadata[key] == .null {
                metadata[key] = value
            }
        }
        fill(Key.prompt, .string(settings.defaultPrompt))
        fill(Key.interval, .number(settings.defaultInterval))
        fill(Key.position, .number(settings.defaultPosition))
        fill(Key.depth, .number(settings.defaultDepth))
        fill(Key.role, .number(settings.defaultRole))
    }

    /// `setFloatingPrompt`: the note as an extension prompt, and whether it is
    /// inserted this turn (`shouldWIAddPrompt`).
    public static func floatingPrompt(
        metadata: JSONObject,
        chat: [ChatMessage],
        characterFileName: String?,
        settings: AuthorsNoteSettings
    ) -> (prompt: ExtensionPrompt, shouldAdd: Bool) {
        let interval = metadata[Key.interval].jsNumber
        var userMessages = chat.filter(\.isUser).count
        if metadata[Key.interval] == .number(1) {
            userMessages = 1
        }
        if userMessages <= 0 || interval <= 0 {
            return (ExtensionPrompt(value: "", position: ExtensionPromptPosition.none.rawValue, depth: 10_000), false)
        }
        let remaining = Double(userMessages) >= interval
            ? Double(userMessages).truncatingRemainder(dividingBy: interval)
            : interval - Double(userMessages)
        let shouldAdd = remaining == 0

        var prompt = shouldAdd ? (metadata[Key.prompt].map { $0.isNull ? "" : $0.jsString } ?? "") : ""
        if shouldAdd, let fileName = characterFileName,
           let note = settings.characterNotes.first(where: { $0.name == fileName }), note.useChara {
            switch note.position {
            case 1: prompt = note.prompt + "\n" + prompt
            case 2: prompt = prompt + "\n" + note.prompt
            default: prompt = note.prompt
            }
        }
        let extensionPrompt = ExtensionPrompt(
            value: prompt,
            position: metadata[Key.position].jsNumber.finiteOr(1).clampedInt ?? 1,
            depth: metadata[Key.depth].jsNumber,
            scan: settings.allowWIScan,
            role: metadata[Key.role].jsNumber.finiteOr(0).clampedInt ?? 0
        )
        return (extensionPrompt, shouldAdd)
    }
}
