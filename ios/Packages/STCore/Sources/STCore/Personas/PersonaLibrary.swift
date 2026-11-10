import Foundation

/// A name bound to an avatar, with its descriptor kept intact in settings.json.
public struct Persona: Sendable, Equatable, Identifiable {
    public var avatar: String
    public var name: String
    public var descriptor: JSONObject
    public var id: String { avatar }

    public init(avatar: String, name: String, descriptor: JSONObject = Persona.emptyDescriptor) {
        self.avatar = avatar
        self.name = name
        self.descriptor = descriptor
    }

    public static var emptyDescriptor: JSONObject {
        ["description": "", "position": 0, "depth": 2, "role": 0, "lorebook": "", "connections": [], "title": ""]
    }

    public var description: String {
        get { descriptor["description"]?.stringValue ?? "" }
        set { descriptor["description"] = .string(newValue) }
    }
    public var title: String {
        get { descriptor["title"]?.stringValue ?? "" }
        set { descriptor["title"] = .string(newValue) }
    }
    public var lorebook: String {
        get { descriptor["lorebook"]?.stringValue ?? "" }
        set { descriptor["lorebook"] = .string(newValue) }
    }
    public var position: Int {
        get { let value = descriptor["position"]?.intValue ?? 0; return value == 1 ? 0 : value }
        set { descriptor["position"] = .number(Double(newValue)) }
    }
    public var depth: Int {
        get { descriptor["depth"]?.intValue ?? 2 }
        set { descriptor["depth"] = .number(Double(newValue)) }
    }
    public var role: Int {
        get { descriptor["role"]?.intValue ?? 0 }
        set { descriptor["role"] = .number(Double(newValue)) }
    }
}

/// The state changes in public/scripts/personas.js. No native-only settings keys.
public struct PersonaLibrary: Sendable {
    public var settings: JSONObject
    public init(settings: JSONObject) { self.settings = settings }

    public var selectedAvatar: String { settings["user_avatar"]?.stringValue ?? "" }
    public var defaultAvatar: String? { powerUser["default_persona"]?.stringValue }
    public var powerUser: JSONObject { settings["power_user"]?.objectValue ?? JSONObject() }
    public var personas: [Persona] {
        let descriptions = powerUser["persona_descriptions"]?.objectValue ?? JSONObject()
        return (powerUser["personas"]?.objectValue ?? JSONObject()).entries.map {
            Persona(avatar: $0.key, name: $0.value.jsString, descriptor: descriptions[$0.key]?.objectValue ?? Persona.emptyDescriptor)
        }
    }

    public mutating func upsert(_ persona: Persona) {
        var power = powerUser
        var names = power["personas"]?.objectValue ?? JSONObject()
        var descriptions = power["persona_descriptions"]?.objectValue ?? JSONObject()
        names[persona.avatar] = .string(persona.name)
        descriptions[persona.avatar] = .object(persona.descriptor)
        power["personas"] = .object(names)
        power["persona_descriptions"] = .object(descriptions)
        settings["power_user"] = .object(power)
    }

    /// `addMissingPersonas`: an image copied in through Files is still selectable.
    public mutating func registerMissingAvatars(_ avatars: [String]) {
        for avatar in avatars where !(powerUser["personas"]?[avatar]).isTruthy {
            var descriptor = Persona.emptyDescriptor
            descriptor["connections"] = nil
            upsert(Persona(avatar: avatar, name: "[Unnamed Persona]", descriptor: descriptor))
        }
    }

    /// Keep the native port's pre-library name/description when upgrading it.
    public mutating func migrateLegacyPersona(avatars: [String]) {
        guard avatars.contains(selectedAvatar), !(powerUser["personas"]?[selectedAvatar]).isTruthy else { return }
        let active = PersonaSettings(settings: settings)
        var persona = Persona(avatar: selectedAvatar, name: settings["username"]?.stringValue ?? "User")
        persona.description = active.description
        persona.position = active.position
        persona.depth = active.depth
        persona.role = active.role
        persona.lorebook = active.lorebook
        upsert(persona)
    }

    /// `setUserAvatar` + `selectCurrentPersona`, including automatic chat locking.
    public mutating func select(_ avatar: String, metadata: inout JSONObject) {
        settings["user_avatar"] = .string(avatar)
        var power = powerUser
        guard let name = power["personas"]?[avatar], name.isTruthy else { return }
        settings["username"] = name
        var descriptions = power["persona_descriptions"]?.objectValue ?? JSONObject()
        let descriptor: JSONObject
        if let existing = descriptions[avatar]?.objectValue {
            descriptor = existing
        } else {
            descriptor = Persona.emptyDescriptor
            descriptions[avatar] = .object(descriptor)
            power["persona_descriptions"] = .object(descriptions)
        }
        let fields: [(key: String, setting: String, fallback: JSONValue)] = [
            ("description", "persona_description", ""), ("position", "persona_description_position", 0),
            ("depth", "persona_description_depth", 2), ("role", "persona_description_role", 0),
            ("lorebook", "persona_description_lorebook", ""),
        ]
        for field in fields {
            power[field.setting] = descriptor[field.key].coalesce(field.fallback)
        }
        if power["persona_description_position"] == 1 { power["persona_description_position"] = 0 }
        if power["persona_auto_lock"].isTruthy { metadata["persona"] = .string(avatar) }
        settings["power_user"] = .object(power)
    }

    public func connectedAvatars(to character: String) -> [String] {
        (powerUser["persona_descriptions"]?.objectValue ?? JSONObject()).entries.compactMap { key, value in
            (value["connections"]?.arrayValue ?? []).contains { $0["id"] == .string(character) } ? key : nil
        }
    }

    /// `loadPersonaForCurrentChat`: chat lock, character connection, default.
    /// Multiple connections are returned for the native chooser. Cancelling it
    /// uses the default, exactly as an empty result from ST's selection popup.
    @discardableResult
    public mutating func loadForChat(avatars: [String], character: String, metadata: inout JSONObject, connectedChoice: String? = nil) -> [String] {
        let available = Set(avatars)
        if let first = avatars.first, !available.contains(selectedAvatar) { select(first, metadata: &metadata) }
        var chosen = metadata["persona"]?.stringValue ?? ""
        if !chosen.isEmpty, !available.contains(chosen) { metadata["persona"] = nil; chosen = "" }
        var candidates: [String] = []
        if chosen.isEmpty {
            let connected = connectedAvatars(to: character)
            if connected.count > 1, powerUser["persona_allow_multi_connections"].isTruthy {
                candidates = connected
                chosen = connectedChoice ?? ""
            } else {
                chosen = connected.first ?? ""
            }
        }
        if chosen.isEmpty { chosen = defaultAvatar ?? "" }
        if let locked = metadata["persona"]?.stringValue, !available.contains(locked) { metadata["persona"] = nil }
        if let fallback = defaultAvatar, !available.contains(fallback) {
            var power = powerUser
            power["default_persona"] = .null
            settings["power_user"] = .object(power)
        }
        if !chosen.isEmpty, selectedAvatar != chosen {
            select(chosen, metadata: &metadata)
        } else if !chosen.isEmpty, powerUser["persona_auto_lock"].isTruthy, !metadata["persona"].isTruthy {
            metadata["persona"] = .string(chosen)
        }
        return candidates
    }

    public mutating func toggleDefault(_ avatar: String) {
        guard powerUser["personas"]?[avatar] != nil else { return }
        var power = powerUser
        power["default_persona"] = defaultAvatar == avatar ? nil : .string(avatar)
        settings["power_user"] = .object(power)
    }

    public mutating func setConnection(_ avatar: String, character: String, enabled: Bool) {
        var power = powerUser
        var descriptions = power["persona_descriptions"]?.objectValue ?? JSONObject()
        for key in descriptions.keys {
            guard key == avatar || (enabled && !power["persona_allow_multi_connections"].isTruthy) else { continue }
            var descriptor = descriptions[key]?.objectValue ?? JSONObject()
            let previous = descriptor["connections"]?.arrayValue ?? []
            var connections = previous.filter { !($0["type"] == "character" && $0["id"] == .string(character)) }
            if key == avatar, enabled { connections.append(["type": "character", "id": .string(character)]) }
            if connections != previous || (key != avatar && descriptor["connections"] == nil) {
                descriptor["connections"] = .array(connections)
                descriptions[key] = .object(descriptor)
            }
        }
        power["persona_descriptions"] = .object(descriptions)
        settings["power_user"] = .object(power)
    }

    /// Called only after the avatar has been successfully removed from disk.
    public mutating func remove(_ avatar: String, metadata: inout JSONObject) {
        var power = powerUser
        var names = power["personas"]?.objectValue ?? JSONObject()
        var descriptions = power["persona_descriptions"]?.objectValue ?? JSONObject()
        names[avatar] = nil
        descriptions[avatar] = nil
        power["personas"] = .object(names)
        power["persona_descriptions"] = .object(descriptions)
        if defaultAvatar == avatar { power["default_persona"] = .null }
        if metadata["persona"] == .string(avatar) { metadata["persona"] = nil }
        settings["power_user"] = .object(power)
    }

    public static func avatarReference(_ avatar: String) -> String {
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
        return "/thumbnail?type=persona&file=\(avatar.addingPercentEncoding(withAllowedCharacters: safe) ?? "")"
    }

    /// Read ST thumbnail URLs and legacy `User Avatars/` paths without fetching a URL.
    public static func avatarName(from reference: String) -> String? {
        let name: String?
        if reference.hasPrefix("/thumbnail?"), let components = URLComponents(string: reference),
           components.queryItems?.first(where: { $0.name == "type" })?.value == "persona" {
            name = components.queryItems?.first(where: { $0.name == "file" })?.value
        } else if reference.hasPrefix("User Avatars/") {
            name = String(reference.dropFirst("User Avatars/".count)).removingPercentEncoding
        } else { name = nil }
        guard let name, !name.isEmpty, name == STFormat.sanitizeFileName(name) else { return nil }
        return name
    }
}
