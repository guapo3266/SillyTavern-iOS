import Foundation
import Observation
import STCore
import STPlatform

// ChatModel: STscript and Quick Replies.

@MainActor
extension ChatModel {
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
        let chatID = chatName
        let action = QuickReplyLibrary.resolveAction(
            for: entry.item,
            in: entry.set,
            currentDraft: draft
        )
        Task { [weak self] in
            await self?.executeQuickReplyAction(action, in: chatID, depth: 0)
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
        let time = BackgroundTime("Script")
        defer {
            isExecutingScript = false
            time.end()
        }
        return await executeScriptCore(script, initialPipe: initialPipe, arguments: arguments, depth: 0)
    }

    var hasConfiguredQuickReplySets: Bool {
        let library = QuickReplyLibrary(settings: currentEffectiveSettings().settings)
        guard library.isEnabled else { return false }
        if !library.globalConfig.setList.isEmpty { return true }
        if !QuickReplyLibrary.chatConfig(in: file.metadata).setList.isEmpty { return true }
        if !isGroup, !library.characterConfig(for: character.avatar).setList.isEmpty { return true }
        return false
    }

    func runInitialSessionQuickReplies(in chatID: String) async {
        guard canContinueScript(in: chatID) else { return }
        if app.consumeStartupQuickRepliesFlag() {
            await runAutoQuickRepliesIfNeeded(for: .startup, in: chatID)
        }
        await runAutoQuickRepliesIfNeeded(for: .chatChange, in: chatID)
    }

    func schedulePostSwitchQuickReplies(isNewChat: Bool) {
        guard hasConfiguredQuickReplySets else { return }
        let chatID = chatName
        Task { [weak self] in
            guard let self else { return }
            if isNewChat {
                await self.runAutoQuickRepliesIfNeeded(for: .newChat, in: chatID)
            }
            await self.runAutoQuickRepliesIfNeeded(for: .chatChange, in: chatID)
        }
    }

    func runAutoQuickRepliesIfNeeded(for event: QuickReplyAutoEvent, in originatingChatID: String? = nil) async {
        let chatID = originatingChatID ?? chatName
        // SillyTavern's `checkExecute`: not while a Quick Reply that prevents
        // auto-execution runs, nor during the generation one of them started.
        guard canContinueScript(in: chatID), hasConfiguredQuickReplySets, !activeAutoEvents.contains(event),
              preventAutoExecuteStack.last != true, !generationPreventsAutoExecute else { return }
        activeAutoEvents.insert(event)
        defer { activeAutoEvents.remove(event) }

        let setsByName = await app.loadQuickReplySets()
        guard canContinueScript(in: chatID), !setsByName.isEmpty else { return }
        let targetAvatar = isGroup ? nil : character.avatar
        let library = QuickReplyLibrary(settings: currentEffectiveSettings().settings)
        let items = library.autoExecuteItems(
            for: event,
            setsByName: setsByName,
            chatMetadata: file.metadata,
            characterAvatar: targetAvatar
        )
        for entry in items {
            guard canContinueScript(in: chatID) else { break }
            preventAutoExecuteStack.append(entry.item.preventAutoExecute)
            defer { preventAutoExecuteStack.removeLast() }
            let action = QuickReplyLibrary.resolveAction(
                for: entry.item,
                in: entry.set,
                currentDraft: draft,
                isAutoExecute: true
            )
            await executeQuickReplyAction(action, in: chatID, setsByName: setsByName, depth: 0)
        }
    }

    @discardableResult
    func executeQuickReplyAction(
        _ action: QuickReplyTapAction,
        in chatID: String,
        setsByName: [String: QuickReplySet]? = nil,
        arguments: [String: String] = [:],
        depth: Int
    ) async -> String {
        guard canContinueScript(in: chatID) else { return "" }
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
    func executeScriptCore(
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
        let effectiveSettings = currentEffectiveSettings().settings
        let effectiveChat = ChatCompletionSettings(settings: effectiveSettings)
        var context = STScriptContext(
            settings: effectiveSettings,
            chatMetadata: file.metadata,
            character: character,
            chat: file.messages,
            chatID: chatName,
            userName: AppModel.userName(in: effectiveSettings),
            characterName: displayTitle,
            inputText: draft,
            groupMembers: groupMembersList,
            model: Provider.current(in: effectiveChat).model(in: effectiveChat),
            arguments: arguments
        )
        context.initialPipe = initialPipe

        let scriptChat = chatName
        let actions = makeScriptActions(cachedSets: cachedSets, depth: depth)
        do {
            let result = try await STScriptEngine.execute(script, context: &context, actions: actions)
            if chatName == scriptChat {
                applyNoteMetadataDelta(from: context.chatMetadata)
            }
            if let lastEcho = result.echoMessages.last {
                scriptBanner = lastEcho
            }
            return result
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func applyNoteMetadataDelta(from updated: JSONObject) {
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

    /// Scripts only touch the chat they started in. Opening another chat of
    /// the same character (same model) stops the script: `/wait 10000 | /del 1`
    /// would otherwise delete from the chat opened meanwhile.
    func scriptMayTouchChat(_ scriptChat: String) -> Bool {
        guard canContinueScript(in: scriptChat) else {
            withUnsafeCurrentTask { $0?.cancel() }
            return false
        }
        return true
    }

    private func canContinueScript(in chatID: String) -> Bool {
        !Task.isCancelled && chatName == chatID && app.reloadGeneration == openedAtReload
    }

    func makeScriptActions(cachedSets: [String: QuickReplySet]?, depth: Int) -> STScriptActions {
        let scriptChat = chatName
        return STScriptActions(
            send: { [weak self] text, name, at, compact in
                guard let self, await self.scriptMayTouchChat(scriptChat) else { return text }
                return await self.handleScriptSend(text: text, name: name, at: at, compact: compact)
            },
            sendAs: { [weak self] text, name, avatar, at, compact in
                guard let self, await self.scriptMayTouchChat(scriptChat) else { return text }
                return await self.handleScriptSendAs(text: text, name: name, avatar: avatar, at: at, compact: compact)
            },
            sendSystem: { [weak self] text, name, at, compact in
                guard let self, await self.scriptMayTouchChat(scriptChat) else { return text }
                return await self.handleScriptSendSystem(text: text, name: name, at: at, compact: compact)
            },
            echo: { [weak self] text, severity, title in
                await self?.handleScriptEcho(text: text, severity: severity, title: title)
            },
            input: { [weak self] prompt, defaultValue in
                await self?.requestScriptInput(prompt: prompt, defaultValue: defaultValue) ?? defaultValue
            },
            trigger: { [weak self] member, awaitCompletion in
                guard let self, await self.scriptMayTouchChat(scriptChat) else { return }
                await self.handleScriptTrigger(member: member, awaitCompletion: awaitCompletion)
            },
            continueGeneration: { [weak self] _, awaitCompletion in
                guard let self, await self.scriptMayTouchChat(scriptChat) else { return }
                await self.handleScriptContinue(awaitCompletion: awaitCompletion)
            },
            swipe: { [weak self] direction, awaitCompletion in
                guard let self, await self.scriptMayTouchChat(scriptChat) else { return }
                await self.handleScriptSwipe(direction: direction, awaitCompletion: awaitCompletion)
            },
            regenerate: { [weak self] awaitCompletion in
                guard let self, await self.scriptMayTouchChat(scriptChat) else { return }
                await self.handleScriptRegenerate(awaitCompletion: awaitCompletion)
            },
            impersonate: { [weak self] _, awaitCompletion in
                guard let self, await self.scriptMayTouchChat(scriptChat) else { return }
                await self.handleScriptImpersonate(awaitCompletion: awaitCompletion)
            },
            cutMessages: { [weak self] rangeText in
                await self?.handleScriptCut(rangeText: rangeText, in: scriptChat) ?? ""
            },
            deleteMessages: { [weak self] count in
                await self?.handleScriptDelete(count: count, in: scriptChat) ?? ""
            },
            editMessage: { [weak self] index, newText in
                guard let self, await self.scriptMayTouchChat(scriptChat) else { return newText }
                return await self.handleScriptEdit(index: index, text: newText)
            },
            getOrSetNote: { [weak self] text in
                guard let self, await self.scriptMayTouchChat(scriptChat) else { return "" }
                return await self.handleScriptNote(text)
            },
            getOrSetNoteDepth: { [weak self] depth in
                guard let self, await self.scriptMayTouchChat(scriptChat) else { return "" }
                return await self.handleScriptNoteDepth(depth)
            },
            getOrSetNoteRole: { [weak self] role in
                guard let self, await self.scriptMayTouchChat(scriptChat) else { return "" }
                return await self.handleScriptNoteRole(role)
            },
            getOrSetMessageRole: { [weak self] index, role in
                guard let self, await self.scriptMayTouchChat(scriptChat) else { return "" }
                return await self.handleScriptMessageRole(index: index, role: role)
            },
            getOrSetNoteFrequency: { [weak self] frequency in
                guard let self, await self.scriptMayTouchChat(scriptChat) else { return "" }
                return await self.handleScriptNoteFrequency(frequency)
            },
            selectPersona: { [weak self] name, mode in
                await self?.handleScriptSelectPersona(name: name, mode: mode, in: scriptChat) ?? ""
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
                    depth: depth + 1,
                    in: scriptChat
                ) ?? ""
            },
            toggleQuickReplySet: { [weak self] name, scope, visible, enable in
                guard let self, await self.scriptMayTouchChat(scriptChat) else { return }
                await self.handleScriptToggleQuickReplySet(name: name, scope: scope, visible: visible, enable: enable)
            },
            summarize: { [weak self] text, quiet, _, prompt in
                guard let self, await self.scriptMayTouchChat(scriptChat) else { return "" }
                return await self.runSummarize(customText: text, quiet: quiet, promptOverride: prompt) ?? ""
            },
            onLocalVariablesChanged: { [weak self] variables in
                guard let self, await self.scriptMayTouchChat(scriptChat) else { return }
                await self.handleScriptLocalVariables(variables)
            },
            onGlobalVariablesChanged: { [weak self] variables in
                await self?.handleScriptGlobalVariables(variables)
            }
        )
    }

    func handleScriptSend(text: String, name: String?, at: Int?, compact: Bool) -> String {
        let effectiveSettings = currentEffectiveSettings().settings
        let activeUserName = AppModel.userName(in: effectiveSettings)
        let activePersonaAvatar = PersonaLibrary(settings: effectiveSettings).selectedAvatar
        let trimmedName = name.map(jsTrim) ?? ""
        let resolvedName = trimmedName.isEmpty ? activeUserName : trimmedName
        var message = ChatMessage(name: resolvedName, isUser: true, text: text)
        if trimmedName.isEmpty || resolvedName == activeUserName,
           effectiveSettings["power_user"]?["personas"]?[activePersonaAvatar] != nil {
            message.raw["force_avatar"] = .string(PersonaLibrary.avatarReference(activePersonaAvatar))
        }
        if compact {
            var extra = message.extra
            extra["compact"] = .bool(true)
            message.extra = extra
        }
        insertScriptMessage(message, at: at)
        return text
    }

    func handleScriptSendAs(text: String, name: String, avatar: String?, at: Int?, compact: Bool) -> String {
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

    func handleScriptSendSystem(text: String, name: String?, at: Int?, compact: Bool) -> String {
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

    func resolvedAvatar(explicit: String?, speakerName: String) -> String? {
        if let explicit, !explicit.isEmpty { return explicit }
        if let member = groupMembers.first(where: { $0.name.localizedCaseInsensitiveCompare(speakerName) == .orderedSame }) {
            return member.avatar
        }
        if let char = app.characters.first(where: { $0.name.localizedCaseInsensitiveCompare(speakerName) == .orderedSame }) {
            return char.avatar
        }
        return isGroup ? nil : character.avatar
    }

    func insertScriptMessage(_ message: ChatMessage, at index: Int?) {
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

    func handleScriptEcho(text: String, severity: String, title: String?) {
        scriptBanner = STScriptEcho(text: text, severity: severity, title: title)
    }

    func requestScriptInput(prompt: String, defaultValue: String) async -> String {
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

    func handleScriptTrigger(member: String?, awaitCompletion: Bool) async {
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

    func handleScriptContinue(awaitCompletion: Bool) async {
        guard !isGenerating else { return }
        continueLast()
        if awaitCompletion, let task = generation {
            await task.value
        }
    }

    func handleScriptSwipe(direction: String, awaitCompletion: Bool) async {
        guard !isGenerating else { return }
        swipe(forward: direction != "left")
        if awaitCompletion, let task = generation {
            await task.value
        }
    }

    func handleScriptRegenerate(awaitCompletion: Bool) async {
        guard !isGenerating else { return }
        regenerate()
        if awaitCompletion, let task = generation {
            await task.value
        }
    }

    func handleScriptImpersonate(awaitCompletion: Bool) async {
        guard !isGenerating else { return }
        impersonate()
        if awaitCompletion, let task = generation {
            await task.value
        }
    }

    func handleScriptCut(rangeText: String, in chatID: String) -> String {
        guard scriptMayTouchChat(chatID) else { return "" }
        guard let indices = parseMessageRange(rangeText, count: file.messages.count) else { return "0" }
        file.messages.removeSubrange(indices)
        displayCache.removeAll()
        save()
        return String(indices.count)
    }

    func handleScriptDelete(count: Int?, in chatID: String) -> String {
        guard scriptMayTouchChat(chatID) else { return "" }
        let removeCount = count ?? 1
        guard !isGenerating, removeCount > 0, removeCount <= file.messages.count else { return "0" }
        file.messages.removeLast(removeCount)
        displayCache.removeAll()
        save()
        return String(removeCount)
    }

    func handleScriptEdit(index: Int?, text: String) -> String {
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

    func handleScriptNote(_ value: String?) -> String {
        if let value {
            setMetadata(AuthorsNote.Key.prompt, .string(value))
            return value
        }
        return file.metadata[AuthorsNote.Key.prompt]?.stringValue ?? ""
    }

    func handleScriptNoteDepth(_ depth: Int?) -> String {
        if let depth {
            let clamped = max(0, depth)
            setMetadata(AuthorsNote.Key.depth, .number(Double(clamped)))
            return String(clamped)
        }
        let current = file.metadata[AuthorsNote.Key.depth]?.intValue
            ?? Int(AuthorsNoteSettings(settings: currentEffectiveSettings().settings).defaultDepth)
        return String(current)
    }

    func handleScriptNoteFrequency(_ frequency: Int?) -> String {
        if let frequency {
            let clamped = max(0, frequency)
            setMetadata(AuthorsNote.Key.interval, .number(Double(clamped)))
            return String(clamped)
        }
        let current = file.metadata[AuthorsNote.Key.interval]?.intValue
            ?? Int(AuthorsNoteSettings(settings: currentEffectiveSettings().settings).defaultInterval)
        return String(current)
    }

    func handleScriptNoteRole(_ role: String?) -> String {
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

    func handleScriptMessageRole(index: Int?, role: String?) -> String {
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

    func handleScriptSelectPersona(name: String, mode: String, in chatID: String) -> String {
        guard scriptMayTouchChat(chatID) else { return "" }
        guard let match = app.personas.first(where: {
            $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame || $0.avatar == name
        }) else {
            return ""
        }
        if app.ownsConnection(self) {
            selectPersona(match.avatar)
            if mode == "lock" {
                setPersonaLock(true)
            }
        } else if !isGenerating {
            var library = PersonaLibrary(settings: backgroundSettings ?? app.settings)
            var metadata = file.metadata
            library.select(match.avatar, metadata: &metadata)
            backgroundSettings = library.settings
            if mode == "lock" {
                metadata["persona"] = .string(match.avatar)
            }
            if metadata != file.metadata {
                file.metadata = metadata
                save()
            }
        }
        return match.name
    }

    func handleScriptSelectCharacter(target: String) -> String {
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

    func handleScriptRunQuickReply(
        setName: String?,
        target: String,
        arguments: [String: String],
        cachedSets: [String: QuickReplySet]?,
        depth: Int,
        in chatID: String
    ) async -> String {
        guard scriptMayTouchChat(chatID) else { return "" }
        let loadedSets: [String: QuickReplySet]
        if let cachedSets {
            loadedSets = cachedSets
        } else {
            loadedSets = await app.loadQuickReplySets()
        }
        guard scriptMayTouchChat(chatID) else { return "" }

        let candidates: [QuickReplyLibrary.ActiveQuickReply]
        if let setName, !setName.isEmpty, let set = loadedSets[setName] {
            candidates = set.qrList.map { QuickReplyLibrary.ActiveQuickReply(set: set, item: $0) }
        } else {
            let targetAvatar = isGroup ? nil : character.avatar
            let library = QuickReplyLibrary(settings: currentEffectiveSettings().settings)
            candidates = library.allActiveItems(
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
        return await executeQuickReplyAction(action, in: chatID, setsByName: loadedSets, arguments: arguments, depth: depth)
    }

    func handleScriptToggleQuickReplySet(name: String, scope: STScriptQRScope, visible: Bool?, enable: Bool?) {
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

    func handleScriptLocalVariables(_ variables: JSONObject) {
        var metadata = file.metadata
        STScriptEngine.setLocalVariables(variables, in: &metadata)
        file.metadata = metadata
        save()
    }

    func handleScriptGlobalVariables(_ variables: JSONObject) {
        app.updateSettings { settings in
            STScriptEngine.setGlobalVariables(variables, in: &settings)
        }
        if var background = backgroundSettings {
            STScriptEngine.setGlobalVariables(variables, in: &background)
            backgroundSettings = background
        }
    }

    func parseMessageRange(_ rangeText: String, count: Int) -> ClosedRange<Int>? {
        guard count > 0 else { return nil }
        let trimmed = jsTrim(rangeText)
        guard !trimmed.isEmpty else { return nil }

        func resolveIndex(_ raw: Substring) -> Int? {
            guard let parsed = Int(raw.trimmingCharacters(in: .whitespaces)) else { return nil }
            let resolved = parsed < 0 ? count + parsed : parsed
            return (0..<count).contains(resolved) ? resolved : nil
        }

        if let dashIndex = trimmed.dropFirst().firstIndex(of: "-") {
            let left = trimmed[..<dashIndex]
            let right = trimmed[trimmed.index(after: dashIndex)...]
            guard let start = resolveIndex(left), let end = resolveIndex(right), start <= end else { return nil }
            return start...end
        }
        guard let single = resolveIndex(Substring(trimmed)) else { return nil }
        return single...single
    }

    func substituteMacros(
        _ text: String,
        inputOverride: String? = nil,
        settings: JSONObject? = nil,
        chatSettings: ChatCompletionSettings? = nil
    ) -> String {
        let resolvedSettings = settings ?? currentEffectiveSettings().settings
        let resolvedChat = chatSettings ?? ChatCompletionSettings(settings: resolvedSettings)
        let state = MacroState(
            localVariables: VariableScope(values: STScriptEngine.localVariables(in: file.metadata)),
            globalVariables: VariableScope(values: STScriptEngine.globalVariables(in: resolvedSettings))
        )
        state.chat = file.messages
        state.chatMetadata = file.metadata
        state.chatID = chatName
        state.inputText = inputOverride ?? draft
        state.powerUser = resolvedSettings["power_user"]?.objectValue ?? JSONObject()
        var cardSource = CharacterCardSource(character: character, chatMetadata: file.metadata)
        cardSource.personaDescription = PersonaSettings(settings: resolvedSettings).description
        let macros = MacroContext(
            engine: app.engine,
            state: state,
            userName: AppModel.userName(in: resolvedSettings),
            characterName: displayTitle,
            cardSource: cardSource
        )
        macros.model = Provider.current(in: resolvedChat).model(in: resolvedChat)
        return macros.substitute(text)
    }

}
