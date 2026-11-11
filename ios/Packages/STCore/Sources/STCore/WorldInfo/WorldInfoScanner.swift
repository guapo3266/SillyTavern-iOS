import Foundation

/// Chat-independent text entries can opt into scanning (`WIGlobalScanData`).
public struct WorldInfoGlobalScanData: Sendable, Equatable {
    /// Generation type: normal, continue, impersonate, swipe, regenerate, quiet.
    public var trigger = "normal"
    public var personaDescription = ""
    public var characterDescription = ""
    public var characterPersonality = ""
    public var characterDepthPrompt = ""
    public var scenario = ""
    public var creatorNotes = ""

    public init() {}
}

/// The result of a scan (`checkWorldInfo`).
public struct WorldInfoResult {
    public var before = ""
    public var after = ""
    /// Example-message entries, in order: (0 before, 1 after, content).
    public var exampleEntries: [(position: Int, content: String)] = []
    /// At-depth entries grouped by depth and role. `depth` is the entry's stored depth.
    public var depthEntries: [(depth: Int?, role: Int, entries: [String])] = []
    public var authorsNoteTop: [String] = []
    public var authorsNoteBottom: [String] = []
    public var outlets: [String: [String]] = [:]
    public var activatedEntries: [WorldInfoEntry] = []
}

/// Everything a scan reads from the rest of the app.
public struct WorldInfoScanContext {
    /// Messages to scan, most recent first ("Name: text" when names are included).
    public var messages: [String]
    public var maxContext: Int
    public var isDryRun = false
    public var globalScanData = WorldInfoGlobalScanData()
    public var settings: WorldInfoSettings
    /// Sorted entries, as produced by `WorldInfoLibrary.sortedEntries`.
    public var entries: [WorldInfoEntry]
    /// Prompts injected by extensions that allow scanning (Author's Note, summaries...).
    public var injectedPrompts: [String] = []
    /// File name (avatar without extension) of the active character, for character filters.
    public var characterFileName: String?
    /// Tag ids of the active character, for tag filters.
    public var characterTagIDs: [String] = []
    /// `chat_metadata.timedWorldInfo`, updated by the scan.
    public var timedEffects: JSONObject
    public var countTokens: (String) -> Int
    /// `substituteParams` for keys and entry content.
    public var evaluateMacros: (String) -> String
    /// Regex scripts for the World Info placement.
    public var applyRegex: (_ text: String, _ depth: Int?) -> String
    public var random: () -> Double = { Double.random(in: 0..<1) }

    public init(
        messages: [String],
        maxContext: Int,
        settings: WorldInfoSettings,
        entries: [WorldInfoEntry],
        timedEffects: JSONObject,
        countTokens: @escaping (String) -> Int,
        evaluateMacros: @escaping (String) -> String,
        applyRegex: @escaping (String, Int?) -> String
    ) {
        self.messages = messages
        self.maxContext = maxContext
        self.settings = settings
        self.entries = entries
        self.timedEffects = timedEffects
        self.countTokens = countTokens
        self.evaluateMacros = evaluateMacros
        self.applyRegex = applyRegex
    }
}

/// Port of `checkWorldInfo` and its helpers in `public/scripts/world-info.js`.
public enum WorldInfoScanner {
    static let maxScanDepth = 1000

    private enum ScanState: Int {
        case none = 0
        case initial = 1
        case recursion = 2
        case minActivations = 3
    }

    // MARK: Buffer

    private final class Buffer {
        private var depthBuffer: [String] = []
        private var recurseBuffer: [String] = []
        private var injectBuffer: [String] = []
        private var skew = 0
        private let settings: WorldInfoSettings
        private let global: WorldInfoGlobalScanData

        init(messages: [String], settings: WorldInfoSettings, global: WorldInfoGlobalScanData) {
            self.settings = settings
            self.global = global
            for (index, message) in messages.prefix(WorldInfoScanner.maxScanDepth).enumerated() {
                depthBuffer.append(message.isEmpty ? "" : jsTrim(message))
                _ = index
            }
        }

        var depth: Int { settings.depth + skew }
        func advance() { skew += 1 }
        func addRecurse(_ text: String) { recurseBuffer.append(text) }
        func addInject(_ text: String) { injectBuffer.append(text) }
        var hasRecurse: Bool { !recurseBuffer.isEmpty }

        func text(for entry: WorldInfoEntry, state: ScanState) -> String {
            var depth = entry.scanDepth ?? self.depth
            if depth <= 0 {
                return ""
            }
            depth = min(depth, WorldInfoScanner.maxScanDepth)
            let matcher = "\u{01}"
            let joiner = "\n" + matcher
            var result = matcher + depthBuffer.prefix(depth).joined(separator: joiner)
            let extras: [(Bool, String)] = [
                (entry.matchPersonaDescription, global.personaDescription),
                (entry.matchCharacterDescription, global.characterDescription),
                (entry.matchCharacterPersonality, global.characterPersonality),
                (entry.matchCharacterDepthPrompt, global.characterDepthPrompt),
                (entry.matchScenario, global.scenario),
                (entry.matchCreatorNotes, global.creatorNotes),
            ]
            for (enabled, text) in extras where enabled && !text.isEmpty {
                result += joiner + text
            }
            if !injectBuffer.isEmpty {
                result += joiner + injectBuffer.joined(separator: joiner)
            }
            if !recurseBuffer.isEmpty, state != .minActivations {
                result += joiner + recurseBuffer.joined(separator: joiner)
            }
            return result
        }

        func matches(_ haystack: String, _ needle: String, entry: WorldInfoEntry) -> Bool {
            if let regex = WorldInfoScanner.keyRegex(needle) {
                return regex.test(haystack)
            }
            let caseSensitive = entry.caseSensitive ?? settings.caseSensitive
            let text = caseSensitive ? haystack : haystack.lowercased()
            let key = caseSensitive ? needle : needle.lowercased()
            let wholeWords = entry.matchWholeWords ?? settings.matchWholeWords
            guard wholeWords else {
                return text.contains(key)
            }
            let words = RegexHelper.split(key, separatorPattern: #"\s+"#)
            if words.count > 1 {
                return text.contains(key)
            }
            guard let regex = JSRegex(pattern: "(?:^|\\W)(\(JSRegex.escape(key)))(?:$|\\W)") else {
                return false
            }
            return regex.test(text)
        }

        func score(_ entry: WorldInfoEntry, state: ScanState) -> Int {
            let text = text(for: entry, state: state)
            let primary = entry.primaryKeys ?? []
            let secondary = entry.secondaryKeys ?? []
            guard !primary.isEmpty else {
                return 0
            }
            let primaryScore = primary.filter { matches(text, $0, entry: entry) }.count
            let secondaryScore = secondary.filter { matches(text, $0, entry: entry) }.count
            if !secondary.isEmpty {
                switch entry.selectiveLogic {
                case WorldInfoLogic.andAny.rawValue:
                    return primaryScore + secondaryScore
                case WorldInfoLogic.andAll.rawValue:
                    return secondaryScore == secondary.count ? primaryScore + secondaryScore : primaryScore
                default:
                    break
                }
            }
            return primaryScore
        }
    }

    /// `parseRegexFromString`: keys written as `/pattern/flags`.
    static func keyRegex(_ input: String) -> JSRegex? {
        guard let parts = RegexHelper.firstMatch(#"^/([\s\S]+?)/([gimsuy]*)$"#, in: input),
              var pattern = parts[1] else {
            return nil
        }
        // An unescaped slash inside means it is not a single /…/ literal.
        if RegexHelper.firstMatch(#"(^|[^\\])/"#, in: pattern) != nil {
            return nil
        }
        if let range = pattern.range(of: "\\/") {
            pattern.replaceSubrange(range, with: "/")
        }
        return JSRegex(pattern: pattern, flags: parts[2] ?? "")
    }

    // MARK: Timed effects

    private final class TimedEffects {
        var metadata: JSONObject
        private let chatLength: Int
        private let entries: [WorldInfoEntry]
        private let isDryRun: Bool
        private var active: [String: [WorldInfoEntry]] = ["sticky": [], "cooldown": [], "delay": []]

        init(metadata: JSONObject, chatLength: Int, entries: [WorldInfoEntry], isDryRun: Bool) {
            self.chatLength = chatLength
            self.entries = entries
            self.isDryRun = isDryRun
            var metadata = metadata
            for type in ["sticky", "cooldown"] {
                var effects = metadata[type]?.objectValue ?? JSONObject()
                for (key, value) in effects.entries where value.objectValue == nil {
                    effects[key] = nil
                }
                metadata[type] = .object(effects)
            }
            self.metadata = metadata
        }

        private func effect(_ type: String, _ entry: WorldInfoEntry, protected: Bool) -> JSONValue {
            let length = entry.raw[type].jsNumber
            return [
                "hash": .number(Double(entry.hash)),
                "start": .number(Double(chatLength)),
                "end": .number(Double(chatLength) + length),
                "protected": .bool(protected),
            ]
        }

        private func setEffect(_ type: String, key: String, _ value: JSONValue?) {
            var effects = metadata[type]?.objectValue ?? JSONObject()
            effects[key] = value
            metadata[type] = .object(effects)
        }

        func check() {
            if !isDryRun {
                checkType("sticky") { entry in
                    // A sticky entry that ends starts its cooldown right away.
                    guard entry.hasTimedEffect("cooldown") else { return }
                    self.setEffect("cooldown", key: entry.key, self.effect("cooldown", entry, protected: true))
                    self.active["cooldown", default: []].append(entry)
                }
                checkType("cooldown") { _ in }
            }
            for entry in entries where entry.hasTimedEffect("delay") && Double(chatLength) < entry.delay {
                active["delay", default: []].append(entry)
            }
        }

        private func checkType(_ type: String, onEnded: (WorldInfoEntry) -> Void) {
            let effects = metadata[type]?.objectValue ?? JSONObject()
            for (key, value) in effects.entries {
                let entry = entries.first { String($0.hash) == value["hash"].jsString }
                if Double(chatLength) <= value["start"].jsNumber, !value["protected"].isTruthy {
                    setEffect(type, key: key, nil)
                    continue
                }
                guard let entry else {
                    if Double(chatLength) >= value["end"].jsNumber {
                        setEffect(type, key: key, nil)
                    }
                    continue
                }
                if !entry.hasTimedEffect(type) {
                    setEffect(type, key: key, nil)
                    continue
                }
                if Double(chatLength) >= value["end"].jsNumber {
                    setEffect(type, key: key, nil)
                    onEnded(entry)
                    continue
                }
                active[type, default: []].append(entry)
            }
        }

        func isActive(_ type: String, _ entry: WorldInfoEntry) -> Bool {
            active[type]?.contains { $0.hash == entry.hash } ?? false
        }

        func setEffects(for activated: [WorldInfoEntry]) {
            guard !isDryRun else { return }
            for entry in activated {
                for type in ["sticky", "cooldown"] where entry.hasTimedEffect(type) {
                    if metadata[type]?[entry.key] == nil || metadata[type]?[entry.key]?.isTruthy == false {
                        setEffect(type, key: entry.key, effect(type, entry, protected: false))
                    }
                }
            }
        }
    }

    // MARK: Scan

    public static func scan(_ context: WorldInfoScanContext) -> (result: WorldInfoResult, timedEffects: JSONObject) {
        let settings = context.settings
        let buffer = Buffer(messages: context.messages, settings: settings, global: context.globalScanData)
        for prompt in context.injectedPrompts where !prompt.isEmpty {
            buffer.addInject(prompt)
        }

        var budget = (settings.budget * Double(context.maxContext) / 100).rounded().clampedInt ?? 0
        if budget == 0 { budget = 1 }
        if settings.budgetCap > 0, budget > settings.budgetCap {
            budget = settings.budgetCap
        }

        let sortedEntries = context.entries
        let timed = TimedEffects(metadata: context.timedEffects, chatLength: context.messages.count, entries: sortedEntries, isDryRun: context.isDryRun)
        timed.check()

        guard !sortedEntries.isEmpty else {
            return (WorldInfoResult(), timed.metadata)
        }

        var state = ScanState.initial
        var budgetOverflowed = false
        var count = 0
        var activated: [(key: String, entry: WorldInfoEntry)] = []
        var activatedKeys = Set<String>()
        var failedProbability = Set<ObjectIdentifier>()
        var activatedText = ""

        var delayLevels = Array(Set(sortedEntries.compactMap(\.recursionDelayLevel))).sorted()
        var currentDelayLevel = delayLevels.isEmpty ? 0 : delayLevels.removeFirst()

        let indexOf = Dictionary(uniqueKeysWithValues: sortedEntries.enumerated().map { (ObjectIdentifier($0.element), $0.offset) })

        while state != .none {
            if settings.maxRecursionSteps > 0, settings.maxRecursionSteps <= count {
                break
            }
            count += 1
            var nextState = ScanState.none
            var activatedNow: [WorldInfoEntry] = []
            var activatedNowIDs = Set<ObjectIdentifier>()
            func activate(_ entry: WorldInfoEntry) {
                if activatedNowIDs.insert(ObjectIdentifier(entry)).inserted {
                    activatedNow.append(entry)
                }
            }

            for entry in sortedEntries {
                if failedProbability.contains(ObjectIdentifier(entry)) || activatedKeys.contains(entry.key) {
                    continue
                }
                if entry.isDisabled {
                    continue
                }
                if !entry.triggers.isEmpty, !entry.triggers.contains(context.globalScanData.trigger) {
                    continue
                }
                if let filter = entry.characterFilter {
                    if !filter.names.isEmpty {
                        let included = filter.names.contains(context.characterFileName ?? "\u{0}")
                        if filter.isExclude ? included : !included {
                            continue
                        }
                    }
                    if !filter.tags.isEmpty, context.characterFileName != nil {
                        let includesTag = context.characterTagIDs.contains { filter.tags.contains($0) }
                        if filter.isExclude ? includesTag : !includesTag {
                            continue
                        }
                    }
                }

                let isSticky = timed.isActive("sticky", entry)
                let isCooldown = timed.isActive("cooldown", entry)
                if timed.isActive("delay", entry) {
                    continue
                }
                if isCooldown, !isSticky {
                    continue
                }
                if let level = entry.recursionDelayLevel, !isSticky {
                    if state != .recursion || level > currentDelayLevel {
                        continue
                    }
                }
                if state == .recursion, settings.recursive, entry.excludeRecursion, !isSticky {
                    continue
                }
                if entry.decorators.contains("@@activate") {
                    activate(entry)
                    continue
                }
                if entry.decorators.contains("@@dont_activate") {
                    continue
                }
                if entry.isConstant || isSticky {
                    activate(entry)
                    continue
                }
                guard let keys = entry.primaryKeys, !keys.isEmpty else {
                    continue
                }

                let text = buffer.text(for: entry, state: state)
                let primaryMatch = keys.contains { key in
                    let substituted = context.evaluateMacros(key)
                    return !substituted.isEmpty && buffer.matches(text, jsTrim(substituted), entry: entry)
                }
                guard primaryMatch else {
                    continue
                }

                let secondary = entry.secondaryKeys ?? []
                guard entry.isSelective, !secondary.isEmpty else {
                    activate(entry)
                    continue
                }

                let logic = entry.selectiveLogic
                var hasAny = false
                var hasAll = true
                var matched = false
                for key in secondary {
                    let substituted = context.evaluateMacros(key)
                    let hit = !substituted.isEmpty && buffer.matches(text, jsTrim(substituted), entry: entry)
                    if hit { hasAny = true } else { hasAll = false }
                    if logic == WorldInfoLogic.andAny.rawValue, hit { matched = true; break }
                    if logic == WorldInfoLogic.notAll.rawValue, !hit { matched = true; break }
                }
                if !matched {
                    if logic == WorldInfoLogic.notAny.rawValue, !hasAny { matched = true }
                    if logic == WorldInfoLogic.andAll.rawValue, hasAll { matched = true }
                }
                if matched {
                    activate(entry)
                }
            }

            // Sticky entries first, then scan order.
            var newEntries = activatedNow
            if newEntries.count > 1 {
                newEntries = newEntries.enumerated().sorted { lhs, rhs in
                    let lhsSticky = timed.isActive("sticky", lhs.element) ? 1 : 0
                    let rhsSticky = timed.isActive("sticky", rhs.element) ? 1 : 0
                    if lhsSticky != rhsSticky {
                        return lhsSticky > rhsSticky
                    }
                    let lhsIndex = indexOf[ObjectIdentifier(lhs.element)] ?? -1
                    let rhsIndex = indexOf[ObjectIdentifier(rhs.element)] ?? -1
                    if lhsIndex != rhsIndex {
                        return lhsIndex < rhsIndex
                    }
                    return lhs.offset < rhs.offset
                }.map(\.element)
            }

            var newContent = ""
            let activatedTextTokens = context.countTokens(activatedText)
            filterByInclusionGroups(&newEntries, activated: activated.map(\.entry), buffer: buffer, state: state, timed: timed, settings: settings, random: context.random)

            var ignoresBudget = newEntries.filter(\.ignoreBudget).count
            for entry in newEntries {
                ignoresBudget -= entry.ignoreBudget ? 1 : 0
                if budgetOverflowed, !entry.ignoreBudget {
                    if ignoresBudget > 0 {
                        continue
                    }
                    break
                }

                let needsRoll = entry.useProbability && entry.probability != .number(100)
                if needsRoll, !timed.isActive("sticky", entry) {
                    let roll = context.random() * 100
                    if !(roll <= (entry.probability?.jsNumber ?? .nan)) {
                        failedProbability.insert(ObjectIdentifier(entry))
                        continue
                    }
                }

                entry.content = context.evaluateMacros(entry.content)
                newContent += "\(entry.content)\n"

                if !entry.ignoreBudget, activatedTextTokens + context.countTokens(newContent) >= budget {
                    budgetOverflowed = true
                    continue
                }
                if activatedKeys.insert(entry.key).inserted {
                    activated.append((entry.key, entry))
                } else if let index = activated.firstIndex(where: { $0.key == entry.key }) {
                    activated[index].entry = entry
                }
            }

            let successful = newEntries.filter { !failedProbability.contains(ObjectIdentifier($0)) }
            let forRecursion = successful.filter { !$0.preventRecursion }

            if settings.recursive, !budgetOverflowed, !forRecursion.isEmpty {
                nextState = .recursion
            }
            if settings.recursive, !budgetOverflowed, state == .minActivations, buffer.hasRecurse {
                nextState = .recursion
            }
            let minActivationsUnmet = settings.minActivations > 0 && activated.count < settings.minActivations
            if nextState == .none, !budgetOverflowed, minActivationsUnmet {
                let overMax = (settings.minActivationsDepthMax > 0 && buffer.depth > settings.minActivationsDepthMax)
                    || buffer.depth > context.messages.count
                if !overMax {
                    nextState = .minActivations
                    buffer.advance()
                }
            }
            if nextState == .none, !delayLevels.isEmpty {
                nextState = .recursion
                currentDelayLevel = delayLevels.removeFirst()
            }

            state = nextState
            if state != .none {
                let text = forRecursion.map(\.content).joined(separator: "\n")
                if !text.isEmpty {
                    buffer.addRecurse(text)
                    activatedText = text + "\n" + activatedText
                }
            }
        }

        // Build the prompt pieces, lowest order first.
        var result = WorldInfoResult()
        var before: [String] = []
        var after: [String] = []
        let ordered = activated.map(\.entry).enumerated().sorted { lhs, rhs in
            lhs.element.order != rhs.element.order ? lhs.element.order > rhs.element.order : lhs.offset < rhs.offset
        }.map(\.element)

        for entry in ordered {
            let regexDepth = entry.position == WorldInfoPosition.atDepth.rawValue ? entry.depth : nil
            let content = context.applyRegex(entry.content, regexDepth)
            guard !content.isEmpty else {
                continue
            }
            switch entry.position {
            case WorldInfoPosition.before.rawValue?:
                before.insert(content, at: 0)
            case WorldInfoPosition.after.rawValue?:
                after.insert(content, at: 0)
            case WorldInfoPosition.examplesTop.rawValue?:
                result.exampleEntries.insert((0, content), at: 0)
            case WorldInfoPosition.examplesBottom.rawValue?:
                result.exampleEntries.insert((1, content), at: 0)
            case WorldInfoPosition.authorsNoteTop.rawValue?:
                result.authorsNoteTop.insert(content, at: 0)
            case WorldInfoPosition.authorsNoteBottom.rawValue?:
                result.authorsNoteBottom.insert(content, at: 0)
            case WorldInfoPosition.atDepth.rawValue?:
                if let index = result.depthEntries.firstIndex(where: { $0.depth == entry.depth && $0.role == entry.role }) {
                    result.depthEntries[index].entries.insert(content, at: 0)
                } else {
                    result.depthEntries.append((entry.storedDepth, entry.role, [content]))
                }
            case WorldInfoPosition.outlet.rawValue?:
                let name = entry.outletName
                guard !name.isEmpty else { break }
                result.outlets[name, default: []].append(content)
            default:
                break
            }
        }
        result.before = before.joined(separator: "\n")
        result.after = after.joined(separator: "\n")
        result.activatedEntries = activated.map(\.entry)

        timed.setEffects(for: result.activatedEntries)
        return (result, timed.metadata)
    }

    // MARK: Inclusion groups

    private static func filterByInclusionGroups(
        _ newEntries: inout [WorldInfoEntry],
        activated: [WorldInfoEntry],
        buffer: Buffer,
        state: ScanState,
        timed: TimedEffects,
        settings: WorldInfoSettings,
        random: () -> Double
    ) {
        var groupOrder: [String] = []
        var groups: [String: [WorldInfoEntry]] = [:]
        for entry in newEntries where !entry.group.isEmpty {
            for name in RegexHelper.split(entry.group, separatorPattern: #",\s*"#) where !name.isEmpty {
                if groups[name] == nil {
                    groupOrder.append(name)
                }
                groups[name, default: []].append(entry)
            }
        }
        guard !groups.isEmpty else {
            return
        }

        // `newEntries.splice(newEntries.indexOf(entry), 1)`: removing an entry that is
        // already gone removes the last one, as in SillyTavern.
        func remove(_ entry: WorldInfoEntry) {
            if let index = newEntries.firstIndex(where: { $0 === entry }) {
                newEntries.remove(at: index)
            } else if !newEntries.isEmpty {
                newEntries.removeLast()
            }
        }
        func removeAll(in group: [WorldInfoEntry], except chosen: WorldInfoEntry?) {
            for entry in group where entry !== chosen {
                remove(entry)
            }
        }

        // Timed effects: sticky entries win their group; cooldown and delay entries leave.
        var hasSticky: [String: Bool] = [:]
        for name in groupOrder {
            let group = groups[name] ?? []
            hasSticky[name] = false
            let stickyEntries = group.filter { timed.isActive("sticky", $0) }
            if !stickyEntries.isEmpty {
                for entry in group where !stickyEntries.contains(where: { $0 === entry }) {
                    remove(entry)
                }
                hasSticky[name] = true
            }
            for entry in group where timed.isActive("cooldown", entry) {
                remove(entry)
            }
            for entry in group where timed.isActive("delay", entry) {
                remove(entry)
            }
        }

        // Scoring: only the best-matching entries stay.
        for name in groupOrder {
            guard var group = groups[name] else { continue }
            if !settings.useGroupScoring, !group.contains(where: { $0.useGroupScoring == true }) {
                continue
            }
            if hasSticky[name] == true {
                continue
            }
            var scores = group.map { buffer.score($0, state: state) }
            let maxScore = scores.max() ?? 0
            var index = 0
            while index < group.count {
                let isScored = group[index].useGroupScoring ?? settings.useGroupScoring
                if isScored, scores[index] < maxScore {
                    remove(group[index])
                    group.remove(at: index)
                    scores.remove(at: index)
                    continue
                }
                index += 1
            }
            groups[name] = group
        }

        for name in groupOrder {
            let group = groups[name] ?? []
            if hasSticky[name] == true {
                continue
            }
            if activated.contains(where: { $0.group == name }) {
                removeAll(in: group, except: nil)
                continue
            }
            if group.count <= 1 {
                continue
            }
            let priorities = group.enumerated().filter { $0.element.groupOverride }.sorted { lhs, rhs in
                lhs.element.order != rhs.element.order ? lhs.element.order > rhs.element.order : lhs.offset < rhs.offset
            }
            if let winner = priorities.first?.element {
                removeAll(in: group, except: winner)
                continue
            }
            let totalWeight = group.reduce(0) { $0 + $1.groupWeight }
            let roll = random() * totalWeight
            var current = 0.0
            var winner: WorldInfoEntry?
            for entry in group {
                current += entry.groupWeight
                if roll <= current {
                    winner = entry
                    break
                }
            }
            if let winner {
                removeAll(in: group, except: winner)
            }
        }
    }
}

/// Loads World Info files and orders their entries for scanning (`getSortedEntries`).
public enum WorldInfoLibrary {
    /// - Parameters:
    ///   - characterWorlds: the character's own book plus extra books linked to it.
    ///   - chatWorld: the book bound to the chat (`chat_metadata.world_info`).
    ///   - personaWorld: the persona's book.
    ///   - load: reads a World Info file by name.
    public static func sortedEntries(
        settings: WorldInfoSettings,
        characterWorlds: [String],
        chatWorld: String?,
        personaWorld: String?,
        load: (String) -> JSONObject?
    ) -> [WorldInfoEntry] {
        func entries(of world: String) -> [WorldInfoEntry] {
            guard let file = load(world), let stored = file["entries"]?.objectValue else {
                return []
            }
            return stored.values.compactMap { value in
                value.objectValue.map { WorldInfoEntry(stored: $0, world: world) }
            }
        }
        func sorted(_ list: [WorldInfoEntry]) -> [WorldInfoEntry] {
            list.enumerated().sorted { lhs, rhs in
                lhs.element.order != rhs.element.order ? lhs.element.order > rhs.element.order : lhs.offset < rhs.offset
            }.map(\.element)
        }

        let global = settings.globalSelect.flatMap(entries(of:))

        var characterLore: [WorldInfoEntry] = []
        var seen = Set<String>()
        for world in characterWorlds where seen.insert(world).inserted {
            if settings.globalSelect.contains(world) || chatWorld == world || personaWorld == world {
                continue
            }
            characterLore += entries(of: world)
        }

        var chatLore: [WorldInfoEntry] = []
        if let chatWorld, !chatWorld.isEmpty, !settings.globalSelect.contains(chatWorld) {
            chatLore = entries(of: chatWorld)
        }
        var personaLore: [WorldInfoEntry] = []
        if let personaWorld, !personaWorld.isEmpty, chatWorld != personaWorld, !settings.globalSelect.contains(personaWorld) {
            personaLore = entries(of: personaWorld)
        }

        let rest: [WorldInfoEntry]
        switch settings.characterStrategy {
        case 1: rest = sorted(characterLore) + sorted(global)
        case 2: rest = sorted(global) + sorted(characterLore)
        default: rest = sorted(global + characterLore)
        }
        return sorted(chatLore) + sorted(personaLore) + rest
    }
}
