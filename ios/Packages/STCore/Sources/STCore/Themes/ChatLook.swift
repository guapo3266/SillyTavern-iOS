import Foundation

/// How a chat looks: what is behind it and what its bubbles are like. Not in
/// SillyTavern, which only has a background per chat or for everything; those
/// two stay in SillyTavern's own keys, so its desktop version shows them too.
public struct ChatLook: Equatable, Sendable {
    public enum Backdrop: Equatable, Sendable {
        case none
        /// The character's cover color.
        case color
        /// The character's picture.
        case art
        /// A file in `backgrounds/`.
        case file(String)

        var stored: String {
            switch self {
            case .none: "none"
            case .color: "color"
            case .art: "art"
            case .file(let name): "file:" + name
            }
        }

        init?(stored: String?) {
            switch stored {
            case "none": self = .none
            case "color": self = .color
            case "art": self = .art
            case let text? where text.hasPrefix("file:"):
                guard let name = BackgroundSettings.fileName(from: String(text.dropFirst(5))) else { return nil }
                self = .file(name)
            default: return nil
            }
        }
    }

    public enum Bubble: String, CaseIterable, Sendable {
        case solid, glass, bare
    }

    /// Where a change applies. The narrower one wins when they differ.
    public enum Scope: String, CaseIterable, Sendable {
        case chat, character, everywhere
    }

    public enum Change: Equatable, Sendable {
        case backdrop(Backdrop)
        /// 0...0.9
        case dim(Double)
        /// Points, 0...30
        case blur(Double)
        case bubble(Bubble)
        /// The user's bubbles; nil goes back to the character's color.
        case bubbleColor(CoverColor?)
    }

    /// Nil when nothing was chosen anywhere.
    public var backdrop: Backdrop?
    /// Nil for the app's own `ios_background_dim`, and for the theme's `blur_strength`.
    public var dim: Double?
    public var blur: Double?
    public var bubble: Bubble
    public var bubbleColor: CoverColor?

    /// In `power_user` (for everything) and in `chat_metadata`.
    static let key = "ios_chat_look"
    /// In `power_user`, by character avatar or `group:` and its id.
    static let charactersKey = "ios_chat_looks"
    private static let chatBackgroundKey = "custom_background"

    /// - Parameter owner: the character's avatar, or `group:` and the group's id.
    public init(metadata: JSONObject, owner: String, settings: JSONObject) {
        let powerUser = settings["power_user"]
        let chat = metadata[Self.key]
        let character = powerUser?[Self.charactersKey]?[owner]
        let global = powerUser?[Self.key]
        func first<Value>(of records: [JSONValue?], _ read: (JSONValue) -> Value?) -> Value? {
            records.compactMap { $0 }.compactMap(read).first
        }
        func backdrop(_ record: JSONValue?) -> Backdrop? { Backdrop(stored: record?["backdrop"]?.stringValue) }

        if let own = BackgroundSettings.fileName(from: metadata[Self.chatBackgroundKey]?.stringValue) {
            self.backdrop = .file(own)
        } else if let chosen = backdrop(chat) ?? backdrop(character) {
            self.backdrop = chosen
        } else if let shared = BackgroundSettings(settings: settings).globalBackground {
            self.backdrop = .file(shared)
        } else {
            self.backdrop = powerUser?["waifuMode"].isTruthy == true ? .art : backdrop(global)
        }
        // For everything, these two are the ones Appearance already had.
        dim = first(of: [chat, character]) { $0["dim"]?.doubleValue }.map { min(max($0.finiteOr(0), 0), 0.9) }
        blur = first(of: [chat, character]) { $0["blur"]?.doubleValue }.map { min(max($0.finiteOr(0), 0), 30) }
        let all = [chat, character, global]
        bubble = first(of: all) { $0["bubble"]?.stringValue.flatMap(Bubble.init(rawValue:)) } ?? .solid
        bubbleColor = first(of: all) { $0["color"]?.stringValue.flatMap(CoverColor.init(hex:)) }
    }

    /// Writes `change` at `scope` and drops it from the narrower ones, so what
    /// was just chosen is what the open chat shows.
    public static func apply(
        _ change: Change,
        at scope: Scope,
        owner: String,
        metadata: inout JSONObject,
        settings: inout JSONObject
    ) {
        let field: String
        let value: JSONValue?
        switch change {
        case .backdrop(let backdrop): (field, value) = ("backdrop", .string(backdrop.stored))
        case .dim(let dim): (field, value) = ("dim", .number(min(max(dim, 0), 0.9)))
        case .blur(let blur): (field, value) = ("blur", .number(min(max(blur, 0), 30)))
        case .bubble(let bubble): (field, value) = ("bubble", .string(bubble.rawValue))
        case .bubbleColor(let color): (field, value) = ("color", color.map { .string($0.hex) })
        }

        var powerUser = settings["power_user"]?.objectValue ?? JSONObject()
        var characters = powerUser[charactersKey]?.objectValue ?? JSONObject()
        set(field, to: scope == .chat ? value : nil, under: key, in: &metadata)
        if scope != .chat { set(field, to: scope == .character ? value : nil, under: owner, in: &characters) }
        if scope == .everywhere {
            switch change {
            case .dim: powerUser["ios_background_dim"] = value
            case .blur: powerUser["blur_strength"] = value
            case .backdrop(let backdrop):
                powerUser["waifuMode"] = .bool(backdrop == .art)
                set(field, to: backdrop == .color ? value : nil, under: key, in: &powerUser)
            case .bubble, .bubbleColor: set(field, to: value, under: key, in: &powerUser)
            }
        }
        powerUser[charactersKey] = characters.isEmpty ? nil : .object(characters)

        if case .backdrop(let backdrop) = change {
            var file: String?
            if case .file(let name) = backdrop { file = name }
            // SillyTavern's own keys take the files, and give way to the rest.
            if metadata[chatBackgroundKey] != nil || (scope == .chat && file != nil) {
                metadata[chatBackgroundKey] = scope == .chat ? file.map { .string(BackgroundSettings.cssURL(for: $0)) } : nil
            }
            if scope == .chat, file != nil { set(field, to: nil, under: key, in: &metadata) }
            if scope == .everywhere {
                var backgrounds = BackgroundSettings(settings: settings)
                backgrounds.globalBackground = file
                settings = backgrounds.settings
            }
        }
        settings["power_user"] = .object(powerUser)
    }

    private static func set(_ field: String, to value: JSONValue?, under key: String, in object: inout JSONObject) {
        var record = object[key]?.objectValue ?? JSONObject()
        record[field] = value
        object[key] = record.isEmpty ? nil : .object(record)
    }
}

/// The user's adjustments to a character's cover, in `power_user`.
public struct CoverEdit: Equatable, Sendable {
    /// Replaces the color taken from the drawing.
    public var field: CoverColor?
    /// Whether to cut the character out; nil leaves it to the app.
    public var usesCutout: Bool?
    /// Over the automatic framing.
    public var zoom: Double = 1
    /// Shares of the cover's width.
    public var offsetX: Double = 0
    public var offsetY: Double = 0

    static let key = "ios_covers"

    public init() {}

    public init(settings: JSONObject, avatar: String) {
        guard let record = settings["power_user"]?[Self.key]?[avatar] else { return }
        field = record["field"]?.stringValue.flatMap(CoverColor.init(hex:))
        usesCutout = record["cutout"]?.boolValue
        zoom = min(max((record["zoom"]?.doubleValue ?? 1).finiteOr(1), 0.5), 4)
        offsetX = min(max((record["x"]?.doubleValue ?? 0).finiteOr(0), -2), 2)
        offsetY = min(max((record["y"]?.doubleValue ?? 0).finiteOr(0), -2), 2)
    }

    /// Writes it into `power_user`; without adjustments, nothing is kept.
    public func store(in powerUser: inout JSONObject, avatar: String) {
        var covers = powerUser[Self.key]?.objectValue ?? JSONObject()
        var record = JSONObject()
        record["field"] = field.map { .string($0.hex) }
        record["cutout"] = usesCutout.map(JSONValue.bool)
        if zoom != 1 { record["zoom"] = .number(zoom) }
        if offsetX != 0 { record["x"] = .number(offsetX) }
        if offsetY != 0 { record["y"] = .number(offsetY) }
        covers[avatar] = record.isEmpty ? nil : .object(record)
        powerUser[Self.key] = covers.isEmpty ? nil : .object(covers)
    }
}
