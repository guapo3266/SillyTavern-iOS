import Foundation
import Observation
import STCore
import STPlatform

private actor GroupChatWriter {
    private let store: DataStore
    private var revisions: [String: Int] = [:]

    init(store: DataStore) {
        self.store = store
    }

    func save(_ file: ChatFile, groupID: String, revision: Int) throws {
        guard revision >= revisions[groupID, default: -1] else { return }
        try store.saveGroupChat(file, id: groupID, force: true)
        revisions[groupID] = revision
    }
}

/// Prompt requested by an STscript `/input` command.
public struct ScriptInputRequest: Identifiable, Sendable {
    public let id = UUID()
    public let prompt: String
    public let defaultValue: String
}

/// One open chat with a character or group, and the generations that write into it.
@MainActor
@Observable
public final class ChatModel {
    public let app: AppModel
    public private(set) var character: TavernCharacter
    public private(set) var group: TavernGroup?
    public private(set) var activeSpeakerAvatar: String?
    public private(set) var chatName: String
    public private(set) var file: ChatFile
    public var draft = ""
    public var pendingAttachments: [ChatAttachment] = []
    public private(set) var isGenerating = false
    public private(set) var isExecutingScript = false
    public private(set) var isSummarizing = false
    public private(set) var scriptBanner: STScriptEcho?
    public private(set) var scriptInputRequest: ScriptInputRequest?
    /// The message receiving the stream, if any.
    public private(set) var streamingIndex: Int?
    public private(set) var reasoningPhase: ReasoningPhase = .none
    public var errorMessage: String?
    public var personaChoices: [String] = []

    public var isGroup: Bool { group != nil }
    public var displayTitle: String { group?.name ?? character.name }

    @ObservationIgnored private var generation: Task<Void, Never>?
    @ObservationIgnored private let displayMacros: MacroContext
    @ObservationIgnored private var displayCache: [Int: (source: String, display: String)] = [:] {
        // Every full reset means scripts, macros or the character may have
        // changed, so the regex runners built for display go with it.
        didSet { if displayCache.isEmpty { displayRunners.removeAll() } }
    }
    /// Display regex runners by speaker avatar ("" for the chat's character),
    /// so a streaming reply does not re-collect scripts on every frame.
    @ObservationIgnored private var displayRunners: [String: RegexScriptRunner] = [:]
    @ObservationIgnored private var displaySignature: DisplaySignature?
    @ObservationIgnored private var generatingPersonaAvatar: String?
    /// The message as it was before a swipe started generating, to put back if
    /// the swipe ends without text (stopped early, failed, or empty reply).
    @ObservationIgnored private var pendingSwipeRestore: (index: Int, original: ChatMessage)?
    @ObservationIgnored private var chatWriter: ChatWriter?
    @ObservationIgnored private var groupChatWriter: GroupChatWriter?
    @ObservationIgnored private var saveRevision = 0
    @ObservationIgnored private var scriptInputContinuation: CheckedContinuation<String, Never>?
    @ObservationIgnored private var hasActivatedSession = false
    @ObservationIgnored private var activeAutoEvents: Set<QuickReplyAutoEvent> = []

    /// What the display text depends on. Every row checks it on every render
    /// (30 times a second while streaming), so it holds raw copy-on-write JSON:
    /// when nothing changed, the comparison sees shared storage and returns at
    /// once, instead of parsing the persona, theme and preset again per row.
    private struct DisplaySignature: Equatable {
        let userName: String
        /// Persona description, theme and other `power_user` values used by macros.
        let powerUser: JSONValue?
        let metadata: JSONObject
        let extensionSettings: JSONValue?
        /// Active preset name and its regex extensions.
        let oaiSettings: JSONValue?
        let activePreset: JSONObject?
        let groupMembers: [String]
        let disabledMembers: [String]
    }

    public var messages: [ChatMessage] { file.messages }

    public init(app: AppModel, character: TavernCharacter) {
        self.app = app
        self.character = character
        self.group = nil
        displayMacros = MacroContext(engine: app.engine, state: MacroState(), userName: app.userName, characterName: character.name, cardSource: CharacterCardSource(character: character))
        let store = app.store
        chatWriter = store.map { ChatWriter(store: $0) }
        groupChatWriter = store.map { GroupChatWriter(store: $0) }
        // Only the chosen chat is read: listing parses every chat of the character.
        if let store, let chatID = store.chatToOpen(avatar: character.avatar, preferred: character.currentChat),
           let loaded = try? store.loadChat(avatar: character.avatar, chat: chatID) {
            chatName = chatID
            file = loaded
        } else {
            chatName = ChatFactory.newChatName(characterName: character.name)
            file = ChatFactory.newChat(for: character)
            save()
        }
        displayMacros.state.chatMetadata = file.metadata
    }

    public init(app: AppModel, group: TavernGroup) {
        self.app = app
        var resolvedGroup = group
        let members = resolvedGroup.memberCharacters(from: app.characters)
        let primary = members.first ?? TavernCharacter(avatar: "", card: ["name": .string(group.name)], rawJSON: "{}")
        self.character = primary
        let macros = MacroContext(engine: app.engine, state: MacroState(), userName: app.userName, characterName: primary.name, cardSource: CharacterCardSource(character: primary))
        macros.groupMembers = members.map { ($0.name, resolvedGroup.isMemberDisabled($0.avatar)) }
        displayMacros = macros
        let store = app.store
        chatWriter = store.map { ChatWriter(store: $0) }
        groupChatWriter = store.map { GroupChatWriter(store: $0) }

        let candidateID = !resolvedGroup.chatID.isEmpty ? resolvedGroup.chatID : (resolvedGroup.chats.first ?? resolvedGroup.id)
        if !candidateID.isEmpty, let store, let loaded = try? store.loadGroupChat(id: candidateID) {
            self.group = resolvedGroup
            chatName = candidateID
            file = loaded
        } else {
            let newID = !candidateID.isEmpty ? candidateID : String(STFormat.milliseconds(of: Date()))
            resolvedGroup.chatID = newID
            if !resolvedGroup.chats.contains(newID) {
                resolvedGroup.chats.append(newID)
            }
            self.group = resolvedGroup
            chatName = newID
            let extSettings = app.settings["extension_settings"]?.objectValue ?? JSONObject()
            let presetName = app.activePresetName
            let presetObj = app.activePresetForRegex
            file = GroupLibrary.newGroupChatFile(for: resolvedGroup, members: members, userName: app.userName) { text, member in
                let scripts = RegexScriptRunner.collectScripts(
                    extensionSettings: extSettings,
                    presetAPI: RegexLibrary.defaultPresetAPI,
                    presetName: presetName,
                    preset: presetObj,
                    character: member
                )
                let runner = RegexScriptRunner(scripts: scripts) { value, override, post in
                    macros.substitute(value, name2Override: override ?? member.name, postProcess: post)
                }
                return runner.apply(text, placement: .aiOutput)
            }
            save()
            let groupToPersist = resolvedGroup
            Task { [weak self] in
                guard let self else { return }
                _ = try? await self.app.saveGroup(groupToPersist)
            }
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
        if !isGroup, index == 0, !message.isUser, !message.isSystem {
            text = displayMacros.substitute(text, name2Override: message.name)
        }
        let placement: RegexPlacement = message.isUser ? .userInput : .aiOutput
        let targetCharacter = resolvedSpeaker(for: message) ?? (isGroup ? nil : character)
        let runnerKey = targetCharacter?.avatar ?? ""
        let runner: RegexScriptRunner
        if let cached = displayRunners[runnerKey] {
            runner = cached
        } else {
            runner = regexRunner(macros: displayMacros, character: targetCharacter)
            displayRunners[runnerKey] = runner
        }
        text = runner.apply(text, placement: placement, characterOverride: message.name, isMarkdown: true)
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
        let targetCharacter = isGroup ? "" : character.avatar
        personaChoices = app.loadPersonaForChat(character: targetCharacter, metadata: &metadata)
        if metadata != file.metadata { file.metadata = metadata; save() }
        refreshPersonaDisplay()

        let boundAvatar = isGroup ? nil : character.avatar
        let boundMetadata = file.metadata
        let shouldActivateSession = !hasActivatedSession
        if shouldActivateSession {
            hasActivatedSession = true
        }
        Task { [weak self] in
            guard let self else { return }
            if !self.isGenerating {
                await self.app.applyBoundConnectionProfileIfNeeded(characterAvatar: boundAvatar, chatMetadata: boundMetadata)
            }
            if shouldActivateSession {
                await self.runInitialSessionQuickReplies()
            }
        }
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

    public func messageCharacterAvatarURL(_ message: ChatMessage) -> URL? {
        if let avatar = resolvedCharacterAvatar(for: message) {
            return app.avatarURL(forAvatar: avatar)
        }
        return isGroup ? nil : app.avatarURL(for: character)
    }

    public func messageCharacterRevision(_ message: ChatMessage) -> Int {
        if let avatar = resolvedCharacterAvatar(for: message) {
            return app.avatarRevisions[avatar, default: 0]
        }
        return isGroup ? 0 : app.avatarRevisions[character.avatar, default: 0]
    }

    private func resolvedCharacterAvatar(for message: ChatMessage) -> String? {
        if let original = message.originalAvatar, !original.isEmpty {
            return original
        }
        if let force = message.forceAvatar, force.contains("type=avatar"),
           let file = PersonaLibrary.avatarName(from: force) {
            return file
        }
        if isGroup, !message.name.isEmpty {
            if let match = groupMembers.first(where: { $0.name == message.name }) {
                return match.avatar
            }
            if let fallback = app.characters.first(where: { $0.name == message.name }) {
                return fallback.avatar
            }
        }
        return isGroup ? nil : character.avatar
    }

    private func resolvedSpeaker(for message: ChatMessage) -> TavernCharacter? {
        guard let avatar = resolvedCharacterAvatar(for: message) else { return nil }
        return groupMembers.first(where: { $0.avatar == avatar })
            ?? app.characters.first(where: { $0.avatar == avatar })
    }

    private var groupMembers: [TavernCharacter] {
        group?.memberCharacters(from: app.characters) ?? []
    }

    public func invalidateDisplayCache() {
        displayCache.removeAll()
    }

    public func refreshPersonaDisplay() {
        let settings = app.settings
        let signature = DisplaySignature(
            userName: app.userName,
            powerUser: settings["power_user"],
            metadata: file.metadata,
            extensionSettings: settings["extension_settings"],
            oaiSettings: settings["oai_settings"],
            activePreset: app.activePreset,
            groupMembers: group?.members ?? [],
            disabledMembers: group?.disabledMembers ?? []
        )
        guard displaySignature != signature else { return }
        displaySignature = signature
        let name = signature.userName
        let persona = PersonaSettings(settings: settings)
        displayMacros.userName = name
        displayMacros.cardSource.personaDescription = persona.description
        displayMacros.cardSource.chatMetadata = file.metadata
        displayMacros.state.chatMetadata = file.metadata
        displayMacros.state.chat = file.messages
        displayMacros.state.chatID = chatName
        displayMacros.state.powerUser = app.settings["power_user"]?.objectValue ?? JSONObject()
        displayMacros.state.localVariables.replaceAll(STScriptEngine.localVariables(in: file.metadata))
        displayMacros.state.globalVariables.replaceAll(STScriptEngine.globalVariables(in: app.settings))
        if let group {
            let members = group.memberCharacters(from: app.characters)
            displayMacros.groupMembers = members.map { ($0.name, group.isMemberDisabled($0.avatar)) }
        }
        displayCache.removeAll()
    }

    /// An edit changes future prompts and display macros without reopening the
    /// chat or replacing its existing messages and swipes.
    public func updateCharacter(_ updated: TavernCharacter) {
        if isGroup {
            displayCache.removeAll()
            return
        }
        guard updated.avatar == character.avatar, updated != character else { return }
        character = updated
        displayMacros.characterName = updated.name
        displayMacros.cardSource.character = updated
        displayCache.removeAll()
    }

    public func updateGroup(_ updated: TavernGroup) {
        guard let current = group, current.id == updated.id else { return }
        group = updated
        let members = updated.memberCharacters(from: app.characters)
        if let first = members.first {
            character = first
            displayMacros.characterName = first.name
            displayMacros.cardSource.character = first
        }
        displayMacros.groupMembers = members.map { ($0.name, updated.isMemberDisabled($0.avatar)) }
        displayCache.removeAll()
    }

    public func addAttachment(_ attachment: ChatAttachment) {
        pendingAttachments.append(attachment)
    }

    public func removeAttachment(at index: Int) {
        guard pendingAttachments.indices.contains(index) else { return }
        pendingAttachments.remove(at: index)
    }

    public var canSend: Bool { !isGenerating && !isExecutingScript }

    public func send() {
        let rawDraft = draft
        let text = rawDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let attachments = pendingAttachments
        if attachments.isEmpty && STScriptEngine.isSlashCommand(rawDraft) {
            guard !isGenerating && !isExecutingScript else { return }
            draft = ""
            Task { [weak self] in
                await self?.executeScript(rawDraft)
            }
            return
        }
        guard !isGenerating, let connection = generationConnection() else { return }
        if isGroup, text.isEmpty, attachments.isEmpty {
            triggerGroupAutoTurn()
            return
        }
        draft = ""
        pendingAttachments = []

        if attachments.isEmpty {
            if !text.isEmpty {
                file.messages.append(makeUserMessage(text: text))
                save()
                if hasConfiguredQuickReplySets {
                    isGenerating = true
                    generatingPersonaAvatar = personaAvatar
                    errorMessage = nil
                    reasoningPhase = .none
                    generation = Task { [weak self] in
                        guard let self else { return }
                        await self.runAutoQuickRepliesIfNeeded(for: .userMessage)
                        guard !Task.isCancelled else {
                            self.finishGeneration(type: "normal", succeeded: false)
                            return
                        }
                        if let group = self.group {
                            let members = group.memberCharacters(from: self.app.characters)
                            let speakers = GroupLibrary.selectNextSpeakers(
                                group: group,
                                members: members,
                                chat: self.file.messages,
                                lastUserText: text
                            )
                            if !speakers.isEmpty {
                                await self.runGroupTurns(speakers: speakers, type: "normal", connection: connection, userInput: text)
                            }
                            self.finishGeneration(type: "normal", succeeded: !speakers.isEmpty)
                        } else {
                            await self.executeSingleGeneration(type: "normal", connection: connection, userInput: text, groupSpeaker: nil)
                            self.finishGeneration(type: "normal", succeeded: true)
                        }
                    }
                    return
                }
            }
            dispatchSendGeneration(connection: connection, userInput: text)
            return
        }

        isGenerating = true
        generatingPersonaAvatar = personaAvatar
        errorMessage = nil
        let folder = isGroup ? "group_\(group?.id ?? "group")" : character.chatFolderName
        let store = app.store
        generation = Task { [weak self] in
            guard let self else { return }
            var message = self.makeUserMessage(text: text)
            if let store {
                do {
                    let stored = try await Task.detached(priority: .userInitiated) {
                        try store.storeAttachments(attachments, characterFolder: folder)
                    }.value
                    message = store.messageWithAttachments(message, attachments: stored)
                } catch {
                    self.draft = text
                    self.pendingAttachments = attachments
                    self.errorMessage = error.localizedDescription
                    self.finishGeneration()
                    return
                }
            }
            self.file.messages.append(message)
            self.save()
            await self.runAutoQuickRepliesIfNeeded(for: .userMessage)
            if let group = self.group {
                let members = group.memberCharacters(from: self.app.characters)
                let speakers = GroupLibrary.selectNextSpeakers(
                    group: group,
                    members: members,
                    chat: self.file.messages,
                    lastUserText: text
                )
                guard !speakers.isEmpty else {
                    self.finishGeneration()
                    return
                }
                await self.runGroupTurns(speakers: speakers, type: "normal", connection: connection, userInput: text)
                self.finishGeneration(type: "normal", succeeded: true)
            } else {
                await self.executeSingleGeneration(type: "normal", connection: connection, userInput: text, groupSpeaker: nil)
                self.finishGeneration(type: "normal", succeeded: true)
            }
        }
    }

    private func makeUserMessage(text: String) -> ChatMessage {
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
        return message
    }

    private func dispatchSendGeneration(connection: GenerationConnection, userInput: String) {
        if let group {
            let members = group.memberCharacters(from: app.characters)
            let speakers = GroupLibrary.selectNextSpeakers(
                group: group,
                members: members,
                chat: file.messages,
                lastUserText: userInput
            )
            guard !speakers.isEmpty else { return }
            startGroupGeneration(speakers: speakers, type: "normal", connection: connection, userInput: userInput)
        } else {
            generate(type: "normal", connection: connection, userInput: userInput)
        }
    }

    public func triggerGroupSpeaker(_ speaker: TavernCharacter) {
        guard !isGenerating, isGroup, let connection = generationConnection() else { return }
        startGroupGeneration(speakers: [speaker], type: "normal", connection: connection)
    }

    public func triggerGroupAutoTurn() {
        guard !isGenerating, let group, let connection = generationConnection() else { return }
        let members = group.memberCharacters(from: app.characters)
        let speakers = GroupLibrary.selectNextSpeakers(
            group: group,
            members: members,
            chat: file.messages,
            lastUserText: ""
        )
        guard !speakers.isEmpty else { return }
        startGroupGeneration(speakers: speakers, type: "normal", connection: connection)
    }

    public func toggleGroupMemberMute(_ speaker: TavernCharacter) {
        guard !isGenerating, var currentGroup = group else { return }
        currentGroup.setMemberDisabled(speaker.avatar, disabled: !currentGroup.isMemberDisabled(speaker.avatar))
        updateGroup(currentGroup)
        let groupToSave = currentGroup
        Task { [weak self] in
            guard let self else { return }
            do {
                let saved = try await self.app.saveGroup(groupToSave)
                self.updateGroup(saved)
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    public func regenerate() {
        guard !isGenerating, let connection = generationConnection() else { return }
        if isGroup {
            let last = file.messages.last
            let targetSpeaker = last.flatMap { $0.isUser ? nil : resolvedSpeaker(for: $0) }
            if let last, !last.isUser, file.messages.count > 1 || last.swipes == nil {
                file.messages.removeLast()
            }
            if let speaker = targetSpeaker {
                startGroupGeneration(speakers: [speaker], type: "regenerate", connection: connection)
            } else {
                triggerGroupAutoTurn()
            }
            return
        }
        if let last = file.messages.last, !last.isUser, file.messages.count > 1 || last.swipes == nil {
            file.messages.removeLast()
        }
        generate(type: "regenerate", connection: connection)
    }

    public func continueLast() {
        guard !isGenerating, file.messages.last != nil, let connection = generationConnection() else { return }
        if isGroup {
            guard let speaker = file.messages.last.flatMap({ resolvedSpeaker(for: $0) })
                ?? group?.enabledMembers(from: app.characters).first else { return }
            startGroupGeneration(speakers: [speaker], type: "continue", connection: connection)
            return
        }
        generate(type: "continue", connection: connection)
    }

    public func impersonate() {
        guard !isGenerating, let connection = generationConnection() else { return }
        if isGroup {
            guard let speaker = group?.enabledMembers(from: app.characters).first ?? groupMembers.first else { return }
            startGroupGeneration(speakers: [speaker], type: "impersonate", connection: connection)
            return
        }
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
        let targetSpeaker = isGroup
            ? (resolvedSpeaker(for: message) ?? group?.enabledMembers(from: app.characters).first)
            : nil
        if isGroup, targetSpeaker == nil { return }
        pendingSwipeRestore = (index, file.messages[index])
        message.raw["swipes"] = .array(swipes)
        if message.raw["swipe_info"] == nil {
            message.raw["swipe_info"] = .array(swipes.map { _ in ReplySession.swipeInfo(of: message) })
        }
        message.raw["swipe_id"] = .number(Double(swipes.count))
        message.text = ""
        file.messages[index] = message
        if let speaker = targetSpeaker {
            startGroupGeneration(speakers: [speaker], type: "swipe", connection: connection)
        } else {
            generate(type: "swipe", connection: connection)
        }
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
        if var currentGroup = group {
            let newID = String(STFormat.milliseconds(of: Date()))
            let resolvedID = currentGroup.chats.contains(newID) ? "\(newID)-\(UUID().uuidString.prefix(4))" : newID
            currentGroup.chatID = resolvedID
            currentGroup.chats.append(resolvedID)
            group = currentGroup
            chatName = resolvedID
            let members = currentGroup.memberCharacters(from: app.characters)
            let extSettings = app.settings["extension_settings"]?.objectValue ?? JSONObject()
            let presetName = app.activePresetName
            let presetObj = app.activePresetForRegex
            let macros = displayMacros
            file = GroupLibrary.newGroupChatFile(for: currentGroup, members: members, userName: app.userName) { text, member in
                let scripts = RegexScriptRunner.collectScripts(
                    extensionSettings: extSettings,
                    presetAPI: RegexLibrary.defaultPresetAPI,
                    presetName: presetName,
                    preset: presetObj,
                    character: member
                )
                let runner = RegexScriptRunner(scripts: scripts) { value, override, post in
                    macros.substitute(value, name2Override: override ?? member.name, postProcess: post)
                }
                return runner.apply(text, placement: .aiOutput)
            }
            displayCache.removeAll()
            activatePersona()
            save()
            schedulePostSwitchQuickReplies(isNewChat: true)
            let groupToSave = currentGroup
            Task { [weak self] in
                guard let self else { return }
                _ = try? await self.app.saveGroup(groupToSave)
            }
            return
        }
        chatName = ChatFactory.newChatName(characterName: character.name)
        file = ChatFactory.newChat(for: character)
        displayCache.removeAll()
        activatePersona()
        save()
        schedulePostSwitchQuickReplies(isNewChat: true)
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
        if let group {
            return app.store?.listGroupChats(group: group) ?? []
        }
        return app.store?.listChats(avatar: character.avatar) ?? []
    }

    public func open(_ info: ChatInfo) {
        open(chatID: info.fileID)
    }

    /// Opens one of this character's (or group's) chats by its file id.
    public func open(chatID: String) {
        guard !isGenerating, let store = app.store else { return }
        if var currentGroup = group {
            guard let loaded = try? store.loadGroupChat(id: chatID) else { return }
            chatName = chatID
            file = loaded
            currentGroup.chatID = chatID
            if !currentGroup.chats.contains(chatID) {
                currentGroup.chats.append(chatID)
            }
            group = currentGroup
            displayCache.removeAll()
            activatePersona()
            schedulePostSwitchQuickReplies(isNewChat: false)
            let groupToSave = currentGroup
            Task { [weak self] in
                guard let self else { return }
                _ = try? await self.app.saveGroup(groupToSave)
            }
            return
        }
        guard let loaded = try? store.loadChat(avatar: character.avatar, chat: chatID) else { return }
        chatName = chatID
        file = loaded
        displayCache.removeAll()
        activatePersona()
        schedulePostSwitchQuickReplies(isNewChat: false)
    }

    public func createBranch(at index: Int) async {
        guard !isGenerating, let store = app.store, file.messages.indices.contains(index) else { return }
        let currentFile = file
        let currentChatName = chatName
        if var currentGroup = group {
            let existing = currentGroup.chats
            let groupName = currentGroup.name
            do {
                let result = try await Task.detached(priority: .userInitiated) { () -> (String, ChatFile, ChatFile) in
                    let branch = ChatBranchAndSearch.createBranch(
                        from: currentFile,
                        upToMessageIndex: index,
                        characterName: groupName,
                        sourceChatName: currentChatName,
                        existingNames: existing
                    )
                    try store.saveGroupChat(branch.branchFile, id: branch.branchName, force: true)
                    try store.saveGroupChat(branch.updatedSource, id: currentChatName, force: true)
                    return branch
                }.value
                if !currentGroup.chats.contains(result.0) {
                    currentGroup.chats.append(result.0)
                }
                currentGroup.chatID = result.0
                let savedGroup = try await app.saveGroup(currentGroup)
                group = savedGroup
                chatName = result.0
                file = result.1
                displayCache.removeAll()
                activatePersona()
            } catch {
                errorMessage = error.localizedDescription
            }
            return
        }

        let avatar = character.avatar
        let charName = character.name
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try store.createBranch(
                    from: currentFile,
                    avatar: avatar,
                    sourceChatName: currentChatName,
                    upToMessageIndex: index,
                    characterName: charName
                )
            }.value
            chatName = result.branchName
            file = result.branchFile
            displayCache.removeAll()
            activatePersona()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func deleteGroupChat(_ info: ChatInfo) async {
        guard !isGenerating, let currentGroup = group, let store = app.store else { return }
        let targetID = info.fileID
        let wasActive = targetID == chatName
        do {
            let updated = try await Task.detached(priority: .userInitiated) { () -> TavernGroup in
                var copy = currentGroup
                try store.deleteGroupChat(id: targetID, from: &copy)
                return copy
            }.value
            group = updated
            app.upsertGroupInMemory(updated)
            if wasActive {
                let chats = store.listGroupChats(group: updated)
                if let next = chats.first {
                    open(next)
                } else {
                    startNewChat()
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Generation

    private func regexRunner(macros: MacroContext, character: TavernCharacter? = nil) -> RegexScriptRunner {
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
        isGenerating = true
        generatingPersonaAvatar = personaAvatar
        errorMessage = nil
        reasoningPhase = .none
        generation = Task { [weak self] in
            guard let self else { return }
            await self.executeSingleGeneration(type: type, connection: connection, userInput: userInput, groupSpeaker: nil)
            self.finishGeneration(type: type, succeeded: true)
        }
    }

    private func startGroupGeneration(
        speakers: [TavernCharacter],
        type: String,
        connection: GenerationConnection,
        userInput: String = ""
    ) {
        guard !speakers.isEmpty else { return }
        isGenerating = true
        generatingPersonaAvatar = personaAvatar
        errorMessage = nil
        reasoningPhase = .none
        generation = Task { [weak self] in
            guard let self else { return }
            await self.runGroupTurns(speakers: speakers, type: type, connection: connection, userInput: userInput)
            self.finishGeneration(type: type, succeeded: !Task.isCancelled && self.errorMessage == nil)
        }
    }

    private func runGroupTurns(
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

    private func executeSingleGeneration(
        type: String,
        connection: GenerationConnection,
        userInput: String,
        groupSpeaker: TavernCharacter?
    ) async {
        await runAutoQuickRepliesIfNeeded(for: .beforeGeneration)
        guard !Task.isCancelled else { return }

        let settings = app.chatSettings
        let wire = connection.wire
        let apiKey = connection.apiKey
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
                userName: app.userName,
                groupNudgePrompt: nil
            )
            isGroupGeneration = true
            groupMembersList = members.map { ($0.name, group.isMemberDisabled($0.avatar)) }
            groupOverrides = GroupLibrary.groupFieldOverrides(for: speaker, group: group, members: members, userName: app.userName)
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

        let currentVectorSettings = app.vectorSettings
        let vectorPrompts = await buildVectorPrompts(
            for: file.messages,
            character: resolvedCharacter,
            metadata: file.metadata,
            vectorSettings: currentVectorSettings
        )
        guard !Task.isCancelled else { return }

        var input = GenerationInput(
            character: resolvedCharacter,
            chat: file.messages,
            chatMetadata: file.metadata,
            userName: app.userName,
            settings: app.settings,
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
        let outputSettings = OutputSettings(settings: app.settings)
        let reasoningSettings = ReasoningSettings(settings: app.settings)
        let extensionSettings = app.settings["extension_settings"]?.objectValue ?? JSONObject()
        let presetName = app.activePresetName
        let presetObject = app.activePresetForRegex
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
            let resolvedPreset = presetObject ?? store.flatMap { try? PresetLibrary.loadPreset(named: presetName, from: $0) }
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
        showThoughts: Bool,
        groupSpeaker: TavernCharacter?
    ) async {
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
                publish(session, speaker: groupSpeaker)
                var lastFlush = ContinuousClock.now
                for try await delta in app.client.stream(spec, wire: wire) {
                    text += delta.content
                    if showThoughts {
                        thoughts += delta.reasoning
                    }
                    let now = ContinuousClock.now
                    if lastFlush.duration(to: now) >= .milliseconds(33) {
                        session.update(text: text, reasoning: thoughts)
                        publish(session, speaker: groupSpeaker)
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
            publish(session, speaker: groupSpeaker)
            dropEmptyReply()
            save()
        }
    }

    private func publish(_ session: ReplySession, speaker: TavernCharacter?) {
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
    private func dropEmptyReply() {
        guard let index = streamingIndex, file.messages.indices.contains(index) else { return }
        let message = file.messages[index]
        let empty = message.text.isEmpty || message.text == "..."
        if empty, (message.extra["reasoning"]?.stringValue ?? "").isEmpty, (message.swipes?.count ?? 1) <= 1 {
            file.messages.remove(at: index)
        }
    }

    /// A swipe that produced nothing goes back to the swipe that was showing,
    /// instead of leaving an empty message with `swipe_id` past the last swipe.
    private func restoreEmptySwipe(index: Int, original: ChatMessage) {
        guard file.messages.indices.contains(index) else { return }
        let message = file.messages[index]
        let isEmpty = message.text.isEmpty || message.text == "..."
        let hasReasoning = !(message.extra["reasoning"]?.stringValue ?? "").isEmpty
        guard isEmpty, !hasReasoning else { return }
        file.messages[index] = original
        displayCache[index] = nil
        save()
    }

    private func finishGeneration(type: String = "normal", succeeded: Bool = false) {
        if let pending = pendingSwipeRestore {
            pendingSwipeRestore = nil
            restoreEmptySwipe(index: pending.index, original: pending.original)
        }
        let shouldRunPostHooks = succeeded && !Task.isCancelled && errorMessage == nil && type != "impersonate"
        isGenerating = false
        generatingPersonaAvatar = nil
        activeSpeakerAvatar = nil
        streamingIndex = nil
        generation = nil
        if shouldRunPostHooks {
            let summaryAnchor = max(0, file.messages.count - 1)
            Task { [weak self] in
                guard let self else { return }
                await self.runAutoQuickRepliesIfNeeded(for: .aiMessage)
                await self.maybeAutoSummarize(atMessageIndex: summaryAnchor)
            }
        }
    }

    // MARK: Saving

    private func save() {
        saveRevision += 1
        let revision = saveRevision
        let file = self.file
        let name = chatName
        if let group {
            guard let groupChatWriter else { return }
            let groupID = name
            Task {
                do {
                    try await groupChatWriter.save(file, groupID: groupID, revision: revision)
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
            return
        }
        guard let chatWriter else { return }
        let avatar = character.avatar
        let backups = app.backups
        Task {
            do {
                if let data = try await chatWriter.save(file, avatar: avatar, chat: name, revision: revision) {
                    app.noteChatSaved(avatar: avatar)
                    await backups?.submit(data, avatar: avatar)
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - STscript & Quick Replies

    public func dismissScriptBanner() {
        scriptBanner = nil
    }

    public func resolveScriptInput(_ text: String?) {
        guard let request = scriptInputRequest, let continuation = scriptInputContinuation else { return }
        scriptInputRequest = nil
        scriptInputContinuation = nil
        continuation.resume(returning: text ?? request.defaultValue)
    }

    public func triggerQuickReply(_ entry: QuickReplyLibrary.ActiveQuickReply) {
        let action = QuickReplyLibrary.resolveAction(
            for: entry.item,
            in: entry.set,
            currentDraft: draft
        )
        Task { [weak self] in
            await self?.executeQuickReplyAction(action, depth: 0)
        }
    }

    @discardableResult
    public func executeScript(
        _ script: String,
        initialPipe: String = "",
        arguments: [String: String] = [:]
    ) async -> STScriptResult? {
        guard !isExecutingScript else { return nil }
        isExecutingScript = true
        defer { isExecutingScript = false }
        return await executeScriptCore(script, initialPipe: initialPipe, arguments: arguments, depth: 0)
    }

    private var hasConfiguredQuickReplySets: Bool {
        let library = app.quickReplyLibrary
        guard library.isEnabled else { return false }
        if !library.globalConfig.setList.isEmpty { return true }
        if !QuickReplyLibrary.chatConfig(in: file.metadata).setList.isEmpty { return true }
        if !isGroup, !library.characterConfig(for: character.avatar).setList.isEmpty { return true }
        return false
    }

    private func runInitialSessionQuickReplies() async {
        if app.consumeStartupQuickRepliesFlag() {
            await runAutoQuickRepliesIfNeeded(for: .startup)
        }
        await runAutoQuickRepliesIfNeeded(for: .chatChange)
    }

    private func schedulePostSwitchQuickReplies(isNewChat: Bool) {
        guard hasConfiguredQuickReplySets else { return }
        Task { [weak self] in
            guard let self else { return }
            if isNewChat {
                await self.runAutoQuickRepliesIfNeeded(for: .newChat)
            }
            await self.runAutoQuickRepliesIfNeeded(for: .chatChange)
        }
    }

    private func runAutoQuickRepliesIfNeeded(for event: QuickReplyAutoEvent) async {
        guard hasConfiguredQuickReplySets, !activeAutoEvents.contains(event) else { return }
        activeAutoEvents.insert(event)
        defer { activeAutoEvents.remove(event) }

        let setsByName = await app.loadQuickReplySets()
        guard !setsByName.isEmpty else { return }
        let targetAvatar = isGroup ? nil : character.avatar
        let items = app.quickReplyLibrary.autoExecuteItems(
            for: event,
            setsByName: setsByName,
            chatMetadata: file.metadata,
            characterAvatar: targetAvatar
        )
        for entry in items {
            guard !Task.isCancelled else { break }
            let action = QuickReplyLibrary.resolveAction(
                for: entry.item,
                in: entry.set,
                currentDraft: draft,
                isAutoExecute: true
            )
            await executeQuickReplyAction(action, setsByName: setsByName, depth: 0)
        }
    }

    @discardableResult
    private func executeQuickReplyAction(
        _ action: QuickReplyTapAction,
        setsByName: [String: QuickReplySet]? = nil,
        arguments: [String: String] = [:],
        depth: Int
    ) async -> String {
        switch action {
        case .fillDraft(let text, let shouldSend):
            let substituted = substituteMacros(text)
            draft = substituted
            if shouldSend && !isGenerating {
                send()
            }
            return substituted
        case .executeScript(let script):
            let result = await executeScriptCore(script, arguments: arguments, cachedSets: setsByName, depth: depth)
            return result?.pipe ?? ""
        }
    }

    @discardableResult
    private func executeScriptCore(
        _ script: String,
        initialPipe: String = "",
        arguments: [String: String] = [:],
        cachedSets: [String: QuickReplySet]? = nil,
        depth: Int
    ) async -> STScriptResult? {
        guard depth < 16 else {
            errorMessage = "Límite de recursión en comandos de STscript."
            return nil
        }

        let groupMembersList: [STScriptContext.GroupMember]? = group.map { currentGroup in
            let members = currentGroup.memberCharacters(from: app.characters)
            return members.map { STScriptContext.GroupMember(name: $0.name, muted: currentGroup.isMemberDisabled($0.avatar)) }
        }
        var context = STScriptContext(
            settings: app.settings,
            chatMetadata: file.metadata,
            character: character,
            chat: file.messages,
            chatID: chatName,
            userName: app.userName,
            characterName: displayTitle,
            inputText: draft,
            groupMembers: groupMembersList,
            model: app.provider.model(in: app.chatSettings),
            arguments: arguments
        )
        context.initialPipe = initialPipe

        let actions = makeScriptActions(cachedSets: cachedSets, depth: depth)
        do {
            let result = try await STScriptEngine.execute(script, context: &context, actions: actions)
            applyNoteMetadataDelta(from: context.chatMetadata)
            if let lastEcho = result.echoMessages.last {
                scriptBanner = lastEcho
            }
            return result
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    private func applyNoteMetadataDelta(from updated: JSONObject) {
        var changed = false
        var metadata = file.metadata
        for key in [AuthorsNote.Key.prompt, AuthorsNote.Key.depth, AuthorsNote.Key.role, AuthorsNote.Key.interval] {
            if updated[key] != metadata[key] {
                metadata[key] = updated[key]
                changed = true
            }
        }
        if changed {
            file.metadata = metadata
            save()
        }
    }

    private func makeScriptActions(cachedSets: [String: QuickReplySet]?, depth: Int) -> STScriptActions {
        STScriptActions(
            send: { [weak self] text, name, at, compact in
                await self?.handleScriptSend(text: text, name: name, at: at, compact: compact) ?? text
            },
            sendAs: { [weak self] text, name, avatar, at, compact in
                await self?.handleScriptSendAs(text: text, name: name, avatar: avatar, at: at, compact: compact) ?? text
            },
            sendSystem: { [weak self] text, name, at, compact in
                await self?.handleScriptSendSystem(text: text, name: name, at: at, compact: compact) ?? text
            },
            echo: { [weak self] text, severity, title in
                await self?.handleScriptEcho(text: text, severity: severity, title: title)
            },
            input: { [weak self] prompt, defaultValue in
                await self?.requestScriptInput(prompt: prompt, defaultValue: defaultValue) ?? defaultValue
            },
            trigger: { [weak self] member, awaitCompletion in
                await self?.handleScriptTrigger(member: member, awaitCompletion: awaitCompletion)
            },
            continueGeneration: { [weak self] _, awaitCompletion in
                await self?.handleScriptContinue(awaitCompletion: awaitCompletion)
            },
            swipe: { [weak self] direction, awaitCompletion in
                await self?.handleScriptSwipe(direction: direction, awaitCompletion: awaitCompletion)
            },
            regenerate: { [weak self] awaitCompletion in
                await self?.handleScriptRegenerate(awaitCompletion: awaitCompletion)
            },
            impersonate: { [weak self] _, awaitCompletion in
                await self?.handleScriptImpersonate(awaitCompletion: awaitCompletion)
            },
            cutMessages: { [weak self] rangeText in
                await self?.handleScriptCut(rangeText: rangeText) ?? ""
            },
            deleteMessages: { [weak self] count in
                await self?.handleScriptDelete(count: count) ?? ""
            },
            editMessage: { [weak self] index, newText in
                await self?.handleScriptEdit(index: index, text: newText) ?? newText
            },
            getOrSetNote: { [weak self] text in
                await self?.handleScriptNote(text) ?? ""
            },
            getOrSetNoteDepth: { [weak self] depth in
                await self?.handleScriptNoteDepth(depth) ?? ""
            },
            getOrSetNoteRole: { [weak self] role in
                await self?.handleScriptNoteRole(role) ?? ""
            },
            getOrSetMessageRole: { [weak self] index, role in
                await self?.handleScriptMessageRole(index: index, role: role) ?? ""
            },
            getOrSetNoteFrequency: { [weak self] frequency in
                await self?.handleScriptNoteFrequency(frequency) ?? ""
            },
            selectPersona: { [weak self] name, mode in
                await self?.handleScriptSelectPersona(name: name, mode: mode) ?? ""
            },
            selectCharacter: { [weak self] target in
                await self?.handleScriptSelectCharacter(target: target) ?? ""
            },
            runQuickReply: { [weak self] setName, target, arguments in
                await self?.handleScriptRunQuickReply(
                    setName: setName,
                    target: target,
                    arguments: arguments,
                    cachedSets: cachedSets,
                    depth: depth + 1
                ) ?? ""
            },
            toggleQuickReplySet: { [weak self] name, scope, visible, enable in
                await self?.handleScriptToggleQuickReplySet(name: name, scope: scope, visible: visible, enable: enable)
            },
            summarize: { [weak self] text, quiet, _, prompt in
                await self?.runSummarize(customText: text, quiet: quiet, promptOverride: prompt) ?? ""
            },
            onLocalVariablesChanged: { [weak self] variables in
                await self?.handleScriptLocalVariables(variables)
            },
            onGlobalVariablesChanged: { [weak self] variables in
                await self?.handleScriptGlobalVariables(variables)
            }
        )
    }

    private func handleScriptSend(text: String, name: String?, at: Int?, compact: Bool) -> String {
        let trimmedName = name.map(jsTrim) ?? ""
        let resolvedName = trimmedName.isEmpty ? app.userName : trimmedName
        var message = ChatMessage(name: resolvedName, isUser: true, text: text)
        if trimmedName.isEmpty || resolvedName == app.userName,
           app.settings["power_user"]?["personas"]?[personaAvatar] != nil {
            message.raw["force_avatar"] = .string(PersonaLibrary.avatarReference(personaAvatar))
        }
        if compact {
            var extra = message.extra
            extra["compact"] = .bool(true)
            message.extra = extra
        }
        insertScriptMessage(message, at: at)
        return text
    }

    private func handleScriptSendAs(text: String, name: String, avatar: String?, at: Int?, compact: Bool) -> String {
        let speakerName = jsTrim(name).isEmpty ? character.name : jsTrim(name)
        var message = ChatMessage(name: speakerName, isUser: false, text: text)
        let matchedAvatar = resolvedAvatar(explicit: avatar, speakerName: speakerName)
        if let matchedAvatar, !matchedAvatar.isEmpty {
            message.raw["original_avatar"] = .string(matchedAvatar)
            message.raw["force_avatar"] = .string("/thumbnail?type=avatar&file=\(matchedAvatar)")
        }
        if compact {
            var extra = message.extra
            extra["compact"] = .bool(true)
            message.extra = extra
        }
        insertScriptMessage(message, at: at)
        return text
    }

    private func handleScriptSendSystem(text: String, name: String?, at: Int?, compact: Bool) -> String {
        let trimmedName = name.map(jsTrim) ?? ""
        let resolvedName = trimmedName.isEmpty ? "System" : trimmedName
        // `is_system` stays false, as in ST's `sendNarratorMessage`; the initializer sets it.
        var message = ChatMessage(name: resolvedName, isUser: false, text: text)
        var extra = message.extra
        extra["type"] = .string("narrator")
        if compact {
            extra["compact"] = .bool(true)
        }
        message.extra = extra
        insertScriptMessage(message, at: at)
        return text
    }

    private func resolvedAvatar(explicit: String?, speakerName: String) -> String? {
        if let explicit, !explicit.isEmpty { return explicit }
        if let member = groupMembers.first(where: { $0.name.localizedCaseInsensitiveCompare(speakerName) == .orderedSame }) {
            return member.avatar
        }
        if let char = app.characters.first(where: { $0.name.localizedCaseInsensitiveCompare(speakerName) == .orderedSame }) {
            return char.avatar
        }
        return isGroup ? nil : character.avatar
    }

    private func insertScriptMessage(_ message: ChatMessage, at index: Int?) {
        if let index {
            let resolved = index < 0 ? file.messages.count + index : index
            let clamped = min(max(0, resolved), file.messages.count)
            file.messages.insert(message, at: clamped)
            displayCache.removeAll()
        } else {
            file.messages.append(message)
        }
        save()
    }

    private func handleScriptEcho(text: String, severity: String, title: String?) {
        scriptBanner = STScriptEcho(text: text, severity: severity, title: title)
    }

    private func requestScriptInput(prompt: String, defaultValue: String) async -> String {
        if let existing = scriptInputContinuation {
            let fallback = scriptInputRequest?.defaultValue ?? ""
            scriptInputRequest = nil
            scriptInputContinuation = nil
            existing.resume(returning: fallback)
        }
        return await withCheckedContinuation { continuation in
            self.scriptInputContinuation = continuation
            self.scriptInputRequest = ScriptInputRequest(prompt: prompt, defaultValue: defaultValue)
        }
    }

    private func handleScriptTrigger(member: String?, awaitCompletion: Bool) async {
        guard !isGenerating else { return }
        if isGroup {
            if let member, !member.isEmpty, let matched = groupMembers.first(where: {
                $0.name.localizedCaseInsensitiveCompare(member) == .orderedSame || $0.avatar == member
            }) {
                triggerGroupSpeaker(matched)
            } else {
                triggerGroupAutoTurn()
            }
        } else if let connection = generationConnection() {
            generate(type: "normal", connection: connection)
        }
        if awaitCompletion, let task = generation {
            await task.value
        }
    }

    private func handleScriptContinue(awaitCompletion: Bool) async {
        guard !isGenerating else { return }
        continueLast()
        if awaitCompletion, let task = generation {
            await task.value
        }
    }

    private func handleScriptSwipe(direction: String, awaitCompletion: Bool) async {
        guard !isGenerating else { return }
        swipe(forward: direction != "left")
        if awaitCompletion, let task = generation {
            await task.value
        }
    }

    private func handleScriptRegenerate(awaitCompletion: Bool) async {
        guard !isGenerating else { return }
        regenerate()
        if awaitCompletion, let task = generation {
            await task.value
        }
    }

    private func handleScriptImpersonate(awaitCompletion: Bool) async {
        guard !isGenerating else { return }
        impersonate()
        if awaitCompletion, let task = generation {
            await task.value
        }
    }

    private func handleScriptCut(rangeText: String) -> String {
        let indices = parseMessageRange(rangeText, count: file.messages.count)
        guard !indices.isEmpty else { return "0" }
        for index in indices.sorted(by: >) where file.messages.indices.contains(index) {
            file.messages.remove(at: index)
        }
        displayCache.removeAll()
        save()
        return String(indices.count)
    }

    private func handleScriptDelete(count: Int?) -> String {
        guard !isGenerating, !file.messages.isEmpty else { return "0" }
        let removeCount = min(max(0, count ?? 1), file.messages.count)
        guard removeCount > 0 else { return "0" }
        file.messages.removeLast(removeCount)
        displayCache.removeAll()
        save()
        return String(removeCount)
    }

    private func handleScriptEdit(index: Int?, text: String) -> String {
        guard !file.messages.isEmpty else { return text }
        let target: Int
        if let index {
            target = index < 0 ? file.messages.count + index : index
        } else {
            target = file.messages.count - 1
        }
        guard file.messages.indices.contains(target) else { return text }
        edit(at: target, text: text)
        displayCache[target] = nil
        return text
    }

    private func handleScriptNote(_ value: String?) -> String {
        if let value {
            setMetadata(AuthorsNote.Key.prompt, .string(value))
            return value
        }
        return file.metadata[AuthorsNote.Key.prompt]?.stringValue ?? ""
    }

    private func handleScriptNoteDepth(_ depth: Int?) -> String {
        if let depth {
            let clamped = max(0, depth)
            setMetadata(AuthorsNote.Key.depth, .number(Double(clamped)))
            return String(clamped)
        }
        let current = file.metadata[AuthorsNote.Key.depth]?.intValue ?? Int(AuthorsNoteSettings(settings: app.settings).defaultDepth)
        return String(current)
    }

    private func handleScriptNoteFrequency(_ frequency: Int?) -> String {
        if let frequency {
            let clamped = max(0, frequency)
            setMetadata(AuthorsNote.Key.interval, .number(Double(clamped)))
            return String(clamped)
        }
        let current = file.metadata[AuthorsNote.Key.interval]?.intValue ?? Int(AuthorsNoteSettings(settings: app.settings).defaultInterval)
        return String(current)
    }

    private func handleScriptNoteRole(_ role: String?) -> String {
        if let role {
            let numeric: Double = switch role.lowercased() {
            case "user": 1
            case "assistant": 2
            default: 0
            }
            setMetadata(AuthorsNote.Key.role, .number(numeric))
            return role.lowercased()
        }
        let raw = file.metadata[AuthorsNote.Key.role]?.intValue ?? 0
        return (ExtensionPromptRole(rawValue: raw) ?? .system).chatRole
    }

    private func handleScriptMessageRole(index: Int?, role: String?) -> String {
        guard !file.messages.isEmpty else { return "" }
        let target: Int
        if let index {
            target = index < 0 ? file.messages.count + index : index
        } else {
            target = file.messages.count - 1
        }
        guard file.messages.indices.contains(target) else { return "" }
        if let role {
            var message = file.messages[target]
            switch role.lowercased() {
            case "user":
                message.isUser = true
                message.isSystem = false
            case "system":
                message.isUser = false
                message.isSystem = true
            default:
                message.isUser = false
                message.isSystem = false
            }
            file.messages[target] = message
            displayCache[target] = nil
            save()
        }
        let updated = file.messages[target]
        if updated.isSystem { return "system" }
        return updated.isUser ? "user" : "assistant"
    }

    private func handleScriptSelectPersona(name: String, mode: String) -> String {
        guard let match = app.personas.first(where: {
            $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame || $0.avatar == name
        }) else {
            return ""
        }
        selectPersona(match.avatar)
        if mode == "lock" {
            setPersonaLock(true)
        }
        return match.name
    }

    private func handleScriptSelectCharacter(target: String) -> String {
        let trimmed = jsTrim(target)
        guard !trimmed.isEmpty else { return "" }
        guard let match = app.characters.first(where: {
            $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame || $0.avatar == trimmed
        }) else {
            return ""
        }
        app.requestSelectCharacter(avatar: match.avatar)
        return match.name
    }

    private func handleScriptRunQuickReply(
        setName: String?,
        target: String,
        arguments: [String: String],
        cachedSets: [String: QuickReplySet]?,
        depth: Int
    ) async -> String {
        let loadedSets: [String: QuickReplySet]
        if let cachedSets {
            loadedSets = cachedSets
        } else {
            loadedSets = await app.loadQuickReplySets()
        }

        let candidates: [QuickReplyLibrary.ActiveQuickReply]
        if let setName, !setName.isEmpty, let set = loadedSets[setName] {
            candidates = set.qrList.map { QuickReplyLibrary.ActiveQuickReply(set: set, item: $0) }
        } else {
            let targetAvatar = isGroup ? nil : character.avatar
            candidates = app.quickReplyLibrary.allActiveItems(
                setsByName: loadedSets,
                chatMetadata: file.metadata,
                characterAvatar: targetAvatar
            )
        }

        let trimmedTarget = jsTrim(target)
        let match: QuickReplyLibrary.ActiveQuickReply?
        if let named = candidates.first(where: { $0.item.label.localizedCaseInsensitiveCompare(trimmedTarget) == .orderedSame }) {
            match = named
        } else if let idx = Int(trimmedTarget), candidates.indices.contains(idx) {
            match = candidates[idx]
        } else {
            match = nil
        }

        guard let entry = match else { return "" }
        let action = QuickReplyLibrary.resolveAction(for: entry.item, in: entry.set, currentDraft: draft)
        return await executeQuickReplyAction(action, setsByName: loadedSets, arguments: arguments, depth: depth)
    }

    private func handleScriptToggleQuickReplySet(name: String, scope: STScriptQRScope, visible: Bool?, enable: Bool?) {
        switch scope {
        case .global:
            app.updateQuickReplyLibrary { library in
                library.applyGlobalSet(name, visible: visible, enable: enable)
            }
        case .chat:
            var metadata = file.metadata
            QuickReplyLibrary.applyChatSet(name, visible: visible, enable: enable, in: &metadata)
            if let value = metadata["quickReply"] {
                setMetadata("quickReply", value)
            }
        }
    }

    private func handleScriptLocalVariables(_ variables: JSONObject) {
        var metadata = file.metadata
        STScriptEngine.setLocalVariables(variables, in: &metadata)
        file.metadata = metadata
        save()
    }

    private func handleScriptGlobalVariables(_ variables: JSONObject) {
        app.updateSettings { settings in
            STScriptEngine.setGlobalVariables(variables, in: &settings)
        }
    }

    private func parseMessageRange(_ rangeText: String, count: Int) -> [Int] {
        guard count > 0 else { return [] }
        let trimmed = jsTrim(rangeText)
        guard !trimmed.isEmpty else { return [] }

        func resolveIndex(_ raw: Substring) -> Int? {
            guard let parsed = Int(raw.trimmingCharacters(in: .whitespaces)) else { return nil }
            let resolved = parsed < 0 ? count + parsed : parsed
            return min(max(0, resolved), count - 1)
        }

        if let dashIndex = trimmed.dropFirst().firstIndex(of: "-") {
            let left = trimmed[..<dashIndex]
            let right = trimmed[trimmed.index(after: dashIndex)...]
            guard let start = resolveIndex(left), let end = resolveIndex(right), start <= end else { return [] }
            return Array(start...end)
        }
        guard let single = resolveIndex(Substring(trimmed)) else { return [] }
        return [single]
    }

    private func substituteMacros(_ text: String, inputOverride: String? = nil) -> String {
        let state = MacroState(
            localVariables: VariableScope(values: STScriptEngine.localVariables(in: file.metadata)),
            globalVariables: VariableScope(values: STScriptEngine.globalVariables(in: app.settings))
        )
        state.chat = file.messages
        state.chatMetadata = file.metadata
        state.chatID = chatName
        state.inputText = inputOverride ?? draft
        state.powerUser = app.settings["power_user"]?.objectValue ?? JSONObject()
        var cardSource = CharacterCardSource(character: character, chatMetadata: file.metadata)
        cardSource.personaDescription = PersonaSettings(settings: app.settings).description
        let macros = MacroContext(
            engine: app.engine,
            state: state,
            userName: app.userName,
            characterName: displayTitle,
            cardSource: cardSource
        )
        macros.model = app.provider.model(in: app.chatSettings)
        return macros.substitute(text)
    }

    // MARK: - Summarize

    private func maybeAutoSummarize(atMessageIndex checkpointIndex: Int) async {
        let settings = app.summarizeSettings
        guard SummarizeLibrary.shouldAutoSummarize(chat: file.messages, settings: settings) else { return }
        await runSummarize(quiet: false, isAutomatic: true, checkpointIndex: checkpointIndex)
    }

    @discardableResult
    public func runSummarize(
        customText: String? = nil,
        quiet: Bool = false,
        promptOverride: String? = nil,
        isAutomatic: Bool = false,
        checkpointIndex: Int? = nil
    ) async -> String? {
        guard !isSummarizing else { return nil }
        isSummarizing = true
        defer { isSummarizing = false }

        let chatSettings = app.chatSettings
        let provider = app.provider
        let apiKey = app.apiKey(for: provider)
        if let validation = provider.validationError(settings: chatSettings, apiKey: apiKey) {
            if !isAutomatic { errorMessage = validation }
            return nil
        }
        guard let wire = provider.wire(settings: chatSettings, sessionID: chatName) else { return nil }

        var memSettings = app.summarizeSettings
        if let promptOverride, !jsTrim(promptOverride).isEmpty {
            memSettings.prompt = promptOverride
        }

        let turns: [ChatTurn]
        if let customText, !jsTrim(customText).isEmpty {
            let sysPrompt = jsTrim(memSettings.prompt).isEmpty ? SummarizeSettings.defaultPrompt : memSettings.prompt
            let resolvedSys = substituteMacros(
                sysPrompt.replacingOccurrences(of: "{{words}}", with: String(max(1, memSettings.maxWords)), options: .caseInsensitive)
            )
            var explicitTurns: [ChatTurn] = []
            if !jsTrim(resolvedSys).isEmpty {
                explicitTurns.append(ChatTurn(role: .system, content: jsTrim(resolvedSys)))
            }
            explicitTurns.append(ChatTurn(role: .user, content: substituteMacros(customText)))
            turns = explicitTurns
        } else {
            let existingSummary = SummarizeLibrary.currentSummary(in: file.metadata, chat: file.messages)
            turns = SummarizeLibrary.buildSummarizationMessages(
                chat: file.messages,
                existingSummary: existingSummary,
                settings: memSettings,
                substitute: { self.substituteMacros($0) },
                maxContextTokens: max(512, chatSettings.maxContext - chatSettings.maxTokens)
            )
        }
        guard !turns.isEmpty else { return nil }

        let request = ChatGenerationRequest(
            messages: turns,
            model: provider.model(in: chatSettings),
            temperature: chatSettings.temperature,
            maxTokens: memSettings.overrideResponseLength > 0 ? memSettings.overrideResponseLength : nil,
            stream: false
        )
        let spec: HTTPRequestSpec
        do {
            spec = try wire.makeRequest(request, apiKey: apiKey)
        } catch {
            if !isAutomatic { errorMessage = error.localizedDescription }
            return nil
        }

        do {
            let result = try await app.client.complete(spec, source: chatSettings.source)
            let cleaned = SummarizeLibrary.cleanSummarizedResponse(result.text)
            guard !cleaned.isEmpty else { return nil }
            if !quiet {
                var metadata = file.metadata
                if customText == nil {
                    var messages = file.messages
                    let targetIndex = checkpointIndex.flatMap { messages.indices.contains($0) ? $0 : nil }
                    SummarizeLibrary.recordSummary(cleaned, in: &metadata, chat: &messages, atMessageIndex: targetIndex)
                    file.messages = messages
                } else {
                    SummarizeLibrary.setSummary(cleaned, in: &metadata)
                }
                file.metadata = metadata
                save()
            }
            return cleaned
        } catch {
            if !isAutomatic { errorMessage = error.localizedDescription }
            return nil
        }
    }

    // MARK: - Vectors & Data Bank RAG

    private func buildVectorPrompts(
        for chat: [ChatMessage],
        character: TavernCharacter,
        metadata: JSONObject,
        vectorSettings: VectorSettings
    ) async -> (chatPrompt: ExtensionPrompt?, dataBankPrompt: ExtensionPrompt?) {
        guard vectorSettings.enabled, let store = app.store else { return (nil, nil) }
        let queryText = VectorIndex.buildQueryText(from: chat, scanDepth: vectorSettings.scan)
        guard !queryText.isEmpty else { return (nil, nil) }

        let credentials = app.resolvedEmbeddingCredentials(for: vectorSettings)
        var dataBankPrompt: ExtensionPrompt?
        var chatPrompt: ExtensionPrompt?

        do {
            if vectorSettings.includeDataBank {
                dataBankPrompt = try await queryDataBankVectorPrompt(
                    queryText: queryText,
                    character: character,
                    metadata: metadata,
                    vectorSettings: vectorSettings,
                    store: store,
                    credentials: credentials
                )
            }
            if vectorSettings.includeChat || vectorSettings.includeWorldInfo {
                chatPrompt = try await queryChatAndWorldVectorPrompt(
                    queryText: queryText,
                    chat: chat,
                    character: character,
                    metadata: metadata,
                    vectorSettings: vectorSettings,
                    store: store,
                    credentials: credentials
                )
            }
        } catch {
            if vectorSettings.isOpenAISource {
                scriptBanner = STScriptEcho(text: error.localizedDescription, severity: "warning")
            }
        }
        return (chatPrompt, dataBankPrompt)
    }

    private func queryDataBankVectorPrompt(
        queryText: String,
        character: TavernCharacter,
        metadata: JSONObject,
        vectorSettings: VectorSettings,
        store: DataStore,
        credentials: (baseURL: URL?, apiKey: String?)
    ) async throws -> ExtensionPrompt? {
        let activeItems = DataBankLibrary.activeAttachments(settings: app.settings, character: character, chatMetadata: metadata)
            .map(\.attachment)
        guard !activeItems.isEmpty else { return nil }

        let sources: [(id: String, name: String, text: String)] = await Task.detached(priority: .userInitiated) {
            var loaded: [(id: String, name: String, text: String)] = []
            for item in activeItems {
                if let text = try? store.readDataBankText(for: item),
                   !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    loaded.append((item.url, item.name, text))
                }
            }
            return loaded
        }.value
        guard !sources.isEmpty else { return nil }

        let saved = await Task.detached(priority: .userInitiated) {
            store.loadVectorCollection(id: VectorIndex.dataBankCollectionID)
        }.value
        let existingChatChunks = (saved?.chunks ?? []).filter { $0.sourceID.hasPrefix("chat#") }
        let existingDBChunks = (saved?.chunks ?? []).filter { !$0.sourceID.hasPrefix("chat#") }
        let cachedDBCollection = saved.map { VectorCollection(id: $0.id, model: $0.model, chunks: existingDBChunks, updatedAt: $0.updatedAt) }

        let (collection, changed) = try await reconcileVectorCollection(
            id: VectorIndex.dataBankCollectionID,
            sources: sources,
            cached: cachedDBCollection,
            settings: vectorSettings,
            credentials: credentials
        )
        if changed {
            var toPersist = collection
            if vectorSettings.includeChat, !existingChatChunks.isEmpty {
                toPersist.chunks.append(contentsOf: existingChatChunks)
            }
            let snapshot = toPersist
            try? await Task.detached(priority: .userInitiated) {
                try store.saveVectorCollection(snapshot)
            }.value
        }

        let results = try await app.embeddings.searchCollection(
            collection,
            queryText: queryText,
            settings: vectorSettings,
            baseURL: credentials.baseURL,
            apiKey: credentials.apiKey
        )
        return VectorIndex.buildExtensionPrompt(results: results, settings: vectorSettings, includeSourceNames: true)
    }

    private func queryChatAndWorldVectorPrompt(
        queryText: String,
        chat: [ChatMessage],
        character: TavernCharacter,
        metadata: JSONObject,
        vectorSettings: VectorSettings,
        store: DataStore,
        credentials: (baseURL: URL?, apiKey: String?)
    ) async throws -> ExtensionPrompt? {
        var sources: [(id: String, name: String, text: String)] = []

        if vectorSettings.includeChat {
            let nonSystem = chat.enumerated().filter { !$0.element.isSystem }
            let retain = max(1, vectorSettings.scan)
            let older = nonSystem.dropLast(min(nonSystem.count, retain))
            for (index, msg) in older {
                let trimmed = msg.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let speaker = msg.name.isEmpty ? (msg.isUser ? "Usuario" : "Asistente") : msg.name
                sources.append(("chat#\(index)", speaker, trimmed))
            }
        }

        if vectorSettings.includeWorldInfo {
            let worldSettings = WorldInfoSettings(settings: app.settings)
            let persona = PersonaSettings(settings: app.settings)
            let loreCharacters = (isGroup && !groupMembers.isEmpty) ? groupMembers : [character]
            var characterWorlds: [String] = []
            for member in loreCharacters {
                if let world = member.world, !world.isEmpty, !characterWorlds.contains(world) {
                    characterWorlds.append(world)
                }
                for extra in worldSettings.characterLore[GenerationPlanner.fileName(of: member.avatar)] ?? [] where !characterWorlds.contains(extra) {
                    characterWorlds.append(extra)
                }
            }
            let resolvedCharacterWorlds = characterWorlds
            let chatWorld = metadata["world_info"]?.stringValue
            let resolvedChatWorld = chatWorld?.isEmpty == true ? nil : chatWorld
            let personaLorebook = persona.lorebook.isEmpty ? nil : persona.lorebook
            let worldSources: [(id: String, name: String, text: String)] = await Task.detached(priority: .userInitiated) {
                let entries = WorldInfoLibrary.sortedEntries(
                    settings: worldSettings,
                    characterWorlds: resolvedCharacterWorlds,
                    chatWorld: resolvedChatWorld,
                    personaWorld: personaLorebook,
                    load: { try? store.loadWorld(named: $0) }
                )
                var mapped: [(id: String, name: String, text: String)] = []
                for (idx, entry) in entries.enumerated() where !entry.isDisabled {
                    let trimmed = entry.content.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { continue }
                    let label = entry.comment.isEmpty ? entry.world : entry.comment
                    mapped.append(("wi#\(entry.uid.jsString)#\(idx)", label, trimmed))
                }
                return mapped
            }.value
            sources.append(contentsOf: worldSources)
        }

        guard !sources.isEmpty else { return nil }
        let collectionID = "memory_\(STFormat.sanitizeFileName(chatName))"
        let cached = await Task.detached(priority: .userInitiated) {
            store.loadVectorCollection(id: collectionID)
        }.value
        let (collection, changed) = try await reconcileVectorCollection(
            id: collectionID,
            sources: sources,
            cached: cached,
            settings: vectorSettings,
            credentials: credentials
        )
        if changed {
            try? await Task.detached(priority: .userInitiated) {
                try store.saveVectorCollection(collection)
            }.value
        }

        let results = try await app.embeddings.searchCollection(
            collection,
            queryText: queryText,
            settings: vectorSettings,
            baseURL: credentials.baseURL,
            apiKey: credentials.apiKey
        )
        return VectorIndex.buildExtensionPrompt(results: results, settings: vectorSettings, includeSourceNames: true)
    }

    private func reconcileVectorCollection(
        id: String,
        sources: [(id: String, name: String, text: String)],
        cached: VectorCollection?,
        settings: VectorSettings,
        credentials: (baseURL: URL?, apiKey: String?)
    ) async throws -> (collection: VectorCollection, changed: Bool) {
        let modelCompatible: Bool = {
            guard let cached, !cached.chunks.isEmpty else { return false }
            if settings.isOpenAISource {
                let resolved = settings.model.trimmingCharacters(in: .whitespacesAndNewlines)
                let expected = resolved.isEmpty ? VectorSettings.defaultModel : resolved
                return cached.model == "openai:\(expected)"
            }
            return cached.model.hasPrefix("local")
        }()

        guard modelCompatible, let cached else {
            let built = try await app.embeddings.buildCollection(
                id: id,
                sources: sources,
                settings: settings,
                baseURL: credentials.baseURL,
                apiKey: credentials.apiKey
            )
            return (built, true)
        }

        var cachedByHash: [Int64: [Double]] = [:]
        for chunk in cached.chunks where !chunk.vector.isEmpty {
            cachedByHash[chunk.hash] = chunk.vector
        }
        let existingDimension = cached.chunks.first(where: { !$0.vector.isEmpty })?.vector.count
        let forceHash = cached.model.hasPrefix("local:hash-")

        var assembled: [VectorChunk] = []
        var missingIndices: [Int] = []
        var missingTexts: [String] = []
        var globalIndex = 0

        for source in sources {
            for slice in VectorIndex.chunkText(source.text, chunkSize: settings.chunkSize, overlap: settings.chunkOverlap) {
                let hash = STHash.stringHash(slice)
                if let cachedVector = cachedByHash[hash],
                   existingDimension == nil || cachedVector.count == existingDimension {
                    assembled.append(VectorChunk(index: globalIndex, sourceID: source.id, sourceName: source.name, text: slice, vector: cachedVector))
                } else {
                    missingIndices.append(assembled.count)
                    missingTexts.append(slice)
                    assembled.append(VectorChunk(index: globalIndex, sourceID: source.id, sourceName: source.name, text: slice, vector: []))
                }
                globalIndex += 1
            }
        }

        var finalModel = cached.model
        var changed = assembled.count != cached.chunks.count
        if !missingTexts.isEmpty {
            let (vectors, modelID) = try await app.embeddings.embed(
                missingTexts,
                settings: settings,
                baseURL: credentials.baseURL,
                apiKey: credentials.apiKey,
                preferredDimension: existingDimension,
                forceHashFallback: forceHash
            )
            for (offset, targetIdx) in missingIndices.enumerated() where vectors.indices.contains(offset) {
                assembled[targetIdx].vector = vectors[offset]
            }
            if cached.chunks.isEmpty { finalModel = modelID }
            changed = true
        }

        return (VectorCollection(id: id, model: finalModel, chunks: assembled), changed)
    }
}
