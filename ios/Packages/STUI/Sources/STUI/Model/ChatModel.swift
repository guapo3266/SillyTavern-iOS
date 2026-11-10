import Foundation
import Observation
import STCore
import STPlatform

/// One open chat with a character, and the generations that write into it.
@MainActor
@Observable
public final class ChatModel {
    public let app: AppModel
    public private(set) var character: TavernCharacter
    public private(set) var chatName: String
    public private(set) var file: ChatFile
    public var draft = ""
    public private(set) var isGenerating = false
    /// The message receiving the stream, if any.
    public private(set) var streamingIndex: Int?
    public private(set) var reasoningPhase: ReasoningPhase = .none
    public var errorMessage: String?
    public var personaChoices: [String] = []

    @ObservationIgnored private var generation: Task<Void, Never>?
    @ObservationIgnored private let displayMacros: MacroContext
    @ObservationIgnored private var displayCache: [Int: (source: String, display: String)] = [:]
    @ObservationIgnored private var displayIdentity: (name: String, persona: PersonaSettings)?
    @ObservationIgnored private var generatingPersonaAvatar: String?
    @ObservationIgnored private var displayMetadata: JSONObject?
    @ObservationIgnored private var chatWriter: ChatWriter?
    @ObservationIgnored private var saveRevision = 0

    public var messages: [ChatMessage] { file.messages }

    public init(app: AppModel, character: TavernCharacter) {
        self.app = app
        self.character = character
        displayMacros = MacroContext(engine: app.engine, state: MacroState(), userName: app.userName, characterName: character.name, cardSource: CharacterCardSource(character: character))
        let store = app.store
        chatWriter = store.map { ChatWriter(store: $0) }
        let chats = store?.listChats(avatar: character.avatar) ?? []
        let preferred = character.currentChat.flatMap { name in chats.first { $0.fileName == name || $0.fileName == "\(name).jsonl" } }
        if let info = preferred ?? chats.first, let store, let loaded = try? store.loadChat(avatar: character.avatar, chat: info.fileID) {
            chatName = info.fileID
            file = loaded
        } else {
            chatName = ChatFactory.newChatName(characterName: character.name)
            file = ChatFactory.newChat(for: character)
            save()
        }
        displayMacros.state.chatMetadata = file.metadata
    }

    // MARK: Display

    /// The text as SillyTavern shows it: macros in the greeting, Markdown-only
    /// regex scripts and the display fixes for unbalanced `*` and quotes.
    public func displayText(at index: Int) -> String {
        guard file.messages.indices.contains(index) else { return "" }
        refreshPersonaDisplay()
        let message = file.messages[index]
        if let cached = displayCache[index], cached.source == message.text {
            return cached.display
        }
        var text = message.text
        if index == 0, !message.isUser, !message.isSystem {
            text = displayMacros.substitute(text, name2Override: message.name)
        }
        let placement: RegexPlacement = message.isUser ? .userInput : .aiOutput
        text = regexRunner(macros: displayMacros).apply(text, placement: placement, characterOverride: message.name, isMarkdown: true)
        text = MessageCleanup.fixMarkdown(text, forDisplay: true)
        displayCache[index] = (message.text, text)
        return text
    }

    // MARK: Actions

    public var personaAvatar: String { app.personaLibrary.selectedAvatar }

    public func activatePersona() {
        if isGenerating {
            if let generatingPersonaAvatar { app.selectPersona(generatingPersonaAvatar) }
            return
        }
        var metadata = file.metadata
        personaChoices = app.loadPersonaForChat(character: character.avatar, metadata: &metadata)
        if metadata != file.metadata { file.metadata = metadata; save() }
        refreshPersonaDisplay()
    }

    public func selectPersona(_ avatar: String) {
        guard !isGenerating else { return }
        personaChoices = []
        var metadata = file.metadata
        app.selectPersona(avatar, metadata: &metadata)
        if metadata != file.metadata { file.metadata = metadata; save() }
        refreshPersonaDisplay()
    }

    public func setPersonaLock(_ locked: Bool) {
        guard !isGenerating else { return }
        if locked, !app.personaAvatars.contains(personaAvatar) { return }
        var metadata = file.metadata
        metadata["persona"] = locked ? .string(personaAvatar) : nil
        file.metadata = metadata
        save()
    }

    public func messagePersonaAvatar(_ message: ChatMessage) -> String {
        message.forceAvatar.flatMap(PersonaLibrary.avatarName(from:)) ?? personaAvatar
    }

    public func refreshPersonaDisplay() {
        let name = app.userName
        let persona = PersonaSettings(settings: app.settings)
        guard displayIdentity?.name != name || displayIdentity?.persona != persona || displayMetadata != file.metadata else { return }
        displayIdentity = (name, persona)
        displayMetadata = file.metadata
        displayMacros.userName = name
        displayMacros.cardSource.personaDescription = persona.description
        displayMacros.cardSource.chatMetadata = file.metadata
        displayMacros.state.chatMetadata = file.metadata
        displayMacros.state.chat = file.messages
        displayCache.removeAll()
    }

    /// An edit changes future prompts and display macros without reopening the
    /// chat or replacing its existing messages and swipes.
    public func updateCharacter(_ updated: TavernCharacter) {
        guard updated.avatar == character.avatar, updated != character else { return }
        character = updated
        displayMacros.characterName = updated.name
        displayMacros.cardSource.character = updated
        displayCache.removeAll()
    }

    public var canSend: Bool { !isGenerating }

    public func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isGenerating, let connection = generationConnection() else { return }
        draft = ""
        if !text.isEmpty {
            var message = ChatMessage(name: app.userName, isUser: true, text: text)
            if app.settings["power_user"]?["personas"]?[personaAvatar] != nil {
                message.raw["force_avatar"] = .string(PersonaLibrary.avatarReference(personaAvatar))
            }
            let bias = GenerationPlanner.extractMessageBias(text)
            if !bias.isEmpty {
                var extra = message.extra
                extra["bias"] = .string(bias)
                message.extra = extra
            }
            file.messages.append(message)
            save()
        }
        generate(type: "normal", connection: connection, userInput: text)
    }

    public func regenerate() {
        guard !isGenerating, let connection = generationConnection() else { return }
        if let last = file.messages.last, !last.isUser, file.messages.count > 1 || last.swipes == nil {
            file.messages.removeLast()
        }
        generate(type: "regenerate", connection: connection)
    }

    public func continueLast() {
        guard !isGenerating, file.messages.last != nil, let connection = generationConnection() else { return }
        generate(type: "continue", connection: connection)
    }

    public func impersonate() {
        guard !isGenerating, let connection = generationConnection() else { return }
        generate(type: "impersonate", connection: connection)
    }

    /// Shows another swipe of the last message, generating a new one past the end.
    public func swipe(forward: Bool) {
        guard !isGenerating, let index = file.messages.indices.last, !file.messages[index].isUser else { return }
        var message = file.messages[index]
        let swipes = message.raw["swipes"]?.arrayValue ?? [.string(message.text)]
        let current = message.swipeID ?? 0
        if !forward {
            guard current > 0 else { return }
            select(swipe: current - 1, of: &message, swipes: swipes)
            file.messages[index] = message
            save()
            return
        }
        if current + 1 < swipes.count {
            select(swipe: current + 1, of: &message, swipes: swipes)
            file.messages[index] = message
            save()
            return
        }
        // Past the last swipe of the greeting there is nothing to generate.
        guard index > 0, let connection = generationConnection() else { return }
        message.raw["swipes"] = .array(swipes)
        if message.raw["swipe_info"] == nil {
            message.raw["swipe_info"] = .array(swipes.map { _ in ReplySession.swipeInfo(of: message) })
        }
        message.raw["swipe_id"] = .number(Double(swipes.count))
        message.text = ""
        file.messages[index] = message
        generate(type: "swipe", connection: connection)
    }

    /// `syncMesToSwipe`: the swipe's text, dates and extra become the message's.
    private func select(swipe index: Int, of message: inout ChatMessage, swipes: [JSONValue]) {
        message.raw["swipe_id"] = .number(Double(index))
        message.text = swipes[index].isNull ? "" : swipes[index].jsString
        if let info = message.raw["swipe_info"]?[index]?.objectValue {
            for key in ["send_date", "gen_started", "gen_finished"] {
                message.raw[key] = info[key]
            }
            if let extra = info["extra"]?.objectValue {
                message.extra = extra
            }
        }
    }

    public func delete(at index: Int) {
        guard !isGenerating, file.messages.indices.contains(index) else { return }
        file.messages.remove(at: index)
        displayCache.removeAll()
        save()
    }

    public func edit(at index: Int, text: String) {
        guard file.messages.indices.contains(index) else { return }
        var message = file.messages[index]
        message.text = text
        if let swipeID = message.swipeID, var swipes = message.raw["swipes"]?.arrayValue, swipes.indices.contains(swipeID) {
            swipes[swipeID] = .string(text)
            message.raw["swipes"] = .array(swipes)
        }
        file.messages[index] = message
        save()
    }

    public func stop() {
        generation?.cancel()
    }

    public func startNewChat() {
        guard !isGenerating else { return }
        chatName = ChatFactory.newChatName(characterName: character.name)
        file = ChatFactory.newChat(for: character)
        displayCache.removeAll()
        activatePersona()
        save()
    }

    /// A `chat_metadata` value (Author's Note fields use SillyTavern's keys).
    public func metadataValue(_ key: String) -> JSONValue? {
        file.metadata[key]
    }

    public func setMetadata(_ key: String, _ value: JSONValue) {
        var metadata = file.metadata
        metadata[key] = value
        file.metadata = metadata
        save()
    }

    public func chatList() -> [ChatInfo] {
        app.store?.listChats(avatar: character.avatar) ?? []
    }

    public func open(_ info: ChatInfo) {
        guard !isGenerating, let store = app.store, let loaded = try? store.loadChat(avatar: character.avatar, chat: info.fileID) else { return }
        chatName = info.fileID
        file = loaded
        displayCache.removeAll()
        activatePersona()
    }

    // MARK: Generation

    private func regexRunner(macros: MacroContext) -> RegexScriptRunner {
        let extensionSettings = app.settings["extension_settings"]?.objectValue ?? JSONObject()
        let scripts = RegexScriptRunner.collectScripts(
            extensionSettings: extensionSettings,
            presetAPI: "openai",
            presetName: nil,
            preset: nil,
            character: character
        )
        return RegexScriptRunner(scripts: scripts) { text, characterOverride, postProcess in
            macros.substitute(text, name2Override: characterOverride, postProcess: postProcess)
        }
    }

    private struct GenerationConnection {
        let settings: ChatCompletionSettings
        let wire: OpenAIChatWire
        let apiKey: String
        let model: String
    }

    private func generationConnection() -> GenerationConnection? {
        let provider = app.provider
        let settings = app.chatSettings
        let apiKey = app.apiKey(for: provider)
        if let message = provider.validationError(settings: settings, apiKey: apiKey) {
            errorMessage = message
            return nil
        }
        guard let wire = provider.wire(settings: settings, sessionID: chatName) else { return nil }
        return GenerationConnection(settings: settings, wire: wire, apiKey: apiKey, model: provider.model(in: settings))
    }

    private func generate(type: String, connection: GenerationConnection, userInput: String = "") {
        let settings = connection.settings
        let wire = connection.wire
        let apiKey = connection.apiKey
        var input = GenerationInput(
            character: character,
            chat: file.messages,
            chatMetadata: file.metadata,
            userName: app.userName,
            settings: app.settings,
            chatCompletion: settings,
            promptManager: PromptManagerState(settings: settings.raw)
        )
        input.type = type
        input.userInputText = userInput
        let source = settings.source
        let model = connection.model
        let outputSettings = OutputSettings(settings: app.settings)
        let reasoningSettings = ReasoningSettings(settings: app.settings)
        let extensionSettings = app.settings["extension_settings"]?.objectValue ?? JSONObject()
        let store = app.store
        let characterValue = character
        let showThoughts = settings.showThoughts
        let tokenizers = app.tokenizers
        let job = Handoff(value: (input, extensionSettings, store))

        isGenerating = true
        generatingPersonaAvatar = personaAvatar
        errorMessage = nil
        reasoningPhase = .none
        generation = Task { [weak self] in
            let counter = await tokenizers.counter(source: source, model: model)
            let prepared = await Task.detached(priority: .userInitiated) { () -> Handoff<(PreparedGeneration, MacroContext, RegexScriptRunner)> in
                let (input, extensionSettings, store) = job.value
                // A fresh engine per generation: the display one stays on the main actor.
                let macros = MacroContext(engine: MacroEngine.standard(), state: MacroState(), userName: input.userName, characterName: input.character.name, cardSource: CharacterCardSource(character: input.character))
                macros.model = model
                macros.state.chat = input.chat
                let scripts = RegexScriptRunner.collectScripts(extensionSettings: extensionSettings, presetAPI: "openai", presetName: nil, preset: nil, character: input.character)
                let regex = RegexScriptRunner(scripts: scripts) { text, characterOverride, postProcess in
                    macros.substitute(text, name2Override: characterOverride, postProcess: postProcess)
                }
                var services = GenerationServices(macros: macros, counter: counter, regex: regex) { name in
                    try? store?.loadWorld(named: name)
                }
                services.loadImage = nil
                return Handoff(value: (GenerationPlanner.prepare(input, services: services), macros, regex))
            }.value
            guard let self, !Task.isCancelled else {
                self?.finishGeneration()
                return
            }
            let (plan, macros, regex) = prepared.value
            await self.run(plan, type: type, macros: macros, regex: regex, wire: wire, apiKey: apiKey, source: source, output: outputSettings, reasoning: reasoningSettings, character: characterValue, showThoughts: showThoughts)
        }
    }

    private func run(
        _ prepared: PreparedGeneration,
        type: String,
        macros: MacroContext,
        regex: RegexScriptRunner,
        wire: OpenAIChatWire,
        apiKey: String,
        source: String,
        output: OutputSettings,
        reasoning: ReasoningSettings,
        character: TavernCharacter,
        showThoughts: Bool
    ) async {
        var chat = file.messages
        if let first = prepared.firstMessageText, !chat.isEmpty {
            chat[0].text = first
        }
        file.metadata = prepared.chatMetadata
        let cleanup = MessageCleanup(
            settings: output,
            userName: macros.userName,
            characterName: character.name,
            substitute: { macros.substitute($0) },
            applyRegex: { text, placement in regex.apply(text, placement: placement) }
        )
        let session = ReplySession(
            prepared: prepared,
            type: type,
            chat: chat,
            cleanup: cleanup,
            reasoningSettings: reasoning,
            api: source,
            trimSpaces: output.trimSpaces,
            applyReasoningRegex: { regex.apply($0, placement: .reasoning) }
        )
        let spec = wire.makeRequest(prepared.request, apiKey: apiKey)
        var text = ""
        var thoughts = ""
        do {
            if prepared.request.stream {
                session.begin()
                publish(session)
                var lastFlush = ContinuousClock.now
                for try await delta in app.client.stream(spec, wire: wire) {
                    text += delta.content
                    if showThoughts {
                        thoughts += delta.reasoning
                    }
                    let now = ContinuousClock.now
                    if lastFlush.duration(to: now) >= .milliseconds(33) {
                        session.update(text: text, reasoning: thoughts)
                        publish(session)
                        lastFlush = now
                    }
                }
                session.finish(text: text, reasoning: thoughts)
            } else {
                let reply = try await app.client.complete(spec, source: source)
                session.finish(text: reply.text, reasoning: showThoughts ? reply.reasoning : "")
            }
        } catch {
            if !Task.isCancelled {
                errorMessage = error.localizedDescription
            }
            if session.messageIndex != nil {
                session.finish(text: text, reasoning: thoughts)
            }
        }

        if type == "impersonate" {
            draft = session.impersonation
        } else {
            publish(session)
            dropEmptyReply()
            save()
        }
        finishGeneration()
    }

    private func publish(_ session: ReplySession) {
        file.messages = session.chat
        streamingIndex = session.messageIndex
        reasoningPhase = session.reasoningPhase
        if let index = session.messageIndex {
            displayCache[index] = nil
        }
    }

    /// A stopped generation that produced nothing leaves no empty message behind.
    private func dropEmptyReply() {
        guard let index = streamingIndex, file.messages.indices.contains(index) else { return }
        let message = file.messages[index]
        let empty = message.text.isEmpty || message.text == "..."
        if empty, (message.extra["reasoning"]?.stringValue ?? "").isEmpty, (message.swipes?.count ?? 1) <= 1 {
            file.messages.remove(at: index)
        }
    }

    private func finishGeneration() {
        isGenerating = false
        generatingPersonaAvatar = nil
        streamingIndex = nil
        generation = nil
    }

    // MARK: Saving

    private func save() {
        guard let chatWriter else { return }
        saveRevision += 1
        let revision = saveRevision
        let file = self.file
        let avatar = character.avatar
        let name = chatName
        let backups = app.backups
        Task {
            do {
                if let data = try await chatWriter.save(file, avatar: avatar, chat: name, revision: revision) {
                    await backups?.submit(data, avatar: avatar)
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
