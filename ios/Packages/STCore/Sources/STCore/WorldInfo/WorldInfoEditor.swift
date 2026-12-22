import Foundation

/// Per-entry character and tag filter (`entry.characterFilter`).
public struct WorldInfoCharacterFilter: Sendable, Equatable {
    public var isExclude: Bool
    public var names: [String]
    public var tags: [String]

    public init(isExclude: Bool = false, names: [String] = [], tags: [String] = []) {
        self.isExclude = isExclude
        self.names = names
        self.tags = tags
    }
}

/// Editable view over a World Info entry `JSONObject`, preserving unknown fields.
public struct WorldInfoEditableEntry: Sendable, Equatable, Identifiable {
    public var raw: JSONObject

    public init(raw: JSONObject) {
        self.raw = raw
    }

    public init(uid: Int, displayIndex: Int? = nil) {
        var object: JSONObject = ["uid": .number(Double(uid))]
        for (key, value) in WorldInfoBook.defaultEntryJSON.entries {
            object[key] = value
        }
        object["displayIndex"] = .number(Double(displayIndex ?? uid))
        self.raw = object
    }

    public var id: Int { uid }

    public var uid: Int {
        get {
            if let int = raw["uid"]?.intValue { return int }
            if let value = raw["uid"], !value.isNull, value.jsNumber.isFinite, let int = value.jsNumber.clampedInt {
                return int
            }
            return 0
        }
        set { raw["uid"] = .number(Double(newValue)) }
    }

    public var displayIndex: Int {
        get {
            if let value = raw["displayIndex"], !value.isNull, value.jsNumber.isFinite, let int = value.jsNumber.clampedInt {
                return int
            }
            return uid
        }
        set { raw["displayIndex"] = .number(Double(newValue)) }
    }

    public var key: [String] {
        get { stringArray("key") }
        set { raw["key"] = .array(newValue.map(JSONValue.string)) }
    }

    public var keysecondary: [String] {
        get { stringArray("keysecondary") }
        set { raw["keysecondary"] = .array(newValue.map(JSONValue.string)) }
    }

    public var comment: String {
        get { stringValue("comment") }
        set { raw["comment"] = .string(newValue) }
    }

    public var content: String {
        get { stringValue("content") }
        set { raw["content"] = .string(newValue) }
    }

    public var constant: Bool {
        get { raw["constant"].isTruthy }
        set { raw["constant"] = .bool(newValue) }
    }

    public var vectorized: Bool {
        get { raw["vectorized"].isTruthy }
        set { raw["vectorized"] = .bool(newValue) }
    }

    public var selective: Bool {
        get { raw["selective"].map(\.isTruthy) ?? true }
        set { raw["selective"] = .bool(newValue) }
    }

    public var selectiveLogic: Int {
        get { intValue("selectiveLogic", default: 0) }
        set { raw["selectiveLogic"] = .number(Double(newValue)) }
    }

    public var addMemo: Bool {
        get { raw["addMemo"].map(\.isTruthy) ?? true }
        set { raw["addMemo"] = .bool(newValue) }
    }

    public var order: Int {
        get { intValue("order", default: 100) }
        set { raw["order"] = .number(Double(newValue)) }
    }

    public var position: Int {
        get { intValue("position", default: 0) }
        set { raw["position"] = .number(Double(newValue)) }
    }

    public var disable: Bool {
        get {
            guard let value = raw["disable"] else { return false }
            switch value {
            case .bool(let flag): return flag
            case .null, .object, .array: return false
            default: return value.jsNumber == 1
            }
        }
        set { raw["disable"] = .bool(newValue) }
    }

    public var excludeRecursion: Bool {
        get { raw["excludeRecursion"].isTruthy }
        set { raw["excludeRecursion"] = .bool(newValue) }
    }

    public var preventRecursion: Bool {
        get { raw["preventRecursion"].isTruthy }
        set { raw["preventRecursion"] = .bool(newValue) }
    }

    public var delayUntilRecursion: Bool {
        get { raw["delayUntilRecursion"].isTruthy }
        set {
            if newValue {
                if !raw["delayUntilRecursion"].isTruthy {
                    raw["delayUntilRecursion"] = .bool(true)
                }
            } else {
                raw["delayUntilRecursion"] = .bool(false)
            }
        }
    }

    /// Recursion delay level (`true` means level 1; `false`/0 means disabled).
    public var delayUntilRecursionLevel: Int? {
        get {
            guard let value = raw["delayUntilRecursion"], value.isTruthy else {
                return nil
            }
            if case .bool(true) = value {
                return 1
            }
            let level = value.jsNumber
            return level.isFinite && level > 0 ? level.boundedInt : nil
        }
        set {
            guard let level = newValue, level > 0 else {
                raw["delayUntilRecursion"] = .bool(false)
                return
            }
            raw["delayUntilRecursion"] = level == 1 ? .bool(true) : .number(Double(level))
        }
    }

    public var probability: Int {
        get { intValue("probability", default: 100) }
        set { raw["probability"] = .number(Double(newValue)) }
    }

    public var useProbability: Bool {
        get { raw["useProbability"].map(\.isTruthy) ?? true }
        set { raw["useProbability"] = .bool(newValue) }
    }

    public var depth: Int {
        get { intValue("depth", default: 4) }
        set { raw["depth"] = .number(Double(newValue)) }
    }

    public var group: String {
        get { stringValue("group") }
        set { raw["group"] = .string(newValue) }
    }

    public var groupOverride: Bool {
        get { raw["groupOverride"].isTruthy }
        set { raw["groupOverride"] = .bool(newValue) }
    }

    public var groupWeight: Int {
        get { intValue("groupWeight", default: 100) }
        set { raw["groupWeight"] = .number(Double(newValue)) }
    }

    public var scanDepth: Int? {
        get { optionalIntValue("scanDepth") }
        set { raw["scanDepth"] = newValue.map { .number(Double($0)) } ?? .null }
    }

    public var caseSensitive: Bool? {
        get { optionalBoolValue("caseSensitive") }
        set { raw["caseSensitive"] = newValue.map(JSONValue.bool) ?? .null }
    }

    public var matchWholeWords: Bool? {
        get { optionalBoolValue("matchWholeWords") }
        set { raw["matchWholeWords"] = newValue.map(JSONValue.bool) ?? .null }
    }

    public var useGroupScoring: Bool? {
        get { optionalBoolValue("useGroupScoring") }
        set { raw["useGroupScoring"] = newValue.map(JSONValue.bool) ?? .null }
    }

    public var automationId: String {
        get { stringValue("automationId") }
        set { raw["automationId"] = .string(newValue) }
    }

    public var role: Int? {
        get { optionalIntValue("role") }
        set { raw["role"] = newValue.map { .number(Double($0)) } ?? .null }
    }

    public var sticky: Int {
        get { intValue("sticky", default: 0) }
        set { raw["sticky"] = .number(Double(newValue)) }
    }

    public var cooldown: Int {
        get { intValue("cooldown", default: 0) }
        set { raw["cooldown"] = .number(Double(newValue)) }
    }

    public var delay: Int {
        get { intValue("delay", default: 0) }
        set { raw["delay"] = .number(Double(newValue)) }
    }

    public var triggers: [String] {
        get { stringArray("triggers") }
        set { raw["triggers"] = .array(newValue.map(JSONValue.string)) }
    }

    public var outletName: String {
        get { stringValue("outletName") }
        set { raw["outletName"] = .string(newValue) }
    }

    public var ignoreBudget: Bool {
        get { raw["ignoreBudget"].isTruthy }
        set { raw["ignoreBudget"] = .bool(newValue) }
    }

    public var matchPersonaDescription: Bool {
        get { raw["matchPersonaDescription"].isTruthy }
        set { raw["matchPersonaDescription"] = .bool(newValue) }
    }

    public var matchCharacterDescription: Bool {
        get { raw["matchCharacterDescription"].isTruthy }
        set { raw["matchCharacterDescription"] = .bool(newValue) }
    }

    public var matchCharacterPersonality: Bool {
        get { raw["matchCharacterPersonality"].isTruthy }
        set { raw["matchCharacterPersonality"] = .bool(newValue) }
    }

    public var matchCharacterDepthPrompt: Bool {
        get { raw["matchCharacterDepthPrompt"].isTruthy }
        set { raw["matchCharacterDepthPrompt"] = .bool(newValue) }
    }

    public var matchScenario: Bool {
        get { raw["matchScenario"].isTruthy }
        set { raw["matchScenario"] = .bool(newValue) }
    }

    public var matchCreatorNotes: Bool {
        get { raw["matchCreatorNotes"].isTruthy }
        set { raw["matchCreatorNotes"] = .bool(newValue) }
    }

    public var characterFilter: WorldInfoCharacterFilter? {
        get {
            guard let filter = raw["characterFilter"]?.objectValue else {
                return nil
            }
            return WorldInfoCharacterFilter(
                isExclude: filter["isExclude"].isTruthy,
                names: filter["names"]?.arrayValue?.map(\.jsString) ?? [],
                tags: filter["tags"]?.arrayValue?.map(\.jsString) ?? []
            )
        }
        set {
            guard let filter = newValue, filter.isExclude || !filter.names.isEmpty || !filter.tags.isEmpty else {
                raw.removeValue(forKey: "characterFilter")
                return
            }
            raw["characterFilter"] = .object([
                "isExclude": .bool(filter.isExclude),
                "names": .array(filter.names.map(JSONValue.string)),
                "tags": .array(filter.tags.map(JSONValue.string)),
            ])
        }
    }

    private func stringValue(_ key: String) -> String {
        guard let value = raw[key], !value.isNull else { return "" }
        return value.jsString
    }

    private func stringArray(_ key: String) -> [String] {
        raw[key]?.arrayValue?.map { $0.isNull ? "" : $0.jsString } ?? []
    }

    private func intValue(_ key: String, default fallback: Int) -> Int {
        guard let value = raw[key], !value.isNull else { return fallback }
        let number = value.jsNumber
        return number.isFinite ? (number.rounded().clampedInt ?? fallback) : fallback
    }

    private func optionalIntValue(_ key: String) -> Int? {
        guard let value = raw[key], !value.isNull else { return nil }
        let number = value.jsNumber
        return number.isFinite ? number.rounded().clampedInt : nil
    }

    private func optionalBoolValue(_ key: String) -> Bool? {
        guard let value = raw[key], !value.isNull else { return nil }
        return value.isTruthy
    }
}

/// Editing model for a Lorebook JSON file (`Worlds/*.json`), keeping unknown
/// top-level and per-entry fields intact.
public struct WorldInfoBook: Sendable, Equatable {
    /// SillyTavern's `defaultWorldInfoEntry` field template (minus per-entry `uid` and `displayIndex`).
    public static let defaultEntryJSON: JSONObject = [
        "key": .array([]),
        "keysecondary": .array([]),
        "comment": .string(""),
        "content": .string(""),
        "constant": .bool(false),
        "vectorized": .bool(false),
        "selective": .bool(true),
        "selectiveLogic": .number(0),
        "addMemo": .bool(true),
        "order": .number(100),
        "position": .number(0),
        "disable": .bool(false),
        "excludeRecursion": .bool(false),
        "preventRecursion": .bool(false),
        "delayUntilRecursion": .bool(false),
        "probability": .number(100),
        "useProbability": .bool(true),
        "depth": .number(4),
        "group": .string(""),
        "groupOverride": .bool(false),
        "groupWeight": .number(100),
        "scanDepth": .null,
        "caseSensitive": .null,
        "matchWholeWords": .null,
        "useGroupScoring": .null,
        "automationId": .string(""),
        "role": .null,
        "sticky": .number(0),
        "cooldown": .number(0),
        "delay": .number(0),
        "triggers": .array([]),
        "outletName": .string(""),
    ]

    public private(set) var raw: JSONObject

    public init() {
        raw = ["entries": .object(JSONObject())]
    }

    public init(raw: JSONObject) {
        var copy = raw
        if copy["entries"]?.objectValue == nil {
            if let array = copy["entries"]?.arrayValue {
                var mapped = JSONObject()
                for (index, element) in array.enumerated() {
                    guard var object = element.objectValue else { continue }
                    let uid = object["uid"]?.intValue ?? index
                    if object["uid"] == nil || object["uid"]?.isNull == true {
                        object["uid"] = .number(Double(uid))
                    }
                    mapped[String(uid)] = .object(object)
                }
                copy["entries"] = .object(mapped)
            } else {
                copy["entries"] = .object(JSONObject())
            }
        }
        self.raw = copy
    }

    public var name: String? {
        get { raw["name"]?.stringValue }
        set { raw["name"] = newValue.map(JSONValue.string) }
    }

    /// Entries sorted by `displayIndex` ascending, then `order` descending, then `uid` ascending.
    public var entries: [WorldInfoEditableEntry] {
        let entriesObject = raw["entries"]?.objectValue ?? JSONObject()
        let list: [WorldInfoEditableEntry] = entriesObject.entries.compactMap { key, value in
            guard var object = value.objectValue else { return nil }
            if object["uid"] == nil || object["uid"]?.isNull == true, let parsedUID = Int(key) {
                object["uid"] = .number(Double(parsedUID))
            }
            return WorldInfoEditableEntry(raw: object)
        }
        return list.sorted { lhs, rhs in
            if lhs.displayIndex != rhs.displayIndex {
                return lhs.displayIndex < rhs.displayIndex
            }
            if lhs.order != rhs.order {
                return lhs.order > rhs.order
            }
            return lhs.uid < rhs.uid
        }
    }

    public func entry(uid: Int) -> WorldInfoEditableEntry? {
        let entriesObject = raw["entries"]?.objectValue ?? JSONObject()
        if var object = entriesObject[String(uid)]?.objectValue {
            if object["uid"] == nil || object["uid"]?.isNull == true {
                object["uid"] = .number(Double(uid))
            }
            return WorldInfoEditableEntry(raw: object)
        }
        return entries.first { $0.uid == uid }
    }

    @discardableResult
    public mutating func createEntry(_ configure: ((inout WorldInfoEditableEntry) -> Void)? = nil) -> WorldInfoEditableEntry {
        var entriesObject = raw["entries"]?.objectValue ?? JSONObject()
        let nextUID = nextAvailableUID(in: entriesObject)
        let nextDisplayIndex = nextAvailableDisplayIndex(in: entriesObject)
        var entry = WorldInfoEditableEntry(uid: nextUID, displayIndex: nextDisplayIndex)
        configure?(&entry)
        entriesObject[String(entry.uid)] = .object(entry.raw)
        raw["entries"] = .object(entriesObject)
        return entry
    }

    @discardableResult
    public mutating func updateEntry(_ entry: WorldInfoEditableEntry) -> Bool {
        var entriesObject = raw["entries"]?.objectValue ?? JSONObject()
        let key = String(entry.uid)
        guard entriesObject.contains(key) else {
            return false
        }
        var updated = entry
        updated.uid = entry.uid
        entriesObject[key] = .object(updated.raw)
        raw["entries"] = .object(entriesObject)
        return true
    }

    public mutating func upsertEntry(_ entry: WorldInfoEditableEntry) {
        var entriesObject = raw["entries"]?.objectValue ?? JSONObject()
        var updated = entry
        updated.uid = entry.uid
        entriesObject[String(updated.uid)] = .object(updated.raw)
        raw["entries"] = .object(entriesObject)
    }

    @discardableResult
    public mutating func duplicateEntry(uid: Int) -> WorldInfoEditableEntry? {
        var entriesObject = raw["entries"]?.objectValue ?? JSONObject()
        guard let source = entry(uid: uid) else {
            return nil
        }
        let nextUID = nextAvailableUID(in: entriesObject)
        let nextDisplayIndex = nextAvailableDisplayIndex(in: entriesObject)
        var copy = WorldInfoEditableEntry(raw: source.raw)
        copy.uid = nextUID
        copy.displayIndex = nextDisplayIndex
        entriesObject[String(nextUID)] = .object(copy.raw)
        raw["entries"] = .object(entriesObject)
        return copy
    }

    @discardableResult
    public mutating func deleteEntry(uid: Int) -> Bool {
        var entriesObject = raw["entries"]?.objectValue ?? JSONObject()
        let key = String(uid)
        if entriesObject.removeValue(forKey: key) != nil {
            raw["entries"] = .object(entriesObject)
            return true
        }
        if let matchingKey = entriesObject.entries.first(where: { $0.value["uid"]?.intValue == uid })?.key {
            entriesObject.removeValue(forKey: matchingKey)
            raw["entries"] = .object(entriesObject)
            return true
        }
        return false
    }

    public mutating func moveEntries(fromOffsets source: IndexSet, toOffset destination: Int) {
        var list = entries
        let moving = source.sorted().filter { list.indices.contains($0) }.map { list[$0] }
        guard !moving.isEmpty else { return }
        for index in source.sorted(by: >) where list.indices.contains(index) {
            list.remove(at: index)
        }
        let adjustment = source.filter { $0 < destination }.count
        let target = min(max(0, destination - adjustment), list.count)
        list.insert(contentsOf: moving, at: target)
        applyDisplayOrder(list)
    }

    public mutating func reorderEntries(uids: [Int]) {
        let current = entries
        // Hand-edited or imported books can repeat a uid; keep the first instead of trapping.
        let byUID = Dictionary(current.map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        var ordered: [WorldInfoEditableEntry] = []
        var seen = Set<Int>()
        for uid in uids where seen.insert(uid).inserted {
            if let item = byUID[uid] {
                ordered.append(item)
            }
        }
        for item in current where seen.insert(item.uid).inserted {
            ordered.append(item)
        }
        applyDisplayOrder(ordered)
    }

    @discardableResult
    public mutating func backfillComments(maxLength: Int = 100) -> Int {
        var entriesObject = raw["entries"]?.objectValue ?? JSONObject()
        var updatedCount = 0
        for var entry in entries {
            guard entry.comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !entry.key.isEmpty else {
                continue
            }
            let joined = entry.key.joined(separator: ", ")
            entry.comment = String(joined.prefix(maxLength))
            entriesObject[String(entry.uid)] = .object(entry.raw)
            updatedCount += 1
        }
        if updatedCount > 0 {
            raw["entries"] = .object(entriesObject)
        }
        return updatedCount
    }

    public func serialized() -> JSONObject {
        var output = raw
        if output["entries"]?.objectValue == nil {
            output["entries"] = .object(JSONObject())
        }
        return output
    }

    // MARK: Helpers

    private mutating func applyDisplayOrder(_ list: [WorldInfoEditableEntry]) {
        var entriesObject = raw["entries"]?.objectValue ?? JSONObject()
        for (index, var item) in list.enumerated() {
            item.displayIndex = index
            entriesObject[String(item.uid)] = .object(item.raw)
        }
        raw["entries"] = .object(entriesObject)
    }

    private func nextAvailableUID(in entriesObject: JSONObject) -> Int {
        let existingUIDs = entriesObject.entries.compactMap { key, value -> Int? in
            if let uid = value["uid"]?.intValue { return uid }
            if let valueUID = value["uid"], !valueUID.isNull, valueUID.jsNumber.isFinite {
                return valueUID.jsNumber.clampedInt
            }
            return Int(key)
        }
        var nextUID = max(0, (existingUIDs.max() ?? -1) + 1)
        while entriesObject.contains(String(nextUID)) {
            nextUID += 1
        }
        return nextUID
    }

    private func nextAvailableDisplayIndex(in entriesObject: JSONObject) -> Int {
        let existingIndices = entriesObject.entries.compactMap { key, value -> Int? in
            guard let object = value.objectValue else { return nil }
            if let di = object["displayIndex"], !di.isNull, di.jsNumber.isFinite {
                return di.jsNumber.clampedInt
            }
            if let uid = object["uid"]?.intValue { return uid }
            return Int(key)
        }
        return max(0, (existingIndices.max() ?? -1) + 1)
    }

    /// `getFreeWorldName` in `public/scripts/world-info.js`.
    public static func freeWorldName(basedOn base: String? = nil, existing: [String]) -> String {
        let trimmed = (base ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var stem = trimmed.isEmpty ? "New World" : trimmed
        if let range = stem.range(of: #"\s*\(\d+\)$"#, options: .regularExpression) {
            stem.removeSubrange(range)
        }
        let existingSet = Set(existing)
        if !trimmed.isEmpty, !existingSet.contains(trimmed) {
            return trimmed
        }
        for index in 1..<100_000 {
            let candidate = "\(stem) (\(index))"
            if !existingSet.contains(candidate) {
                return candidate
            }
        }
        return "\(stem) (\(UUID().uuidString.prefix(6)))"
    }

    /// `splitKeywordsAndRegexes` in `public/scripts/world-info.js`: splits comma-separated
    /// keywords while keeping commas inside `/pattern/flags` regex literals intact.
    public static func splitKeywords(_ input: String) -> [String] {
        var result: [String] = []
        var buffer = ""
        var insideRegex = false
        var regexClosed = false
        var escaped = false

        func flushToken(_ rawToken: String) {
            let token = jsTrim(rawToken)
            guard !token.isEmpty else { return }
            if token.hasPrefix("/"), WorldInfoScanner.keyRegex(token) == nil {
                for piece in token.split(separator: ",", omittingEmptySubsequences: false) {
                    let trimmed = jsTrim(String(piece))
                    if !trimmed.isEmpty {
                        result.append(trimmed)
                    }
                }
            } else {
                result.append(token)
            }
        }

        for char in input {
            if escaped {
                buffer.append(char)
                escaped = false
                continue
            }
            if char == "\\" {
                buffer.append(char)
                escaped = true
                continue
            }
            if char == "/" {
                let trimmedSoFar = jsTrim(buffer)
                if !insideRegex, trimmedSoFar.isEmpty {
                    insideRegex = true
                } else if insideRegex, !regexClosed {
                    regexClosed = true
                }
                buffer.append(char)
                continue
            }
            if char == ",", !(insideRegex && !regexClosed) {
                flushToken(buffer)
                buffer = ""
                insideRegex = false
                regexClosed = false
                continue
            }
            buffer.append(char)
        }
        flushToken(buffer)
        return result
    }

    /// Converts an embedded V2/V3 `character_book` into a standalone World Info book.
    public static func fromCharacterBook(_ book: JSONObject) -> WorldInfoBook {
        var result: JSONObject = ["entries": .object(JSONObject()), "originalData": .object(book)]
        if let name = book["name"]?.stringValue, !name.isEmpty {
            result["name"] = .string(name)
        }
        var entriesObject = JSONObject()
        for (index, item) in (book["entries"]?.arrayValue ?? []).enumerated() {
            guard let source = item.objectValue else { continue }
            let uid = source["id"]?.intValue ?? index
            let extensions = source["extensions"]?.objectValue ?? JSONObject()
            let comment = source["comment"]?.stringValue ?? ""
            let isBefore = source["position"]?.stringValue == "before_char"
            let position = extensions["position"] ?? .number(isBefore ? 0 : 1)

            var entry: JSONObject = ["uid": .number(Double(uid))]
            for (k, v) in defaultEntryJSON.entries {
                entry[k] = v
            }
            entry["key"] = source["keys"] ?? .array([])
            entry["keysecondary"] = source["secondary_keys"] ?? .array([])
            entry["comment"] = .string(comment)
            entry["content"] = source["content"] ?? .string("")
            entry["constant"] = source["constant"].coalesce(.bool(false))
            entry["selective"] = source["selective"].coalesce(.bool(false))
            entry["order"] = source["insertion_order"].coalesce(100)
            entry["position"] = position
            entry["excludeRecursion"] = extensions["exclude_recursion"].coalesce(false)
            entry["preventRecursion"] = extensions["prevent_recursion"].coalesce(false)
            entry["delayUntilRecursion"] = extensions["delay_until_recursion"].coalesce(false)
            entry["disable"] = .bool(!(source["enabled"]?.isTruthy ?? true))
            entry["addMemo"] = .bool(!comment.isEmpty)
            entry["displayIndex"] = extensions["display_index"] ?? .number(Double(index))
            entry["probability"] = extensions["probability"] ?? .number(100)
            entry["useProbability"] = extensions["useProbability"] ?? .bool(true)
            entry["depth"] = extensions["depth"] ?? .number(4)
            entry["selectiveLogic"] = extensions["selectiveLogic"] ?? .number(0)
            entry["outletName"] = extensions["outlet_name"] ?? .string("")
            entry["group"] = extensions["group"] ?? .string("")
            entry["groupOverride"] = extensions["group_override"] ?? .bool(false)
            entry["groupWeight"] = extensions["group_weight"] ?? .number(100)
            entry["scanDepth"] = extensions["scan_depth"] ?? .null
            entry["caseSensitive"] = extensions["case_sensitive"] ?? .null
            entry["matchWholeWords"] = extensions["match_whole_words"] ?? .null
            entry["useGroupScoring"] = extensions["use_group_scoring"] ?? .null
            entry["automationId"] = extensions["automation_id"] ?? .string("")
            entry["role"] = extensions["role"] ?? .null
            entry["vectorized"] = extensions["vectorized"] ?? .bool(false)
            entry["sticky"] = extensions["sticky"] ?? .number(0)
            entry["cooldown"] = extensions["cooldown"] ?? .number(0)
            entry["delay"] = extensions["delay"] ?? .number(0)
            entry["matchPersonaDescription"] = extensions["match_persona_description"] ?? .bool(false)
            entry["matchCharacterDescription"] = extensions["match_character_description"] ?? .bool(false)
            entry["matchCharacterPersonality"] = extensions["match_character_personality"] ?? .bool(false)
            entry["matchCharacterDepthPrompt"] = extensions["match_character_depth_prompt"] ?? .bool(false)
            entry["matchScenario"] = extensions["match_scenario"] ?? .bool(false)
            entry["matchCreatorNotes"] = extensions["match_creator_notes"] ?? .bool(false)
            entry["triggers"] = extensions["triggers"] ?? .array([])
            entry["ignoreBudget"] = extensions["ignore_budget"] ?? .bool(false)
            entry["extensions"] = .object(extensions)
            if let filter = source["character_filter"]?.objectValue {
                entry["characterFilter"] = .object(filter)
            }
            entriesObject[String(uid)] = .object(entry)
        }
        result["entries"] = .object(entriesObject)
        return WorldInfoBook(raw: result)
    }

    /// Imports a World Info JSON or NovelAI PNG (`naidata`) payload.
    public static func importData(_ data: Data) throws -> WorldInfoBook {
        let jsonData: Data
        if data.starts(with: PNGChunks.signature) {
            let chunks = try PNGChunks.extract(data).filter { $0.name == "tEXt" }
            let decoded = try chunks.map { try PNGText.decode($0.data) }
            if let nai = decoded.first(where: { $0.keyword.lowercased() == "naidata" }) {
                jsonData = LenientBase64.decode(nai.text)
            } else {
                let cardJSON = try CharacterCardPNG.read(data)
                jsonData = Data(cardJSON.utf8)
            }
        } else {
            jsonData = data
        }

        guard case .object(let object) = try JSON.parse(jsonData) else {
            throw DataStoreError.invalidFile("World Info")
        }
        if object["entries"]?.objectValue != nil {
            return WorldInfoBook(raw: object)
        }
        if let embedded = object.value(atPath: "data.character_book")?.objectValue {
            return fromCharacterBook(embedded)
        }
        if let array = object["entries"]?.arrayValue {
            if object["lorebookVersion"] != nil {
                var entriesObject = JSONObject()
                for (index, item) in array.enumerated() {
                    guard let source = item.objectValue else { continue }
                    var entry: JSONObject = ["uid": .number(Double(index))]
                    for (k, v) in defaultEntryJSON.entries {
                        entry[k] = v
                    }
                    let displayName = source["displayName"]?.stringValue ?? ""
                    entry["key"] = source["keys"] ?? .array([])
                    entry["comment"] = .string(displayName)
                    entry["content"] = source["text"] ?? .string("")
                    entry["selective"] = .bool(false)
                    entry["order"] = source["contextConfig"]?["budgetPriority"] ?? .number(0)
                    entry["disable"] = .bool(!(source["enabled"]?.isTruthy ?? true))
                    entry["addMemo"] = .bool(!displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    entry["displayIndex"] = .number(Double(index))
                    entry["role"] = .number(0)
                    entriesObject[String(index)] = .object(entry)
                }
                return WorldInfoBook(raw: ["entries": .object(entriesObject)])
            }
            return fromCharacterBook(object)
        }
        throw DataStoreError.invalidFile("World Info")
    }
}

/// Mutates `settings["world_info_settings"]` (and `world_info` inside it),
/// matching SillyTavern's World Info settings storage.
public struct WorldInfoSettingsEditor: Sendable {
    public var settings: JSONObject

    public init(settings: JSONObject = JSONObject()) {
        self.settings = settings
    }

    public var worldInfoSettings: WorldInfoSettings {
        WorldInfoSettings(settings: settings)
    }

    public var globalSelect: [String] {
        worldInfoSettings.globalSelect
    }

    public mutating func setGlobalSelect(_ books: [String]) {
        Self.setGlobalSelect(books, in: &settings)
    }

    public mutating func setGlobalBook(_ name: String, active: Bool) {
        Self.setGlobalBook(name, active: active, in: &settings)
    }

    public mutating func toggleGlobalBook(_ name: String) {
        Self.toggleGlobalBook(name, in: &settings)
    }

    public func extraBooks(forCharacterFile fileName: String) -> [String] {
        Self.extraBooks(forCharacterFile: fileName, in: settings)
    }

    public mutating func setExtraBooks(_ books: [String], forCharacterFile fileName: String) {
        Self.setExtraBooks(books, forCharacterFile: fileName, in: &settings)
    }

    public mutating func toggleExtraBook(_ book: String, forCharacterFile fileName: String) {
        Self.toggleExtraBook(book, forCharacterFile: fileName, in: &settings)
    }

    public mutating func applyScanSettings(_ wi: WorldInfoSettings) {
        Self.applyScanSettings(wi, to: &settings)
    }

    public mutating func apply(_ wi: WorldInfoSettings) {
        Self.apply(wi, to: &settings)
    }

    public mutating func removeBookReferences(named name: String) {
        Self.removeBookReferences(named: name, in: &settings)
    }

    public mutating func renameBookReferences(from oldName: String, to newName: String) {
        Self.renameBookReferences(from: oldName, to: newName, in: &settings)
    }

    // MARK: Static JSON mutators

    public static func setGlobalSelect(_ books: [String], in settings: inout JSONObject) {
        let normalized = uniqueNonEmpty(books)
        mutateWorldInfoSubobject(in: &settings) { worldInfo in
            worldInfo["globalSelect"] = .array(normalized.map(JSONValue.string))
        }
    }

    public static func setGlobalBook(_ name: String, active: Bool, in settings: inout JSONObject) {
        guard !name.isEmpty else { return }
        var current = WorldInfoSettings(settings: settings).globalSelect
        if active {
            if !current.contains(name) {
                current.append(name)
            }
        } else {
            current.removeAll { $0 == name }
        }
        setGlobalSelect(current, in: &settings)
    }

    public static func toggleGlobalBook(_ name: String, in settings: inout JSONObject) {
        let current = WorldInfoSettings(settings: settings).globalSelect
        setGlobalBook(name, active: !current.contains(name), in: &settings)
    }

    public static func extraBooks(forCharacterFile fileName: String, in settings: JSONObject) -> [String] {
        guard !fileName.isEmpty else { return [] }
        return WorldInfoSettings(settings: settings).characterLore[fileName] ?? []
    }

    public static func setExtraBooks(_ books: [String], forCharacterFile fileName: String, in settings: inout JSONObject) {
        guard !fileName.isEmpty else { return }
        let normalized = uniqueNonEmpty(books)
        mutateWorldInfoSubobject(in: &settings) { worldInfo in
            var charLore = worldInfo["charLore"]?.arrayValue ?? []
            if let index = charLore.firstIndex(where: { $0["name"]?.stringValue == fileName }) {
                if normalized.isEmpty {
                    charLore.remove(at: index)
                } else {
                    var item = charLore[index].objectValue ?? JSONObject()
                    item["name"] = .string(fileName)
                    item["extraBooks"] = .array(normalized.map(JSONValue.string))
                    charLore[index] = .object(item)
                }
            } else if !normalized.isEmpty {
                charLore.append(.object([
                    "name": .string(fileName),
                    "extraBooks": .array(normalized.map(JSONValue.string)),
                ]))
            }
            worldInfo["charLore"] = .array(charLore)
        }
    }

    public static func toggleExtraBook(_ book: String, forCharacterFile fileName: String, in settings: inout JSONObject) {
        guard !book.isEmpty, !fileName.isEmpty else { return }
        var current = extraBooks(forCharacterFile: fileName, in: settings)
        if let index = current.firstIndex(of: book) {
            current.remove(at: index)
        } else {
            current.append(book)
        }
        setExtraBooks(current, forCharacterFile: fileName, in: &settings)
    }

    public static func applyScanSettings(_ wi: WorldInfoSettings, to settings: inout JSONObject) {
        var section = settings["world_info_settings"]?.objectValue ?? JSONObject()
        section["world_info_depth"] = .number(Double(wi.depth))
        section["world_info_budget"] = .number(wi.budget)
        section["world_info_budget_cap"] = .number(Double(wi.budgetCap))
        section["world_info_min_activations"] = .number(Double(wi.minActivations))
        section["world_info_min_activations_depth_max"] = .number(Double(wi.minActivationsDepthMax))
        section["world_info_max_recursion_steps"] = .number(Double(wi.maxRecursionSteps))
        section["world_info_include_names"] = .bool(wi.includeNames)
        section["world_info_recursive"] = .bool(wi.recursive)
        section["world_info_case_sensitive"] = .bool(wi.caseSensitive)
        section["world_info_match_whole_words"] = .bool(wi.matchWholeWords)
        section["world_info_use_group_scoring"] = .bool(wi.useGroupScoring)
        section["world_info_character_strategy"] = .number(Double(wi.characterStrategy))
        settings["world_info_settings"] = .object(section)
    }

    public static func apply(_ wi: WorldInfoSettings, to settings: inout JSONObject) {
        applyScanSettings(wi, to: &settings)
        setGlobalSelect(wi.globalSelect, in: &settings)
        for (fileName, books) in wi.characterLore {
            setExtraBooks(books, forCharacterFile: fileName, in: &settings)
        }
        // Remove charLore entries omitted from wi.characterLore.
        mutateWorldInfoSubobject(in: &settings) { worldInfo in
            guard let existing = worldInfo["charLore"]?.arrayValue else { return }
            let kept = existing.filter { item in
                guard let name = item["name"]?.stringValue else { return false }
                return !(wi.characterLore[name] ?? []).isEmpty
            }
            worldInfo["charLore"] = .array(kept)
        }
    }

    public static func removeBookReferences(named name: String, in settings: inout JSONObject) {
        guard !name.isEmpty else { return }
        mutateWorldInfoSubobject(in: &settings) { worldInfo in
            if let global = worldInfo["globalSelect"]?.arrayValue {
                let filtered = global.filter { $0.stringValue != name }
                worldInfo["globalSelect"] = .array(filtered)
            }
            if let charLore = worldInfo["charLore"]?.arrayValue {
                var updated: [JSONValue] = []
                for entryValue in charLore {
                    guard var item = entryValue.objectValue else { continue }
                    let books = (item["extraBooks"]?.arrayValue?.map(\.jsString) ?? []).filter { $0 != name }
                    if !books.isEmpty {
                        item["extraBooks"] = .array(books.map(JSONValue.string))
                        updated.append(.object(item))
                    }
                }
                worldInfo["charLore"] = .array(updated)
            }
        }
    }

    public static func renameBookReferences(from oldName: String, to newName: String, in settings: inout JSONObject) {
        guard !oldName.isEmpty, !newName.isEmpty, oldName != newName else { return }
        mutateWorldInfoSubobject(in: &settings) { worldInfo in
            if let global = worldInfo["globalSelect"]?.arrayValue {
                let mapped = uniqueNonEmpty(global.map { $0.stringValue == oldName ? newName : $0.jsString })
                worldInfo["globalSelect"] = .array(mapped.map(JSONValue.string))
            }
            if let charLore = worldInfo["charLore"]?.arrayValue {
                var updated: [JSONValue] = []
                for entryValue in charLore {
                    guard var item = entryValue.objectValue else { continue }
                    let books = uniqueNonEmpty((item["extraBooks"]?.arrayValue?.map(\.jsString) ?? []).map { $0 == oldName ? newName : $0 })
                    if !books.isEmpty {
                        item["extraBooks"] = .array(books.map(JSONValue.string))
                        updated.append(.object(item))
                    }
                }
                worldInfo["charLore"] = .array(updated)
            }
        }
    }

    private static func mutateWorldInfoSubobject(in settings: inout JSONObject, change: (inout JSONObject) -> Void) {
        var section = settings["world_info_settings"]?.objectValue ?? JSONObject()
        var worldInfo = section["world_info"]?.objectValue ?? JSONObject()
        change(&worldInfo)
        section["world_info"] = .object(worldInfo)
        settings["world_info_settings"] = .object(section)
    }

    private static func uniqueNonEmpty(_ items: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for item in items where !item.isEmpty && seen.insert(item).inserted {
            result.append(item)
        }
        return result
    }
}
