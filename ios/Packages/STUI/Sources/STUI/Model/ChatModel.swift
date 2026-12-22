import Foundation
import Observation
import STCore
import STPlatform

actor GroupWriter {
    private let store: DataStore
    private var revisions: [String: Int] = [:]
    private(set) var deletedGroupIDs: Set<String> = []

    init(store: DataStore) {
        self.store = store
    }

    func saveChat(_ file: ChatFile, chatID: String, groupID: String, revision: Int) throws {
        guard !deletedGroupIDs.contains(groupID), revision >= revisions[chatID, default: -1] else { return }
        try store.saveGroupChat(file, id: chatID, force: true)
        revisions[chatID] = revision
    }

    func update(_ group: TavernGroup, change: @Sendable (inout TavernGroup) -> Void) throws -> TavernGroup {
        guard !deletedGroupIDs.contains(group.id) else { throw DataStoreError.notFound(group.id) }
        var current = store.loadGroups().first { $0.id == group.id } ?? group
        change(&current)
        return try store.saveGroup(current)
    }

    func save(_ group: TavernGroup) throws -> TavernGroup {
        guard !deletedGroupIDs.contains(group.id) else { throw DataStoreError.notFound(group.id) }
        return try store.saveGroup(group)
    }

    func delete(id: String, deleteChats: Bool) throws {
        do {
            try store.deleteGroup(id: id, deleteChats: deleteChats)
        } catch {
            // The group JSON can be gone even if deleting one of its chats failed.
            if !store.loadGroups().contains(where: { $0.id == id }) { deletedGroupIDs.insert(id) }
            throw error
        }
        deletedGroupIDs.insert(id)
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
    public internal(set) var character: TavernCharacter
    public internal(set) var group: TavernGroup?
    public internal(set) var activeSpeakerAvatar: String?
    public internal(set) var chatName: String
    /// The chat file, observed in two parts: the messages, which change with
    /// every streamed frame, and the header with the chat metadata, which
    /// rarely does. A view that reads only the metadata (`chatMetadata`) is
    /// then not redrawn while a reply streams; redrawn that often, an open
    /// menu snapped back to its top and stopped scrolling.
    public internal(set) var file: ChatFile {
        get {
            access(keyPath: \.messages)
            access(keyPath: \.chatMetadata)
            return fileStorage
        }
        set {
            let headerChanged = newValue.header != fileStorage.header
            withMutation(keyPath: \.messages) {
                if headerChanged {
                    withMutation(keyPath: \.chatMetadata) { fileStorage = newValue }
                } else {
                    fileStorage = newValue
                }
            }
        }
    }
    @ObservationIgnored var fileStorage: ChatFile
    /// `app.reloadGeneration` when this chat was opened. A backup restore or a
    /// SillyTavern import reloads everything and reopens the chats; a copy
    /// from before must not write over the new files.
    @ObservationIgnored let openedAtReload: Int
    public var draft = ""
    public var pendingAttachments: [ChatAttachment] = []
    public internal(set) var isGenerating = false
    public internal(set) var isExecutingScript = false
    public internal(set) var isSummarizing = false
    public internal(set) var scriptBanner: STScriptEcho?
    public internal(set) var scriptInputRequest: ScriptInputRequest?
    /// The message receiving the stream, if any.
    public internal(set) var streamingIndex: Int?
    public internal(set) var reasoningPhase: ReasoningPhase = .none
    /// The last reply that ended at the token limit. Its text tells it apart
    /// from other swipes and from the same message once edited or continued.
    var cutReply: CutReply?
    public var errorMessage: String?
    public var personaChoices: [String] = []

    public var isGroup: Bool { group != nil }
    public var displayTitle: String { group?.name ?? character.name }

    /// A look slider while it moves: shown at once, saved on release.
    var lookPreview: ChatLook.Change?

    var shownDim: Double {
        if case .dim(let value)? = lookPreview { return value }
        return app.chatLook(for: self).dim ?? app.backgroundDim
    }

    var shownBlur: Double {
        if case .blur(let value)? = lookPreview { return value }
        return app.chatLook(for: self).blur ?? min(max(app.themeSettings.blurStrength, 0), 30)
    }

    struct CutReply: Equatable {
        var index: Int
        var text: String
    }

    @ObservationIgnored var generation: Task<Void, Never>?
    /// Background time for the running reply and what runs after it.
    @ObservationIgnored var generationTime: BackgroundTime?
    @ObservationIgnored let displayMacros: MacroContext
    @ObservationIgnored var displayCache: [Int: (source: String, display: String)] = [:] {
        // Every full reset means scripts, macros or the character may have
        // changed, so the regex runners built for display go with it.
        didSet { if displayCache.isEmpty { displayRunners.removeAll() } }
    }
    /// Display regex runners by speaker avatar ("" for the chat's character),
    /// so a streaming reply does not re-collect scripts on every frame.
    @ObservationIgnored var displayRunners: [String: RegexScriptRunner] = [:]
    @ObservationIgnored var displaySignature: DisplaySignature?
    @ObservationIgnored var generatingPersonaAvatar: String?
    /// The message as it was before a swipe started generating, to put back if
    /// the swipe ends without text (stopped early, failed, or empty reply).
    @ObservationIgnored var pendingSwipeRestore: (index: Int, original: ChatMessage)?
    /// The reply a regeneration removed, put back if no new one arrives.
    @ObservationIgnored var pendingRegenerateRestore: (index: Int, original: ChatMessage)?
    /// `preventAutoExecute` of each auto-run Quick Reply in progress (SillyTavern's
    /// `preventAutoExecuteStack`): while the top is true, no other runs.
    @ObservationIgnored var preventAutoExecuteStack: [Bool] = []
    /// The running generation was started by such a Quick Reply: its own user
    /// and reply events run none either, even after the Quick Reply returned.
    @ObservationIgnored var generationPreventsAutoExecute = false
    /// The settings this chat had when another chat was opened: what it sends
    /// from the background goes to its own server, not the open chat's.
    @ObservationIgnored var backgroundSettings: JSONObject?
    /// Preset JSON matching `backgroundSettings` when another chat took the foreground.
    @ObservationIgnored var backgroundPreset: JSONObject?
    @ObservationIgnored var chatWriter: ChatWriter?
    @ObservationIgnored var groupWriter: GroupWriter?
    @ObservationIgnored var saveRevision = 0
    @ObservationIgnored var scriptInputContinuation: CheckedContinuation<String, Never>?
    @ObservationIgnored var hasActivatedSession = false
    @ObservationIgnored var activeAutoEvents: Set<QuickReplyAutoEvent> = []

    /// What the display text depends on. Every row checks it on every render
    /// (30 times a second while streaming), so it holds raw copy-on-write JSON:
    /// when nothing changed, the comparison sees shared storage and returns at
    /// once, instead of parsing the persona, theme and preset again per row.
    struct DisplaySignature: Equatable {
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

    public var messages: [ChatMessage] {
        access(keyPath: \.messages)
        return fileStorage.messages
    }

    /// The chat metadata. Reading it does not tie a view to the streamed messages.
    public var chatMetadata: JSONObject {
        access(keyPath: \.chatMetadata)
        return fileStorage.metadata
    }

    public init(app: AppModel, character: TavernCharacter) {
        self.app = app
        openedAtReload = app.reloadGeneration
        self.character = character
        self.group = nil
        displayMacros = MacroContext(engine: app.engine, state: MacroState(), userName: app.userName, characterName: character.name, cardSource: CharacterCardSource(character: character))
        let store = app.store
        chatWriter = store.map { ChatWriter(store: $0) }
        // Only the chosen chat is read: listing parses every chat of the character.
        if let store, let chatID = store.chatToOpen(avatar: character.avatar, preferred: character.currentChat),
           let loaded = try? store.loadChat(avatar: character.avatar, chat: chatID) {
            chatName = chatID
            fileStorage = loaded
        } else {
            chatName = ChatFactory.newChatName(characterName: character.name)
            fileStorage = ChatFactory.newChat(for: character)
            save()
        }
        displayMacros.state.chatMetadata = file.metadata
    }

    public init(app: AppModel, group: TavernGroup) {
        self.app = app
        openedAtReload = app.reloadGeneration
        var resolvedGroup = group
        let members = resolvedGroup.memberCharacters(from: app.characters)
        let primary = members.first ?? TavernCharacter(avatar: "", card: ["name": .string(group.name)], rawJSON: "{}")
        self.character = primary
        let macros = MacroContext(engine: app.engine, state: MacroState(), userName: app.userName, characterName: primary.name, cardSource: CharacterCardSource(character: primary))
        macros.groupMembers = members.map { ($0.name, resolvedGroup.isMemberDisabled($0.avatar)) }
        displayMacros = macros
        let store = app.store
        groupWriter = app.groupWriter

        let candidateID = !resolvedGroup.chatID.isEmpty ? resolvedGroup.chatID : (resolvedGroup.chats.first ?? resolvedGroup.id)
        if !candidateID.isEmpty, let store, let loaded = try? store.loadGroupChat(id: candidateID) {
            self.group = resolvedGroup
            chatName = candidateID
            fileStorage = loaded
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
            fileStorage = GroupLibrary.newGroupChatFile(for: resolvedGroup, members: members, userName: app.userName) { text, member in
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
                _ = try? await self.app.updateGroup(groupToPersist) { $0.select(chat: newID) }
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

    // MARK: Saving

    func save() {
        // Replaced on disk since it opened: a reply that was still streaming
        // would otherwise save its old copy over the imported chat.
        guard app.reloadGeneration == openedAtReload else { return }
        let file = self.file
        let name = chatName
        let lastVisible = file.messages.last(where: { !$0.isSystem }) ?? file.messages.last
        let preview = lastVisible.map {
            ChatPreview(
                chatID: name,
                lastMessage: $0.text,
                senderName: $0.name,
                isUser: $0.isUser,
                date: Date()
            )
        }
        if let group {
            guard let groupWriter, !app.removedGroupIDs.contains(group.id) else { return }
            let groupID = group.id
            app.groupChatRevision += 1
            let revision = app.groupChatRevision
            Task {
                do {
                    try await groupWriter.saveChat(file, chatID: name, groupID: groupID, revision: revision)
                    app.noteGroupChatSaved(groupID: groupID, preview: preview)
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
            return
        }
        guard let chatWriter else { return }
        saveRevision += 1
        let revision = saveRevision
        let avatar = character.avatar
        let backups = app.backups
        Task {
            do {
                if let data = try await chatWriter.save(file, avatar: avatar, chat: name, revision: revision) {
                    app.noteChatSaved(avatar: avatar, preview: preview)
                    await backups?.submit(data, avatar: avatar)
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

}
