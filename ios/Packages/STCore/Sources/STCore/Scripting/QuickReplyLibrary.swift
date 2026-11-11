import Foundation

/// Errors raised when importing, validating, or saving Quick Reply sets.
public enum QuickReplyError: Error, Equatable, Sendable, LocalizedError {
    case emptySetName
    case invalidJSON
    case invalidSet

    public var errorDescription: String? {
        switch self {
        case .emptySetName: "El nombre del conjunto no puede estar vacío."
        case .invalidJSON: "El archivo JSON no tiene un formato válido."
        case .invalidSet: "El archivo no corresponde a un conjunto de respuestas rápidas."
        }
    }
}

/// One chained or nested contextual Quick Reply link (`contextList` entries).
public struct QuickReplyContextLink: Sendable, Equatable {
    public var set: String
    public var isChained: Bool

    public init(set: String, isChained: Bool = false) {
        self.set = set
        self.isChained = isChained
    }

    public init?(json: JSONValue) {
        guard case .object(let obj) = json else { return nil }
        let name = obj["set"]?.stringValue ?? ""
        guard !name.isEmpty else { return nil }
        self.set = name
        self.isChained = obj["isChained"].isTruthy
    }

    public func toJSONObject() -> JSONObject {
        [
            "set": .string(set),
            "isChained": .bool(isChained),
        ]
    }
}

/// One Quick Reply item inside a `QuickReplySet` (`qrList` element).
public struct QuickReplyItem: Sendable, Equatable, Identifiable {
    public var id: Int
    public var label: String
    public var icon: String
    public var showLabel: Bool
    public var title: String
    public var message: String
    public var contextList: [QuickReplyContextLink]
    public var preventAutoExecute: Bool
    public var isHidden: Bool
    public var executeOnStartup: Bool
    public var executeOnUser: Bool
    public var executeOnAi: Bool
    public var executeOnChatChange: Bool
    public var executeOnGroupMemberDraft: Bool
    public var executeOnNewChat: Bool
    public var executeBeforeGeneration: Bool
    public var automationId: String

    /// Preserves any unmodeled SillyTavern fields across round-trips.
    private var unknownFields: JSONObject = JSONObject()

    private static let knownKeys: Set<String> = [
        "id", "icon", "showLabel", "label", "title", "message", "contextList",
        "preventAutoExecute", "isHidden", "executeOnStartup", "executeOnUser",
        "executeOnAi", "executeOnChatChange", "executeOnGroupMemberDraft",
        "executeOnNewChat", "executeBeforeGeneration", "automationId",
    ]

    public init(
        id: Int = 1,
        label: String = "",
        icon: String = "",
        showLabel: Bool = false,
        title: String = "",
        message: String = "",
        contextList: [QuickReplyContextLink] = [],
        preventAutoExecute: Bool = true,
        isHidden: Bool = false,
        executeOnStartup: Bool = false,
        executeOnUser: Bool = false,
        executeOnAi: Bool = false,
        executeOnChatChange: Bool = false,
        executeOnGroupMemberDraft: Bool = false,
        executeOnNewChat: Bool = false,
        executeBeforeGeneration: Bool = false,
        automationId: String = ""
    ) {
        self.id = id
        self.label = label
        self.icon = icon
        self.showLabel = showLabel
        self.title = title
        self.message = message
        self.contextList = contextList
        self.preventAutoExecute = preventAutoExecute
        self.isHidden = isHidden
        self.executeOnStartup = executeOnStartup
        self.executeOnUser = executeOnUser
        self.executeOnAi = executeOnAi
        self.executeOnChatChange = executeOnChatChange
        self.executeOnGroupMemberDraft = executeOnGroupMemberDraft
        self.executeOnNewChat = executeOnNewChat
        self.executeBeforeGeneration = executeBeforeGeneration
        self.automationId = automationId
    }

    public init(json: JSONObject, fallbackID: Int = 1) {
        self.id = json["id"]?.intValue ?? fallbackID
        self.icon = json["icon"].map { $0.isNull ? "" : $0.jsString } ?? ""
        self.showLabel = json["showLabel"].isTruthy
        self.label = json["label"].map { $0.isNull ? "" : $0.jsString } ?? ""
        self.title = json["title"].map { $0.isNull ? "" : $0.jsString } ?? ""
        self.message = json["message"].map { $0.isNull ? "" : $0.jsString } ?? ""
        self.contextList = (json["contextList"]?.arrayValue ?? []).compactMap(QuickReplyContextLink.init(json:))
        self.preventAutoExecute = json["preventAutoExecute"].map(\.isTruthy) ?? true
        self.isHidden = json["isHidden"].isTruthy
        self.executeOnStartup = json["executeOnStartup"].isTruthy
        self.executeOnUser = json["executeOnUser"].isTruthy
        self.executeOnAi = json["executeOnAi"].isTruthy
        self.executeOnChatChange = json["executeOnChatChange"].isTruthy
        self.executeOnGroupMemberDraft = json["executeOnGroupMemberDraft"].isTruthy
        self.executeOnNewChat = json["executeOnNewChat"].isTruthy
        self.executeBeforeGeneration = json["executeBeforeGeneration"].isTruthy
        self.automationId = json["automationId"].map { $0.isNull ? "" : $0.jsString } ?? ""

        for (key, value) in json.entries where !Self.knownKeys.contains(key) {
            unknownFields[key] = value
        }
    }

    public func toJSONObject() -> JSONObject {
        var result = unknownFields
        result["id"] = .number(Double(id))
        result["icon"] = .string(icon)
        result["showLabel"] = .bool(showLabel)
        result["label"] = .string(label)
        result["title"] = .string(title)
        result["message"] = .string(message)
        result["contextList"] = .array(contextList.map { .object($0.toJSONObject()) })
        result["preventAutoExecute"] = .bool(preventAutoExecute)
        result["isHidden"] = .bool(isHidden)
        result["executeOnStartup"] = .bool(executeOnStartup)
        result["executeOnUser"] = .bool(executeOnUser)
        result["executeOnAi"] = .bool(executeOnAi)
        result["executeOnChatChange"] = .bool(executeOnChatChange)
        result["executeOnGroupMemberDraft"] = .bool(executeOnGroupMemberDraft)
        result["executeOnNewChat"] = .bool(executeOnNewChat)
        result["executeBeforeGeneration"] = .bool(executeBeforeGeneration)
        result["automationId"] = .string(automationId)
        return result
    }

    public static func == (lhs: QuickReplyItem, rhs: QuickReplyItem) -> Bool {
        lhs.toJSONObject() == rhs.toJSONObject()
    }
}

/// A Quick Reply set stored as `QuickReplies/<name>.json` (`version: 2`).
public struct QuickReplySet: Sendable, Equatable, Identifiable {
    public var id: String { name }
    public var version: Int
    public var name: String
    public var disableSend: Bool
    public var placeBeforeInput: Bool
    public var injectInput: Bool
    public var color: String
    public var onlyBorderColor: Bool
    public var idIndex: Int
    public var qrList: [QuickReplyItem]

    private var unknownFields: JSONObject = JSONObject()

    private static let knownKeys: Set<String> = [
        "version", "name", "disableSend", "placeBeforeInput", "injectInput",
        "color", "onlyBorderColor", "qrList", "idIndex",
        "quickActionEnabled", "placeBeforeInputEnabled", "AutoInputInject", "quickReplySlots",
    ]

    public init(
        version: Int = 2,
        name: String,
        disableSend: Bool = false,
        placeBeforeInput: Bool = false,
        injectInput: Bool = false,
        color: String = "transparent",
        onlyBorderColor: Bool = false,
        idIndex: Int = 0,
        qrList: [QuickReplyItem] = []
    ) {
        self.version = version
        self.name = name
        self.disableSend = disableSend
        self.placeBeforeInput = placeBeforeInput
        self.injectInput = injectInput
        self.color = color
        self.onlyBorderColor = onlyBorderColor
        self.idIndex = max(idIndex, qrList.map(\.id).max() ?? 0)
        self.qrList = qrList
    }

    public init(json: JSONObject, fallbackName: String = "") {
        let parsedName = json["name"].map { $0.isNull ? "" : $0.jsString } ?? ""
        self.name = parsedName.isEmpty ? fallbackName : parsedName

        let parsedVersion = json["version"]?.intValue
        if parsedVersion != 2, let legacySlots = json["quickReplySlots"]?.arrayValue {
            // Migrate SillyTavern v1 Quick Reply preset (`quick-reply/index.js`).
            self.version = 2
            self.disableSend = json["quickActionEnabled"].isTruthy
            self.placeBeforeInput = json["placeBeforeInputEnabled"].isTruthy
            self.injectInput = json["AutoInputInject"].isTruthy
            self.color = "transparent"
            self.onlyBorderColor = false
            self.qrList = legacySlots.enumerated().compactMap { idx, entry in
                guard case .object(let slot) = entry else { return nil }
                let contextLinks: [QuickReplyContextLink] = (slot["contextMenu"]?.arrayValue ?? []).compactMap { item in
                    guard case .object(let obj) = item, let preset = obj["preset"]?.stringValue, !preset.isEmpty else { return nil }
                    return QuickReplyContextLink(set: preset, isChained: obj["chain"].isTruthy)
                }
                return QuickReplyItem(
                    id: idx + 1,
                    label: slot["label"].map(\.jsString) ?? "",
                    icon: "",
                    showLabel: false,
                    title: slot["title"].map(\.jsString) ?? "",
                    message: slot["mes"].map(\.jsString) ?? "",
                    contextList: contextLinks,
                    preventAutoExecute: true,
                    isHidden: slot["hidden"].isTruthy,
                    executeOnStartup: slot["autoExecute_appStartup"].isTruthy,
                    executeOnUser: slot["autoExecute_userMessage"].isTruthy,
                    executeOnAi: slot["autoExecute_botMessage"].isTruthy,
                    executeOnChatChange: slot["autoExecute_chatLoad"].isTruthy,
                    executeOnGroupMemberDraft: slot["autoExecute_groupMemberDraft"].isTruthy,
                    executeOnNewChat: slot["autoExecute_newChat"].isTruthy,
                    executeBeforeGeneration: slot["autoExecute_beforeGeneration"].isTruthy,
                    automationId: slot["automationId"].map(\.jsString) ?? ""
                )
            }
            self.idIndex = self.qrList.map(\.id).max() ?? 0
        } else {
            self.version = parsedVersion ?? 2
            self.disableSend = json["disableSend"].isTruthy
            self.placeBeforeInput = json["placeBeforeInput"].isTruthy
            self.injectInput = json["injectInput"].isTruthy
            self.color = json["color"].map { $0.isNull ? "transparent" : $0.jsString } ?? "transparent"
            self.onlyBorderColor = json["onlyBorderColor"].isTruthy
            let rawItems = json["qrList"]?.arrayValue ?? []
            self.qrList = rawItems.enumerated().compactMap { idx, item in
                guard case .object(let obj) = item else { return nil }
                return QuickReplyItem(json: obj, fallbackID: idx + 1)
            }
            let rawIndex = json["idIndex"]?.intValue ?? 0
            self.idIndex = max(rawIndex, self.qrList.map(\.id).max() ?? 0)
        }

        for (key, value) in json.entries where !Self.knownKeys.contains(key) {
            unknownFields[key] = value
        }
    }

    public func toJSONObject() -> JSONObject {
        var result = unknownFields
        let effectiveIndex = max(idIndex, qrList.map(\.id).max() ?? 0)
        result["version"] = .number(Double(version))
        result["name"] = .string(name)
        result["disableSend"] = .bool(disableSend)
        result["placeBeforeInput"] = .bool(placeBeforeInput)
        result["injectInput"] = .bool(injectInput)
        result["color"] = .string(color)
        result["onlyBorderColor"] = .bool(onlyBorderColor)
        result["qrList"] = .array(qrList.map { .object($0.toJSONObject()) })
        result["idIndex"] = .number(Double(effectiveIndex))
        return result
    }

    /// Allocates a fresh sequential item identifier and appends `item`.
    @discardableResult
    public mutating func addItem(_ item: QuickReplyItem) -> QuickReplyItem {
        var copy = item
        if copy.id <= 0 || qrList.contains(where: { $0.id == copy.id }) {
            let nextID = max(idIndex, qrList.map(\.id).max() ?? 0) + 1
            copy.id = nextID
            idIndex = nextID
        } else {
            idIndex = max(idIndex, copy.id)
        }
        qrList.append(copy)
        return copy
    }

    public mutating func updateItem(_ item: QuickReplyItem) {
        if let index = qrList.firstIndex(where: { $0.id == item.id }) {
            qrList[index] = item
            idIndex = max(idIndex, item.id)
        } else {
            _ = addItem(item)
        }
    }

    public mutating func removeItem(id: Int) {
        qrList.removeAll { $0.id == id }
    }

    public mutating func moveItems(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        let moving = offsets.sorted().compactMap { qrList.indices.contains($0) ? qrList[$0] : nil }
        guard !moving.isEmpty else { return }
        let removedBeforeDestination = offsets.filter { $0 < destination }.count
        var remaining: [QuickReplyItem] = []
        remaining.reserveCapacity(qrList.count - moving.count)
        for idx in qrList.indices where !offsets.contains(idx) {
            remaining.append(qrList[idx])
        }
        let targetIndex = min(max(0, destination - removedBeforeDestination), remaining.count)
        remaining.insert(contentsOf: moving, at: targetIndex)
        qrList = remaining
    }

    public static func == (lhs: QuickReplySet, rhs: QuickReplySet) -> Bool {
        lhs.toJSONObject() == rhs.toJSONObject()
    }
}

/// One active set reference (`set` name + `isVisible`).
public struct QuickReplySetLink: Sendable, Equatable, Identifiable {
    public var id: String { self.set }
    public var set: String
    public var isVisible: Bool

    public init(set: String, isVisible: Bool = true) {
        self.set = set
        self.isVisible = isVisible
    }

    public init?(json: JSONValue) {
        guard case .object(let obj) = json else { return nil }
        let name = obj["set"]?.stringValue ?? ""
        guard !name.isEmpty else { return nil }
        self.set = name
        self.isVisible = obj["isVisible"].map(\.isTruthy) ?? true
    }

    public func toJSONObject() -> JSONObject {
        [
            "set": .string(set),
            "isVisible": .bool(isVisible),
        ]
    }
}

/// List of linked Quick Reply sets for one scope (global, chat, or character).
public struct QuickReplyConfig: Sendable, Equatable {
    public var setList: [QuickReplySetLink]

    public init(setList: [QuickReplySetLink] = []) {
        self.setList = setList
    }

    public init(json: JSONObject) {
        self.setList = (json["setList"]?.arrayValue ?? []).compactMap(QuickReplySetLink.init(json:))
    }

    public func toJSONObject() -> JSONObject {
        [
            "setList": .array(setList.map { .object($0.toJSONObject()) }),
        ]
    }

    public func containsSet(named name: String) -> Bool {
        setList.contains { $0.set == name }
    }

    public mutating func addSet(named name: String, isVisible: Bool = true) {
        guard !name.isEmpty else { return }
        if let idx = setList.firstIndex(where: { $0.set == name }) {
            setList[idx].isVisible = isVisible
        } else {
            setList.append(QuickReplySetLink(set: name, isVisible: isVisible))
        }
    }

    public mutating func removeSet(named name: String) {
        setList.removeAll { $0.set == name }
    }

    public mutating func setVisibility(_ isVisible: Bool, for name: String) {
        if let idx = setList.firstIndex(where: { $0.set == name }) {
            setList[idx].isVisible = isVisible
        }
    }

    public mutating func toggleSet(named name: String, isVisible: Bool? = nil) {
        if containsSet(named: name) {
            removeSet(named: name)
        } else {
            addSet(named: name, isVisible: isVisible ?? true)
        }
    }
}

/// Events triggering automatic Quick Reply execution (`AutoExecuteHandler.js`).
public enum QuickReplyAutoEvent: Sendable, Equatable {
    case startup
    case userMessage
    case aiMessage
    case chatChange
    case groupMemberDraft
    case newChat
    case beforeGeneration
}

/// Action resolved when tapping or auto-executing a Quick Reply.
public enum QuickReplyTapAction: Sendable, Equatable {
    case executeScript(String)
    case fillDraft(String, shouldSend: Bool)
}

/// Manages Quick Reply sets (`QuickReplies/*.json`) and active global/character/chat configuration.
public struct QuickReplyLibrary: Sendable, Equatable {
    public static let v2SettingsKey = "quickReplyV2"
    public static let legacySettingsKey = "quickReply"

    public var settings: JSONObject

    public init(settings: JSONObject = JSONObject()) {
        self.settings = settings
    }

    // MARK: Settings & Scope Configs

    private var rawExtensionObject: JSONObject {
        let ext = settings["extension_settings"]?.objectValue ?? JSONObject()
        if let v2 = ext[Self.v2SettingsKey]?.objectValue {
            return v2
        }
        guard let legacy = ext[Self.legacySettingsKey]?.objectValue else {
            return JSONObject()
        }
        if legacy["config"] != nil || legacy["isEnabled"] != nil || legacy["characterConfigs"] != nil {
            return legacy
        }
        // Migrate legacy v1 `extension_settings.quickReply` structure (`quick-reply/index.js:110-121`).
        var migrated = JSONObject()
        migrated["isEnabled"] = .bool(legacy["quickReplyEnabled"].isTruthy)
        migrated["isCombined"] = false
        migrated["isPopout"] = false
        migrated["showPopoutButton"] = true
        let preset = legacy["selectedPreset"]?.stringValue ?? legacy["name"]?.stringValue ?? ""
        let list: [JSONValue] = preset.isEmpty ? [] : [.object(["set": .string(preset), "isVisible": true])]
        migrated["config"] = .object(["setList": .array(list)])
        return migrated
    }

    private mutating func mutateConfigRoot(_ body: (inout JSONObject) -> Void) {
        var root = rawExtensionObject
        body(&root)
        var ext = settings["extension_settings"]?.objectValue ?? JSONObject()
        ext[Self.v2SettingsKey] = .object(root)
        // Mirror active v2 configuration under `extension_settings.quickReply` as well so both keys stay aligned.
        var mirror = ext[Self.legacySettingsKey]?.objectValue ?? JSONObject()
        for (key, value) in root.entries {
            mirror[key] = value
        }
        ext[Self.legacySettingsKey] = .object(mirror)
        settings["extension_settings"] = .object(ext)
    }

    public var isEnabled: Bool {
        get { rawExtensionObject["isEnabled"].isTruthy }
        set { mutateConfigRoot { $0["isEnabled"] = .bool(newValue) } }
    }

    public var isCombined: Bool {
        get { rawExtensionObject["isCombined"].isTruthy }
        set { mutateConfigRoot { $0["isCombined"] = .bool(newValue) } }
    }

    public var globalConfig: QuickReplyConfig {
        get { QuickReplyConfig(json: rawExtensionObject["config"]?.objectValue ?? JSONObject()) }
        set { mutateConfigRoot { $0["config"] = .object(newValue.toJSONObject()) } }
    }

    public var characterConfigs: [String: QuickReplyConfig] {
        get {
            let map = rawExtensionObject["characterConfigs"]?.objectValue ?? JSONObject()
            var result: [String: QuickReplyConfig] = [:]
            for (avatar, value) in map.entries {
                if case .object(let obj) = value {
                    result[avatar] = QuickReplyConfig(json: obj)
                }
            }
            return result
        }
        set {
            mutateConfigRoot { root in
                var encoded = JSONObject()
                for (avatar, config) in newValue where !config.setList.isEmpty {
                    encoded[avatar] = .object(config.toJSONObject())
                }
                root["characterConfigs"] = .object(encoded)
            }
        }
    }

    public func characterConfig(for avatar: String?) -> QuickReplyConfig {
        guard let avatar, !avatar.isEmpty else { return QuickReplyConfig() }
        return characterConfigs[avatar] ?? QuickReplyConfig()
    }

    public mutating func setCharacterConfig(_ config: QuickReplyConfig, for avatar: String) {
        guard !avatar.isEmpty else { return }
        var map = characterConfigs
        if config.setList.isEmpty {
            map.removeValue(forKey: avatar)
        } else {
            map[avatar] = config
        }
        characterConfigs = map
    }

    public mutating func applyGlobalSet(_ name: String, visible: Bool? = nil, enable: Bool?) {
        var config = globalConfig
        switch enable {
        case .some(true):
            config.addSet(named: name, isVisible: visible ?? true)
        case .some(false):
            config.removeSet(named: name)
        case nil:
            config.toggleSet(named: name, isVisible: visible)
        }
        globalConfig = config
    }

    // MARK: Chat-Scoped Quick Replies (`chat_metadata.quickReply`)

    public static func chatConfig(in metadata: JSONObject) -> QuickReplyConfig {
        QuickReplyConfig(json: metadata["quickReply"]?.objectValue ?? JSONObject())
    }

    public static func setChatConfig(_ config: QuickReplyConfig, in metadata: inout JSONObject) {
        metadata["quickReply"] = .object(config.toJSONObject())
    }

    public static func applyChatSet(_ name: String, visible: Bool? = nil, enable: Bool?, in metadata: inout JSONObject) {
        var config = chatConfig(in: metadata)
        switch enable {
        case .some(true):
            config.addSet(named: name, isVisible: visible ?? true)
        case .some(false):
            config.removeSet(named: name)
        case nil:
            config.toggleSet(named: name, isVisible: visible)
        }
        setChatConfig(config, in: &metadata)
    }

    // MARK: Active Resolution & Tap Behavior

    /// One Quick Reply item resolved alongside the set it belongs to.
    public struct ActiveQuickReply: Sendable, Equatable, Identifiable {
        public var id: String { "\(set.name)#\(item.id)" }
        public let set: QuickReplySet
        public let item: QuickReplyItem

        public init(set: QuickReplySet, item: QuickReplyItem) {
            self.set = set
            self.item = item
        }
    }

    /// Returns visible Quick Reply buttons for the active global, chat, and character scopes.
    public func visibleButtons(
        setsByName: [String: QuickReplySet],
        chatMetadata: JSONObject,
        characterAvatar: String? = nil,
        respectEnabledFlag: Bool = true
    ) -> [ActiveQuickReply] {
        if respectEnabledFlag && !isEnabled {
            return []
        }
        var seenSetNames: Set<String> = []
        var result: [ActiveQuickReply] = []
        let links = allScopeLinks(chatMetadata: chatMetadata, characterAvatar: characterAvatar)
        for link in links where link.isVisible {
            guard seenSetNames.insert(link.set).inserted, let set = setsByName[link.set] else { continue }
            for item in set.qrList where !item.isHidden {
                result.append(ActiveQuickReply(set: set, item: item))
            }
        }
        return result
    }

    /// All Quick Reply items across active global + chat (+ character) sets in order (used by `/qr <index>`).
    public func allActiveItems(
        setsByName: [String: QuickReplySet],
        chatMetadata: JSONObject,
        characterAvatar: String? = nil
    ) -> [ActiveQuickReply] {
        var seenSetNames: Set<String> = []
        var result: [ActiveQuickReply] = []
        for link in allScopeLinks(chatMetadata: chatMetadata, characterAvatar: characterAvatar) {
            guard seenSetNames.insert(link.set).inserted, let set = setsByName[link.set] else { continue }
            for item in set.qrList {
                result.append(ActiveQuickReply(set: set, item: item))
            }
        }
        return result
    }

    /// Active Quick Replies subscribed to `event` (`AutoExecuteHandler.js`).
    public func autoExecuteItems(
        for event: QuickReplyAutoEvent,
        setsByName: [String: QuickReplySet],
        chatMetadata: JSONObject,
        characterAvatar: String? = nil
    ) -> [ActiveQuickReply] {
        guard isEnabled else { return [] }
        return allActiveItems(setsByName: setsByName, chatMetadata: chatMetadata, characterAvatar: characterAvatar)
            .filter { entry in
                let item = entry.item
                guard !item.message.isEmpty else { return false }
                switch event {
                case .startup: return item.executeOnStartup
                case .userMessage: return item.executeOnUser
                case .aiMessage: return item.executeOnAi
                case .chatChange: return item.executeOnChatChange
                case .groupMemberDraft: return item.executeOnGroupMemberDraft
                case .newChat: return item.executeOnNewChat
                case .beforeGeneration: return item.executeBeforeGeneration
                }
            }
    }

    private func allScopeLinks(chatMetadata: JSONObject, characterAvatar: String?) -> [QuickReplySetLink] {
        var links = globalConfig.setList
        links.append(contentsOf: Self.chatConfig(in: chatMetadata).setList)
        if let characterAvatar, !characterAvatar.isEmpty {
            links.append(contentsOf: characterConfig(for: characterAvatar).setList)
        }
        return links
    }

    /// Resolves whether tapping/running `item` executes STscript or injects/sends text (`QuickReplySet.executeWithOptions`).
    public static func resolveAction(
        for item: QuickReplyItem,
        in set: QuickReplySet,
        currentDraft: String = "",
        isAutoExecute: Bool = false
    ) -> QuickReplyTapAction {
        let input: String
        if !isAutoExecute && set.injectInput && !currentDraft.isEmpty {
            input = set.placeBeforeInput
                ? "\(item.message) \(currentDraft)"
                : "\(currentDraft) \(item.message)"
        } else {
            input = item.message
        }
        if input.hasPrefix("/") && !set.disableSend {
            return .executeScript(input)
        }
        return .fillDraft(input, shouldSend: !set.disableSend)
    }

    // MARK: Persistence (`DataStore.JSONFolder.quickReplies`)

    public static func setNames(in store: DataStore) -> [String] {
        store.names(in: .quickReplies)
    }

    public static func loadSet(named name: String, from store: DataStore) throws -> QuickReplySet {
        let object = try store.load(name, from: .quickReplies)
        return QuickReplySet(json: object, fallbackName: name)
    }

    public static func loadAllSets(from store: DataStore) -> [QuickReplySet] {
        setNames(in: store).compactMap { name in
            try? loadSet(named: name, from: store)
        }
    }

    public static func loadSetsDictionary(from store: DataStore) -> [String: QuickReplySet] {
        var dict: [String: QuickReplySet] = [:]
        for set in loadAllSets(from: store) {
            dict[set.name] = set
        }
        return dict
    }

    public static func saveSet(_ set: QuickReplySet, to store: DataStore) throws {
        let trimmed = set.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !STFormat.sanitizeFileName(trimmed).isEmpty else {
            throw QuickReplyError.emptySetName
        }
        var copy = set
        copy.name = trimmed
        try store.save(copy.toJSONObject(), named: trimmed, in: .quickReplies)
    }

    public static func deleteSet(named name: String, from store: DataStore) throws {
        try store.delete(name, from: .quickReplies)
    }

    public static func importSet(from data: Data, fallbackName: String = "Imported") throws -> QuickReplySet {
        guard case .object(let object) = try? JSON.parse(data) else {
            throw QuickReplyError.invalidJSON
        }
        guard object["qrList"] != nil || object["quickReplySlots"] != nil || object["version"] != nil else {
            throw QuickReplyError.invalidSet
        }
        return QuickReplySet(json: object, fallbackName: fallbackName)
    }

    public static func exportSetData(_ set: QuickReplySet, indent: Int = 4) -> Data {
        JSON.stringifyData(.object(set.toJSONObject()), indent: indent)
    }

    public static func uniqueSetName(base: String, existing: [String]) -> String {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let root = trimmed.isEmpty ? "Conjunto" : trimmed
        let used = Set(existing)
        if !used.contains(root) { return root }
        var counter = 2
        while used.contains("\(root) (\(counter))") {
            counter += 1
        }
        return "\(root) (\(counter))"
    }
}
