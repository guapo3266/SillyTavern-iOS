import Foundation

/// Errors thrown while importing or validating regex scripts.
public enum RegexLibraryError: Error, Equatable, Sendable, LocalizedError {
    case invalidJSON
    case missingScriptName
    case invalidScriptObject

    public var errorDescription: String? {
        switch self {
        case .invalidJSON: "El archivo JSON no es válido."
        case .missingScriptName: "Falta el nombre del script."
        case .invalidScriptObject: "El formato del script regex no es válido."
        }
    }
}

// MARK: - RegexScript helpers

extension RegexScript: Identifiable {
    /// How macros in `findRegex` are substituted (`substitute_find_regex`):
    /// `0` none, `1` raw, `2` escaped.
    public var substituteRegex: Int {
        guard let value = raw["substituteRegex"], !value.isNull else { return 0 }
        let number = value.jsNumber
        return number.isFinite ? Int(number) : 0
    }

    public var minDepth: Int? { Self.optionalDepth(raw["minDepth"]) }
    public var maxDepth: Int? { Self.optionalDepth(raw["maxDepth"]) }

    public init(
        id: String = UUID().uuidString.lowercased(),
        name: String,
        findRegex: String,
        replaceString: String = "",
        trimStrings: [String] = [],
        placements: [Int] = [RegexPlacement.aiOutput.rawValue],
        isDisabled: Bool = false,
        markdownOnly: Bool = false,
        promptOnly: Bool = false,
        runOnEdit: Bool = false,
        substituteRegex: Int = 0,
        minDepth: Int? = nil,
        maxDepth: Int? = nil,
        preserving raw: JSONObject = JSONObject()
    ) {
        var object = raw
        object["id"] = .string(id)
        object["scriptName"] = .string(name)
        object["findRegex"] = .string(findRegex)
        object["replaceString"] = .string(replaceString)
        object["trimStrings"] = .array(trimStrings.map(JSONValue.string))
        object["placement"] = .array(placements.map { .number(Double($0)) })
        object["disabled"] = .bool(isDisabled)
        object["markdownOnly"] = .bool(markdownOnly)
        object["promptOnly"] = .bool(promptOnly)
        object["runOnEdit"] = .bool(runOnEdit)
        object["substituteRegex"] = .number(Double(substituteRegex))
        object["minDepth"] = minDepth.map { .number(Double($0)) } ?? .null
        object["maxDepth"] = maxDepth.map { .number(Double($0)) } ?? .null
        self.init(raw: object)
    }

    public var draft: RegexScriptDraft {
        RegexScriptDraft(script: self)
    }

    public func updating(_ edit: (inout RegexScriptDraft) -> Void) -> RegexScript {
        var copy = RegexScriptDraft(script: self)
        edit(&copy)
        return copy.script
    }

    static func optionalDepth(_ value: JSONValue?) -> Int? {
        guard let value, !value.isNull else { return nil }
        switch value {
        case .number(let number):
            guard number.isFinite else { return nil }
            return Int(exactly: number.rounded(.towardZero))
        case .string(let text):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return Int(trimmed)
        default:
            return nil
        }
    }
}

// MARK: - Editable draft

/// Editable view over a `RegexScript` (`RegexScriptData`) that preserves unknown keys in `raw`.
public struct RegexScriptDraft: Sendable, Equatable, Identifiable {
    public var raw: JSONObject

    public init(raw: JSONObject) {
        self.raw = raw
    }

    public init(script: RegexScript) {
        self.raw = script.raw
    }

    /// Creates a new script draft with SillyTavern editor defaults.
    public init(
        id: String = UUID().uuidString.lowercased(),
        name: String = "",
        findRegex: String = "",
        replaceString: String = "",
        trimStrings: [String] = [],
        placements: [Int] = [RegexPlacement.userInput.rawValue],
        isDisabled: Bool = false,
        markdownOnly: Bool = true,
        promptOnly: Bool = false,
        runOnEdit: Bool = true,
        substituteRegex: Int = 0,
        minDepth: Int? = nil,
        maxDepth: Int? = nil,
        preserving raw: JSONObject = JSONObject()
    ) {
        self.raw = RegexScript(
            id: id,
            name: name,
            findRegex: findRegex,
            replaceString: replaceString,
            trimStrings: trimStrings,
            placements: placements,
            isDisabled: isDisabled,
            markdownOnly: markdownOnly,
            promptOnly: promptOnly,
            runOnEdit: runOnEdit,
            substituteRegex: substituteRegex,
            minDepth: minDepth,
            maxDepth: maxDepth,
            preserving: raw
        ).raw
    }

    public var script: RegexScript {
        RegexScript(raw: raw)
    }

    public var id: String {
        get { raw["id"]?.stringValue ?? "" }
        set { raw["id"] = .string(newValue) }
    }

    public var name: String {
        get { raw["scriptName"]?.stringValue ?? "" }
        set { raw["scriptName"] = .string(newValue) }
    }

    public var findRegex: String {
        get { raw["findRegex"]?.stringValue ?? "" }
        set { raw["findRegex"] = .string(newValue) }
    }

    public var replaceString: String {
        get { raw["replaceString"].map { $0.isNull ? "" : $0.jsString } ?? "" }
        set { raw["replaceString"] = .string(newValue) }
    }

    public var trimStrings: [String] {
        get { raw["trimStrings"]?.arrayValue?.map(\.jsString) ?? [] }
        set { raw["trimStrings"] = .array(newValue.map(JSONValue.string)) }
    }

    public var placements: [Int] {
        get { raw["placement"]?.arrayValue?.compactMap { Int(exactly: $0.jsNumber) } ?? [] }
        set { raw["placement"] = .array(newValue.map { .number(Double($0)) }) }
    }

    public var isDisabled: Bool {
        get { raw["disabled"].isTruthy }
        set { raw["disabled"] = .bool(newValue) }
    }

    public var markdownOnly: Bool {
        get { raw["markdownOnly"].isTruthy }
        set { raw["markdownOnly"] = .bool(newValue) }
    }

    public var promptOnly: Bool {
        get { raw["promptOnly"].isTruthy }
        set { raw["promptOnly"] = .bool(newValue) }
    }

    public var runOnEdit: Bool {
        get { raw["runOnEdit"].isTruthy }
        set { raw["runOnEdit"] = .bool(newValue) }
    }

    public var substituteRegex: Int {
        get { RegexScript(raw: raw).substituteRegex }
        set { raw["substituteRegex"] = .number(Double(newValue)) }
    }

    public var minDepth: Int? {
        get { RegexScript(raw: raw).minDepth }
        set { raw["minDepth"] = newValue.map { .number(Double($0)) } ?? .null }
    }

    public var maxDepth: Int? {
        get { RegexScript(raw: raw).maxDepth }
        set { raw["maxDepth"] = newValue.map { .number(Double($0)) } ?? .null }
    }

    public func hasPlacement(_ placement: RegexPlacement) -> Bool {
        placements.contains(placement.rawValue)
    }

    public mutating func setPlacement(_ placement: RegexPlacement, enabled: Bool) {
        var current = placements
        if enabled {
            if !current.contains(placement.rawValue) {
                current.append(placement.rawValue)
            }
        } else {
            current.removeAll { $0 == placement.rawValue }
        }
        placements = current
    }
}

// MARK: - RegexLibrary

/// CRUD, scoping, permission lists, import/export, and live preview for SillyTavern regex scripts.
public enum RegexLibrary {
    public static let defaultPresetAPI = "openai"

    // MARK: Global scripts (`settings["extension_settings"]["regex"]`)

    public static func globalScripts(in settings: JSONObject) -> [RegexScript] {
        decodeScripts(settings.value(atPath: "extension_settings.regex"))
    }

    public static func setGlobalScripts(_ scripts: [RegexScript], in settings: inout JSONObject) {
        settings.setValue(encodeScripts(scripts), atPath: "extension_settings.regex")
    }

    // MARK: Character-scoped scripts (`data.extensions.regex_scripts` & `character_allowed_regex`)

    public static func characterScripts(in character: TavernCharacter) -> [RegexScript] {
        characterScripts(inCard: character.card)
    }

    public static func characterScripts(inCard card: JSONObject) -> [RegexScript] {
        decodeScripts(card.value(atPath: "data.extensions.regex_scripts"))
    }

    public static func setCharacterScripts(_ scripts: [RegexScript], inCard card: inout JSONObject) {
        card.setValue(encodeScripts(scripts), atPath: "data.extensions.regex_scripts")
    }

    /// Builds a character editor form (`CharacterEditorDraft`) that writes `data.extensions.regex_scripts`
    /// while preserving all existing card and extension fields via `DataStore.saveCharacter`.
    public static func characterForm(for character: TavernCharacter, scripts: [RegexScript]) -> JSONObject {
        var draft = CharacterEditorDraft(character: character)
        let payload: JSONObject = ["regex_scripts": encodeScripts(scripts)]
        draft.form["extensions"] = .string(JSON.stringify(.object(payload)))
        return draft.form
    }

    public static func isCharacterScriptsAllowed(avatar: String, in settings: JSONObject) -> Bool {
        guard !avatar.isEmpty else { return false }
        return settings["extension_settings"]?["character_allowed_regex"]?.arrayValue?.contains(.string(avatar)) == true
    }

    public static func setCharacterScriptsAllowed(_ allowed: Bool, for avatar: String, in settings: inout JSONObject) {
        guard !avatar.isEmpty else { return }
        var extensionSettings = settings["extension_settings"]?.objectValue ?? JSONObject()
        let existing = extensionSettings["character_allowed_regex"]?.arrayValue
        if allowed {
            var list = existing ?? []
            if !list.contains(.string(avatar)) {
                list.append(.string(avatar))
                extensionSettings["character_allowed_regex"] = .array(list)
                settings["extension_settings"] = .object(extensionSettings)
            }
        } else if let existing {
            let filtered = existing.filter { $0 != .string(avatar) }
            if filtered.count != existing.count {
                extensionSettings["character_allowed_regex"] = .array(filtered)
                settings["extension_settings"] = .object(extensionSettings)
            }
        }
    }

    // MARK: Preset-scoped scripts (`extensions.regex_scripts` & `preset_allowed_regex`)

    public static func presetScripts(in preset: JSONObject) -> [RegexScript] {
        decodeScripts(preset.value(atPath: "extensions.regex_scripts"))
    }

    public static func setPresetScripts(_ scripts: [RegexScript], in preset: inout JSONObject) {
        preset.setValue(encodeScripts(scripts), atPath: "extensions.regex_scripts")
    }

    public static func isPresetScriptsAllowed(
        presetName: String,
        api: String = defaultPresetAPI,
        in settings: JSONObject
    ) -> Bool {
        guard !api.isEmpty, !presetName.isEmpty else { return false }
        return settings["extension_settings"]?["preset_allowed_regex"]?[api]?.arrayValue?.contains(.string(presetName)) == true
    }

    public static func setPresetScriptsAllowed(
        _ allowed: Bool,
        for presetName: String,
        api: String = defaultPresetAPI,
        in settings: inout JSONObject
    ) {
        guard !api.isEmpty, !presetName.isEmpty else { return }
        var extensionSettings = settings["extension_settings"]?.objectValue ?? JSONObject()
        var allowedMap = extensionSettings["preset_allowed_regex"]?.objectValue ?? JSONObject()
        let existing = allowedMap[api]?.arrayValue
        if allowed {
            var list = existing ?? []
            if !list.contains(.string(presetName)) {
                list.append(.string(presetName))
                allowedMap[api] = .array(list)
                extensionSettings["preset_allowed_regex"] = .object(allowedMap)
                settings["extension_settings"] = .object(extensionSettings)
            }
        } else if let existing {
            let filtered = existing.filter { $0 != .string(presetName) }
            if filtered.count != existing.count {
                allowedMap[api] = .array(filtered)
                extensionSettings["preset_allowed_regex"] = .object(allowedMap)
                settings["extension_settings"] = .object(extensionSettings)
            }
        }
    }

    // MARK: Collection CRUD

    public static func create(
        name: String,
        findRegex: String = "",
        replaceString: String = "",
        trimStrings: [String] = [],
        placements: [Int] = [RegexPlacement.aiOutput.rawValue],
        isDisabled: Bool = false,
        markdownOnly: Bool = false,
        promptOnly: Bool = false,
        runOnEdit: Bool = false,
        substituteRegex: Int = 0,
        minDepth: Int? = nil,
        maxDepth: Int? = nil
    ) -> RegexScript {
        RegexScript(
            name: name,
            findRegex: findRegex,
            replaceString: replaceString,
            trimStrings: trimStrings,
            placements: placements,
            isDisabled: isDisabled,
            markdownOnly: markdownOnly,
            promptOnly: promptOnly,
            runOnEdit: runOnEdit,
            substituteRegex: substituteRegex,
            minDepth: minDepth,
            maxDepth: maxDepth
        )
    }

    public static func duplicate(_ script: RegexScript, suffix: String = " (Copy)") -> RegexScript {
        var copy = script.raw
        copy["id"] = .string(UUID().uuidString.lowercased())
        if !suffix.isEmpty {
            let base = script.name
            copy["scriptName"] = .string(base.isEmpty ? suffix.trimmingCharacters(in: .whitespaces) : base + suffix)
        }
        return RegexScript(raw: copy)
    }

    public static func upsert(_ script: RegexScript, in scripts: inout [RegexScript]) {
        var prepared = script
        if prepared.id.isEmpty {
            var raw = prepared.raw
            raw["id"] = .string(UUID().uuidString.lowercased())
            prepared = RegexScript(raw: raw)
        }
        if let index = scripts.firstIndex(where: { $0.id == prepared.id }) {
            scripts[index] = prepared
        } else {
            scripts.append(prepared)
        }
    }

    /// Reorders `scripts` with the exact semantics of SwiftUI `MutableCollection.move(fromOffsets:toOffset:)`,
    /// implemented in pure Foundation so `STCore` builds without Apple UI frameworks.
    public static func move(_ scripts: inout [RegexScript], fromOffsets source: IndexSet, toOffset destination: Int) {
        let validSource = IndexSet(source.filter { scripts.indices.contains($0) })
        guard !validSource.isEmpty else { return }
        let moving = validSource.sorted().map { scripts[$0] }
        let removedBeforeDestination = validSource.filter { $0 < destination }.count
        for index in validSource.sorted(by: >) {
            scripts.remove(at: index)
        }
        let target = max(0, min(scripts.count, destination - removedBeforeDestination))
        scripts.insert(contentsOf: moving, at: target)
    }

    public static func delete(id: String, from scripts: inout [RegexScript]) {
        guard !id.isEmpty else { return }
        scripts.removeAll { $0.id == id }
    }

    public static func delete(atOffsets offsets: IndexSet, from scripts: inout [RegexScript]) {
        for index in offsets.sorted(by: >) where scripts.indices.contains(index) {
            scripts.remove(at: index)
        }
    }

    public static func setDisabled(_ disabled: Bool, id: String, in scripts: inout [RegexScript]) {
        guard !id.isEmpty, let index = scripts.firstIndex(where: { $0.id == id }) else { return }
        var raw = scripts[index].raw
        raw["disabled"] = .bool(disabled)
        scripts[index] = RegexScript(raw: raw)
    }

    // MARK: Import / Export

    /// Imports either a single `RegexScript` JSON object or an array of `RegexScript` JSON objects,
    /// assigning each imported script a fresh UUID (`id`).
    public static func importScripts(from data: Data) throws -> [RegexScript] {
        let parsed: JSONValue
        do {
            parsed = try JSON.parse(data)
        } catch {
            throw RegexLibraryError.invalidJSON
        }
        return try importScripts(fromValue: parsed)
    }

    public static func importScripts(from jsonString: String) throws -> [RegexScript] {
        let parsed: JSONValue
        do {
            parsed = try JSON.parse(jsonString)
        } catch {
            throw RegexLibraryError.invalidJSON
        }
        return try importScripts(fromValue: parsed)
    }

    public static func exportJSON(_ script: RegexScript, indent: Int = 4) -> Data {
        JSON.stringifyData(.object(script.raw), indent: indent)
    }

    public static func exportJSON(_ scripts: [RegexScript], indent: Int = 4) -> Data {
        JSON.stringifyData(encodeScripts(scripts), indent: indent)
    }

    public static func exportFileName(for script: RegexScript) -> String {
        let base = script.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let sanitized = STFormat.sanitizeFileName(base.isEmpty ? "script" : base)
        return "regex-\(sanitized.isEmpty ? "script" : sanitized).json"
    }

    // MARK: Parsing helpers & Live Preview

    /// Splits a multi-line `Trim Out` field the way SillyTavern's editor does.
    public static func parseTrimStrings(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)
    }

    public static func parseDepth(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return Int(trimmed)
    }

    /// Runs a single `RegexScript` against `sampleText`, ignoring `isDisabled` so the user can test while editing.
    public static func preview(
        script: RegexScript,
        sampleText: String,
        userName: String = "User",
        characterName: String = "Character"
    ) -> String {
        var runnableRaw = script.raw
        runnableRaw["disabled"] = .bool(false)
        let macros = MacroContext(
            engine: MacroEngine.standard(),
            state: MacroState(),
            userName: userName,
            characterName: characterName,
            cardSource: CharacterCardSource(character: nil)
        )
        let runner = RegexScriptRunner(scripts: []) { text, characterOverride, postProcess in
            macros.substitute(text, name2Override: characterOverride, postProcess: postProcess)
        }
        return runner.run(RegexScript(raw: runnableRaw), on: sampleText)
    }

    // MARK: Private

    private static func decodeScripts(_ value: JSONValue?) -> [RegexScript] {
        value?.arrayValue?.compactMap { $0.objectValue.map(RegexScript.init(raw:)) } ?? []
    }

    private static func encodeScripts(_ scripts: [RegexScript]) -> JSONValue {
        .array(scripts.map { .object($0.raw) })
    }

    private static func importScripts(fromValue value: JSONValue) throws -> [RegexScript] {
        switch value {
        case .object(let object):
            return [try prepareImportedScript(object)]
        case .array(let elements):
            return try elements.map { element in
                guard case .object(let object) = element else {
                    throw RegexLibraryError.invalidScriptObject
                }
                return try prepareImportedScript(object)
            }
        default:
            throw RegexLibraryError.invalidScriptObject
        }
    }

    private static func prepareImportedScript(_ object: JSONObject) throws -> RegexScript {
        guard let name = object["scriptName"]?.stringValue,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RegexLibraryError.missingScriptName
        }
        var copy = object
        copy["id"] = .string(UUID().uuidString.lowercased())
        return RegexScript(raw: copy)
    }
}
