import Foundation
import Observation
import STCore
import STPlatform

// ChatModel: sending, swipes, edits, chats and personas.

@MainActor
extension ChatModel {
    // MARK: Actions

    public var personaAvatar: String { app.personaLibrary.selectedAvatar }

    public func activatePersona() {
        app.takeConnection(for: self)
        let profileRequest = app.beginConnectionProfileRequest()
        let boundAvatar = isGroup ? nil : character.avatar
        if isGenerating {
            if let generatingPersonaAvatar { app.selectPersona(generatingPersonaAvatar) }
            // The reply keeps the connection it started with, so the chat's
            // own profile applies now. Coming back mid-reply from a chat with
            // another profile would otherwise leave its server for the next message.
            app.beginBoundConnectionProfile(characterAvatar: boundAvatar, chatMetadata: file.metadata, request: profileRequest)
            return
        }
        var metadata = file.metadata
        let targetCharacter = isGroup ? "" : character.avatar
        personaChoices = app.loadPersonaForChat(character: targetCharacter, metadata: &metadata)
        if metadata != file.metadata { file.metadata = metadata; save() }
        refreshPersonaDisplay()

        let boundChatID = chatName
        let applying = app.beginBoundConnectionProfile(
            characterAvatar: boundAvatar, chatMetadata: file.metadata, request: profileRequest
        )
        guard !hasActivatedSession else { return }
        hasActivatedSession = true
        Task { [weak self] in
            await applying?.value
            await self?.runInitialSessionQuickReplies(in: boundChatID)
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

    func resolvedCharacterAvatar(for message: ChatMessage) -> String? {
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

    func resolvedSpeaker(for message: ChatMessage) -> TavernCharacter? {
        guard let avatar = resolvedCharacterAvatar(for: message) else { return nil }
        return groupMembers.first(where: { $0.avatar == avatar })
            ?? app.characters.first(where: { $0.avatar == avatar })
    }

    var groupMembers: [TavernCharacter] {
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
                    holdGenerationTime()
                    generationPreventsAutoExecute = preventAutoExecuteStack.last == true
                    generatingPersonaAvatar = personaAvatar
                    errorMessage = nil
                    reasoningPhase = .none
                    generation = Task { [weak self] in
                        guard let self else { return }
                        await self.runAutoQuickRepliesIfNeeded(for: .userMessage)
                        guard !Task.isCancelled else {
                            self.finishGeneration()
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
                            self.finishGeneration(completedOn: speakers.isEmpty ? nil : connection)
                        } else {
                            await self.executeSingleGeneration(type: "normal", connection: connection, userInput: text, groupSpeaker: nil)
                            self.finishGeneration(completedOn: connection)
                        }
                    }
                    return
                }
            }
            dispatchSendGeneration(connection: connection, userInput: text)
            return
        }

        isGenerating = true
        holdGenerationTime()
        generationPreventsAutoExecute = preventAutoExecuteStack.last == true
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
            guard !Task.isCancelled else {
                self.finishGeneration()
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
                guard !speakers.isEmpty else {
                    self.finishGeneration()
                    return
                }
                await self.runGroupTurns(speakers: speakers, type: "normal", connection: connection, userInput: text)
                self.finishGeneration(completedOn: connection)
            } else {
                await self.executeSingleGeneration(type: "normal", connection: connection, userInput: text, groupSpeaker: nil)
                self.finishGeneration(completedOn: connection)
            }
        }
    }

    func makeUserMessage(text: String) -> ChatMessage {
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

    func dispatchSendGeneration(connection: GenerationConnection, userInput: String) {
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
        let avatar = speaker.avatar
        let disabled = !currentGroup.isMemberDisabled(avatar)
        currentGroup.setMemberDisabled(avatar, disabled: disabled)
        updateGroup(currentGroup)
        let groupToSave = currentGroup
        Task { [weak self] in
            guard let self else { return }
            do {
                let saved = try await self.app.updateGroup(groupToSave) { $0.setMemberDisabled(avatar, disabled: disabled) }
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
                pendingRegenerateRestore = (file.messages.count - 1, last)
                file.messages.removeLast()
            }
            if let speaker = targetSpeaker {
                startGroupGeneration(speakers: [speaker], type: "regenerate", connection: connection)
            } else {
                triggerGroupAutoTurn()
            }
            restoreIfRegenerationDidNotStart()
            return
        }
        if let last = file.messages.last, !last.isUser, file.messages.count > 1 || last.swipes == nil {
            pendingRegenerateRestore = (file.messages.count - 1, last)
            file.messages.removeLast()
        }
        generate(type: "regenerate", connection: connection)
    }

    /// Nothing started (no speaker left to answer): the removed reply goes back at once.
    func restoreIfRegenerationDidNotStart() {
        guard !isGenerating, let pending = pendingRegenerateRestore else { return }
        pendingRegenerateRestore = nil
        restoreRegeneratedReply(index: pending.index, original: pending.original, failed: true)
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
    func select(swipe index: Int, of message: inout ChatMessage, swipes: [JSONValue]) {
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
                _ = try? await self.app.updateGroup(groupToSave) { $0.select(chat: resolvedID) }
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
        chatMetadata[key]
    }

    public func setMetadata(_ key: String, _ value: JSONValue) {
        var metadata = file.metadata
        metadata[key] = value
        file.metadata = metadata
        save()
    }

    /// Whose look the chat follows: the character's or the group's.
    var lookOwner: String { group.map { "group:" + $0.id } ?? character.avatar }

    func replaceLook(from metadata: JSONObject) {
        guard metadata != file.metadata else { return }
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
                _ = try? await self.app.updateGroup(groupToSave) { $0.select(chat: chatID) }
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
                let branchID = result.0
                let savedGroup = try await app.updateGroup(currentGroup) { $0.select(chat: branchID) }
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

}
