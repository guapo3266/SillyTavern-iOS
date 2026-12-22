import Foundation

/// The persona settings generation reads (`power_user`).
public struct PersonaSettings: Sendable, Equatable {
    public var description = ""
    /// 0 in prompt, 2 top of Author's Note, 3 bottom of it, 4 at depth, 9 none.
    public var position = 0
    public var depth = 2
    public var role = 0
    /// `persona_description_lorebook`.
    public var lorebook = ""

    public init() {}

    public init(settings: JSONObject) {
        let source = settings["power_user"]?.objectValue ?? JSONObject()
        description = source["persona_description"].map { $0.isNull ? "" : $0.jsString } ?? ""
        position = source["persona_description_position"].coalesce(0).jsNumber.finiteOr(0).boundedInt ?? 0
        depth = source["persona_description_depth"].coalesce(2).jsNumber.finiteOr(2).boundedInt ?? 2
        role = source["persona_description_role"].coalesce(0).jsNumber.finiteOr(0).boundedInt ?? 0
        lorebook = source["persona_description_lorebook"].map { $0.isNull ? "" : $0.jsString } ?? ""
    }
}

/// Everything a generation reads, captured at the moment it starts.
public struct GenerationInput {
    /// `normal`, `regenerate`, `swipe`, `continue`, `impersonate` or `quiet`.
    public var type = "normal"
    /// Text the user just sent (for `{{bias}}`); empty for regenerations.
    public var userInputText = ""
    public var quietPrompt = ""
    public var quietImage: String?
    public var character: TavernCharacter
    /// The chat as it stands, with the user's new message already appended.
    public var chat: [ChatMessage]
    public var chatMetadata: JSONObject
    public var userName: String
    /// settings.json (`power_user`, `world_info_settings`, `extension_settings`).
    public var settings: JSONObject
    public var chatCompletion: ChatCompletionSettings
    public var promptManager: PromptManagerState
    public var dryRun = false
    public var isGroup = false
    public var groupMembers: [(name: String, muted: Bool)]?
    public var groupOverrides: [String: String] = [:]
    public var groupMemberNames: [String] = []
    public var groupDepthPrompts: [(prompt: String, depth: Int, role: String)] = []
    public var groupCharacters: [TavernCharacter] = []
    public var vectorChatPrompt: ExtensionPrompt?
    public var vectorDataBankPrompt: ExtensionPrompt?

    public init(
        character: TavernCharacter,
        chat: [ChatMessage],
        chatMetadata: JSONObject,
        userName: String,
        settings: JSONObject,
        chatCompletion: ChatCompletionSettings,
        promptManager: PromptManagerState
    ) {
        self.character = character
        self.chat = chat
        self.chatMetadata = chatMetadata
        self.userName = userName
        self.settings = settings
        self.chatCompletion = chatCompletion
        self.promptManager = promptManager
    }
}

/// Services a generation calls into.
public struct GenerationServices {
    public var macros: MacroContext
    public var counter: ChatMessageTokenCounter
    public var regex: RegexScriptRunner
    public var loadWorld: (String) -> JSONObject?
    public var loadImage: ((String) -> InlineImage?)?
    public var random: () -> Double = { Double.random(in: 0..<1) }

    public init(macros: MacroContext, counter: ChatMessageTokenCounter, regex: RegexScriptRunner, loadWorld: @escaping (String) -> JSONObject?) {
        self.macros = macros
        self.counter = counter
        self.regex = regex
        self.loadWorld = loadWorld
    }
}

/// A generation ready to send.
public struct PreparedGeneration {
    public var request: ChatCompletionRequestPlan
    public var prompt: ChatCompletionResult
    /// `chat_metadata` after the scan (timed World Info effects, note defaults).
    public var chatMetadata: JSONObject
    /// The first message's text after its macros were substituted again, if it changed.
    public var firstMessageText: String?
    public var promptReasoning: PromptReasoning
    public var stoppingStrings: [String]
    public var worldInfo: WorldInfoResult
    /// The message being continued, for `continue`.
    public var cyclePrompt: String
    /// What the reply is appended to when continuing (`continue_mag`, without
    /// the reasoning prefix).
    public var continueMessage: String
    public var characterName: String
    public var model: String
}

/// The Chat Completion half of `Generate` in public/script.js: gathers the card,
/// chat, Author's Note, persona and World Info, assembles the prompt and builds
/// the request.
public enum GenerationPlanner {
    public static let generationTypeTriggers: Set<String> = ["normal", "continue", "impersonate", "swipe", "regenerate", "quiet"]

    public static func prepare(_ input: GenerationInput, services: GenerationServices) -> PreparedGeneration {
        let macros = services.macros
        let character = input.character
        let characterName = character.name
        let userName = input.userName
        let type = input.type
        let isContinue = type == "continue"
        let isImpersonate = type == "impersonate"
        let powerUser = input.settings["power_user"]?.objectValue ?? JSONObject()
        let persona = PersonaSettings(settings: input.settings)
        let noteSettings = AuthorsNoteSettings(settings: input.settings)
        let reasoningSettings = ReasoningSettings(settings: input.settings)
        let output = OutputSettings(settings: input.settings)
        let characterFileName = Self.fileName(of: character.avatar)
        var metadata = input.chatMetadata
        AuthorsNote.applyDefaults(to: &metadata, settings: noteSettings)

        macros.userName = userName
        macros.characterName = characterName
        macros.groupMembers = input.isGroup ? input.groupMembers : nil
        macros.collapseNewlines = powerUser["collapse_newlines"].isTruthy
        var cardSource = CharacterCardSource(character: character, chatMetadata: metadata, personaDescription: persona.description)
        cardSource.preferCharacterPrompt = powerUser["prefer_character_prompt"].coalesce(true).isTruthy
        cardSource.preferCharacterJailbreak = powerUser["prefer_character_jailbreak"].coalesce(true).isTruthy
        cardSource.groupOverrides = input.isGroup ? input.groupOverrides : [:]
        macros.cardSource = cardSource
        macros.state.chatMetadata = metadata
        let fields = macros.cardFields()
        let substitute: (String) -> String = { macros.substitute($0) }

        let quietPrompt = input.quietPrompt.isEmpty ? "" : macros.substitute(input.quietPrompt)
        let bias = Self.promptBias(input: input, powerUser: powerUser, substitute: substitute)

        var extensions = ExtensionPrompts()
        if input.isGroup, !input.groupDepthPrompts.isEmpty {
            for (index, item) in input.groupDepthPrompts.enumerated() {
                extensions.set(
                    ExtensionPrompts.Key.depthPrompt(index: index),
                    value: item.prompt,
                    position: .inChat,
                    depth: Double(item.depth),
                    scan: noteSettings.allowWIScan,
                    role: ExtensionPromptRole(name: .string(item.role)).rawValue
                )
            }
        } else {
            let depthPrompt = character.depthPrompt
            extensions.set(
                ExtensionPrompts.Key.depthPrompt,
                value: fields["charDepthPrompt"],
                position: .inChat,
                depth: Double(depthPrompt.depth),
                scan: noteSettings.allowWIScan,
                role: ExtensionPromptRole(name: .string(depthPrompt.role)).rawValue
            )
        }

        // The greeting reacts to changes in names and settings.
        var chat = input.chat
        var firstMessageText: String?
        if !input.isGroup, !chat.isEmpty {
            let substituted = macros.substitute(chat[0].text)
            if substituted != chat[0].text {
                firstMessageText = substituted
            }
            chat[0].text = substituted
        }

        var coreChat = chat.filter { !$0.isSystem }
        if type == "swipe", !coreChat.isEmpty {
            coreChat.removeLast()
        }
        for index in coreChat.indices {
            let message = coreChat[index]
            let depth = coreChat.count - index - (isContinue ? 2 : 1)
            let overrideName = (input.isGroup && !message.isUser) ? message.name : nil
            var text = services.regex.apply(message.text, placement: message.isUser ? .userInput : .aiOutput, characterOverride: overrideName, isPrompt: true, depth: depth)
            var titles: [String] = []
            let extra = message.extra
            if extra["append_title"].isTruthy, let title = extra["title"]?.stringValue, !title.isEmpty {
                titles.append(title)
            }
            for media in extra["media"]?.arrayValue ?? [] where media["append_title"]?.isTruthy ?? false {
                if let title = media["title"]?.stringValue, !title.isEmpty {
                    titles.append(title)
                }
            }
            if !titles.isEmpty {
                text += "\n\n" + titles.joined(separator: "\n\n")
            }
            coreChat[index].text = text
        }

        let promptReasoning = PromptReasoning(settings: reasoningSettings, substitute: substitute)
        for index in coreChat.indices.reversed() {
            let depth = coreChat.count - index - (isContinue ? 2 : 1)
            let isPrefix = isContinue && index == coreChat.count - 1
            let extra = coreChat[index].extra
            let reasoning = services.regex.apply(
                extra["reasoning"].map { $0.isNull ? "" : $0.jsString } ?? "",
                placement: .reasoning,
                isPrompt: true,
                depth: depth
            )
            let duration = extra["reasoning_duration"].flatMap { $0.isNull ? nil : $0.jsNumber }
            coreChat[index].text = promptReasoning.addToMessage(coreChat[index].text, reasoning: reasoning, isPrefix: isPrefix, duration: duration)
            if promptReasoning.isLimitReached {
                break
            }
        }

        let maxPromptTokens = input.chatCompletion.maxContext - input.chatCompletion.maxTokens
        var examples = Self.parseExamples(fields["mesExamples"])

        let note = AuthorsNote.floatingPrompt(metadata: metadata, chat: chat, characterFileName: characterFileName, settings: noteSettings)
        extensions.set(ExtensionPrompts.Key.authorsNote, note.prompt)

        let summarizeSettings = SummarizeSettings(settings: input.settings)
        let summaryPrompt = SummarizeLibrary.extensionPrompt(
            metadata: metadata,
            chat: chat,
            settings: summarizeSettings,
            substitute: substitute
        )
        extensions.set(ExtensionPrompts.Key.summary, summaryPrompt)

        if let vectorChatPrompt = input.vectorChatPrompt, !vectorChatPrompt.value.isEmpty {
            extensions.set(ExtensionPrompts.Key.vectors, vectorChatPrompt)
        }
        if let vectorDataBankPrompt = input.vectorDataBankPrompt, !vectorDataBankPrompt.value.isEmpty {
            extensions.set(ExtensionPrompts.Key.vectorsDataBank, vectorDataBankPrompt)
        }

        // World Info.
        let worldSettings = WorldInfoSettings(settings: input.settings)
        extensions.set(ExtensionPrompts.Key.quietPrompt, value: quietPrompt, position: .inPrompt, depth: 0, scan: true)
        if persona.position == 4, !persona.description.isEmpty {
            extensions.set(ExtensionPrompts.Key.personaDescription, value: persona.description, position: .inChat, depth: Double(persona.depth), scan: true, role: persona.role)
        }
        let includeNames = worldSettings.includeNames
        let chatForWI = coreChat.reversed().map { includeNames ? "\($0.name): \($0.text)" : $0.text }
        let loreCharacters = (input.isGroup && !input.groupCharacters.isEmpty) ? input.groupCharacters : [character]
        var characterWorlds: [String] = []
        for member in loreCharacters {
            if let world = member.world, !world.isEmpty, !characterWorlds.contains(world) {
                characterWorlds.append(world)
            }
            for extra in worldSettings.characterLore[Self.fileName(of: member.avatar)] ?? [] where !characterWorlds.contains(extra) {
                characterWorlds.append(extra)
            }
        }
        let chatWorld = metadata["world_info"]?.stringValue
        let entries = WorldInfoLibrary.sortedEntries(
            settings: worldSettings,
            characterWorlds: characterWorlds,
            chatWorld: chatWorld?.isEmpty == true ? nil : chatWorld,
            personaWorld: persona.lorebook.isEmpty ? nil : persona.lorebook,
            load: services.loadWorld
        )
        var scan = WorldInfoScanContext(
            messages: chatForWI,
            maxContext: maxPromptTokens,
            settings: worldSettings,
            entries: entries,
            timedEffects: metadata["timedWorldInfo"]?.objectValue ?? JSONObject(),
            countTokens: { services.counter.countText($0) },
            evaluateMacros: substitute,
            applyRegex: { text, depth in services.regex.apply(text, placement: .worldInfo, isPrompt: true, depth: depth) }
        )
        scan.isDryRun = input.dryRun
        scan.random = services.random
        scan.characterFileName = characterFileName
        scan.characterTagIDs = Self.tagIDs(for: character.avatar, settings: input.settings)
        scan.globalScanData.personaDescription = fields["persona"]
        scan.globalScanData.characterDescription = fields["description"]
        scan.globalScanData.characterPersonality = fields["personality"]
        scan.globalScanData.characterDepthPrompt = fields["charDepthPrompt"]
        scan.globalScanData.scenario = fields["scenario"]
        scan.globalScanData.creatorNotes = fields["creatorNotes"]
        scan.globalScanData.trigger = generationTypeTriggers.contains(type) ? type : "normal"
        scan.injectedPrompts = extensions.objectKeyOrder.compactMap { (key: String) -> String? in
            guard let prompt = extensions[key], prompt.scan, prompt.passesFilter else { return nil }
            let value = macros.substitute(prompt.value)
            return value.isEmpty ? nil : value
        }
        let (worldInfo, timedEffects) = WorldInfoScanner.scan(scan)
        metadata["timedWorldInfo"] = .object(timedEffects)
        extensions.set(ExtensionPrompts.Key.quietPrompt, value: "", position: .inPrompt, depth: 0, scan: true)

        for example in worldInfo.exampleEntries where !example.content.isEmpty {
            let parsed = Self.parseExamples(macros.baseChatReplace(example.content))
            if example.position == 0 {
                examples.insert(contentsOf: parsed, at: 0)
            } else {
                examples += parsed
            }
        }

        for entry in worldInfo.depthEntries {
            let depth = entry.depth ?? 4
            extensions.set(
                ExtensionPrompts.Key.worldInfoDepth(depth: depth, role: entry.role),
                value: entry.entries.joined(separator: "\n"),
                position: .inChat,
                depth: Double(depth),
                scan: false,
                role: entry.role
            )
        }
        for (name, values) in worldInfo.outlets {
            extensions.set(ExtensionPrompts.Key.worldInfoOutlet(name), value: values.joined(separator: "\n"), position: .none, depth: 0)
        }
        macros.state.outlets = worldInfo.outlets.mapValues { $0.joined(separator: "\n") }

        // World Info entries around the Author's Note, then the persona.
        var noteText = note.prompt.value
        if note.shouldAdd {
            noteText = Self.trimEdgeNewline(worldInfo.authorsNoteTop.joined(separator: "\n") + "\n" + noteText + "\n" + worldInfo.authorsNoteBottom.joined(separator: "\n"))
        }
        if !persona.description.isEmpty, persona.position != 9, [2, 3].contains(persona.position), note.shouldAdd {
            noteText = persona.position == 2 ? "\(persona.description)\n\(noteText)" : "\(noteText)\n\(persona.description)"
        }
        var updatedNote = note.prompt
        updatedNote.value = noteText
        extensions.set(ExtensionPrompts.Key.authorsNote, updatedNote)
        if persona.position == 4, !persona.description.isEmpty {
            extensions.set(ExtensionPrompts.Key.personaDescription, value: persona.description, position: .inChat, depth: Double(persona.depth), scan: true, role: persona.role)
        } else {
            extensions.set(ExtensionPrompts.Key.personaDescription, value: "", position: .inPrompt, depth: 0)
        }

        if powerUser["strip_examples"].isTruthy {
            examples = []
        }

        let settings = input.chatCompletion
        var assemblyInput = ChatCompletionInput()
        assemblyInput.charDescription = fields["description"]
        assemblyInput.charPersonality = fields["personality"]
        assemblyInput.scenario = fields["scenario"]
        assemblyInput.worldInfoBefore = worldInfo.before
        assemblyInput.worldInfoAfter = worldInfo.after
        assemblyInput.bias = bias
        assemblyInput.type = type
        assemblyInput.quietPrompt = quietPrompt
        assemblyInput.quietImage = input.quietImage
        assemblyInput.systemPromptOverride = fields["system"]
        assemblyInput.jailbreakPromptOverride = fields["jailbreak"]
        assemblyInput.extensionPrompts = extensions
        assemblyInput.messages = ChatHistoryFormatting.historyPrompts(
            from: coreChat,
            namesBehavior: settings.namesBehavior,
            isGroup: input.isGroup,
            userName: userName,
            defaultMediaDisplay: powerUser["media_display"]?.stringValue ?? "list"
        )
        assemblyInput.messageExamples = ChatHistoryFormatting.examplePrompts(
            from: examples,
            userName: userName,
            characterName: characterName,
            groupMemberNames: input.isGroup ? input.groupMemberNames : [],
            isGroup: input.isGroup
        )
        var cyclePrompt = isContinue ? (coreChat.last?.text ?? "") : ""
        var continueMessage = cyclePrompt
        // "Coping mechanism for OAI spacing": a continued message gets the postfix.
        if isContinue, !cyclePrompt.hasSuffix(" ") {
            cyclePrompt += input.chatCompletion.continuePostfix
            continueMessage += input.chatCompletion.continuePostfix
        }
        assemblyInput.cyclePrompt = cyclePrompt

        var environment = ChatCompletionEnvironment(
            settings: settings,
            promptManager: input.promptManager,
            counter: services.counter
        ) { text, original, dynamic in
            macros.substitute(text, original: original, dynamicMacros: dynamic)
        }
        environment.isGroup = input.isGroup
        environment.personaDescription = persona.description
        environment.personaDescriptionPosition = persona.position
        environment.pinExamples = powerUser["pin_examples"].isTruthy
        environment.imageInlining = settings.mediaInlining && Self.supportsImages(settings: settings)
        environment.loadImage = services.loadImage
        let prompt = ChatCompletionAssembler(environment: environment).assemble(assemblyInput, dryRun: input.dryRun)

        let model = settings.source == "deepseek" ? settings.deepSeekModel : settings.customModel
        let stoppingStrings = output.stoppingStrings(substitute: substitute)
        // A dry run keeps the prompt's sections apart, as ST does, but its
        // request is still the one a real generation would send.
        let showsSquash = input.dryRun && settings.squashSystemMessages
        var requestContext = ChatCompletionRequestContext(
            settings: settings,
            model: model,
            type: type,
            messages: showsSquash ? prompt.completion.squashedChat() : prompt.messages,
            names: PromptNames(
                charName: characterName,
                userName: userName,
                groupNames: input.isGroup ? input.groupMemberNames : []
            )
        )
        requestContext.stopStrings = Array(stoppingStrings.prefix(4))
        requestContext.substitute = substitute
        let request = ChatCompletionRequestBuilder.build(requestContext)
        _ = isImpersonate

        return PreparedGeneration(
            request: request,
            prompt: prompt,
            chatMetadata: metadata,
            firstMessageText: firstMessageText,
            promptReasoning: promptReasoning,
            stoppingStrings: stoppingStrings,
            worldInfo: worldInfo,
            cyclePrompt: cyclePrompt,
            continueMessage: promptReasoning.removePrefix(continueMessage),
            characterName: characterName,
            model: model
        )
    }

    // MARK: Helpers

    /// `parseMesExamples` for Chat Completion: blocks that each start with `<START>`.
    public static func parseExamples(_ text: String) -> [String] {
        guard !text.isEmpty, text != "<START>" else { return [] }
        var examples = text
        if !ChatHistoryFormatting.startsWith(examples, "<START>") {
            examples = "<START>\n" + jsTrim(examples)
        }
        guard let regex = JSRegex(pattern: "<START>", flags: "gi") else { return [] }
        var blocks: [String] = []
        let units = Array(examples.utf16)
        let matches = regex.matches(in: examples)
        for (index, match) in matches.enumerated() {
            let start = match.offset + match.length
            let end = index + 1 < matches.count ? matches[index + 1].offset : units.count
            let block = String(decoding: units[start..<end], as: UTF16.self)
            blocks.append("<START>\n" + jsTrim(block) + "\n")
        }
        return blocks
    }

    /// `getBiasStrings`: the "start reply with" text for this generation.
    static func promptBias(input: GenerationInput, powerUser: JSONObject, substitute: (String) -> String) -> String {
        guard input.type != "impersonate", input.type != "continue" else { return "" }
        var bias = ""
        let messageBias = extractMessageBias(input.userInputText)
        if input.userInputText.isEmpty {
            for (index, message) in input.chat.enumerated().reversed() {
                if input.type == "swipe", index == input.chat.count - 1 {
                    continue
                }
                let isNarrator = message.extra["type"]?.stringValue == "narrator"
                if message.isUser || message.isSystem || isNarrator {
                    if let stored = message.extra["bias"]?.stringValue, !jsTrim(stored).isEmpty {
                        bias = stored
                    }
                    break
                }
            }
        }
        let userPromptBias = powerUser["user_prompt_bias"].map { $0.isNull ? "" : $0.jsString } ?? ""
        let chosen = !messageBias.isEmpty ? messageBias : (!bias.isEmpty ? bias : userPromptBias)
        return substitute(chosen)
    }

    /// `extractMessageBias`: `{{bias "text"}}` blocks in a message.
    public static func extractMessageBias(_ message: String) -> String {
        guard !message.isEmpty else { return "" }
        var found: [String] = []
        _ = RegexHelper.replace(#"\{\{bias\s+(?:"((?:[^"\\]|\\.)*)"|'((?:[^'\\]|\\.)*)')\s*\}\}"#, in: message) { groups in
            found.append(groups[1] ?? groups[2] ?? "")
            return ""
        }
        return found.isEmpty ? "" : " " + found.joined(separator: " ")
    }

    /// Avatar file name without its extension (`getCharaFilename`).
    public static func fileName(of avatar: String) -> String {
        guard let dot = avatar.lastIndex(of: "."), dot != avatar.startIndex else { return avatar }
        return String(avatar[..<dot])
    }

    /// The character's tag ids from `tag_map`.
    static func tagIDs(for avatar: String, settings: JSONObject) -> [String] {
        settings["tag_map"]?[avatar]?.arrayValue?.map(\.jsString) ?? []
    }

    /// `.replace(/(^\n)|(\n$)/g, '')`.
    static func trimEdgeNewline(_ text: String) -> String {
        var result = text
        if result.hasPrefix("\n") { result.removeFirst() }
        if result.hasSuffix("\n") { result.removeLast() }
        return result
    }

    /// `isImageInliningSupported` for the app's sources.
    public static func supportsImages(settings: ChatCompletionSettings) -> Bool {
        switch settings.source {
        case "custom": return true
        case "deepseek": return settings.deepSeekModel.contains("deepseek-v4-flash-vision-exp")
        default: return false
        }
    }
}
