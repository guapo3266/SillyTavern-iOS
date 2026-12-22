import Foundation

/// How SillyTavern chooses the next group member(s) to reply (`group_activation_strategy`).
public enum GroupActivationStrategy: Int, Sendable, CaseIterable, Codable {
    case natural = 0
    case list = 1
    case manual = 2
    case pooled = 3
}

/// How SillyTavern combines character card fields during group generation (`group_generation_mode`).
public enum GroupGenerationMode: Int, Sendable, CaseIterable, Codable {
    case swap = 0
    case append = 1
    case appendIncludeDisabled = 2
}

/// A group metadata record persisted as `groups/<id>.json`.
public struct TavernGroup: Sendable, Equatable, Identifiable {
    public var raw: JSONObject
    public var dateAdded: Date?
    public var dateLastChat: Date?
    public var chatSize: Int

    public init(
        raw: JSONObject = JSONObject(),
        dateAdded: Date? = nil,
        dateLastChat: Date? = nil,
        chatSize: Int = 0
    ) {
        self.raw = raw
        self.dateAdded = dateAdded
        self.dateLastChat = dateLastChat
        self.chatSize = chatSize
    }

    public init(
        id: String = String(STFormat.milliseconds(of: Date())),
        name: String,
        members: [String] = [],
        activationStrategy: GroupActivationStrategy = .natural,
        generationMode: GroupGenerationMode = .swap,
        allowSelfResponses: Bool = false,
        disabledMembers: [String] = [],
        fav: Bool? = nil,
        chatID: String? = nil,
        chats: [String]? = nil,
        avatarURL: String = "",
        autoModeDelay: Int = 5,
        generationModeJoinPrefix: String = "",
        generationModeJoinSuffix: String = "",
        hideMutedSprites: Bool = false,
        dateAdded: Date? = nil,
        dateLastChat: Date? = nil,
        chatSize: Int = 0
    ) {
        let resolvedChatID = if let chatID, !chatID.isEmpty { chatID } else { id }
        let resolvedChats: [String]
        if let chats, !chats.isEmpty {
            resolvedChats = chats.contains(resolvedChatID) ? chats : chats + [resolvedChatID]
        } else if !resolvedChatID.isEmpty {
            resolvedChats = [resolvedChatID]
        } else {
            resolvedChats = []
        }

        var object = JSONObject()
        object["id"] = .string(id)
        object["name"] = .string(name)
        object["members"] = .array(members.map(JSONValue.string))
        object["avatar_url"] = .string(avatarURL)
        object["allow_self_responses"] = .bool(allowSelfResponses)
        object["activation_strategy"] = .number(Double(activationStrategy.rawValue))
        object["generation_mode"] = .number(Double(generationMode.rawValue))
        object["disabled_members"] = .array(disabledMembers.map(JSONValue.string))
        object["chat_id"] = .string(resolvedChatID)
        object["chats"] = .array(resolvedChats.map(JSONValue.string))
        object["auto_mode_delay"] = .number(Double(autoModeDelay))
        object["generation_mode_join_prefix"] = .string(generationModeJoinPrefix)
        object["generation_mode_join_suffix"] = .string(generationModeJoinSuffix)
        object["hideMutedSprites"] = .bool(hideMutedSprites)
        if let fav {
            object["fav"] = .bool(fav)
        }

        self.raw = object
        self.dateAdded = dateAdded
        self.dateLastChat = dateLastChat
        self.chatSize = chatSize
    }

    public var id: String {
        get { Self.identifierString(from: raw["id"]) }
        set { raw["id"] = .string(newValue) }
    }

    public var name: String {
        get { raw["name"]?.stringValue ?? "" }
        set { raw["name"] = .string(newValue) }
    }

    public var members: [String] {
        get { raw["members"]?.arrayValue?.map(Self.identifierString).filter { !$0.isEmpty } ?? [] }
        set { raw["members"] = .array(newValue.map(JSONValue.string)) }
    }

    public var avatarURL: String {
        get { raw["avatar_url"]?.stringValue ?? "" }
        set { raw["avatar_url"] = .string(newValue) }
    }

    public var allowSelfResponses: Bool {
        get { raw["allow_self_responses"].isTruthy }
        set { raw["allow_self_responses"] = .bool(newValue) }
    }

    public var activationStrategy: GroupActivationStrategy {
        get {
            let value = Self.intValue(from: raw["activation_strategy"])
            return value.flatMap(GroupActivationStrategy.init(rawValue:)) ?? .natural
        }
        set { raw["activation_strategy"] = .number(Double(newValue.rawValue)) }
    }

    public var generationMode: GroupGenerationMode {
        get {
            let value = Self.intValue(from: raw["generation_mode"])
            return value.flatMap(GroupGenerationMode.init(rawValue:)) ?? .swap
        }
        set { raw["generation_mode"] = .number(Double(newValue.rawValue)) }
    }

    public var disabledMembers: [String] {
        get { raw["disabled_members"]?.arrayValue?.map(Self.identifierString).filter { !$0.isEmpty } ?? [] }
        set { raw["disabled_members"] = .array(newValue.map(JSONValue.string)) }
    }

    public var isFavorite: Bool {
        get { raw["fav"].isTruthy }
        set { raw["fav"] = .bool(newValue) }
    }

    public var chatID: String {
        get { Self.identifierString(from: raw["chat_id"]) }
        set { raw["chat_id"] = .string(newValue) }
    }

    public var chats: [String] {
        get { raw["chats"]?.arrayValue?.map(Self.identifierString).filter { !$0.isEmpty } ?? [] }
        set { raw["chats"] = .array(newValue.map(JSONValue.string)) }
    }

    public var autoModeDelay: Int {
        get { Self.intValue(from: raw["auto_mode_delay"]) ?? 5 }
        set { raw["auto_mode_delay"] = .number(Double(newValue)) }
    }

    public var generationModeJoinPrefix: String {
        get { raw["generation_mode_join_prefix"]?.stringValue ?? "" }
        set { raw["generation_mode_join_prefix"] = .string(newValue) }
    }

    public var generationModeJoinSuffix: String {
        get { raw["generation_mode_join_suffix"]?.stringValue ?? "" }
        set { raw["generation_mode_join_suffix"] = .string(newValue) }
    }

    public var hideMutedSprites: Bool {
        get { raw["hideMutedSprites"].isTruthy }
        set { raw["hideMutedSprites"] = .bool(newValue) }
    }

    public func isMemberDisabled(_ avatar: String) -> Bool {
        disabledMembers.contains(avatar)
    }

    public mutating func setMemberDisabled(_ avatar: String, disabled: Bool) {
        var current = disabledMembers.filter { $0 != avatar }
        if disabled {
            current.append(avatar)
        }
        disabledMembers = current
    }

    /// Resolves members present in `characters` preserving `members` order and removing missing/duplicate references.
    public func memberCharacters(from characters: [TavernCharacter]) -> [TavernCharacter] {
        let byAvatar = Dictionary(characters.map { ($0.avatar, $0) }, uniquingKeysWith: { first, _ in first })
        var seen: Set<String> = []
        var resolved: [TavernCharacter] = []
        for avatar in members where seen.insert(avatar).inserted {
            if let character = byAvatar[avatar] {
                resolved.append(character)
            }
        }
        return resolved
    }

    /// Resolves active (non-muted) members in `members` order.
    public func enabledMembers(from characters: [TavernCharacter]) -> [TavernCharacter] {
        let disabled = Set(disabledMembers)
        return memberCharacters(from: characters).filter { !disabled.contains($0.avatar) }
    }

    /// Reorders `members` without importing SwiftUI (`Foundation`-only).
    public mutating func moveMembers(fromOffsets source: IndexSet, toOffset destination: Int) {
        var list = members
        let moving = source.sorted().compactMap { $0 < list.count ? list[$0] : nil }
        for index in source.sorted(by: >) where index < list.count {
            list.remove(at: index)
        }
        let shiftedDestination = destination - source.filter { $0 < destination }.count
        let clamped = min(max(0, shiftedDestination), list.count)
        list.insert(contentsOf: moving, at: clamped)
        members = list
    }

    fileprivate static func identifierString(from value: JSONValue?) -> String {
        guard let value, !value.isNull else { return "" }
        switch value {
        case .string(let text):
            return text
        case .number(let number):
            if number.isFinite, number.rounded(.towardZero) == number,
               number >= Double(Int64.min), number <= Double(Int64.max) {
                return String(Int64(number))
            }
            return String(number)
        case .bool(let flag):
            return flag ? "true" : "false"
        case .null, .array, .object:
            return ""
        }
    }

    private static func intValue(from value: JSONValue?) -> Int? {
        guard let value else { return nil }
        if let intVal = value.intValue {
            return intVal
        }
        if let str = value.stringValue {
            return Int(str)
        }
        return nil
    }
}

/// Speaker selection, joined character card synthesis, and group chat utilities matching SillyTavern.
public enum GroupLibrary: Sendable {
    public static let defaultGroupNudgePrompt = "[Write the next reply only as {{char}}.]"

    /// Creates a new `TavernGroup` with unique ID and initial chat ID.
    public static func makeGroup(
        name: String,
        members: [String],
        activationStrategy: GroupActivationStrategy = .natural,
        generationMode: GroupGenerationMode = .swap,
        allowSelfResponses: Bool = false,
        now: Date = Date()
    ) -> TavernGroup {
        let id = String(STFormat.milliseconds(of: now))
        return TavernGroup(
            id: id,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "New Group" : name,
            members: members,
            activationStrategy: activationStrategy,
            generationMode: generationMode,
            allowSelfResponses: allowSelfResponses,
            disabledMembers: [],
            chatID: id,
            chats: [id],
            dateAdded: now
        )
    }

    /// Creates a duplicated copy of `group` with a fresh `id`, initial `chat_id`, and empty chat history.
    public static func duplicateGroup(
        _ group: TavernGroup,
        newID: String? = nil,
        copySuffix: String = " (copia)",
        now: Date = Date()
    ) -> TavernGroup {
        let id = newID ?? String(STFormat.milliseconds(of: now))
        var copy = group
        copy.id = id
        copy.name = group.name + copySuffix
        copy.chatID = id
        copy.chats = [id]
        copy.dateAdded = now
        copy.dateLastChat = nil
        copy.chatSize = 0
        copy.raw.removeValue(forKey: "past_metadata")
        copy.raw["date_added"] = .number(Double(STFormat.milliseconds(of: now)))
        return copy
    }

    /// Builds a fresh group `ChatFile` with greetings from members (matching `getFirstCharacterMessage`).
    public static func newGroupChatFile(
        for group: TavernGroup,
        members: [TavernCharacter],
        userName: String = "You",
        now: Date = Date(),
        applyRegex: ((String, TavernCharacter) -> String)? = nil
    ) -> ChatFile {
        let header: JSONObject = [
            "user_name": .string("unused"),
            "character_name": .string("unused"),
            "chat_metadata": .object(JSONObject()),
        ]
        var messages: [ChatMessage] = []
        let resolvedMembers = group.memberCharacters(from: members)
        for member in resolvedMembers {
            let candidateGreeting = member.groupOnlyGreetings.first(where: { !$0.isEmpty }) ?? member.firstMessage
            let trimmed = jsTrim(candidateGreeting)
            guard !trimmed.isEmpty else { continue }
            var greeting = replaceCharacterAndUserMacros(trimmed, charName: member.name, userName: userName)
            if let applyRegex {
                greeting = applyRegex(greeting, member)
            }
            messages.append(buildGroupMessage(from: member, text: greeting, sendDate: now))
        }
        return ChatFile(header: header, messages: messages)
    }

    /// Creates a `ChatMessage` attributed to a specific group member with `original_avatar` and `force_avatar`.
    public static func buildGroupMessage(
        from character: TavernCharacter,
        text: String,
        sendDate: Date = Date(),
        isSystem: Bool = false
    ) -> ChatMessage {
        var message = ChatMessage(name: character.name, isUser: false, text: text, sendDate: sendDate)
        message.isSystem = isSystem
        message.raw["original_avatar"] = .string(character.avatar)
        message.raw["force_avatar"] = .string("/thumbnail?type=avatar&file=\(character.avatar)")
        return message
    }

    /// Selects the next group speaker(s) using SillyTavern's natural/list/manual/pooled algorithms.
    public static func selectNextSpeakers(
        group: TavernGroup,
        members: [TavernCharacter],
        chat: [ChatMessage],
        lastUserText: String = "",
        random: () -> Double = { Double.random(in: 0..<1) }
    ) -> [TavernCharacter] {
        let enabled = group.enabledMembers(from: members)
        guard !enabled.isEmpty else { return [] }

        let isUserInput = !lastUserText.isEmpty
        let lastNonSystem = chat.last(where: { !isNonParticipantMessage($0) })

        switch group.activationStrategy {
        case .list:
            return enabled

        case .manual:
            if isUserInput {
                return []
            }
            return [pickRandom(from: enabled, random: random)]

        case .pooled:
            var spokenAvatars: Set<String> = []
            if !isUserInput {
                for message in chat.reversed() {
                    if isNonParticipantMessage(message) {
                        continue
                    }
                    if message.isUser {
                        break
                    }
                    if let avatar = resolveSpeakerAvatar(for: message, among: enabled) {
                        spokenAvatars.insert(avatar)
                    }
                }
            }

            let haveNotSpoken = enabled.filter { !spokenAvatars.contains($0.avatar) }
            if !haveNotSpoken.isEmpty {
                return [pickRandom(from: haveNotSpoken, random: random)]
            }

            if let lastNonSystem, !lastNonSystem.isUser, !group.allowSelfResponses, enabled.count > 1,
               let lastAvatar = resolveSpeakerAvatar(for: lastNonSystem, among: enabled) {
                let candidates = enabled.filter { $0.avatar != lastAvatar }
                if !candidates.isEmpty {
                    return [pickRandom(from: candidates, random: random)]
                }
            }
            return [pickRandom(from: enabled, random: random)]

        case .natural:
            let activationText = isUserInput ? lastUserText : (lastNonSystem?.text ?? "")
            let bannedAvatar: String?
            let bannedName: String?
            if !isUserInput, let lastNonSystem, !lastNonSystem.isUser, !group.allowSelfResponses {
                bannedAvatar = resolveSpeakerAvatar(for: lastNonSystem, among: enabled)
                bannedName = lastNonSystem.name
            } else {
                bannedAvatar = nil
                bannedName = nil
            }

            func isBanned(_ character: TavernCharacter) -> Bool {
                if let bannedAvatar, character.avatar == bannedAvatar {
                    return true
                }
                if bannedAvatar == nil, let bannedName, !bannedName.isEmpty, character.name == bannedName {
                    return true
                }
                return false
            }

            var activated: [TavernCharacter] = []
            var seenAvatars: Set<String> = []

            func appendIfNew(_ character: TavernCharacter) {
                if seenAvatars.insert(character.avatar).inserted {
                    activated.append(character)
                }
            }

            // 1. Mention matching in order of words in activation text.
            let textWords = extractAllWords(from: activationText)
            if !textWords.isEmpty {
                let memberWords = enabled.map { (character: $0, words: Set(extractAllWords(from: $0.name))) }
                for word in textWords {
                    for entry in memberWords where !isBanned(entry.character) {
                        if entry.words.contains(word) {
                            appendIfNew(entry.character)
                        }
                    }
                }
            }

            // 2. Talkativeness roll across shuffled candidates.
            let unbanned = enabled.filter { !isBanned($0) }
            let shuffled = fisherYatesShuffled(unbanned, random: random)
            var chattyMembers: [TavernCharacter] = []

            for character in shuffled {
                let talkativeness = min(max(character.talkativeness, 0), 1)
                if talkativeness > 0 {
                    chattyMembers.append(character)
                    let roll = clampedUnitRandom(random())
                    if roll <= talkativeness {
                        appendIfNew(character)
                    }
                }
            }

            // 3. Fallback when nobody matched mentions or talkativeness rolls.
            if activated.isEmpty {
                let pool = !chattyMembers.isEmpty ? chattyMembers : (!unbanned.isEmpty ? unbanned : enabled)
                appendIfNew(pickRandom(from: pool, random: random))
            }

            return activated
        }
    }

    /// Synthesizes the effective character card for `speaker` according to `group.generationMode`.
    public static func makeGenerationCharacter(
        for speaker: TavernCharacter,
        group: TavernGroup,
        members: [TavernCharacter],
        userName: String? = nil,
        groupNudgePrompt: String? = nil
    ) -> TavernCharacter {
        if group.generationMode == .swap {
            return applyOptionalGroupNudge(to: speaker, speaker: speaker, groupNudgePrompt: groupNudgePrompt, userName: userName)
        }

        let includedMembers = resolveIncludedMembers(for: speaker, group: group, members: members)
        let joinedDescription = joinCardField(
            fieldName: "Description",
            isExampleMessages: false,
            members: includedMembers,
            group: group,
            userName: userName
        ) { $0.description }
        let joinedPersonality = joinCardField(
            fieldName: "Personality",
            isExampleMessages: false,
            members: includedMembers,
            group: group,
            userName: userName
        ) { $0.personality }
        let joinedScenario = joinCardField(
            fieldName: "Scenario",
            isExampleMessages: false,
            members: includedMembers,
            group: group,
            userName: userName
        ) { $0.scenario }
        let joinedExamples = joinCardField(
            fieldName: "Example Messages",
            isExampleMessages: true,
            members: includedMembers,
            group: group,
            userName: userName
        ) { $0.exampleMessages }

        var card = speaker.card
        setJoinedField("description", value: joinedDescription, in: &card)
        setJoinedField("personality", value: joinedPersonality, in: &card)
        setJoinedField("scenario", value: joinedScenario, in: &card)
        setJoinedField("mes_example", value: joinedExamples, in: &card)

        // Merge same-depth character depth prompts when members define them in join mode.
        let depthPrompts = joinedDepthPrompts(for: speaker, members: includedMembers)
        if let primary = depthPrompts.first,
           primary.depth == speaker.depthPrompt.depth,
           primary.role == speaker.depthPrompt.role {
            card.setValue(.string(primary.prompt), atPath: "data.extensions.depth_prompt.prompt")
        }

        let synthesized = TavernCharacter(
            avatar: speaker.avatar,
            card: card,
            rawJSON: JSON.stringify(.object(card))
        )
        return applyOptionalGroupNudge(to: synthesized, speaker: speaker, groupNudgePrompt: groupNudgePrompt, userName: userName)
    }

    /// Builds `CharacterCardSource.groupOverrides` dictionary for `MacroContext`.
    public static func groupFieldOverrides(
        for speaker: TavernCharacter,
        group: TavernGroup,
        members: [TavernCharacter],
        userName: String? = nil
    ) -> [String: String] {
        guard group.generationMode != .swap else { return [:] }
        let card = makeGenerationCharacter(for: speaker, group: group, members: members, userName: userName)
        return [
            "description": card.description,
            "personality": card.personality,
            "scenario": card.scenario,
            "mesExamples": card.exampleMessages,
        ]
    }

    /// Formats a `group_nudge_prompt` template for `speaker`.
    public static func formatGroupNudge(
        _ template: String = defaultGroupNudgePrompt,
        speaker: TavernCharacter,
        userName: String = "You"
    ) -> String {
        replaceCharacterAndUserMacros(template, charName: speaker.name, userName: userName)
    }

    /// Groups matching depth prompts across active members for join generation modes (`getGroupDepthPrompts`).
    public static func joinedDepthPrompts(
        for speaker: TavernCharacter,
        members: [TavernCharacter]
    ) -> [(prompt: String, depth: Int, role: String)] {
        struct Key: Hashable {
            let depth: Int
            let role: String
        }
        var grouped: [Key: [String]] = [:]
        var keyOrder: [Key] = []
        for member in members {
            let dp = member.depthPrompt
            let text = jsTrim(replaceCharacterAndUserMacros(dp.prompt, charName: member.name, userName: nil))
            guard !text.isEmpty else { continue }
            let key = Key(depth: dp.depth, role: dp.role)
            if grouped[key] == nil {
                keyOrder.append(key)
                grouped[key] = []
            }
            grouped[key]?.append(text)
        }
        return keyOrder.compactMap { key in
            guard let items = grouped[key], !items.isEmpty else { return nil }
            return (prompt: items.joined(separator: "\n"), depth: key.depth, role: key.role)
        }
    }

    // MARK: - Private helpers

    private static func resolveIncludedMembers(
        for speaker: TavernCharacter,
        group: TavernGroup,
        members: [TavernCharacter]
    ) -> [TavernCharacter] {
        var ordered = group.memberCharacters(from: members)
        if !ordered.contains(where: { $0.avatar == speaker.avatar }) {
            ordered.append(speaker)
        }
        switch group.generationMode {
        case .swap:
            return [speaker]
        case .append:
            let disabled = Set(group.disabledMembers)
            let filtered = ordered.filter { !disabled.contains($0.avatar) || $0.avatar == speaker.avatar }
            return filtered.isEmpty ? [speaker] : filtered
        case .appendIncludeDisabled:
            return ordered.isEmpty ? [speaker] : ordered
        }
    }

    private static func joinCardField(
        fieldName: String,
        isExampleMessages: Bool,
        members: [TavernCharacter],
        group: TavernGroup,
        userName: String?,
        accessor: (TavernCharacter) -> String
    ) -> String {
        var parts: [String] = []
        for member in members {
            let raw = jsTrim(accessor(member))
            guard !raw.isEmpty else { continue }

            let bodySource: String
            if isExampleMessages, !ChatHistoryFormatting.startsWith(raw, "<START>") {
                bodySource = "<START>\n\(raw)"
            } else {
                bodySource = raw
            }

            let prefixTemplate = replaceFieldName(group.generationModeJoinPrefix, with: fieldName)
            let suffixTemplate = replaceFieldName(group.generationModeJoinSuffix, with: fieldName)

            let prefix = replaceCharacterAndUserMacros(prefixTemplate, charName: member.name, userName: userName)
            let bodyTemplate = jsTrim(replaceFieldName(bodySource, with: fieldName))
            let body = replaceCharacterAndUserMacros(bodyTemplate, charName: member.name, userName: userName)
            let suffix = replaceCharacterAndUserMacros(suffixTemplate, charName: member.name, userName: userName)

            parts.append(prefix + body + suffix)
        }
        return parts.joined(separator: "\n")
    }

    private static func setJoinedField(_ key: String, value: String, in card: inout JSONObject) {
        card[key] = .string(value)
        if card["data"]?.objectValue != nil {
            card.setValue(.string(value), atPath: "data.\(key)")
        }
    }

    private static func applyOptionalGroupNudge(
        to character: TavernCharacter,
        speaker: TavernCharacter,
        groupNudgePrompt: String?,
        userName: String?
    ) -> TavernCharacter {
        guard let groupNudgePrompt, !groupNudgePrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return character
        }
        let formatted = replaceCharacterAndUserMacros(groupNudgePrompt, charName: speaker.name, userName: userName)
        let current = jsTrim(character.postHistoryInstructions)
        let merged = current.isEmpty ? formatted : "\(current)\n\(formatted)"
        var card = character.card
        card.setValue(.string(merged), atPath: "data.post_history_instructions")
        return TavernCharacter(avatar: character.avatar, card: card, rawJSON: JSON.stringify(.object(card)))
    }

    private static func replaceFieldName(_ template: String, with fieldName: String) -> String {
        guard !template.isEmpty else { return template }
        return RegexHelper.replace(#"(?i)<FIELDNAME>"#, in: template) { _ in fieldName }
    }

    private static func replaceCharacterAndUserMacros(
        _ text: String,
        charName: String,
        userName: String?
    ) -> String {
        guard !text.isEmpty else { return text }
        var output = RegexHelper.replace(#"(?i)\{\{(?:char|charIfNotGroup)\}\}|<CHAR>|<BOT>|<CHARIFNOTGROUP>"#, in: text) { _ in
            charName
        }
        if let userName {
            output = RegexHelper.replace(#"(?i)\{\{user\}\}|<USER>"#, in: output) { _ in
                userName
            }
        }
        return output
    }

    private static func isNonParticipantMessage(_ message: ChatMessage) -> Bool {
        if message.isSystem {
            return true
        }
        return message.extra["type"]?.stringValue == "narrator"
    }

    private static func resolveSpeakerAvatar(for message: ChatMessage, among members: [TavernCharacter]) -> String? {
        if let original = message.originalAvatar, !original.isEmpty {
            return original
        }
        if !message.name.isEmpty {
            return members.first(where: { $0.name == message.name })?.avatar
        }
        return nil
    }

    private static func extractAllWords(from text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        guard let regex = try? NSRegularExpression(pattern: #"[\p{L}\p{N}_]+"#) else {
            return []
        }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        return matches.map { nsText.substring(with: $0.range).lowercased() }
    }

    private static func clampedUnitRandom(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 0.999999999999)
    }

    private static func pickRandom(from items: [TavernCharacter], random: () -> Double) -> TavernCharacter {
        let index = Int(floor(clampedUnitRandom(random()) * Double(items.count)))
        return items[min(max(0, index), items.count - 1)]
    }

    private static func fisherYatesShuffled(_ items: [TavernCharacter], random: () -> Double) -> [TavernCharacter] {
        guard items.count > 1 else { return items }
        var copy = items
        for i in stride(from: copy.count - 1, through: 1, by: -1) {
            let j = Int(floor(clampedUnitRandom(random()) * Double(i + 1)))
            let clamped = min(max(0, j), i)
            if i != clamped {
                copy.swapAt(i, clamped)
            }
        }
        return copy
    }
}

// MARK: - DataStore persistence

extension DataStore {
    /// Loads all groups from `groups/*.json` along with chat size and last-chat statistics.
    public func loadGroups() -> [TavernGroup] {
        var groups: [TavernGroup] = []
        for url in contents(of: directories.groups, withExtension: "json") {
            guard var raw = try? readJSONObject(at: url) else { continue }
            let stem = url.deletingPathExtension().lastPathComponent
            if TavernGroup.identifierString(from: raw["id"]).isEmpty {
                raw["id"] = .string(stem)
            } else {
                raw["id"] = .string(TavernGroup.identifierString(from: raw["id"]))
            }

            let rawChatID = TavernGroup.identifierString(from: raw["chat_id"])
            var rawChats = raw["chats"]?.arrayValue?
                .map(TavernGroup.identifierString)
                .filter { !$0.isEmpty } ?? []
            if !rawChatID.isEmpty, !rawChats.contains(rawChatID) {
                rawChats.append(rawChatID)
            }
            if rawChatID.isEmpty, let first = rawChats.first {
                raw["chat_id"] = .string(first)
            } else if !rawChatID.isEmpty {
                raw["chat_id"] = .string(rawChatID)
            }
            raw["chats"] = .array(rawChats.map(JSONValue.string))

            var group = TavernGroup(raw: raw)
            let fileAttrs = attributes(of: url)
            group.dateAdded = STFormat.date(from: raw["date_added"])
                ?? STFormat.date(from: raw["create_date"])
                ?? fileAttrs.created
                ?? fileAttrs.modified

            let stats = groupChatStats(for: group.chats)
            group.chatSize = stats.totalSize
            group.dateLastChat = stats.latestDate ?? STFormat.date(from: raw["date_last_chat"])
            groups.append(group)
        }

        return groups.sorted { lhs, rhs in
            let leftDate = lhs.dateLastChat ?? lhs.dateAdded ?? .distantPast
            let rightDate = rhs.dateLastChat ?? rhs.dateAdded ?? .distantPast
            if leftDate != rightDate {
                return leftDate > rightDate
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    /// Saves a `TavernGroup` to `groups/<id>.json` and returns the normalized record.
    public func saveGroup(_ group: TavernGroup) throws -> TavernGroup {
        var saved = group
        if saved.id.isEmpty {
            saved.id = String(STFormat.milliseconds(of: now()))
        }
        let url = try groupURL(forID: saved.id)

        if saved.chatID.isEmpty {
            saved.chatID = saved.chats.first ?? saved.id
        }
        var chats = saved.chats
        if !saved.chatID.isEmpty, !chats.contains(saved.chatID) {
            chats.append(saved.chatID)
        }
        saved.chats = chats

        // Synchronize normalized fields while preserving unknown keys in `raw`.
        saved.id = saved.id
        saved.name = saved.name
        saved.members = saved.members
        saved.avatarURL = saved.avatarURL
        saved.allowSelfResponses = saved.allowSelfResponses
        saved.activationStrategy = saved.activationStrategy
        saved.generationMode = saved.generationMode
        saved.disabledMembers = saved.disabledMembers
        saved.chatID = saved.chatID
        saved.chats = saved.chats
        saved.autoModeDelay = saved.autoModeDelay
        saved.generationModeJoinPrefix = saved.generationModeJoinPrefix
        saved.generationModeJoinSuffix = saved.generationModeJoinSuffix
        saved.hideMutedSprites = saved.hideMutedSprites
        if saved.raw["date_added"] == nil {
            saved.raw["date_added"] = .number(Double(STFormat.milliseconds(of: now())))
        }
        if saved.dateAdded == nil {
            saved.dateAdded = STFormat.date(from: saved.raw["date_added"]) ?? now()
        }

        try writePrettyJSON(saved.raw, to: url)

        let stats = groupChatStats(for: saved.chats)
        saved.chatSize = stats.totalSize
        saved.dateLastChat = stats.latestDate ?? saved.dateLastChat
        return saved
    }

    /// Deletes a group JSON file and optionally removes all associated `group chats/*.jsonl` files.
    public func deleteGroup(id: String, deleteChats: Bool) throws {
        let url = try groupURL(forID: id)
        guard fileExists(url) else {
            throw DataStoreError.notFound(id)
        }
        let existingRaw = try? readJSONObject(at: url)
        try FileManager.default.removeItem(at: url)

        guard deleteChats, let existingRaw else { return }
        let group = TavernGroup(raw: existingRaw)
        var chatIDs = Set(group.chats)
        if !group.chatID.isEmpty {
            chatIDs.insert(group.chatID)
        }
        for chatID in chatIDs {
            guard let chatURL = try? groupChatURL(forID: chatID), fileExists(chatURL) else { continue }
            try FileManager.default.removeItem(at: chatURL)
        }
    }

    /// Loads a group chat JSONL file from `group chats/<id>.jsonl`.
    public func loadGroupChat(id: String) throws -> ChatFile {
        let url = try groupChatURL(forID: id)
        guard fileExists(url) else {
            throw DataStoreError.notFound(id)
        }
        let data = try Data(contentsOf: url)
        return try ChatFile.parse(data)
    }

    /// Saves a group chat JSONL file to `group chats/<id>.jsonl` with integrity verification.
    public func saveGroupChat(_ file: ChatFile, id: String, force: Bool = false) throws {
        let url = try groupChatURL(forID: id)
        if !force, let expected = file.integrity, !chatIntegrityMatches(at: url, expected: expected) {
            throw DataStoreError.invalidFile(id)
        }
        var copy = file
        if copy.header["user_name"] == nil {
            copy.header["user_name"] = .string("unused")
        }
        if copy.header["character_name"] == nil {
            copy.header["character_name"] = .string("unused")
        }
        try write(copy.serialized(), to: url)
    }

    /// Lists existing group chat summaries belonging to `group`, sorted newest first.
    public func listGroupChats(group: TavernGroup) -> [ChatInfo] {
        var ids = group.chats
        if !group.chatID.isEmpty, !ids.contains(group.chatID) {
            ids.append(group.chatID)
        }
        var seen: Set<String> = []
        var items: [(date: Date, info: ChatInfo)] = []
        for id in ids where !id.isEmpty {
            let normalizedID = stripJSONLExtension(id)
            guard seen.insert(normalizedID).inserted else { continue }
            guard let url = try? groupChatURL(forID: normalizedID), fileExists(url),
                  let data = try? Data(contentsOf: url) else {
                continue
            }
            let modified = attributes(of: url).modified ?? .distantPast
            let info = ChatInfo.summarize(
                fileName: "\(normalizedID).jsonl",
                data: data,
                modificationDate: modified,
                includeMetadata: true
            )
            items.append((modified, info))
        }
        return items.sorted { lhs, rhs in
            if lhs.date != rhs.date {
                return lhs.date > rhs.date
            }
            return lhs.info.fileID > rhs.info.fileID
        }.map(\.info)
    }

    /// Deletes a single group chat file from disk and detaches it from `group`, saving `group`.
    public func deleteGroupChat(id: String, from group: inout TavernGroup) throws {
        let cleanID = stripJSONLExtension(id)
        let url = try groupChatURL(forID: cleanID)
        let existsOnDisk = fileExists(url)
        let existsInGroup = group.chats.contains { stripJSONLExtension($0) == cleanID }
            || stripJSONLExtension(group.chatID) == cleanID
        guard existsOnDisk || existsInGroup else {
            throw DataStoreError.notFound(id)
        }
        if existsOnDisk {
            try FileManager.default.removeItem(at: url)
        }
        group.chats = group.chats.filter { stripJSONLExtension($0) != cleanID }
        if stripJSONLExtension(group.chatID) == cleanID {
            group.chatID = group.chats.first ?? ""
        }
        group = try saveGroup(group)
    }

    private func groupChatStats(for chatIDs: [String]) -> (totalSize: Int, latestDate: Date?) {
        var totalSize = 0
        var latestDate: Date?
        for chatID in chatIDs {
            guard let chatURL = try? groupChatURL(forID: chatID), fileExists(chatURL) else { continue }
            let chatAttrs = attributes(of: chatURL)
            totalSize += chatAttrs.size
            if let modified = chatAttrs.modified, latestDate.map({ modified > $0 }) ?? true {
                latestDate = modified
            }
        }
        return (totalSize, latestDate)
    }

    private func groupURL(forID id: String) throws -> URL {
        let clean = STFormat.sanitizeFileName(id)
        guard !clean.isEmpty, clean == id, !clean.contains("..") else {
            throw DataStoreError.invalidName(id)
        }
        return directories.groups.appendingPathComponent("\(clean).json")
    }

    func groupChatURL(forID id: String) throws -> URL {
        let stripped = stripJSONLExtension(id)
        let clean = STFormat.sanitizeFileName(stripped)
        guard !clean.isEmpty, clean == stripped, !clean.contains("..") else {
            throw DataStoreError.invalidName(id)
        }
        return directories.groupChats.appendingPathComponent("\(clean).jsonl")
    }

    func stripJSONLExtension(_ value: String) -> String {
        value.hasSuffix(".jsonl") ? String(value.dropLast(6)) : value
    }
}
