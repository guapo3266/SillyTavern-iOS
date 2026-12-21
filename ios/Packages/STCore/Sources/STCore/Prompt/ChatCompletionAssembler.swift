import Foundation

/// A chat message ready for prompt assembly (one entry of `setOpenAIMessages`).
public struct ChatHistoryPrompt: Sendable, Equatable {
    public var role: String
    public var content: String
    public var name: String?
    public var media: [ChatMediaItem]
    /// `"list"` sends every attachment, `"gallery"` only the selected one.
    public var mediaDisplay: String
    public var mediaIndex: Int
    /// Inserted by an in-chat injection rather than taken from the chat.
    public var injected: Bool

    public init(
        role: String,
        content: String,
        name: String? = nil,
        media: [ChatMediaItem] = [],
        mediaDisplay: String = "list",
        mediaIndex: Int = 0,
        injected: Bool = false
    ) {
        self.role = role
        self.content = content
        self.name = name
        self.media = media
        self.mediaDisplay = mediaDisplay
        self.mediaIndex = mediaIndex
        self.injected = injected
    }
}

/// An attachment of a chat message (`extra.media[]`).
public struct ChatMediaItem: Sendable, Equatable {
    public var url: String
    /// `image`, `video` or `audio`; missing means image.
    public var type: String

    public init(url: String, type: String = "image") {
        self.url = url
        self.type = type
    }
}

/// One message of a dialogue example block.
public struct ExampleMessage: Sendable, Equatable {
    public var role: String
    public var content: String
    /// `example_user` or `example_assistant`.
    public var name: String

    public init(role: String, content: String, name: String) {
        self.role = role
        self.content = content
        self.name = name
    }
}

/// An image read for inlining, already as a data URL.
public struct InlineImage: Sendable {
    public var dataURL: String
    public var width: Int?
    public var height: Int?

    public init(dataURL: String, width: Int?, height: Int?) {
        self.dataURL = dataURL
        self.width = width
        self.height = height
    }
}

/// What a generation passes to prompt assembly (the argument of `prepareOpenAIMessages`).
public struct ChatCompletionInput {
    public var charDescription = ""
    public var charPersonality = ""
    public var scenario = ""
    public var worldInfoBefore = ""
    public var worldInfoAfter = ""
    public var bias: String?
    /// `normal`, `regenerate`, `swipe`, `continue`, `impersonate` or `quiet`.
    public var type = "normal"
    public var quietPrompt: String?
    /// Data URL of an image for the quiet prompt.
    public var quietImage: String?
    /// The message being continued.
    public var cyclePrompt: String?
    /// The character's own main prompt.
    public var systemPromptOverride: String?
    /// The character's own post-history instructions.
    public var jailbreakPromptOverride: String?
    /// Chat history, newest first, as `setOpenAIMessages` returns it.
    public var messages: [ChatHistoryPrompt] = []
    public var messageExamples: [[ExampleMessage]] = []
    public var extensionPrompts = ExtensionPrompts()

    public init() {}
}

/// Settings and services prompt assembly depends on.
public struct ChatCompletionEnvironment {
    /// `substituteParams(text, { original, dynamicMacros })`. Must return `""` for
    /// empty or missing text.
    public typealias Substitute = (_ text: String?, _ original: String?, _ dynamicMacros: [String: String]) -> String

    public var settings: ChatCompletionSettings
    public var promptManager: PromptManagerState
    public var counter: ChatTokenCounting
    public var substitute: Substitute
    public var isGroup = false
    /// `power_user.persona_description`.
    public var personaDescription = ""
    /// `power_user.persona_description_position`.
    public var personaDescriptionPosition = 0
    /// `power_user.pin_examples`.
    public var pinExamples = false
    /// Whether the model accepts images (`isImageInliningSupported`).
    public var imageInlining = false
    /// Reads an attachment URL for inlining; `nil` skips the image.
    public var loadImage: ((String) -> InlineImage?)?

    public init(
        settings: ChatCompletionSettings,
        promptManager: PromptManagerState,
        counter: ChatTokenCounting,
        substitute: @escaping Substitute
    ) {
        self.settings = settings
        self.promptManager = promptManager
        self.counter = counter
        self.substitute = substitute
    }
}

/// The assembled prompt.
public struct ChatCompletionResult {
    /// The `messages` array for the request.
    public var messages: [JSONObject]
    /// Why assembly stopped early, if it did. The messages are still usable.
    public var error: ChatCompletionError?
    /// The tree as assembled, for showing what went where.
    public var completion: ChatCompletion
}

/// Builds the Chat Completion `messages` array (`prepareOpenAIMessages` and the
/// functions it calls in `public/scripts/openai.js`).
public struct ChatCompletionAssembler {
    public var environment: ChatCompletionEnvironment

    public init(environment: ChatCompletionEnvironment) {
        self.environment = environment
    }

    private var settings: ChatCompletionSettings { environment.settings }
    private var counter: ChatTokenCounting { environment.counter }

    private func substitute(_ text: String?, original: String? = nil, dynamic: [String: String] = [:]) -> String {
        environment.substitute(text, original, dynamic)
    }

    /// `promptManager.preparePrompt`: a copy with macros substituted.
    private func prepare(_ prompt: PromptDefinition, original: String? = nil) -> PromptDefinition {
        var prepared = prompt
        prepared.content = substitute(prompt.content, original: original)
        return prepared
    }

    /// `prepareOpenAIMessages`.
    public func assemble(_ input: ChatCompletionInput, dryRun: Bool = false) -> ChatCompletionResult {
        let completion = ChatCompletion(counter: counter)
        completion.setTokenBudget(context: settings.maxContext, response: settings.maxTokens)
        var failure: ChatCompletionError?
        do {
            let prompts = preparePrompts(input)
            try populate(completion, prompts: prompts, input: input)
        } catch let error as ChatCompletionError {
            failure = error
        } catch {
            failure = nil
        }
        guard settings.squashSystemMessages else {
            return ChatCompletionResult(messages: completion.chat(), error: failure, completion: completion)
        }
        // A dry run keeps the prompt's sections apart, as ST does, but its
        // messages are still the ones a real generation would send.
        if dryRun {
            return ChatCompletionResult(messages: completion.squashedChat(), error: failure, completion: completion)
        }
        completion.squashSystemMessages()
        return ChatCompletionResult(messages: completion.chat(), error: failure, completion: completion)
    }

    // MARK: preparePromptsForChatCompletion

    func preparePrompts(_ input: ChatCompletionInput) -> PromptCollection {
        let scenarioText = !input.scenario.isEmpty && !settings.scenarioFormat.isEmpty
            ? substitute(settings.scenarioFormat)
            : input.scenario
        let personalityText = !input.charPersonality.isEmpty && !settings.personalityFormat.isEmpty
            ? substitute(settings.personalityFormat)
            : input.charPersonality
        let groupNudge = substitute(settings.groupNudgePrompt)
        let impersonation = settings.impersonationPrompt.isEmpty ? "" : substitute(settings.impersonationPrompt)

        var systemPrompts: [PromptDefinition] = [
            PromptDefinition(identifier: "worldInfoBefore", role: "system", content: Self.formatWorldInfo(input.worldInfoBefore, format: settings.worldInfoFormat)),
            PromptDefinition(identifier: "worldInfoAfter", role: "system", content: Self.formatWorldInfo(input.worldInfoAfter, format: settings.worldInfoFormat)),
            PromptDefinition(identifier: "charDescription", role: "system", content: input.charDescription),
            PromptDefinition(identifier: "charPersonality", role: "system", content: personalityText),
            PromptDefinition(identifier: "scenario", role: "system", content: scenarioText),
            PromptDefinition(identifier: "impersonate", role: "system", content: impersonation),
            PromptDefinition(identifier: "quietPrompt", role: "system", content: input.quietPrompt),
            PromptDefinition(identifier: "groupNudge", role: "system", content: groupNudge),
            PromptDefinition(identifier: "bias", role: "assistant", content: input.bias),
        ]

        let extensions = input.extensionPrompts
        func known(_ key: String, identifier: String, roleFromPrompt: Bool) {
            guard let prompt = extensions[key], !prompt.value.isEmpty else { return }
            systemPrompts.append(PromptDefinition(
                identifier: identifier,
                role: roleFromPrompt ? Self.promptRole(prompt.role) : "system",
                content: prompt.value,
                position: Self.promptPosition(prompt.position)
            ))
        }
        known(ExtensionPrompts.Key.summary, identifier: "summary", roleFromPrompt: true)
        known(ExtensionPrompts.Key.authorsNote, identifier: "authorsNote", roleFromPrompt: true)
        known(ExtensionPrompts.Key.vectors, identifier: "vectorsMemory", roleFromPrompt: false)
        known(ExtensionPrompts.Key.vectorsDataBank, identifier: "vectorsDataBank", roleFromPrompt: true)
        known(ExtensionPrompts.Key.smartContext, identifier: "smartContext", roleFromPrompt: false)

        if !environment.personaDescription.isEmpty, environment.personaDescriptionPosition == 0 {
            systemPrompts.append(PromptDefinition(identifier: "personaDescription", role: "system", content: environment.personaDescription))
        }

        let knownKeys: Set<String> = [
            ExtensionPrompts.Key.summary, ExtensionPrompts.Key.authorsNote, ExtensionPrompts.Key.vectors,
            ExtensionPrompts.Key.vectorsDataBank, ExtensionPrompts.Key.smartContext,
            ExtensionPrompts.Key.personaDescription, ExtensionPrompts.Key.quietPrompt, ExtensionPrompts.Key.depthPrompt,
        ]
        for key in extensions.objectKeyOrder where !knownKeys.contains(key) {
            guard let prompt = extensions[key], !prompt.value.isEmpty else { continue }
            guard prompt.position == ExtensionPromptPosition.beforePrompt.rawValue
                    || prompt.position == ExtensionPromptPosition.inPrompt.rawValue else { continue }
            guard prompt.passesFilter else { continue }
            systemPrompts.append(PromptDefinition(
                identifier: Self.replacingNonWordCharacters(key),
                role: Self.promptRole(prompt.role),
                content: prompt.value,
                position: Self.promptPosition(prompt.position),
                isExtension: true
            ))
        }

        var prompts = environment.promptManager.collection(generationType: input.type) { prepare($0) }

        for var prompt in systemPrompts {
            if let stored = prompts.get(prompt.identifier) {
                prompt.injectionPosition = stored.injectionPosition ?? prompt.injectionPosition
                prompt.injectionDepth = stored.injectionDepth ?? prompt.injectionDepth
                prompt.injectionOrder = stored.injectionOrder
                prompt.role = stored.role ?? prompt.role
            }
            let prepared = prepare(prompt)
            let index = prompts.index(prompt.identifier)
            if index != -1 {
                prompts.set(prepared, at: index)
            } else {
                prompts.add(prepared)
            }
        }

        applyOverride(input.systemPromptOverride, to: "main", in: &prompts)
        applyOverride(input.jailbreakPromptOverride, to: "jailbreak", in: &prompts)
        return prompts
    }

    /// A character's own main prompt or post-history instructions replace the
    /// preset's, with `{{original}}` standing for the preset's text.
    private func applyOverride(_ override: String?, to identifier: String, in prompts: inout PromptCollection) {
        guard let override, !override.isEmpty, var prompt = prompts.get(identifier), !prompt.forbidOverrides,
              !environment.promptManager.isDisabled(identifier) else {
            return
        }
        let original = prompt.content
        prompt.content = override
        prompts.override(prepare(prompt, original: original ?? ""), at: prompts.index(identifier))
    }

    // MARK: populateChatCompletion

    func populate(_ completion: ChatCompletion, prompts: PromptCollection, input: ChatCompletionInput) throws {
        let manager = environment.promptManager

        func addToCompletion(_ source: String) throws {
            guard let prompt = prompts.get(source) else { return }
            if manager.isDisabled(source), source != "main" { return }
            if prompt.isAbsolute { return }
            let collection = MessageCollection(source)
            collection.add(PromptMessage.from(prompt, counter: counter))
            try completion.add(collection, at: prompts.index(source))
        }

        // Every reply is primed with <|start|>assistant<|message|>.
        completion.reserveBudget(3)
        for identifier in ["worldInfoBefore", "main", "worldInfoAfter", "charDescription", "charPersonality", "scenario", "personaDescription"] {
            try addToCompletion(identifier)
        }

        completion.overriddenPrompts = prompts.overriddenPrompts
        let controlPrompts = MessageCollection("controlPrompts")
        if input.type == "impersonate", let prompt = prompts.get("impersonate") {
            controlPrompts.add(PromptMessage.from(prompt, counter: counter))
        }
        if let prompt = prompts.get("quietPrompt") {
            let message = PromptMessage.from(prompt, counter: counter)
            if message.content.isTruthy {
                if environment.imageInlining, let image = input.quietImage, !image.isEmpty {
                    inline(image, into: message)
                }
                controlPrompts.add(message)
            }
        }
        completion.reserveBudget(controlPrompts.tokens)

        let userRelative = prompts.prompts
            .filter { $0.systemPrompt == false && !$0.isAbsolute }
            .map(\.identifier)
        var absolutePrompts = prompts.prompts.filter(\.isAbsolute)

        for identifier in ["nsfw", "jailbreak"] + userRelative {
            try addToCompletion(identifier)
        }
        if prompts.has("enhanceDefinitions") {
            try addToCompletion("enhanceDefinitions")
        }
        if let bias = input.bias, !jsTrim(bias).isEmpty {
            try addToCompletion("bias")
        }

        func injectToMain(_ prompt: PromptDefinition, position: String) throws {
            if completion.has("main") {
                let message = PromptMessage.from(prompt, counter: counter)
                switch position {
                case "start": try completion.insert(message, into: "main", at: .start)
                case "end": try completion.insert(message, into: "main", at: .end)
                default: break
                }
            } else if let mainIndex = absolutePrompts.firstIndex(where: { $0.identifier == "main" }) {
                // Without a relative main prompt, attach to the in-chat main prompt instead.
                let main = absolutePrompts[mainIndex]
                var copy = prompt
                copy.role = main.role
                copy.injectionPosition = main.injectionPosition
                copy.injectionDepth = main.injectionDepth
                copy.injectionOrder = main.injectionOrder
                absolutePrompts.insert(copy, at: position == "end" ? mainIndex + 1 : mainIndex)
            }
        }

        for key in ["summary", "authorsNote", "vectorsMemory", "vectorsDataBank", "smartContext"] {
            if let prompt = prompts.get(key), let position = prompt.position, !position.isEmpty {
                try injectToMain(prompt, position: position)
            }
        }
        for prompt in prompts.prompts where prompt.isExtension {
            if let position = prompt.position, !position.isEmpty {
                try injectToMain(prompt, position: position)
            }
        }

        var messages = input.messages
        if input.type == "continue", settings.continuePrefill, !messages.isEmpty {
            // The message being continued becomes the last one, outside the history.
            let continued = messages.removeFirst()
            let continueMessage = PromptMessage.create(role: continued.role, content: continued.content.isEmpty ? "" : continued.content, identifier: "continuePrefill", counter: counter)
            if let name = continued.name, !name.isEmpty, settings.namesBehavior == .completion {
                continueMessage.setName(PromptManagerState.sanitizeName(name), counter: counter)
            }
            controlPrompts.add(continueMessage)
            completion.reserveBudget(continueMessage.tokens)
        }

        messages = injectInChatPrompts(absolutePrompts, into: messages, extensions: input.extensionPrompts)

        if environment.pinExamples {
            try populateDialogueExamples(completion, prompts: prompts, examples: input.messageExamples)
            try populateChatHistory(completion, prompts: prompts, messages: messages, input: input)
        } else {
            try populateChatHistory(completion, prompts: prompts, messages: messages, input: input)
            try populateDialogueExamples(completion, prompts: prompts, examples: input.messageExamples)
        }

        completion.freeBudget(controlPrompts.tokens)
        if !controlPrompts.items.isEmpty {
            try completion.add(controlPrompts)
        }
    }

    // MARK: populationInjectionPrompts

    /// Inserts in-chat prompts at their depth. Takes and returns different orders,
    /// as SillyTavern does: newest first in, oldest first out.
    func injectInChatPrompts(_ prompts: [PromptDefinition], into newestFirst: [ChatHistoryPrompt], extensions: ExtensionPrompts) -> [ChatHistoryPrompt] {
        let maxDepth = 10_000
        var messages = newestFirst
        var totalInserted = 0
        let roles: [(name: String, value: Int)] = [("system", 0), ("user", 1), ("assistant", 2)]

        // SillyTavern walks every depth up to 10 000; only depths with something
        // to inject can produce messages, so visit just those.
        var depths = extensions.inChatDepths
        for prompt in prompts where prompt.content.map({ !$0.isEmpty }) ?? false {
            if let depth = prompt.injectionDepth.flatMap({ Int(exactly: $0) }) {
                depths.insert(depth)
            }
        }

        for depth in depths.filter({ (0...maxDepth).contains($0) }).sorted() {
            let depthPrompts = prompts.filter {
                $0.injectionDepth == Double(depth) && ($0.content.map { !$0.isEmpty } ?? false)
            }
            var groups: [String: [PromptDefinition]] = ["100": []]
            for prompt in depthPrompts {
                groups[prompt.injectionOrderKey, default: []].append(prompt)
            }
            let orders = groups.keys.sorted { JSNumberFormat.parse($0) > JSNumberFormat.parse($1) }

            var roleMessages: [ChatHistoryPrompt] = []
            for order in orders {
                let orderPrompts = groups[order] ?? []
                for role in roles {
                    let rolePrompts = orderPrompts
                        .filter { $0.role == role.name }
                        .map { $0.content ?? "" }
                        .joined(separator: "\n")
                    let extensionPrompt = order == "100"
                        ? extensions.prompt(position: .inChat, depth: depth, separator: "\n", role: role.value, wrap: false) { substitute($0) }
                        : ""
                    let joint = [rolePrompts, extensionPrompt]
                        .filter { !$0.isEmpty }
                        .map(jsTrim)
                        .joined(separator: "\n")
                    if !joint.isEmpty {
                        roleMessages.append(ChatHistoryPrompt(role: role.name, content: joint, injected: true))
                    }
                }
            }
            if !roleMessages.isEmpty {
                let index = min(depth + totalInserted, messages.count)
                messages.insert(contentsOf: roleMessages, at: index)
                totalInserted += roleMessages.count
            }
        }
        return messages.reversed()
    }

    // MARK: populateChatHistory

    func populateChatHistory(_ completion: ChatCompletion, prompts: PromptCollection, messages input: [ChatHistoryPrompt], input request: ChatCompletionInput) throws {
        guard prompts.has("chatHistory") else { return }
        var messages = input
        try completion.add(MessageCollection("chatHistory"), at: prompts.index("chatHistory"))

        let newChat = environment.isGroup ? settings.newGroupChatPrompt : settings.newChatPrompt
        let newChatMessage = PromptMessage.create(role: "system", content: substitute(newChat), identifier: "newMainChat", counter: counter)
        completion.reserveBudget(newChatMessage.tokens)

        var groupNudgeMessage: PromptMessage?
        if environment.isGroup, request.type != "impersonate", let prompt = prompts.get("groupNudge") {
            let message = PromptMessage.from(prompt, counter: counter)
            completion.reserveBudget(message.tokens)
            groupNudgeMessage = message
        }

        var continueCollection: MessageCollection?
        if request.type == "continue", let cycle = request.cyclePrompt, !cycle.isEmpty, !settings.continuePrefill {
            let collection = MessageCollection("continueNudge")
            if let index = messages.lastIndex(where: { !$0.injected }) {
                let continued = messages.remove(at: index)
                let prompt = PromptDefinition(identifier: "", role: continued.role, content: continued.content, name: continued.name)
                collection.add(PromptMessage.from(prepare(prompt), counter: counter))
            }
            let nudgeText = substitute(settings.continueNudgePrompt, dynamic: ["lastChatMessage": jsTrim(cycle)])
            let nudge = PromptDefinition(identifier: "continueNudge", role: "system", content: nudgeText, systemPrompt: true)
            collection.add(PromptMessage.from(prepare(nudge), counter: counter))
            completion.reserveBudget(collection.tokens)
            continueCollection = collection
        }

        let sendIfEmpty = settings.sendIfEmpty
        let replacement = PromptMessage.create(role: "user", content: sendIfEmpty, identifier: "emptyUserMessageReplacement", counter: counter)
        if let last = messages.last, last.role == "assistant", !sendIfEmpty.isEmpty, completion.canAfford(replacement) {
            try completion.insert(replacement, into: "chatHistory")
        }

        let count = messages.count
        for (index, chatPrompt) in messages.reversed().enumerated() {
            let prompt = PromptDefinition(
                identifier: "chatHistory-\(count - index)",
                role: chatPrompt.role,
                content: chatPrompt.content,
                name: chatPrompt.name
            )
            let message = PromptMessage.from(prepare(prompt), counter: counter)
            if settings.namesBehavior == .completion, let name = prompt.name, !name.isEmpty {
                let valid = PromptManagerState.isValidName(name) ? name : PromptManagerState.sanitizeName(name)
                message.setName(valid, counter: counter)
            }

            if !chatPrompt.media.isEmpty {
                if chatPrompt.mediaDisplay == "list" {
                    for media in chatPrompt.media {
                        inline(media, into: message)
                    }
                } else if chatPrompt.mediaDisplay == "gallery", chatPrompt.media.indices.contains(chatPrompt.mediaIndex) {
                    inline(chatPrompt.media[chatPrompt.mediaIndex], into: message)
                }
            }

            guard completion.canAfford(message) else { break }
            try completion.insertAtStart(message, into: "chatHistory")
        }

        completion.freeBudget(newChatMessage.tokens)
        try completion.insertAtStart(newChatMessage, into: "chatHistory")

        if let groupNudgeMessage {
            completion.freeBudget(groupNudgeMessage.tokens)
            try completion.insertAtEnd(groupNudgeMessage, into: "chatHistory")
        }

        if let continueCollection {
            completion.freeBudget(continueCollection.tokens)
            try completion.add(continueCollection, at: -1)
        }
    }

    private func inline(_ media: ChatMediaItem, into message: PromptMessage) {
        guard !media.url.isEmpty, environment.imageInlining else { return }
        let type = media.type.isEmpty ? "image" : media.type
        guard type == "image" else { return }
        inline(media.url, into: message)
    }

    private func inline(_ url: String, into message: PromptMessage) {
        guard let image = environment.loadImage?(url) else { return }
        message.addImage(dataURL: image.dataURL, width: image.width, height: image.height, quality: settings.inlineImageQuality)
    }

    // MARK: populateDialogueExamples

    func populateDialogueExamples(_ completion: ChatCompletion, prompts: PromptCollection, examples: [[ExampleMessage]]) throws {
        guard prompts.has("dialogueExamples") else { return }
        try completion.add(MessageCollection("dialogueExamples"), at: prompts.index("dialogueExamples"))
        guard !examples.isEmpty else { return }

        let separator = PromptMessage.create(role: "system", content: substitute(settings.newExampleChatPrompt), identifier: "newChat", counter: counter)
        for (dialogueIndex, dialogue) in examples.enumerated() {
            let messages = dialogue.enumerated().map { pair -> PromptMessage in
                let (promptIndex, example) = pair
                let message = PromptMessage.create(role: "system", content: example.content, identifier: "dialogueExamples \(dialogueIndex)-\(promptIndex)", counter: counter)
                message.setName(example.name, counter: counter)
                return message
            }
            guard completion.canAffordAll([separator] + messages) else { break }
            try completion.insert(separator, into: "dialogueExamples")
            for message in messages {
                try completion.insert(message, into: "dialogueExamples")
            }
        }
    }

    // MARK: Helpers

    /// `getPromptPosition`: before the story string is `start`, after it is `end`.
    static func promptPosition(_ position: Int) -> String? {
        switch position {
        case ExtensionPromptPosition.beforePrompt.rawValue: "start"
        case ExtensionPromptPosition.inPrompt.rawValue: "end"
        default: nil
        }
    }

    /// `getPromptRole`.
    static func promptRole(_ role: Int) -> String {
        (ExtensionPromptRole(rawValue: role) ?? .system).chatRole
    }

    /// `key.replace(/\W/g, '_')`.
    static func replacingNonWordCharacters(_ text: String) -> String {
        var output: [UInt16] = []
        for unit in text.utf16 {
            let isWord = (0x30...0x39).contains(unit) || (0x41...0x5A).contains(unit) || (0x61...0x7A).contains(unit) || unit == 0x5F
            output.append(isWord ? unit : 0x5F)
        }
        return String(decoding: output, as: UTF16.self)
    }

    /// `formatWorldInfo`: wraps World Info text in the `{0}` template.
    public static func formatWorldInfo(_ value: String, format: String) -> String {
        guard !value.isEmpty else { return "" }
        guard !jsTrim(format).isEmpty else { return value }
        return RegexHelper.replace(#"\{(\d+)\}"#, in: format) { groups in
            groups[1] == "0" ? value : (groups[0] ?? "")
        }
    }
}
