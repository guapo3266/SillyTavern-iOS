import Foundation

/// The character data macros read (`getCharacterCardFieldsLazy`).
public struct CharacterCardSource {
    public var character: TavernCharacter?
    /// `chat_metadata` overrides for scenario, examples and the system prompt.
    public var chatMetadata: JSONObject
    /// `power_user.persona_description`.
    public var personaDescription: String
    /// `power_user.prefer_character_prompt`.
    public var preferCharacterPrompt = true
    /// `power_user.prefer_character_jailbreak`.
    public var preferCharacterJailbreak = true
    /// Group card fields that replace the character's in group chats.
    public var groupOverrides: [String: String] = [:]

    public init(character: TavernCharacter?, chatMetadata: JSONObject = JSONObject(), personaDescription: String = "") {
        self.character = character
        self.chatMetadata = chatMetadata
        self.personaDescription = personaDescription
    }
}

/// `substituteParams` and `baseChatReplace` for one chat: the macro engine with the
/// names, card fields and chat state SillyTavern puts in the macro environment.
public final class MacroContext {
    public let engine: MacroEngine
    public let state: MacroState
    public var userName: String
    public var characterName: String
    /// Group members in order, with their muted state; `nil` outside groups.
    public var groupMembers: [(name: String, muted: Bool)]?
    /// `getGeneratingModel()`.
    public var model = ""
    /// `power_user.collapse_newlines`.
    public var collapseNewlines = false
    public var cardSource: CharacterCardSource {
        didSet { cachedFields = nil }
    }

    private var cachedFields: CharacterCardFields?

    public init(engine: MacroEngine = .standard(), state: MacroState, userName: String, characterName: String, cardSource: CharacterCardSource) {
        self.engine = engine
        self.state = state
        self.userName = userName
        self.characterName = characterName
        self.cardSource = cardSource
    }

    /// `substituteParams(content, options)`.
    public func substitute(
        _ content: String?,
        original: String? = nil,
        name1Override: String? = nil,
        name2Override: String? = nil,
        groupOverride: String? = nil,
        replaceCharacterCard: Bool = true,
        dynamicMacros: [String: String] = [:],
        postProcess: ((String) -> String)? = nil
    ) -> String {
        guard let content, !content.isEmpty else { return "" }
        let env = MacroEnvironment(content: content, state: state)
        if replaceCharacterCard {
            env.character = cardFields()
        }
        env.user = name1Override ?? userName
        env.char = name2Override ?? characterName
        env.group = groupValue(override: groupOverride, current: env.char, includeMuted: true)
        env.groupNotMuted = groupValue(override: groupOverride, current: env.char, includeMuted: false)
        env.notChar = groupValue(override: groupOverride, current: env.char, includeMuted: true, filterOutChar: true, user: env.user)
        env.model = model
        if let original {
            env.setOriginal(original)
        }
        if let postProcess {
            env.postProcess = postProcess
        }
        for (key, value) in dynamicMacros {
            env.dynamicMacros[key.lowercased()] = .value(value)
        }
        return engine.evaluate(content, env: env)
    }

    /// `baseChatReplace`: macros without card fields, collapsed newlines, no `\r`.
    public func baseChatReplace(_ value: String?, name1Override: String? = nil, name2Override: String? = nil) -> String {
        guard let value, !value.isEmpty else { return value ?? "" }
        var result = substitute(value, name1Override: name1Override, name2Override: name2Override, replaceCharacterCard: false)
        if collapseNewlines {
            result = MessageCleanup.collapseNewlines(result)
        }
        return ChatHistoryFormatting.removingCarriageReturns(result)
    }

    /// `getCharacterCardFields`, resolved lazily and cached for this context.
    public func cardFields() -> CharacterCardFields {
        if let cachedFields {
            return cachedFields
        }
        let source = cardSource
        let character = source.character
        func groupField(_ key: String, _ fallback: @escaping () -> String) -> () -> String {
            if let value = source.groupOverrides[key] { return { value } }
            return fallback
        }
        func metadataText(_ key: String) -> String {
            source.chatMetadata[key]?.stringValue ?? ""
        }
        let resolvers: [String: () -> String] = [
            "persona": { [unowned self] in self.baseChatReplace(jsTrim(source.personaDescription)) },
            "system": { [unowned self] in
                guard let character else { return "" }
                let prompt = metadataText("system_prompt").isEmpty ? character.systemPrompt : metadataText("system_prompt")
                return source.preferCharacterPrompt ? self.baseChatReplace(jsTrim(prompt)) : ""
            },
            "jailbreak": { [unowned self] in
                guard let character else { return "" }
                return source.preferCharacterJailbreak ? self.baseChatReplace(jsTrim(character.postHistoryInstructions)) : ""
            },
            "version": { character?.characterVersion ?? "" },
            "charDepthPrompt": { [unowned self] in
                guard let character else { return "" }
                return self.baseChatReplace(jsTrim(character.depthPrompt.prompt))
            },
            "creatorNotes": { [unowned self] in
                guard let character else { return "" }
                return self.baseChatReplace(jsTrim(character.creatorNotes))
            },
            "description": groupField("description") { [unowned self] in
                guard let character else { return "" }
                return self.baseChatReplace(jsTrim(character.description))
            },
            "personality": groupField("personality") { [unowned self] in
                guard let character else { return "" }
                return self.baseChatReplace(jsTrim(character.personality))
            },
            "scenario": groupField("scenario") { [unowned self] in
                guard let character else { return "" }
                let scenario = metadataText("scenario").isEmpty ? character.scenario : metadataText("scenario")
                return self.baseChatReplace(jsTrim(scenario))
            },
            "mesExamples": groupField("mesExamples") { [unowned self] in
                guard let character else { return "" }
                let examples = metadataText("mes_example").isEmpty ? character.exampleMessages : metadataText("mes_example")
                return self.baseChatReplace(jsTrim(examples))
            },
            "firstMessage": { [unowned self] in
                guard let character else { return "" }
                return self.baseChatReplace(jsTrim(character.firstMessage))
            },
        ]
        let fields = CharacterCardFields(resolvers: resolvers) { [unowned self] in
            character?.alternateGreetings.map { self.baseChatReplace(jsTrim($0)) } ?? []
        }
        cachedFields = fields
        return fields
    }

    /// Drops cached card fields (after the card or chat metadata changes).
    public func invalidateCardFields() {
        cachedFields = nil
    }

    /// `getGroupValue`.
    private func groupValue(override: String?, current: String, includeMuted: Bool, filterOutChar: Bool = false, user: String? = nil) -> String {
        if let override {
            return override
        }
        guard let members = groupMembers else {
            return filterOutChar ? (user ?? "") : current
        }
        return members
            .filter { includeMuted || !$0.muted }
            .filter { !filterOutChar || $0.name != current }
            .map(\.name)
            .joined(separator: ", ")
    }
}
