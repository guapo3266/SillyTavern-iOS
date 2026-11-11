import Foundation

/// Where an activated entry goes in the prompt (`world_info_position`).
public enum WorldInfoPosition: Int, Sendable {
    case before = 0
    case after = 1
    case authorsNoteTop = 2
    case authorsNoteBottom = 3
    case atDepth = 4
    case examplesTop = 5
    case examplesBottom = 6
    case outlet = 7
}

/// How secondary keys combine with primary ones (`world_info_logic`).
public enum WorldInfoLogic: Int, Sendable {
    case andAny = 0
    case notAll = 1
    case notAny = 2
    case andAll = 3
}

/// A World Info entry during a scan.
///
/// A class, because SillyTavern relies on object identity: an entry's macros are
/// substituted in place when it activates, and sets of entries are compared by
/// reference.
public final class WorldInfoEntry {
    /// The entry as SillyTavern builds it for scanning: `uid`, `world`, the stored
    /// fields, then `decorators`.
    public private(set) var raw: JSONObject
    public let world: String
    public let hash: Int64
    public let decorators: [String]
    /// Content with decorators removed; macros are substituted on activation.
    public var content: String

    /// - Parameters:
    ///   - stored: the entry from the World Info file.
    ///   - world: the file it came from.
    init(stored: JSONObject, world: String) {
        var entry = JSONObject()
        entry["uid"] = stored["uid"] ?? .null
        entry["world"] = .string(world)
        for (key, value) in stored.entries where key != "uid" {
            entry[key] = value
        }
        if stored["uid"] == nil {
            entry["uid"] = nil
        }
        let (decorators, content) = Self.parseDecorators(stored["content"].or(""))
        entry["decorators"] = .array(decorators.map(JSONValue.string))
        entry["content"] = .string(content)
        self.world = world
        self.decorators = decorators
        self.content = content
        hash = STHash.stringHash(JSON.stringify(.object(entry)))
        raw = entry
    }

    /// `parseDecorators`: leading `@@activate` / `@@dont_activate` lines.
    static func parseDecorators(_ value: JSONValue) -> ([String], String) {
        let content = value.isNull ? "" : value.jsString
        guard content.hasPrefix("@@") else {
            return ([], content)
        }
        let known = ["@@activate", "@@dont_activate"]
        func isKnown(_ line: String) -> Bool {
            let data = line.hasPrefix("@@@") ? String(line.dropFirst()) : line
            return known.contains { data.hasPrefix($0) }
        }
        let lines = content.components(separatedBy: "\n")
        var decorators: [String] = []
        var fallbacked = false
        var newContent = content
        for (index, line) in lines.enumerated() {
            if line.hasPrefix("@@") {
                if line.hasPrefix("@@@"), !fallbacked {
                    continue
                }
                if isKnown(line) {
                    decorators.append(line.hasPrefix("@@@") ? String(line.dropFirst()) : line)
                    fallbacked = false
                } else {
                    fallbacked = true
                }
            } else {
                newContent = lines[index...].joined(separator: "\n")
                break
            }
        }
        return (decorators, newContent)
    }

    // MARK: Fields

    public var uid: JSONValue { raw["uid"] ?? .null }
    /// `world.uid`, the key SillyTavern uses for activated entries and timed effects.
    public var key: String { "\(world).\(uid.jsString)" }

    func field(_ name: String) -> JSONValue? { raw[name] }

    private func optionalBool(_ name: String) -> Bool? {
        guard let value = raw[name], !value.isNull else {
            return nil
        }
        return value.isTruthy
    }

    public var primaryKeys: [String]? { raw["key"]?.arrayValue?.map(\.jsString) }
    public var secondaryKeys: [String]? { raw["keysecondary"]?.arrayValue?.map(\.jsString) }
    public var comment: String { raw["comment"]?.stringValue ?? "" }
    public var isConstant: Bool { raw["constant"].isTruthy }
    /// `entry.disable == true`.
    public var isDisabled: Bool {
        guard let value = raw["disable"] else { return false }
        switch value {
        case .bool(let flag): return flag
        case .null, .object, .array: return false
        default: return value.jsNumber == 1
        }
    }
    public var isSelective: Bool { raw["selective"].isTruthy }
    public var selectiveLogic: Int {
        let value = raw["selectiveLogic"].coalesce(0).jsNumber
        return Int(exactly: value.rounded(.towardZero)).flatMap(WorldInfoLogic.init(rawValue:))?.rawValue ?? 0
    }
    public var order: Double {
        let value = raw["order"].jsNumber
        return value.isNaN ? 0 : value
    }
    public var position: Int? { raw["position"].flatMap { $0.isNull ? nil : Int(exactly: $0.jsNumber) } }
    /// `entry.depth` as stored, which may be missing.
    public var storedDepth: Int? { raw["depth"].flatMap { $0.isNull ? nil : Int(exactly: $0.jsNumber) } }
    public var depth: Int { storedDepth ?? 4 }
    public var role: Int { raw["role"].flatMap { $0.isNull ? nil : Int(exactly: $0.jsNumber) } ?? 0 }
    public var scanDepth: Int? { raw["scanDepth"].flatMap { $0.isNull ? nil : Int(exactly: $0.jsNumber) } }
    public var caseSensitive: Bool? { optionalBool("caseSensitive") }
    public var matchWholeWords: Bool? { optionalBool("matchWholeWords") }
    public var useGroupScoring: Bool? { optionalBool("useGroupScoring") }
    public var excludeRecursion: Bool { raw["excludeRecursion"].isTruthy }
    public var preventRecursion: Bool { raw["preventRecursion"].isTruthy }
    /// `delayUntilRecursion`: `true` means level 1.
    public var recursionDelayLevel: Double? {
        guard let value = raw["delayUntilRecursion"], value.isTruthy else {
            return nil
        }
        if case .bool(true) = value {
            return 1
        }
        return value.jsNumber
    }
    public var useProbability: Bool { raw["useProbability"].isTruthy }
    public var probability: JSONValue? { raw["probability"] }
    public var group: String { raw["group"].map { $0.isNull ? "" : $0.jsString } ?? "" }
    public var groupOverride: Bool { raw["groupOverride"].isTruthy }
    public var groupWeight: Double {
        guard let value = raw["groupWeight"], !value.isNull else { return 100 }
        return value.jsNumber
    }
    public var ignoreBudget: Bool { raw["ignoreBudget"].isTruthy }
    public var outletName: String { raw["outletName"].map { $0.isNull ? "" : $0.jsString } ?? "" }
    public var triggers: [String] { raw["triggers"]?.arrayValue?.map(\.jsString) ?? [] }
    public var sticky: Double { raw["sticky"].jsNumber }
    public var cooldown: Double { raw["cooldown"].jsNumber }
    public var delay: Double { raw["delay"].jsNumber }
    public func hasTimedEffect(_ type: String) -> Bool { raw[type].isTruthy }

    public var matchPersonaDescription: Bool { raw["matchPersonaDescription"].isTruthy }
    public var matchCharacterDescription: Bool { raw["matchCharacterDescription"].isTruthy }
    public var matchCharacterPersonality: Bool { raw["matchCharacterPersonality"].isTruthy }
    public var matchCharacterDepthPrompt: Bool { raw["matchCharacterDepthPrompt"].isTruthy }
    public var matchScenario: Bool { raw["matchScenario"].isTruthy }
    public var matchCreatorNotes: Bool { raw["matchCreatorNotes"].isTruthy }

    public var characterFilter: (isExclude: Bool, names: [String], tags: [String])? {
        guard let filter = raw["characterFilter"]?.objectValue else {
            return nil
        }
        return (
            filter["isExclude"].isTruthy,
            filter["names"]?.arrayValue?.map(\.jsString) ?? [],
            filter["tags"]?.arrayValue?.map(\.jsString) ?? []
        )
    }
}

/// World Info settings (`world_info_settings` in settings.json).
public struct WorldInfoSettings: Sendable, Equatable {
    public var depth = 2
    public var minActivations = 0
    public var minActivationsDepthMax = 0
    public var budget = 25.0
    public var includeNames = true
    public var recursive = false
    public var caseSensitive = false
    public var matchWholeWords = false
    public var useGroupScoring = false
    /// 0 evenly, 1 character first, 2 global first.
    public var characterStrategy = 1
    public var budgetCap = 0
    public var maxRecursionSteps = 0
    /// Globally active World Info files.
    public var globalSelect: [String] = []
    /// Extra lorebooks linked to characters (`charLore`: file name → books).
    public var characterLore: [String: [String]] = [:]

    public init() {}

    public init(settings: JSONObject) {
        let source = settings["world_info_settings"]?.objectValue ?? settings
        // Apply the ranges of SillyTavern's scan controls to imported settings too.
        func integer(_ key: String, in range: ClosedRange<Int>) -> Int? {
            guard let number = source[key]?.jsNumber,
                  let value = Int(exactly: number.rounded(.towardZero)), range.contains(value) else { return nil }
            return value
        }
        if let value = integer("world_info_depth", in: 0...1000) { depth = value }
        if let value = integer("world_info_min_activations", in: 0...100) { minActivations = value }
        if let value = integer("world_info_min_activations_depth_max", in: 0...100) { minActivationsDepthMax = value }
        if let value = source["world_info_budget"]?.jsNumber, (1.0...100.0).contains(value) { budget = value }
        if let value = source["world_info_include_names"] { includeNames = value.isTruthy }
        if let value = source["world_info_recursive"] { recursive = value.isTruthy }
        if let value = source["world_info_case_sensitive"] { caseSensitive = value.isTruthy }
        if let value = source["world_info_match_whole_words"] { matchWholeWords = value.isTruthy }
        if let value = source["world_info_use_group_scoring"] { useGroupScoring = value.isTruthy }
        if let value = integer("world_info_character_strategy", in: 0...2) { characterStrategy = value }
        if let value = integer("world_info_budget_cap", in: 0...65_536) { budgetCap = value }
        if let value = integer("world_info_max_recursion_steps", in: 0...10) { maxRecursionSteps = value }
        let worldInfo = source["world_info"]?.objectValue
        globalSelect = worldInfo?["globalSelect"]?.arrayValue?.map(\.jsString) ?? []
        for item in worldInfo?["charLore"]?.arrayValue ?? [] {
            if let name = item["name"]?.stringValue {
                characterLore[name] = item["extraBooks"]?.arrayValue?.map(\.jsString) ?? []
            }
        }
    }
}
