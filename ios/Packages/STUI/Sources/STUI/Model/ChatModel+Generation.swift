import Foundation
import Observation
import STCore
import STPlatform

// ChatModel: building the prompt and streaming the reply.

@MainActor
extension ChatModel {
    // MARK: Generation

    func regexRunner(macros: MacroContext, character: TavernCharacter? = nil) -> RegexScriptRunner {
        let extensionSettings = app.settings["extension_settings"]?.objectValue ?? JSONObject()
        let scripts = RegexScriptRunner.collectScripts(
            extensionSettings: extensionSettings,
            presetAPI: RegexLibrary.defaultPresetAPI,
            presetName: app.activePresetName,
            preset: app.activePresetForRegex,
            character: character ?? (isGroup ? nil : self.character)
        )
        return RegexScriptRunner(scripts: scripts) { text, characterOverride, postProcess in
            macros.substitute(text, name2Override: characterOverride, postProcess: postProcess)
        }
    }

    struct GenerationConnection {
        let chatID: String
        let rootSettings: JSONObject
        let settings: ChatCompletionSettings
        let activePreset: JSONObject?
        let openEpoch: Int?
        let wire: OpenAIChatWire
        let apiKey: String
        let model: String
    }

    /// Settings for this chat: live settings while this chat holds the foreground
    /// (plus any still-loading bound profile), or its snapshot from when another
    /// chat took over.
    func currentEffectiveSettings() -> (settings: JSONObject, preset: JSONObject?, openEpoch: Int?) {
        let isOpen = app.ownsConnection(self)
        var effectiveSettings = isOpen ? app.settings : (backgroundSettings ?? app.settings)
        if isOpen, let pendingID = app.pendingConnectionProfileID,
           let profile = app.connectionProfileLibrary.boundProfile(
               forCharacter: isGroup ? nil : character.avatar, chatMetadata: chatMetadata
           ), profile.id == pendingID {
            ConnectionProfileLibrary.apply(profile: profile, to: &effectiveSettings)
        }
        let chatSettings = ChatCompletionSettings(settings: effectiveSettings)
        let presetName = PresetLibrary.activePresetName(in: chatSettings.raw)
        let preset = isOpen
            ? app.loadedPreset(named: presetName)
            : (backgroundPreset ?? app.loadedPreset(named: presetName))
        return (effectiveSettings, preset, isOpen ? app.connectionEpoch : nil)
    }

    /// Snapshot passed to every turn/cleanup/summary for `connection`: refreshes
    /// non-connection settings only while this chat stayed continuously open on
    /// the foreground, otherwise keeps the frozen pre-switch snapshot.
    func effectiveRootSettings(for connection: GenerationConnection) -> JSONObject {
        var resolved: JSONObject
        if let openEpoch = connection.openEpoch, app.reloadGeneration == openedAtReload {
            if app.ownsConnection(self), app.connectionEpoch == openEpoch {
                resolved = app.settings
            } else if let backgroundSettings {
                resolved = backgroundSettings
            } else {
                resolved = connection.rootSettings
            }
        } else {
            resolved = connection.rootSettings
        }
        resolved["oai_settings"] = .object(connection.settings.raw)
        return resolved
    }

    func basePreset(for connection: GenerationConnection, named presetName: String) -> JSONObject? {
        if let activePreset = connection.activePreset {
            return activePreset
        }
        if !app.ownsConnection(self), let backgroundPreset {
            return backgroundPreset
        }
        return app.loadedPreset(named: presetName)
    }

    func generationConnection(reportValidationError: Bool = true) -> GenerationConnection? {
        // A chat replying in the background keeps the connection it had when
        // another chat was opened. The open one uses the settings, and while
        // its bound profile still loads a preset, that profile's server and
        // key. Once the profile is in, what changed since (a model picked in
        // the chat) stands.
        let (effectiveSettings, effectivePreset, openEpoch) = currentEffectiveSettings()
        let settings = ChatCompletionSettings(settings: effectiveSettings)
        let provider = Provider.current(in: settings)
        let slot = AppModel.keySlot(for: provider, customURL: settings.customURL)
        let apiKey = app.apiKey(inSlot: slot)
        if let message = provider.validationError(settings: settings, apiKey: apiKey) {
            if reportValidationError { errorMessage = message }
            return nil
        }
        let chatID = chatName
        guard let wire = provider.wire(settings: settings, sessionID: chatID) else { return nil }
        return GenerationConnection(
            chatID: chatID,
            rootSettings: effectiveSettings,
            settings: settings,
            activePreset: effectivePreset,
            openEpoch: openEpoch,
            wire: wire,
            apiKey: apiKey,
            model: provider.model(in: settings)
        )
    }

    /// Keeps the app running for the time iOS allows if the user leaves it
    /// while the reply is on its way.
    func holdGenerationTime() {
        generationTime?.end()
        generationTime = BackgroundTime("Reply")
    }

    func generate(type: String, connection: GenerationConnection, userInput: String = "") {
        isGenerating = true
        holdGenerationTime()
        generationPreventsAutoExecute = preventAutoExecuteStack.last == true
        generatingPersonaAvatar = personaAvatar
        errorMessage = nil
        reasoningPhase = .none
        generation = Task { [weak self] in
            guard let self else { return }
            await self.executeSingleGeneration(type: type, connection: connection, userInput: userInput, groupSpeaker: nil)
            self.finishGeneration(type: type, completedOn: connection)
        }
    }

    func startGroupGeneration(
        speakers: [TavernCharacter],
        type: String,
        connection: GenerationConnection,
        userInput: String = ""
    ) {
        guard !speakers.isEmpty else { return }
        isGenerating = true
        holdGenerationTime()
        generationPreventsAutoExecute = preventAutoExecuteStack.last == true
        generatingPersonaAvatar = personaAvatar
        errorMessage = nil
        reasoningPhase = .none
        generation = Task { [weak self] in
            guard let self else { return }
            await self.runGroupTurns(speakers: speakers, type: type, connection: connection, userInput: userInput)
            self.finishGeneration(type: type, completedOn: connection)
        }
    }

    func runGroupTurns(
        speakers: [TavernCharacter],
        type: String,
        connection: GenerationConnection,
        userInput: String
    ) async {
        for speaker in speakers {
            guard !Task.isCancelled else { break }
            activeSpeakerAvatar = speaker.avatar
            await executeSingleGeneration(type: type, connection: connection, userInput: userInput, groupSpeaker: speaker)
            if errorMessage != nil {
                break
            }
        }
    }

    /// - Parameter connection: read when the generation started. Every turn
    ///   uses it whole (URL, model, key and the rest of the settings): reading
    ///   the app's settings again could pair the old key with a new URL, or
    ///   send this chat to the profile another chat applied meanwhile.
    func executeSingleGeneration(
        type: String,
        connection: GenerationConnection,
        userInput: String,
        groupSpeaker: TavernCharacter?
    ) async {
        await runAutoQuickRepliesIfNeeded(for: .beforeGeneration)
        guard !Task.isCancelled else { return }

        let settings = connection.settings
        let wire = connection.wire
        let apiKey = connection.apiKey
        let effectiveRoot = effectiveRootSettings(for: connection)
        let effectiveUser = AppModel.userName(in: effectiveRoot)
        let resolvedCharacter: TavernCharacter
        let isGroupGeneration: Bool
        let groupMembersList: [(name: String, muted: Bool)]?
        let groupOverrides: [String: String]
        let groupMemberNames: [String]
        let groupDepthPrompts: [(prompt: String, depth: Int, role: String)]
        let groupCharacters: [TavernCharacter]

        if let speaker = groupSpeaker, let group {
            let members = group.memberCharacters(from: app.characters)
            resolvedCharacter = GroupLibrary.makeGenerationCharacter(
                for: speaker,
                group: group,
                members: members,
                userName: effectiveUser,
                groupNudgePrompt: nil
            )
            isGroupGeneration = true
            groupMembersList = members.map { ($0.name, group.isMemberDisabled($0.avatar)) }
            groupOverrides = GroupLibrary.groupFieldOverrides(for: speaker, group: group, members: members, userName: effectiveUser)
            groupMemberNames = members.map(\.name)
            groupCharacters = members
            if group.generationMode == .swap {
                groupDepthPrompts = []
            } else {
                let included = group.generationMode == .appendIncludeDisabled
                    ? members
                    : group.enabledMembers(from: members)
                groupDepthPrompts = GroupLibrary.joinedDepthPrompts(for: speaker, members: included)
            }
        } else {
            resolvedCharacter = character
            isGroupGeneration = false
            groupMembersList = nil
            groupOverrides = [:]
            groupMemberNames = []
            groupDepthPrompts = []
            groupCharacters = []
        }

        let currentVectorSettings = VectorSettings.load(from: effectiveRoot)
        let vectorPrompts = await buildVectorPrompts(
            for: file.messages,
            character: resolvedCharacter,
            metadata: file.metadata,
            vectorSettings: currentVectorSettings,
            settings: effectiveRoot,
            chatSettings: settings
        )
        guard !Task.isCancelled else { return }

        var input = GenerationInput(
            character: resolvedCharacter,
            chat: file.messages,
            chatMetadata: file.metadata,
            userName: effectiveUser,
            settings: effectiveRoot,
            chatCompletion: settings,
            promptManager: PromptManagerState(settings: settings.raw)
        )
        input.type = type
        input.userInputText = userInput
        input.isGroup = isGroupGeneration
        input.groupMembers = groupMembersList
        input.groupOverrides = groupOverrides
        input.groupMemberNames = groupMemberNames
        input.groupDepthPrompts = groupDepthPrompts
        input.groupCharacters = groupCharacters
        input.vectorChatPrompt = vectorPrompts.chatPrompt
        input.vectorDataBankPrompt = vectorPrompts.dataBankPrompt

        let source = settings.source
        let model = connection.model
        let outputSettings = OutputSettings(settings: effectiveRoot)
        let reasoningSettings = ReasoningSettings(settings: effectiveRoot)
        let extensionSettings = effectiveRoot["extension_settings"]?.objectValue ?? JSONObject()
        let presetName = PresetLibrary.activePresetName(in: settings.raw)
        let presetObject = basePreset(for: connection, named: presetName)
        let store = app.store
        let showThoughts = settings.showThoughts
        let tokenizers = app.tokenizers
        let activeChatID = chatName
        let job = Handoff(value: (input, extensionSettings, presetName, presetObject, store, activeChatID))

        let counter = await tokenizers.counter(source: source, model: model)
        let prepared = await Task.detached(priority: .userInitiated) { () -> Handoff<(PreparedGeneration, MacroContext, RegexScriptRunner)> in
            let (input, extensionSettings, presetName, presetObject, store, activeChatID) = job.value
            // A fresh engine per generation: the display one stays on the main actor.
            let state = MacroState(
                localVariables: VariableScope(values: STScriptEngine.localVariables(in: input.chatMetadata)),
                globalVariables: VariableScope(values: STScriptEngine.globalVariables(in: input.settings))
            )
            state.chat = input.chat
            state.chatID = activeChatID
            state.maxContext = input.chatCompletion.maxContext
            state.maxResponse = input.chatCompletion.maxTokens
            state.powerUser = input.settings["power_user"]?.objectValue ?? JSONObject()
            let macros = MacroContext(engine: MacroEngine.standard(), state: state, userName: input.userName, characterName: input.character.name, cardSource: CharacterCardSource(character: input.character))
            macros.model = model
            let loadedPreset = presetObject ?? store.flatMap { try? PresetLibrary.loadPreset(named: presetName, from: $0) }
            let resolvedPreset = AppModel.presetForRegex(base: loadedPreset, chatSettings: input.chatCompletion)
            let scripts = RegexScriptRunner.collectScripts(
                extensionSettings: extensionSettings,
                presetAPI: RegexLibrary.defaultPresetAPI,
                presetName: presetName,
                preset: resolvedPreset,
                character: input.character
            )
            let regex = RegexScriptRunner(scripts: scripts) { text, characterOverride, postProcess in
                macros.substitute(text, name2Override: characterOverride, postProcess: postProcess)
            }
            var services = GenerationServices(macros: macros, counter: counter, regex: regex) { name in
                try? store?.loadWorld(named: name)
            }
            services.loadImage = { path in
                store?.loadInlineImage(path: path)
            }
            return Handoff(value: (GenerationPlanner.prepare(input, services: services), macros, regex))
        }.value
        guard !Task.isCancelled else { return }
        let (plan, macros, regex) = prepared.value
        await run(
            plan,
            type: type,
            macros: macros,
            regex: regex,
            wire: wire,
            apiKey: apiKey,
            source: source,
            output: outputSettings,
            reasoning: reasoningSettings,
            character: resolvedCharacter,
            showThoughts: showThoughts,
            groupSpeaker: groupSpeaker
        )
    }

    func run(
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
        showThoughts: Bool,
        groupSpeaker: TavernCharacter?
    ) async {
        cutReply = nil
        var chat = file.messages
        if !isGroup, let first = prepared.firstMessageText, !chat.isEmpty {
            chat[0].text = first
        }
        var updatedMetadata = prepared.chatMetadata
        let promptLocalVars = macros.state.localVariables.values
        if promptLocalVars != STScriptEngine.localVariables(in: updatedMetadata) {
            STScriptEngine.setLocalVariables(promptLocalVars, in: &updatedMetadata)
        }
        file.metadata = updatedMetadata
        // A group reply is cut where the model starts writing for another member.
        let otherMembers = groupSpeaker == nil ? nil : group?.memberCharacters(from: app.characters).map(\.name)
        let cleanup = MessageCleanup(
            settings: output,
            userName: macros.userName,
            characterName: character.name,
            otherGroupMemberNames: otherMembers,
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
        var receivedReasoning = false
        var finishReason: String?
        var deltaCount = 0
        do {
            if prepared.request.stream {
                session.begin()
                publish(session, speaker: groupSpeaker)
                var lastFlush = ContinuousClock.now
                var didFlushText = false
                for try await delta in app.client.stream(spec, wire: wire) {
                    deltaCount += 1
                    if !delta.reasoning.isEmpty {
                        receivedReasoning = true
                    }
                    if let reason = delta.finishReason, !reason.isEmpty {
                        finishReason = reason
                    }
                    text += delta.content
                    if showThoughts {
                        thoughts += delta.reasoning
                    }
                    let now = ContinuousClock.now
                    if (!didFlushText && !text.isEmpty) || lastFlush.duration(to: now) >= .milliseconds(33) {
                        if !text.isEmpty { didFlushText = true }
                        session.update(text: text, reasoning: thoughts)
                        publish(session, speaker: groupSpeaker)
                        lastFlush = now
                    }
                }
                session.finish(text: text, reasoning: thoughts)
            } else {
                let reply = try await app.client.complete(spec, source: source)
                deltaCount = (reply.text.isEmpty && reply.reasoning.isEmpty) ? 0 : 1
                receivedReasoning = !reply.reasoning.isEmpty
                finishReason = reply.finishReason
                text = reply.text
                thoughts = showThoughts ? reply.reasoning : ""
                session.finish(text: reply.text, reasoning: thoughts)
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
            publish(session, speaker: groupSpeaker)
            if !Task.isCancelled, errorMessage == nil,
               let index = session.messageIndex,
               file.messages.indices.contains(index) {
                let finalMessage = file.messages[index]
                let emptyText = finalMessage.text.isEmpty || finalMessage.text == "..."
                let emptyThoughts = (finalMessage.extra["reasoning"]?.stringValue ?? "").isEmpty
                if emptyText && emptyThoughts {
                    if receivedReasoning && !showThoughts {
                        let reasonTag = finishReason.map { " (\($0))" } ?? ""
                        errorMessage = "El modelo devolvió solo razonamiento oculto sin respuesta visible\(reasonTag). Activa Razonamiento o aumenta Respuesta."
                    } else if let finishReason {
                        errorMessage = "El modelo respondió sin texto (finish_reason: \(finishReason))."
                    } else {
                        errorMessage = "El servidor respondió sin texto (chunks: \(deltaCount))."
                    }
                }
            }
            dropEmptyReply()
            if finishReason == "length", let index = session.messageIndex, file.messages.indices.contains(index) {
                cutReply = CutReply(index: index, text: file.messages[index].text)
            }
            save()
        }
    }

    /// Whether the reply stopped at the token limit instead of finishing.
    func isCut(_ message: ChatMessage, at index: Int) -> Bool {
        cutReply == CutReply(index: index, text: message.text)
    }

    func publish(_ session: ReplySession, speaker: TavernCharacter?) {
        file.messages = session.chat
        if let speaker, let index = session.messageIndex, file.messages.indices.contains(index), !file.messages[index].isUser {
            file.messages[index].raw["original_avatar"] = .string(speaker.avatar)
            file.messages[index].raw["force_avatar"] = .string("/thumbnail?type=avatar&file=\(speaker.avatar)")
        }
        streamingIndex = session.messageIndex
        reasoningPhase = session.reasoningPhase
        // No need to drop the display cache entry here: `displayText` already
        // recomputes when the message text differs from the cached source, and
        // emptying the cache on every frame would also discard the regex runners.
    }

    /// A stopped generation that produced nothing leaves no empty message behind.
    func dropEmptyReply() {
        guard let index = streamingIndex, file.messages.indices.contains(index) else { return }
        let message = file.messages[index]
        let empty = message.text.isEmpty || message.text == "..."
        if empty, (message.extra["reasoning"]?.stringValue ?? "").isEmpty, (message.swipes?.count ?? 1) <= 1 {
            file.messages.remove(at: index)
        }
    }

    /// A swipe that produced nothing goes back to the swipe that was showing,
    /// instead of leaving an empty message with `swipe_id` past the last swipe.
    func restoreEmptySwipe(index: Int, original: ChatMessage) {
        guard file.messages.indices.contains(index) else { return }
        let message = file.messages[index]
        let isEmpty = message.text.isEmpty || message.text == "..."
        let hasReasoning = !(message.extra["reasoning"]?.stringValue ?? "").isEmpty
        guard isEmpty, !hasReasoning else { return }
        file.messages[index] = original
        displayCache[index] = nil
        save()
    }

    /// A regeneration that failed or produced nothing puts back the reply it
    /// replaced; a stopped one with text keeps that text, as SillyTavern does.
    func restoreRegeneratedReply(index: Int, original: ChatMessage, failed: Bool) {
        if file.messages.indices.contains(index), !file.messages[index].isUser {
            let message = file.messages[index]
            let isEmpty = message.text.isEmpty || message.text == "..."
            guard failed || isEmpty else { return }
            file.messages[index] = original
        } else {
            guard index <= file.messages.count else { return }
            file.messages.insert(original, at: index)
        }
        displayCache.removeAll()
        save()
    }

    func finishGeneration(type: String = "normal", completedOn connection: GenerationConnection? = nil) {
        if let pending = pendingSwipeRestore {
            pendingSwipeRestore = nil
            restoreEmptySwipe(index: pending.index, original: pending.original)
        }
        if let pending = pendingRegenerateRestore {
            pendingRegenerateRestore = nil
            restoreRegeneratedReply(index: pending.index, original: pending.original, failed: errorMessage != nil)
        }
        let runsQuickReplies = !generationPreventsAutoExecute
        generationPreventsAutoExecute = false
        isGenerating = false
        generatingPersonaAvatar = nil
        activeSpeakerAvatar = nil
        streamingIndex = nil
        generation = nil
        // Quick Replies and the summary that follow the reply keep its time.
        let time = generationTime
        generationTime = nil
        guard let connection, !Task.isCancelled, errorMessage == nil, type != "impersonate",
              chatName == connection.chatID, app.reloadGeneration == openedAtReload else {
            time?.end()
            return
        }
        let summaryAnchor = max(0, file.messages.count - 1)
        Task { [weak self] in
            defer { time?.end() }
            guard let self, self.chatName == connection.chatID,
                  self.app.reloadGeneration == self.openedAtReload else { return }
            if runsQuickReplies {
                await self.runAutoQuickRepliesIfNeeded(for: .aiMessage, in: connection.chatID)
            }
            await self.maybeAutoSummarize(atMessageIndex: summaryAnchor, connection: connection)
        }
    }

}
