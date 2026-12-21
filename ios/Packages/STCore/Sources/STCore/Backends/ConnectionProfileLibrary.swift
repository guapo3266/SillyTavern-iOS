import Foundation

/// Errors thrown while validating or importing connection profiles.
public enum ConnectionProfileError: Error, Equatable, Sendable, LocalizedError {
    case invalidJSON
    case invalidProfile
    case emptyName

    public var errorDescription: String? {
        switch self {
        case .invalidJSON: "El archivo JSON no es válido."
        case .invalidProfile: "El formato del perfil de conexión no es válido."
        case .emptyName: "El perfil necesita un nombre."
        }
    }
}

/// A saved Chat Completion connection profile (`extension_settings.connection_manager.profiles[]`).
public struct ConnectionProfile: Sendable, Equatable, Identifiable {
    public var raw: JSONObject

    public init(raw: JSONObject) {
        self.raw = raw
    }

    public init(
        id: String = UUID().uuidString.lowercased(),
        name: String,
        mode: String = "cc",
        api: String = "custom",
        apiUrl: String = "",
        model: String = "",
        preset: String = "",
        proxy: String = "",
        reasoningEffort: String = "auto",
        stream: Bool = false,
        showThoughts: Bool = true,
        promptPostProcessing: String = "none",
        examplesAsTurns: Bool = false,
        preserving raw: JSONObject = JSONObject()
    ) {
        var object = raw
        object["id"] = .string(id)
        object["name"] = .string(name)
        object["mode"] = .string(mode)
        object["api"] = .string(api)
        object["api-url"] = .string(apiUrl)
        object.removeValue(forKey: "apiUrl")
        object["model"] = .string(model)
        object["preset"] = .string(preset)
        object["proxy"] = .string(proxy)
        object["reasoning-effort"] = .string(reasoningEffort)
        object.removeValue(forKey: "reasoningEffort")
        object.removeValue(forKey: "reasoning_effort")
        object["stream"] = .bool(stream)
        object["show-thoughts"] = .bool(showThoughts)
        object.removeValue(forKey: "showThoughts")
        object.removeValue(forKey: "show_thoughts")
        object["prompt-post-processing"] = .string(promptPostProcessing)
        object["examples-as-turns"] = .bool(examplesAsTurns)
        self.raw = object
    }

    public var id: String {
        get { raw["id"]?.stringValue ?? "" }
        set { raw["id"] = .string(newValue) }
    }

    public var name: String {
        get { raw["name"]?.stringValue ?? "" }
        set { raw["name"] = .string(newValue) }
    }

    public var mode: String {
        get {
            let value = raw["mode"]?.stringValue ?? ""
            return value.isEmpty ? "cc" : value
        }
        set { raw["mode"] = .string(newValue) }
    }

    public var api: String {
        get {
            let explicit = raw["api"]?.stringValue ?? ""
            if !explicit.isEmpty { return explicit }
            let rawMode = raw["mode"]?.stringValue ?? ""
            if ["deepseek", "opencodego", "opencode_go", "opencode-go", "nanogpt", "nano_gpt", "nano-gpt", "custom", "openai"].contains(rawMode.lowercased()) {
                return rawMode
            }
            return "custom"
        }
        set { raw["api"] = .string(newValue) }
    }

    public var provider: ChatProvider {
        get { Self.provider(from: api, apiUrl: apiUrl) }
        set { api = Self.apiString(for: newValue) }
    }

    public var apiUrl: String {
        get { raw["api-url"]?.stringValue ?? raw["apiUrl"]?.stringValue ?? "" }
        set {
            raw["api-url"] = .string(newValue)
            raw.removeValue(forKey: "apiUrl")
        }
    }

    public var model: String {
        get { raw["model"]?.stringValue ?? "" }
        set { raw["model"] = .string(newValue) }
    }

    public var preset: String {
        get { raw["preset"]?.stringValue ?? "" }
        set { raw["preset"] = .string(newValue) }
    }

    public var proxy: String {
        get { raw["proxy"]?.stringValue ?? "" }
        set { raw["proxy"] = .string(newValue) }
    }

    public var reasoningEffort: String {
        get {
            let value = raw["reasoning-effort"]?.stringValue
                ?? raw["reasoningEffort"]?.stringValue
                ?? raw["reasoning_effort"]?.stringValue
                ?? "auto"
            return value.isEmpty ? "auto" : value
        }
        set {
            raw["reasoning-effort"] = .string(newValue)
            raw.removeValue(forKey: "reasoningEffort")
            raw.removeValue(forKey: "reasoning_effort")
        }
    }

    public var stream: Bool {
        get { (raw["stream"] ?? raw["stream_openai"]).isTruthy }
        set { raw["stream"] = .bool(newValue) }
    }

    public var showThoughts: Bool {
        get {
            if let value = raw["show-thoughts"] ?? raw["showThoughts"] ?? raw["show_thoughts"], !value.isNull {
                return value.isTruthy
            }
            return true
        }
        set {
            raw["show-thoughts"] = .bool(newValue)
            raw.removeValue(forKey: "showThoughts")
            raw.removeValue(forKey: "show_thoughts")
        }
    }

    /// `prompt-post-processing`, as `/prompt-post-processing` reports it
    /// ("none" for no processing). Empty when the profile never recorded it.
    public var promptPostProcessing: String {
        get { raw["prompt-post-processing"]?.stringValue ?? "" }
        set { raw["prompt-post-processing"] = .string(newValue) }
    }

    /// `examples-as-turns`, an app field like `stream` (not in SillyTavern).
    public var examplesAsTurns: Bool {
        get { raw["examples-as-turns"].isTruthy }
        set { raw["examples-as-turns"] = .bool(newValue) }
    }

    public static func apiString(for provider: ChatProvider) -> String {
        switch provider {
        case .deepSeek: "deepseek"
        case .openCodeGo: "opencodeGo"
        case .nanoGPT: "nanogpt"
        case .custom: "custom"
        }
    }

    public static func provider(from api: String, apiUrl: String = "") -> ChatProvider {
        switch api.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "deepseek":
            return .deepSeek
        case "opencodego", "opencode_go", "opencode-go":
            return .openCodeGo
        case "nanogpt", "nano_gpt", "nano-gpt":
            return .nanoGPT
        default:
            if let url = URL(string: apiUrl) {
                if OpenCodeGo.serves(url) { return .openCodeGo }
                if NanoGPT.serves(url) { return .nanoGPT }
            }
            return .custom
        }
    }
}

/// Manages Connection Manager profiles and character/chat profile bindings in `settings.json`.
public struct ConnectionProfileLibrary: Sendable, Equatable {
    public static let extensionKey = "connection_manager"
    public static let legacyExtensionKey = "connectionManager"
    public static let chatMetadataKey = "connection_profile"

    public var settings: JSONObject

    public init(settings: JSONObject = JSONObject()) {
        self.settings = settings
    }

    public var extensionObject: JSONObject {
        get {
            let ext = settings["extension_settings"]?.objectValue ?? JSONObject()
            return ext[Self.extensionKey]?.objectValue
                ?? ext[Self.legacyExtensionKey]?.objectValue
                ?? JSONObject()
        }
        set {
            var ext = settings["extension_settings"]?.objectValue ?? JSONObject()
            ext[Self.extensionKey] = .object(newValue)
            settings["extension_settings"] = .object(ext)
        }
    }

    public var profiles: [ConnectionProfile] {
        get {
            (extensionObject["profiles"]?.arrayValue ?? [])
                .compactMap(\.objectValue)
                .map(ConnectionProfile.init(raw:))
        }
        set {
            var manager = extensionObject
            manager["profiles"] = .array(newValue.map { .object($0.raw) })
            extensionObject = manager
        }
    }

    public var selectedProfileID: String? {
        get {
            guard let id = extensionObject["selectedProfile"]?.stringValue, !id.isEmpty else {
                return nil
            }
            return id
        }
        set {
            var manager = extensionObject
            manager["selectedProfile"] = newValue.flatMap { $0.isEmpty ? nil : .string($0) } ?? .null
            extensionObject = manager
        }
    }

    public var selectedProfile: ConnectionProfile? {
        guard let selectedProfileID else { return nil }
        return profile(withID: selectedProfileID)
    }

    public var characterProfiles: [String: String] {
        get {
            let object = extensionObject["characterProfiles"]?.objectValue
                ?? extensionObject["character_profiles"]?.objectValue
                ?? JSONObject()
            var map: [String: String] = [:]
            for (avatar, value) in object.entries {
                if let profileID = value.stringValue, !profileID.isEmpty {
                    map[avatar] = profileID
                }
            }
            return map
        }
        set {
            var manager = extensionObject
            var object = JSONObject()
            for (avatar, profileID) in newValue.sorted(by: { $0.key < $1.key }) where !profileID.isEmpty {
                object[avatar] = .string(profileID)
            }
            manager["characterProfiles"] = .object(object)
            manager.removeValue(forKey: "character_profiles")
            extensionObject = manager
        }
    }

    // MARK: - Profile CRUD

    public func profile(withID id: String) -> ConnectionProfile? {
        profiles.first { $0.id == id }
    }

    public func profile(named name: String) -> ConnectionProfile? {
        profiles.first { $0.name == name }
    }

    public mutating func upsert(_ profile: ConnectionProfile) {
        var copy = profile
        if copy.id.isEmpty {
            copy.id = UUID().uuidString.lowercased()
        }
        var list = profiles
        if let index = list.firstIndex(where: { $0.id == copy.id }) {
            list[index] = copy
        } else {
            list.append(copy)
        }
        profiles = list
    }

    @discardableResult
    public mutating func deleteProfile(withID id: String) -> Bool {
        var list = profiles
        let before = list.count
        list.removeAll { $0.id == id }
        guard list.count != before else { return false }
        profiles = list
        if selectedProfileID == id {
            selectedProfileID = nil
        }
        var bindings = characterProfiles
        let removedKeys = bindings.filter { $0.value == id }.map(\.key)
        if !removedKeys.isEmpty {
            for key in removedKeys {
                bindings.removeValue(forKey: key)
            }
            characterProfiles = bindings
        }
        return true
    }

    @discardableResult
    public mutating func duplicateProfile(withID id: String) -> ConnectionProfile? {
        guard let source = profile(withID: id) else { return nil }
        var copy = source
        copy.id = UUID().uuidString.lowercased()
        copy.name = Self.uniqueProfileName(base: source.name, existing: profiles)
        upsert(copy)
        return copy
    }

    public static func uniqueProfileName(base: String, existing: [ConnectionProfile]) -> String {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let stem = trimmed.isEmpty ? "Perfil" : trimmed
        let existingNames = Set(existing.map(\.name))
        let firstCandidate = "\(stem) copia"
        if !existingNames.contains(firstCandidate) {
            return firstCandidate
        }
        var suffix = 2
        while existingNames.contains("\(firstCandidate) \(suffix)") {
            suffix += 1
        }
        return "\(firstCandidate) \(suffix)"
    }

    // MARK: - Capture & apply

    /// Captures the current `oai_settings` connection, flags, and active preset into a `ConnectionProfile`.
    public static func capture(
        from settings: JSONObject,
        name: String,
        id: String = UUID().uuidString.lowercased(),
        existing: ConnectionProfile? = nil
    ) -> ConnectionProfile {
        let oai = settings["oai_settings"]?.objectValue ?? JSONObject()
        let chatSettings = ChatCompletionSettings(oai)
        let provider = ChatProvider.current(in: chatSettings)
        let apiUrl: String
        switch provider {
        case .deepSeek:
            apiUrl = ""
        case .openCodeGo:
            apiUrl = chatSettings.customURL.isEmpty ? OpenCodeGo.chatBaseURL.absoluteString : chatSettings.customURL
        case .nanoGPT:
            apiUrl = chatSettings.customURL.isEmpty ? NanoGPT.chatBaseURL.absoluteString : chatSettings.customURL
        case .custom:
            apiUrl = chatSettings.customURL
        }
        let preset = oai.contains("preset_settings_openai")
            ? (oai["preset_settings_openai"]?.stringValue ?? "")
            : PresetLibrary.activePresetName(in: oai)
        return ConnectionProfile(
            id: id,
            name: name,
            mode: "cc",
            api: ConnectionProfile.apiString(for: provider),
            apiUrl: apiUrl,
            model: provider.model(in: chatSettings),
            preset: preset,
            proxy: oai["reverse_proxy"]?.stringValue ?? "",
            reasoningEffort: chatSettings.reasoningEffort.isEmpty ? "auto" : chatSettings.reasoningEffort,
            stream: chatSettings.streaming,
            showThoughts: chatSettings.showThoughts,
            promptPostProcessing: chatSettings.promptPostProcessing.isEmpty ? "none" : chatSettings.promptPostProcessing,
            examplesAsTurns: chatSettings.examplesAsTurns,
            preserving: existing?.raw ?? JSONObject()
        )
    }

    @discardableResult
    public mutating func captureCurrent(name: String, select: Bool = true) -> ConnectionProfile {
        let profile = Self.capture(from: settings, name: name)
        upsert(profile)
        if select {
            selectedProfileID = profile.id
        }
        return profile
    }

    @discardableResult
    public mutating func updateProfile(withID id: String, from sourceSettings: JSONObject? = nil) -> ConnectionProfile? {
        guard let existing = profile(withID: id) else { return nil }
        let updated = Self.capture(from: sourceSettings ?? settings, name: existing.name, id: existing.id, existing: existing)
        upsert(updated)
        return updated
    }

    /// Applies a `ConnectionProfile` to `settings`, optionally loading its linked preset via `presetLoader`.
    public static func apply(
        profile: ConnectionProfile,
        to settings: inout JSONObject,
        presetLoader: ((String) -> JSONObject?)? = nil
    ) {
        var oai = settings["oai_settings"]?.objectValue ?? JSONObject()

        if !profile.preset.isEmpty {
            if let presetJSON = presetLoader?(profile.preset) {
                PresetLibrary.apply(preset: presetJSON, name: profile.preset, to: &oai)
            } else {
                oai["preset_settings_openai"] = .string(profile.preset)
            }
        }

        let targetProvider = profile.provider
        switch targetProvider {
        case .deepSeek:
            ChatProvider.deepSeek.apply(to: &oai)
            if !profile.model.isEmpty {
                oai["deepseek_model"] = .string(profile.model)
            } else if profile.raw["model"] != nil {
                oai["deepseek_model"] = .string("")
            }
        case .openCodeGo:
            ChatProvider.openCodeGo.apply(to: &oai)
            let trimmedURL = profile.apiUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedURL.isEmpty, let url = URL(string: trimmedURL), OpenCodeGo.serves(url) {
                oai["custom_url"] = .string(trimmedURL)
            }
            if !profile.model.isEmpty {
                oai["custom_model"] = .string(profile.model)
            } else if profile.raw["model"] != nil {
                oai["custom_model"] = .string("")
            }
        case .nanoGPT:
            ChatProvider.nanoGPT.apply(to: &oai)
            let trimmedURL = profile.apiUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedURL.isEmpty, let url = URL(string: trimmedURL), NanoGPT.serves(url) {
                oai["custom_url"] = .string(trimmedURL)
            }
            if !profile.model.isEmpty {
                oai["custom_model"] = .string(profile.model)
            } else if profile.raw["model"] != nil {
                oai["custom_model"] = .string("")
            }
        case .custom:
            let trimmedURL = profile.apiUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedURL = trimmedURL.isEmpty ? ChatProvider.openAIBaseURL.absoluteString : trimmedURL
            ChatProvider.custom.apply(to: &oai, customURL: resolvedURL)
            if !profile.model.isEmpty {
                oai["custom_model"] = .string(profile.model)
            } else if profile.raw["model"] != nil {
                oai["custom_model"] = .string("")
            }
        }

        if profile.raw["proxy"] != nil || !profile.proxy.isEmpty {
            oai["reverse_proxy"] = .string(profile.proxy)
        }
        if !profile.reasoningEffort.isEmpty {
            oai["reasoning_effort"] = .string(profile.reasoningEffort)
        }
        // `/prompt-post-processing <value>`: an invalid value changes nothing.
        if let type = PromptProcessing(commandValue: profile.promptPostProcessing) {
            oai["custom_prompt_post_processing"] = .string(type.rawValue)
        }
        if profile.raw["examples-as-turns"] != nil {
            oai["examples_as_turns"] = .bool(profile.examplesAsTurns)
        }
        if profile.raw["stream"] != nil || profile.raw["stream_openai"] != nil {
            oai["stream_openai"] = .bool(profile.stream)
        }
        if profile.raw["show-thoughts"] != nil || profile.raw["showThoughts"] != nil || profile.raw["show_thoughts"] != nil {
            oai["show_thoughts"] = .bool(profile.showThoughts)
        }

        settings["oai_settings"] = .object(oai)

        var library = ConnectionProfileLibrary(settings: settings)
        library.selectedProfileID = profile.id
        settings = library.settings
    }

    public mutating func apply(
        profile: ConnectionProfile,
        presetLoader: ((String) -> JSONObject?)? = nil
    ) {
        Self.apply(profile: profile, to: &settings, presetLoader: presetLoader)
    }

    @discardableResult
    public mutating func applyProfile(
        withID id: String,
        presetLoader: ((String) -> JSONObject?)? = nil
    ) -> Bool {
        guard let target = profile(withID: id) else { return false }
        apply(profile: target, presetLoader: presetLoader)
        return true
    }

    @discardableResult
    public mutating func applyProfile(withID id: String, store: DataStore?) -> Bool {
        applyProfile(withID: id) { presetName in
            guard let store else { return nil }
            return try? PresetLibrary.loadPreset(named: presetName, from: store)
        }
    }

    // MARK: - Character & chat bindings

    public func profileID(forCharacter avatar: String) -> String? {
        guard !avatar.isEmpty else { return nil }
        return characterProfiles[avatar]
    }

    public mutating func setProfileID(_ id: String?, forCharacter avatar: String) {
        guard !avatar.isEmpty else { return }
        var bindings = characterProfiles
        if let id, !id.isEmpty {
            bindings[avatar] = id
        } else {
            bindings.removeValue(forKey: avatar)
        }
        characterProfiles = bindings
    }

    public static func chatProfileID(in metadata: JSONObject) -> String? {
        guard let value = metadata[chatMetadataKey]?.stringValue, !value.isEmpty else {
            return nil
        }
        return value
    }

    public static func setChatProfileID(_ id: String?, in metadata: inout JSONObject) {
        if let id, !id.isEmpty {
            metadata[chatMetadataKey] = .string(id)
        } else {
            metadata.removeValue(forKey: chatMetadataKey)
        }
    }

    /// Returns the profile bound to the chat (`chat_metadata`) or, falling back, to the character.
    public func boundProfile(forCharacter avatar: String?, chatMetadata: JSONObject?) -> ConnectionProfile? {
        if let chatID = chatMetadata.flatMap(Self.chatProfileID(in:)),
           let chatBound = profile(withID: chatID) {
            return chatBound
        }
        if let avatar, let charID = profileID(forCharacter: avatar),
           let charBound = profile(withID: charID) {
            return charBound
        }
        return nil
    }

    /// Returns the chat-bound profile, character-bound profile, or the currently selected profile.
    public func resolvedProfile(forCharacter avatar: String?, chatMetadata: JSONObject?) -> ConnectionProfile? {
        boundProfile(forCharacter: avatar, chatMetadata: chatMetadata) ?? selectedProfile
    }

    // MARK: - JSON import / export

    public static func exportProfileData(_ profile: ConnectionProfile, indent: Int = 4) -> Data {
        JSON.stringifyData(.object(profile.raw), indent: indent)
    }

    public func exportAllProfilesData(indent: Int = 4) -> Data {
        let bundle: JSONObject = [
            "profiles": .array(profiles.map { .object($0.raw) }),
        ]
        return JSON.stringifyData(.object(bundle), indent: indent)
    }

    /// Parses one profile object, a `{"profiles": [...]}` bundle, or a JSON array of profiles.
    public static func importProfiles(from data: Data) throws -> [ConnectionProfile] {
        let parsed: JSONValue
        do {
            parsed = try JSON.parse(data)
        } catch {
            throw ConnectionProfileError.invalidJSON
        }

        let rawObjects: [JSONObject]
        switch parsed {
        case .object(let object):
            if let list = object["profiles"]?.arrayValue {
                guard !list.isEmpty else { throw ConnectionProfileError.invalidProfile }
                var items: [JSONObject] = []
                for element in list {
                    guard case .object(let item) = element else {
                        throw ConnectionProfileError.invalidProfile
                    }
                    items.append(item)
                }
                rawObjects = items
            } else {
                rawObjects = [object]
            }
        case .array(let list):
            guard !list.isEmpty else { throw ConnectionProfileError.invalidProfile }
            var items: [JSONObject] = []
            for element in list {
                guard case .object(let item) = element else {
                    throw ConnectionProfileError.invalidProfile
                }
                items.append(item)
            }
            rawObjects = items
        default:
            throw ConnectionProfileError.invalidProfile
        }

        return try rawObjects.map { object in
            var profile = ConnectionProfile(raw: object)
            let trimmedName = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedName.isEmpty else {
                throw ConnectionProfileError.emptyName
            }
            profile.name = trimmedName
            if profile.id.isEmpty {
                profile.id = UUID().uuidString.lowercased()
            }
            if profile.raw["mode"] == nil {
                profile.mode = "cc"
            }
            return profile
        }
    }

    @discardableResult
    public mutating func importProfiles(from data: Data, overwriteByName: Bool = false) throws -> [ConnectionProfile] {
        let incoming = try Self.importProfiles(from: data)
        var list = profiles
        var imported: [ConnectionProfile] = []

        for var candidate in incoming {
            if overwriteByName, let existingIndex = list.firstIndex(where: { $0.name == candidate.name }) {
                candidate.id = list[existingIndex].id
                list[existingIndex] = candidate
                imported.append(candidate)
                continue
            }
            if list.contains(where: { $0.id == candidate.id }) {
                candidate.id = UUID().uuidString.lowercased()
            }
            if list.contains(where: { $0.name == candidate.name }) {
                candidate.name = Self.uniqueProfileName(base: candidate.name, existing: list)
            }
            list.append(candidate)
            imported.append(candidate)
        }

        profiles = list
        return imported
    }
}
