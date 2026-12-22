import Foundation
import Observation
import STCore
import STPlatform

/// Moves a value across concurrency domains when the code guarantees a single owner.
struct Handoff<Value>: @unchecked Sendable {
    let value: Value
}

/// What the last model list request said about the connection.
public enum ConnectionCheck: Sendable {
    case unknown, ok, failed
}

/// How the library orders characters. Stored in `power_user.sort_field` and
/// `sort_order`, SillyTavern's own keys, so both apps agree.
public enum CharacterSort: String, CaseIterable, Identifiable, Sendable {
    case recent, name, added

    public var id: String { rawValue }

    var field: String {
        switch self {
        case .recent: "date_last_chat"
        case .name: "name"
        case .added: "date_added"
        }
    }

    var order: String { self == .name ? "asc" : "desc" }

    init(field: String?) {
        switch field {
        case "name": self = .name
        case "date_added": self = .added
        default: self = .recent
        }
    }
}

/// App-wide state: the data folder, settings.json, characters and the connection.
@MainActor
@Observable
public final class AppModel {
    public private(set) var characters: [TavernCharacter] = []
    public private(set) var groups: [TavernGroup] = []
    public private(set) var isReady = false
    public var errorMessage: String?
    /// settings.json.
    public private(set) var settings = JSONObject()
    public private(set) var models: [String] = []
    public private(set) var isLoadingModels = false
    public private(set) var connectionCheck = ConnectionCheck.unknown
    /// Who can run a NanoGPT model, as last asked, and for which model.
    private struct ProviderList {
        let model: String
        let providers: [NanoGPTProvider]
        let date: Date
    }
    private var providerList: ProviderList?
    /// Chats saved since the last load, so "recent first" follows the session
    /// without touching `characters` (which would refresh every open chat).
    public private(set) var chatSavedDates: [String: Date] = [:]
    /// Lightweight tail previews of active conversations, keyed by `"c:\(avatar)"`
    /// and `"g:\(groupID)"`. Loaded off the main actor after launch.
    public private(set) var chatPreviews: [String: ChatPreview] = [:]
    public private(set) var isWritingCharacter = false
    public private(set) var avatarRevisions: [String: Int] = [:]
    /// Bumped when a key changes; key reads observe it.
    private var keysRevision = 0
    public private(set) var personaAvatars: [String] = []
    public private(set) var isWritingPersona = false
    public private(set) var activePreset: JSONObject?
    public private(set) var reloadGeneration = 0
    public private(set) var requestedCharacterAvatar: String?

    @ObservationIgnored public private(set) var store: DataStore?
    @ObservationIgnored let secrets = KeychainSecretStore()
    /// Keys by slot (`keySlot`), read from the Keychain once.
    @ObservationIgnored private var keyCache: [String: String] = [:]
    /// Counts model-list requests, so only the newest one answers.
    @ObservationIgnored private var modelsRequest = 0
    /// A profile loading a preset can be superseded by navigation or an edit.
    @ObservationIgnored private var connectionProfileRequest = 0
    /// The profile an opened chat is still applying while its preset loads.
    @ObservationIgnored private var pendingBoundProfile: (request: Int, id: String)?
    /// The chat the connection settings follow: the one opened last.
    @ObservationIgnored private weak var connectionOwner: ChatModel?
    /// Increments on each `takeConnection(for:)` switch so in-flight generations detect backgrounding even after returning.
    @ObservationIgnored private(set) var connectionEpoch = 0
    /// False for the test fixture, whose keys are injected.
    @ObservationIgnored private var readsKeychain = true
    @ObservationIgnored let client: ChatHTTPClient
    @ObservationIgnored let tokenizers: TokenizerStore
    @ObservationIgnored public let embeddings = EmbeddingClient()
    @ObservationIgnored let engine = MacroEngine.standard()
    @ObservationIgnored private var didRunStartupQuickReplies = false
    @ObservationIgnored private var backupScheduler: ChatBackupScheduler?
    @ObservationIgnored private(set) var groupWriter: GroupWriter?
    @ObservationIgnored private(set) var removedGroupIDs: Set<String> = []
    @ObservationIgnored var groupChatRevision = 0
    @ObservationIgnored private var settingsSave: Task<Void, Never>?
    @ObservationIgnored private var settingsWriter: SettingsWriter?
    @ObservationIgnored private var settingsRevision = 0
    @ObservationIgnored private var activePresetNameLoaded: String?
    @ObservationIgnored private var activePresetObjectName: String?
    @ObservationIgnored private var presetLoadTask: Task<Void, Never>?

    /// Throttled chat backups (`backups/chat_*.jsonl`), like SillyTavern's server.
    var backups: ChatBackupScheduler? {
        if let backupScheduler { return backupScheduler }
        guard let store else { return nil }
        let scheduler = ChatBackupScheduler { avatar, data in
            try? store.writeChatBackup(data, avatar: avatar)
        }
        backupScheduler = scheduler
        return scheduler
    }

    public init() {
        client = ChatHTTPClient()
        tokenizers = .shared
        Task { await load() }
    }

    /// Inject an already prepared data folder and transport for app integration tests.
    public init(store: DataStore, settings: JSONObject, characters: [TavernCharacter],
                client: ChatHTTPClient, tokenizers: TokenizerStore, apiKeys: [Provider: String] = [:]) {
        self.store = store
        self.client = client
        self.tokenizers = tokenizers
        readsKeychain = false
        personaAvatars = store.personaAvatarNames()
        self.settings = Self.prepareSettings(settings, avatars: personaAvatars)
        let presetName = PresetLibrary.activePresetName(in: ChatCompletionSettings(settings: self.settings).raw)
        activePresetNameLoaded = presetName
        activePresetObjectName = presetName
        activePreset = try? PresetLibrary.loadPreset(named: presetName, from: store)
        self.characters = characters
        self.groups = store.loadGroups()
        groupWriter = GroupWriter(store: store)
        settingsWriter = SettingsWriter(store: store)
        isReady = true
        for (provider, key) in apiKeys {
            if let slot = Self.keySlot(for: provider, customURL: chatSettings.customURL) { keyCache[slot] = key }
        }
    }

    nonisolated private static func prepareSettings(_ stored: JSONObject, avatars: [String]) -> JSONObject {
        var settings = stored
        settings["oai_settings"] = .object(Provider.normalize(ChatCompletionSettings(settings: settings).raw))
        var library = PersonaLibrary(settings: settings)
        library.migrateLegacyPersona(avatars: avatars)
        library.registerMissingAvatars(avatars)
        return library.settings
    }

    public func load() async {
        let existingStore = self.store
        settingsSave?.cancel()
        let result = await Task.detached(priority: .userInitiated) { () -> Result<Handoff<(DataStore, JSONObject, [TavernCharacter], [TavernGroup], [String], String, JSONObject?)>, Error> in
            do {
                let store = try existingStore ?? AppDataBootstrap.prepare()
                let avatars = store.personaAvatarNames()
                let settings = Self.prepareSettings(try store.loadSettings() ?? JSONObject(), avatars: avatars)
                let characters = store.loadCharacters().characters
                    .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                let groups = store.loadGroups()
                let presetName = PresetLibrary.activePresetName(in: ChatCompletionSettings(settings: settings).raw)
                let preset = try? PresetLibrary.loadPreset(named: presetName, from: store)
                return .success(Handoff(value: (store, settings, characters, groups, avatars, presetName, preset)))
            } catch {
                return .failure(error)
            }
        }.value
        switch result {
        case .success(let handoff):
            store = handoff.value.0
            settings = handoff.value.1
            characters = handoff.value.2
            groups = handoff.value.3
            personaAvatars = handoff.value.4
            activePresetNameLoaded = handoff.value.5
            activePresetObjectName = handoff.value.5
            activePreset = handoff.value.6
            if existingStore != nil {
                for character in characters {
                    avatarRevisions[character.avatar, default: 0] += 1
                }
                for avatar in personaAvatars {
                    avatarRevisions["persona/" + avatar, default: 0] += 1
                }
                reloadGeneration += 1
            }
            settingsWriter = SettingsWriter(store: handoff.value.0)
            groupWriter = GroupWriter(store: handoff.value.0)
            removedGroupIDs.removeAll()
            chatSavedDates = [:]
            chatPreviews = [:]
            isReady = true
            applyRecentSortOnce()
            scheduleSettingsSave()
            Task { [weak self] in await self?.refreshChatPreviews() }
        case .failure(let error):
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Settings

    public var chatSettings: ChatCompletionSettings { ChatCompletionSettings(settings: settings) }
    public var worldInfoSettings: WorldInfoSettings { WorldInfoSettings(settings: settings) }
    public var themeSettings: ThemeSettings { ThemeSettings(settings: settings) }
    public var backgroundSettings: BackgroundSettings { BackgroundSettings(settings: settings) }
    public var tagLibrary: TagLibrary { TagLibrary(settings: settings) }
    public var connectionProfileLibrary: ConnectionProfileLibrary { ConnectionProfileLibrary(settings: settings) }
    public var activePresetName: String { PresetLibrary.activePresetName(in: chatSettings.raw) }
    public var activePresetForRegex: JSONObject? {
        Self.presetForRegex(base: loadedPreset(named: activePresetName), chatSettings: chatSettings)
    }
    public var userName: String { Self.userName(in: settings) }

    func loadedPreset(named name: String) -> JSONObject? {
        activePresetObjectName == name ? activePreset : nil
    }

    nonisolated public static func userName(in settings: JSONObject) -> String {
        let name = settings["username"]?.stringValue ?? ""
        return name.isEmpty ? "User" : name
    }

    nonisolated public static func presetForRegex(base: JSONObject?, chatSettings: ChatCompletionSettings) -> JSONObject? {
        var result = base ?? JSONObject()
        if let extensions = chatSettings.raw["extensions"]?.objectValue {
            result["extensions"] = .object(extensions)
        }
        return result.isEmpty ? nil : result
    }
    public var provider: Provider { Provider.current(in: chatSettings) }

    public func backgroundURL(named name: String?) -> URL? {
        guard let name, !name.isEmpty else { return nil }
        return store?.backgroundURL(named: name)
    }

    public func effectiveBackgroundURL(chatMetadata: JSONObject? = nil) -> URL? {
        backgroundURL(named: backgroundSettings.effectiveBackground(chatMetadata: chatMetadata))
    }

    public func globalRegexScripts() -> [RegexScript] {
        RegexLibrary.globalScripts(in: settings)
    }

    public func activeRegexScripts(character: TavernCharacter? = nil) -> [RegexScript] {
        RegexScriptRunner.collectScripts(
            extensionSettings: settings["extension_settings"]?.objectValue ?? JSONObject(),
            presetAPI: RegexLibrary.defaultPresetAPI,
            presetName: activePresetName,
            preset: activePresetForRegex,
            character: character
        )
    }

    public func setProvider(_ provider: Provider) {
        updateChatCompletion { provider.apply(to: &$0) }
        models = []
        connectionCheck = .unknown
    }

    /// How much the chat background is shaded for reading, 0…0.9. Native
    /// only: SillyTavern does not read this `power_user` key and keeps it.
    public var backgroundDim: Double {
        if let previewBackgroundDim { return previewBackgroundDim }
        let value = settings["power_user"]?["ios_background_dim"]?.doubleValue ?? 0.45
        return value.isFinite ? min(max(value, 0), 0.9) : 0.45
    }

    /// The shade while its slider moves: shown at once, saved on release.
    public var previewBackgroundDim: Double?

    public func setBackgroundDim(_ value: Double) {
        updatePowerUser { $0["ios_background_dim"] = .number(min(max(value, 0), 0.9)) }
    }

    /// Native color-scheme preference (dark obsidian by default). Ignored and
    /// preserved by SillyTavern desktop.
    public var appColorScheme: AppColorScheme {
        guard let raw = settings["power_user"]?["ios_color_scheme"]?.stringValue,
              let parsed = AppColorScheme(rawValue: raw) else {
            return .dark
        }
        return parsed
    }

    public func setAppColorScheme(_ scheme: AppColorScheme) {
        updatePowerUser { $0["ios_color_scheme"] = .string(scheme.rawValue) }
    }

    /// Native reading font family for chat messages. Ignored and preserved by SillyTavern.
    public var appFontFamily: AppFontFamily {
        guard let raw = settings["power_user"]?["ios_font_family"]?.stringValue,
              let parsed = AppFontFamily(rawValue: raw) else {
            return .sans
        }
        return parsed
    }

    public func setAppFontFamily(_ family: AppFontFamily) {
        updatePowerUser { $0["ios_font_family"] = .string(family.rawValue) }
    }

    /// Currently active persona record, if one matches the selected avatar.
    public var currentPersona: Persona? {
        let selected = personaLibrary.selectedAvatar
        if let match = personas.first(where: { $0.avatar == selected }) {
            return match
        }
        return personas.first
    }

    /// The model the active provider uses.
    public var currentModel: String { provider.model(in: chatSettings) }

    /// The provider's models, with the current one first when the list lacks it
    /// (typed by hand or retired), so a picker never shows an empty selection.
    public var modelChoices: [String] {
        let current = currentModel
        guard !current.isEmpty, !models.contains(current) else { return models }
        return [current] + models
    }

    public func setModel(_ name: String) {
        let key = provider.modelKey
        updateChatCompletion { $0[key] = .string(name) }
    }

    // MARK: Who runs a NanoGPT model

    /// The providers of the current model, nil until they are known.
    public var modelProviders: [NanoGPTProvider]? {
        guard provider == .nanoGPT, let list = providerList, list.model == currentModel else { return nil }
        return list.providers
    }

    /// The provider chosen for the current model, nil for automatic.
    public var modelProvider: String? {
        provider == .nanoGPT ? chatSettings.nanoGPTProvider(for: currentModel) : nil
    }

    public var modelProviderName: String? {
        guard let id = modelProvider else { return nil }
        return modelProviders?.first { $0.id == id }?.name ?? id
    }

    /// Whether the chosen provider stopped serving the current model.
    public var isModelProviderMissing: Bool {
        guard let id = modelProvider, let providers = modelProviders else { return false }
        return !providers.contains { $0.id == id }
    }

    public func setModelProvider(_ id: String?) {
        let model = currentModel
        guard provider == .nanoGPT, !model.isEmpty else { return }
        updateChatCompletion { NanoGPT.setProvider(id, for: model, in: &$0) }
    }

    /// The providers the current model never goes to.
    public var avoidedModelProviders: [String] {
        provider == .nanoGPT ? chatSettings.nanoGPTAvoidedProviders(for: currentModel) : []
    }

    public func setModelProviderAvoided(_ avoided: Bool, _ id: String) {
        let model = currentModel
        guard provider == .nanoGPT, !model.isEmpty else { return }
        updateChatCompletion { NanoGPT.setAvoided(avoided, id, for: model, in: &$0) }
    }

    /// Asks NanoGPT who can run the current model. A recent answer is kept
    /// unless `force` asks again. False when it could not be reached.
    @discardableResult
    public func loadModelProviders(force: Bool = false) async -> Bool {
        let model = currentModel
        guard provider == .nanoGPT, !model.isEmpty else { return true }
        if !force, let list = providerList, list.model == model, list.date.timeIntervalSinceNow > -300 { return true }
        guard let loaded = try? await client.nanoGPTProviders(model: model) else { return Task.isCancelled }
        if model == currentModel { providerList = ProviderList(model: model, providers: loaded, date: Date()) }
        return true
    }

    // MARK: Library order

    public var characterSort: CharacterSort {
        CharacterSort(field: settings["power_user"]?["sort_field"]?.stringValue)
    }

    public func setCharacterSort(_ sort: CharacterSort) {
        updatePowerUser { powerUser in
            powerUser["sort_field"] = .string(sort.field)
            powerUser["sort_order"] = .string(sort.order)
        }
    }

    /// The characters in the library's order. Ties keep the name order.
    public func sortedCharacters(_ list: [TavernCharacter]) -> [TavernCharacter] {
        switch characterSort {
        case .name:
            return list
        case .recent:
            return list.enumerated().sorted { lhs, rhs in
                let a = chatSavedDates[lhs.element.avatar] ?? lhs.element.dateLastChat ?? .distantPast
                let b = chatSavedDates[rhs.element.avatar] ?? rhs.element.dateLastChat ?? .distantPast
                return a != b ? a > b : lhs.offset < rhs.offset
            }.map(\.element)
        case .added:
            return list.enumerated().sorted { lhs, rhs in
                let a = lhs.element.dateAdded ?? .distantPast
                let b = rhs.element.dateAdded ?? .distantPast
                return a != b ? a > b : lhs.offset < rhs.offset
            }.map(\.element)
        }
    }

    func noteChatSaved(avatar: String, preview: ChatPreview? = nil) {
        let now = Date()
        chatSavedDates[avatar] = now
        if let preview {
            chatPreviews["c:" + avatar] = preview
        }
    }

    func noteGroupChatSaved(groupID: String, preview: ChatPreview? = nil) {
        let now = Date()
        chatSavedDates["group:" + groupID] = now
        if let preview {
            chatPreviews["g:" + groupID] = preview
        }
    }

    /// Loads tail previews of active character and group chats off the main actor.
    public func refreshChatPreviews() async {
        guard let store else { return }
        let generation = reloadGeneration
        let charSpecs = characters.map { ($0.avatar, $0.currentChat) }
        let groupSnapshot = groups
        let loaded = await Task.detached(priority: .utility) { () -> [String: ChatPreview] in
            var result: [String: ChatPreview] = [:]
            result.reserveCapacity(charSpecs.count + groupSnapshot.count)
            for (avatar, preferred) in charSpecs {
                if let preview = store.latestChatPreview(avatar: avatar, preferred: preferred) {
                    result["c:" + avatar] = preview
                }
            }
            for group in groupSnapshot {
                if let preview = store.latestGroupChatPreview(group: group) {
                    result["g:" + group.id] = preview
                }
            }
            return result
        }.value
        guard reloadGeneration == generation else { return }
        // Keep any newer in-session previews that saved while the scan ran.
        var merged = loaded
        for (key, existing) in chatPreviews {
            if let scanned = merged[key], existing.date > scanned.date {
                merged[key] = existing
            } else if merged[key] == nil,
                      (key.hasPrefix("c:") && chatSavedDates[String(key.dropFirst(2))] != nil)
                        || (key.hasPrefix("g:") && chatSavedDates["group:" + String(key.dropFirst(2))] != nil) {
                merged[key] = existing
            }
        }
        chatPreviews = merged
    }

    public func latestActivityDate(for character: TavernCharacter) -> Date? {
        let saved = chatSavedDates[character.avatar]
        let preview = chatPreviews["c:" + character.avatar]?.date
        let stored = character.dateLastChat
        return [saved, preview, stored].compactMap { $0 }.max()
    }

    public func latestActivityDate(for group: TavernGroup) -> Date? {
        let saved = chatSavedDates["group:" + group.id]
        let preview = chatPreviews["g:" + group.id]?.date
        let stored = group.dateLastChat
        return [saved, preview, stored].compactMap { $0 }.max()
    }

    /// SillyTavern starts by name; the app starts with the latest chats first.
    /// Applied once per install, so a later choice (here or in SillyTavern) stays.
    private func applyRecentSortOnce() {
        let flag = "library.recentSortApplied"
        guard !UserDefaults.standard.bool(forKey: flag) else { return }
        UserDefaults.standard.set(true, forKey: flag)
        setCharacterSort(.recent)
    }

    public func applyConnectionProfile(_ profile: ConnectionProfile) async {
        let request = beginConnectionProfileRequest()
        await applyConnectionProfile(profile, request: request)
    }

    func beginConnectionProfileRequest() -> Int {
        connectionProfileRequest += 1
        return connectionProfileRequest
    }

    private func applyConnectionProfile(_ profile: ConnectionProfile, request: Int) async {
        let reload = reloadGeneration
        let presetName = profile.preset
        let loadedPreset: JSONObject?
        if let store, !presetName.isEmpty {
            loadedPreset = await Task.detached(priority: .userInitiated) {
                try? PresetLibrary.loadPreset(named: presetName, from: store)
            }.value
        } else {
            loadedPreset = nil
        }
        guard !Task.isCancelled, connectionProfileRequest == request, reloadGeneration == reload else { return }
        updateSettings { settings in
            ConnectionProfileLibrary.apply(profile: profile, to: &settings) { _ in loadedPreset }
        }
    }

    public func applyBoundConnectionProfileIfNeeded(characterAvatar: String?, chatMetadata: JSONObject?) async {
        let request = beginConnectionProfileRequest()
        await beginBoundConnectionProfile(characterAvatar: characterAvatar, chatMetadata: chatMetadata, request: request)?.value
    }

    /// Starts applying the profile bound to a chat that was just opened. It is
    /// decided now, so a send right after already goes to its server
    /// (`pendingConnectionProfileID`); the task ends once its preset is in.
    @discardableResult
    func beginBoundConnectionProfile(characterAvatar: String?, chatMetadata: JSONObject?, request: Int) -> Task<Void, Never>? {
        guard connectionProfileRequest == request else { return nil }
        let library = connectionProfileLibrary
        guard let target = library.boundProfile(forCharacter: characterAvatar, chatMetadata: chatMetadata) else {
            return nil
        }
        // The selected ID survives manual adjustments. Compare what the profile
        // actually sets before deciding that there is nothing to reapply.
        var resolved = settings
        ConnectionProfileLibrary.apply(profile: target, to: &resolved)
        guard resolved != settings else { return nil }
        pendingBoundProfile = (request, target.id)
        return Task { [weak self] in
            guard let self else { return }
            await self.applyConnectionProfile(target, request: request)
            if self.pendingBoundProfile?.request == request { self.pendingBoundProfile = nil }
        }
    }

    /// Makes `chat` the one the connection settings follow. The chat it
    /// replaces keeps the connection it had, for what it still sends from the
    /// background (a Quick Reply after its reply, a script still running).
    func takeConnection(for chat: ChatModel) {
        guard connectionOwner !== chat else { return }
        connectionEpoch &+= 1
        if let previous = connectionOwner {
            var kept = settings
            // Its profile may still be loading: its server and key are already its own.
            if let pendingID = pendingConnectionProfileID, let profile = connectionProfileLibrary.profile(withID: pendingID) {
                ConnectionProfileLibrary.apply(profile: profile, to: &kept)
            }
            previous.backgroundSettings = kept
            let keptPresetName = PresetLibrary.activePresetName(in: ChatCompletionSettings(settings: kept).raw)
            previous.backgroundPreset = loadedPreset(named: keptPresetName)
        }
        connectionOwner = chat
        chat.backgroundSettings = nil
        chat.backgroundPreset = nil
    }

    func ownsConnection(_ chat: ChatModel) -> Bool {
        connectionOwner === chat
    }

    /// The bound profile an opened chat is still applying, nil once it is
    /// applied or something else (another chat, an edit) superseded it.
    var pendingConnectionProfileID: String? {
        guard let pendingBoundProfile, pendingBoundProfile.request == connectionProfileRequest else { return nil }
        return pendingBoundProfile.id
    }

    public var summarizeSettings: SummarizeSettings { SummarizeSettings(settings: settings) }
    public var vectorSettings: VectorSettings { VectorSettings.load(from: settings) }
    public var quickReplyLibrary: QuickReplyLibrary { QuickReplyLibrary(settings: settings) }

    public func updateQuickReplyLibrary(_ change: (inout QuickReplyLibrary) -> Void) {
        updateSettings { root in
            var library = QuickReplyLibrary(settings: root)
            change(&library)
            root = library.settings
        }
    }

    public func loadQuickReplySets() async -> [String: QuickReplySet] {
        guard let store else { return [:] }
        return await Task.detached(priority: .userInitiated) {
            QuickReplyLibrary.loadSetsDictionary(from: store)
        }.value
    }

    public func consumeStartupQuickRepliesFlag() -> Bool {
        guard !didRunStartupQuickReplies else { return false }
        didRunStartupQuickReplies = true
        return true
    }

    public func requestSelectCharacter(avatar: String) {
        requestedCharacterAvatar = avatar
    }

    public func clearRequestedCharacterSelection() {
        requestedCharacterAvatar = nil
    }

    public func resolvedEmbeddingCredentials(for vectorSettings: VectorSettings) -> (baseURL: URL?, apiKey: String?) {
        resolvedEmbeddingCredentials(for: vectorSettings, chatSettings: chatSettings)
    }

    public func resolvedEmbeddingCredentials(for vectorSettings: VectorSettings, chatSettings: ChatCompletionSettings) -> (baseURL: URL?, apiKey: String?) {
        guard vectorSettings.isOpenAISource else { return (nil, nil) }
        let trimmedOverride = vectorSettings.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let customBase = URL(string: chatSettings.customURL.trimmingCharacters(in: .whitespacesAndNewlines))
        let activeProvider = Provider.current(in: chatSettings)
        let baseURL = URL(string: trimmedOverride)
            ?? (activeProvider == .custom ? activeProvider.wire(settings: chatSettings, sessionID: "")?.baseURL : nil)
            ?? customBase
            ?? URL(string: "https://api.openai.com/v1")

        // A key goes only to its own address: the active provider's key when
        // the vectors use that provider's URL, otherwise the key kept for the
        // vectors' server. Falling back to the provider's key sent, say, the
        // DeepSeek key to api.openai.com or to a typed endpoint.
        let providerBase = activeProvider.wire(settings: chatSettings, sessionID: "")?.baseURL
        let key = baseURL != nil && baseURL == providerBase
            ? apiKey(for: activeProvider)
            : apiKey(inSlot: baseURL.flatMap { Self.customKeySlot(for: $0.absoluteString) })
        return (baseURL, key)
    }

    /// Edits `settings.json` and schedules a save.
    public func updateSettings(_ change: (inout JSONObject) -> Void) {
        var copy = settings
        change(&copy)
        guard copy != settings else { return }
        let chatCompletionChanged = copy["oai_settings"] != settings["oai_settings"]
        let previousProvider = chatCompletionChanged ? provider : nil
        let previousServer = chatCompletionChanged ? connectionServer : nil
        if chatCompletionChanged ||
            ConnectionProfileLibrary(settings: copy).extensionObject != connectionProfileLibrary.extensionObject {
            connectionProfileRequest += 1
        }
        settings = copy
        if let previousProvider, provider != previousProvider || connectionServer != previousServer {
            models = []
            connectionCheck = .unknown
        }
        scheduleSettingsSave()
        refreshActivePresetIfNeeded()
    }

    /// Edits `oai_settings` and saves settings.json shortly after.
    public func updateChatCompletion(_ change: (inout JSONObject) -> Void) {
        updateSettings { settings in
            var raw = settings["oai_settings"]?.objectValue ?? JSONObject()
            change(&raw)
            settings["oai_settings"] = .object(raw)
        }
    }

    /// The server the active connection talks to, nil while its URL is invalid.
    var connectionServer: URL? {
        provider.wire(settings: chatSettings, sessionID: "")?.baseURL
    }

    /// Edits `power_user`.
    public func updatePowerUser(_ change: (inout JSONObject) -> Void) {
        var raw = settings["power_user"]?.objectValue ?? JSONObject()
        change(&raw)
        settings["power_user"] = .object(raw)
        scheduleSettingsSave()
    }

    /// Edits `world_info_settings`.
    public func updateWorldInfoSettings(_ change: (inout JSONObject) -> Void) {
        updateSettings { root in
            var raw = root["world_info_settings"]?.objectValue ?? JSONObject()
            change(&raw)
            root["world_info_settings"] = .object(raw)
        }
    }

    /// Edits `extension_settings`.
    public func updateExtensionSettings(_ change: (inout JSONObject) -> Void) {
        updateSettings { root in
            var raw = root["extension_settings"]?.objectValue ?? JSONObject()
            change(&raw)
            root["extension_settings"] = .object(raw)
        }
    }

    private func refreshActivePresetIfNeeded() {
        let target = activePresetName
        guard target != activePresetNameLoaded else { return }
        activePresetNameLoaded = target
        presetLoadTask?.cancel()
        guard let store, !target.isEmpty else {
            activePresetObjectName = nil
            activePreset = nil
            return
        }
        presetLoadTask = Task { [weak self] in
            let loaded = await Task.detached(priority: .utility) {
                try? PresetLibrary.loadPreset(named: target, from: store)
            }.value
            guard !Task.isCancelled, let self, self.activePresetName == target else { return }
            self.activePresetObjectName = target
            self.activePreset = loaded
        }
    }

    public func setUserName(_ name: String) {
        settings["username"] = .string(name)
        scheduleSettingsSave()
    }

    private func scheduleSettingsSave() {
        settingsSave?.cancel()
        settingsRevision += 1
        let revision = settingsRevision
        let snapshot = settings
        settingsSave = Task { [settingsWriter] in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled, let settingsWriter else { return }
            do { try await settingsWriter.save(snapshot, revision: revision) }
            catch { errorMessage = error.localizedDescription }
        }
    }

    public func persistSettings() async throws {
        settingsSave?.cancel()
        settingsRevision += 1
        guard let settingsWriter else { return }
        try await settingsWriter.save(settings, revision: settingsRevision)
    }

    public func flushSettings() async {
        do { try await persistSettings() }
        catch { errorMessage = error.localizedDescription }
    }

    // MARK: Personas

    public var personaLibrary: PersonaLibrary { PersonaLibrary(settings: settings) }
    public var personas: [Persona] {
        let available = Set(personaAvatars)
        return personaLibrary.personas.filter { available.contains($0.avatar) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func personaAvatarURL(_ avatar: String) -> URL? {
        guard !avatar.isEmpty, avatar == STFormat.sanitizeFileName(avatar) else { return nil }
        return store?.directories.avatars.appendingPathComponent(avatar)
    }

    /// Pictures are cached by revision: raise it when one changes on disk.
    func bumpAvatarRevision(_ avatar: String) {
        avatarRevisions[avatar, default: 0] += 1
    }

    public func personaAvatarRevision(_ avatar: String) -> Int { avatarRevisions["persona/" + avatar, default: 0] }

    private func apply(_ library: PersonaLibrary) {
        guard settings != library.settings else { return }
        settings = library.settings
        scheduleSettingsSave()
    }

    public func selectPersona(_ avatar: String, metadata: inout JSONObject) {
        var library = personaLibrary
        library.select(avatar, metadata: &metadata)
        apply(library)
    }

    public func selectPersona(_ avatar: String) {
        var metadata = JSONObject()
        selectPersona(avatar, metadata: &metadata)
    }

    func loadPersonaForChat(character: String, metadata: inout JSONObject) -> [String] {
        var library = personaLibrary
        let choices = library.loadForChat(avatars: personaAvatars, character: character, metadata: &metadata)
        apply(library)
        return choices
    }

    public func toggleDefaultPersona(_ avatar: String) {
        var library = personaLibrary
        library.toggleDefault(avatar)
        apply(library)
    }

    public func setPersonaConnection(_ avatar: String, character: String, enabled: Bool) {
        var library = personaLibrary
        library.setConnection(avatar, character: character, enabled: enabled)
        apply(library)
    }

    public func savePersona(_ persona: Persona, image: Data?) async throws {
        guard let store, !isWritingPersona else { throw CharacterLibraryError.unavailable }
        isWritingPersona = true
        defer { isWritingPersona = false }
        let exists = personaAvatars.contains(persona.avatar)
        try await Task.detached(priority: .userInitiated) {
            if let data = image ?? (exists ? nil : AppDataBootstrap.defaultPersonaPNG()) {
                try store.savePersonaAvatar(data, named: persona.avatar, overwrite: exists)
            } else if !exists { throw CharacterLibraryError.missingAvatar }
        }.value
        if !exists { personaAvatars.append(persona.avatar); personaAvatars.sort() }
        if image != nil { avatarRevisions["persona/" + persona.avatar, default: 0] += 1 }
        var library = personaLibrary
        library.upsert(persona)
        if library.selectedAvatar == persona.avatar {
            var metadata = JSONObject()
            library.select(persona.avatar, metadata: &metadata)
        }
        apply(library)
        try await persistSettings()
    }

    public func deletePersona(_ avatar: String) async throws {
        guard let store, !isWritingPersona else { throw CharacterLibraryError.unavailable }
        isWritingPersona = true
        defer { isWritingPersona = false }
        try await Task.detached(priority: .userInitiated) { try store.deletePersonaAvatar(avatar) }.value
        personaAvatars.removeAll { $0 == avatar }
        var library = personaLibrary
        var metadata = JSONObject()
        library.remove(avatar, metadata: &metadata)
        library.loadForChat(avatars: personaAvatars, character: "", metadata: &metadata)
        apply(library)
        try await persistSettings()
    }

    public func duplicatePersona(_ avatar: String) async throws -> Persona {
        guard let store, !isWritingPersona else { throw CharacterLibraryError.unavailable }
        guard let source = personaLibrary.personas.first(where: { $0.avatar == avatar }) else {
            throw DataStoreError.notFound(avatar)
        }
        isWritingPersona = true
        defer { isWritingPersona = false }
        let newAvatar = PersonaLibrary.uniqueAvatarName(for: source.name, existing: personaAvatars)
        var library = personaLibrary
        guard let duplicated = library.duplicate(avatar: avatar, newAvatar: newAvatar) else {
            throw DataStoreError.invalidFile(avatar)
        }
        try await Task.detached(priority: .userInitiated) {
            try store.duplicatePersonaAvatar(from: avatar, to: newAvatar)
        }.value
        personaAvatars.append(newAvatar)
        personaAvatars.sort()
        apply(library)
        try await persistSettings()
        return duplicated
    }

    public func exportPersonasData() -> Data {
        personaLibrary.exportBundleData()
    }

    public func importPersonas(from url: URL) async throws -> PersonaImportResult {
        guard let store, !isWritingPersona else { throw CharacterLibraryError.unavailable }
        isWritingPersona = true
        defer { isWritingPersona = false }
        let data = try await Task.detached(priority: .userInitiated) { () -> Data in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return try Data(contentsOf: url)
        }.value
        var library = personaLibrary
        let result = try library.importBundleData(data)
        let existing = Set(personaAvatars)
        let missing = result.importedAvatars.filter { !existing.contains($0) }
        let writtenAvatars = try await Task.detached(priority: .userInitiated) { () -> [String] in
            let onDisk = Set(store.personaAvatarNames())
            let toCreate = missing.filter { !onDisk.contains($0) }
            if !toCreate.isEmpty {
                guard let defaultPNG = AppDataBootstrap.defaultPersonaPNG() else {
                    throw CharacterLibraryError.missingAvatar
                }
                for avatar in toCreate {
                    try store.savePersonaAvatar(defaultPNG, named: avatar, overwrite: false)
                }
            }
            return store.personaAvatarNames()
        }.value
        personaAvatars = writtenAvatars
        apply(library)
        try await persistSettings()
        return result
    }

    // MARK: Keys and models

    /// Where the key in use is kept, and the only place it is sent: the
    /// provider, or for an OpenAI-compatible endpoint the server itself
    /// (scheme, host and port). Pointing the URL at another server finds no
    /// key there, so the previous server's key never travels to the new one.
    public var keySlot: String? {
        Self.keySlot(for: provider, customURL: chatSettings.customURL)
    }

    nonisolated static func keySlot(for provider: Provider, customURL: String) -> String? {
        provider == .custom ? customKeySlot(for: customURL) : provider.secretKey
    }

    nonisolated static func customKeySlot(for urlString: String) -> String? {
        // Earlier slots may contain keys assigned from the URL active at upgrade.
        // Only use keys explicitly saved for a server in this namespace.
        ChatCompletionSettings.serverOrigin(of: urlString).map { "\(Provider.custom.secretKey).v2@\($0)" }
    }

    public func apiKey(for provider: Provider) -> String {
        apiKey(inSlot: Self.keySlot(for: provider, customURL: chatSettings.customURL))
    }

    public func apiKey(inSlot slot: String?) -> String {
        _ = keysRevision
        guard let slot else { return "" }
        if let cached = keyCache[slot] { return cached }
        let value = readsKeychain ? ((try? secrets.read(slot)) ?? "") : ""
        keyCache[slot] = value
        return value
    }

    public func setAPIKey(_ key: String, for provider: Provider) {
        setAPIKey(key, inSlot: Self.keySlot(for: provider, customURL: chatSettings.customURL))
    }

    public func setAPIKey(_ key: String, inSlot slot: String?) {
        guard let slot else { return }
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != apiKey(inSlot: slot) else { return }
        keyCache[slot] = trimmed
        keysRevision += 1
        connectionCheck = .unknown
        guard readsKeychain else { return }
        do {
            try secrets.write(trimmed, for: slot)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Lists the provider's models, which also checks the connection.
    /// `quiet` skips the error alert, for checks the user did not ask for.
    public func loadModels(quiet: Bool = false) async {
        let provider = provider
        guard let wire = provider.wire(settings: chatSettings, sessionID: UUID().uuidString) else {
            connectionCheck = .failed
            return
        }
        modelsRequest += 1
        let request = modelsRequest
        let server = wire.baseURL
        isLoadingModels = true
        defer { if request == modelsRequest { isLoadingModels = false } }
        // Only the newest request, for the server still selected, may answer:
        // a late reply for another URL (same provider) said nothing about this one.
        func isCurrent() -> Bool {
            request == modelsRequest && provider == self.provider && connectionServer == server
        }
        do {
            let loaded = try await client.models(wire: wire, apiKey: apiKey(for: provider))
            guard isCurrent() else { return }
            // Pickers key rows by name: a repeated id would confuse them.
            var seen = Set<String>()
            models = loaded.filter { seen.insert($0).inserted }
            connectionCheck = .ok
        } catch {
            guard isCurrent() else { return }
            models = []
            connectionCheck = .failed
            if !quiet { errorMessage = error.localizedDescription }
        }
    }

    // MARK: Characters & Groups

    public func avatarURL(for character: TavernCharacter) -> URL? {
        store?.directories.characters.appendingPathComponent(character.avatar)
    }

    public func avatarURL(forAvatar avatar: String) -> URL? {
        guard !avatar.isEmpty, avatar == STFormat.sanitizeFileName(avatar) else { return nil }
        return store?.directories.characters.appendingPathComponent(avatar)
    }

    public func reloadGroups() async {
        guard let store else { return }
        let loaded = await Task.detached(priority: .utility) {
            store.loadGroups()
        }.value
        groups = loaded
    }

    public func upsertGroupInMemory(_ group: TavernGroup) {
        guard !removedGroupIDs.contains(group.id) else { return }
        if let index = groups.firstIndex(where: { $0.id == group.id }) {
            groups[index] = group
        } else {
            groups.insert(group, at: 0)
        }
    }

    /// Saves a change to a group as it is on disk now, not to a copy held
    /// since: the group list, its editor and an open chat each keep one, and
    /// saving a whole stale copy dropped chats created meanwhile (or a
    /// favorite set elsewhere). `group` stands in when it is not on disk yet.
    public func updateGroup(
        _ group: TavernGroup,
        _ change: @escaping @Sendable (inout TavernGroup) -> Void
    ) async throws -> TavernGroup {
        guard let groupWriter else { throw CharacterLibraryError.unavailable }
        guard !removedGroupIDs.contains(group.id) else { throw DataStoreError.notFound(group.id) }
        let saved = try await groupWriter.update(group, change: change)
        if groupWriter === self.groupWriter { upsertGroupInMemory(saved) }
        return saved
    }

    public func saveGroup(_ group: TavernGroup) async throws -> TavernGroup {
        guard let groupWriter else { throw CharacterLibraryError.unavailable }
        guard !removedGroupIDs.contains(group.id) else { throw DataStoreError.notFound(group.id) }
        let saved = try await groupWriter.save(group)
        if groupWriter === self.groupWriter { upsertGroupInMemory(saved) }
        return saved
    }

    public func deleteGroup(_ group: TavernGroup, deleteChats: Bool) async throws {
        guard let groupWriter else { throw CharacterLibraryError.unavailable }
        let id = group.id
        guard removedGroupIDs.insert(id).inserted else { return }
        do {
            try await groupWriter.delete(id: id, deleteChats: deleteChats)
        } catch {
            let deleted = await groupWriter.deletedGroupIDs.contains(id)
            if groupWriter === self.groupWriter {
                if deleted {
                    groups.removeAll { $0.id == id }
                } else {
                    removedGroupIDs.remove(id)
                }
            }
            throw error
        }
        if groupWriter === self.groupWriter {
            groups.removeAll { $0.id == id }
            chatPreviews.removeValue(forKey: "g:" + id)
        }
    }

    /// The library serializes card writes; image conversion and disk access stay
    /// off the main actor. Existing avatar filenames (and chat folders) stay stable.
    public func saveCharacter(_ character: TavernCharacter?, form: JSONObject, image: Data?) async throws -> TavernCharacter {
        guard let store, !isWritingCharacter else { throw CharacterLibraryError.unavailable }
        isWritingCharacter = true
        defer { isWritingCharacter = false }
        let latest = character.flatMap { original in characters.first { $0.avatar == original.avatar } } ?? character
        let saved = try await Task.detached(priority: .userInitiated) {
            if let latest {
                return try store.saveCharacter(latest, form: form, image: image)
            }
            guard let image = image ?? AppDataBootstrap.defaultAvatarPNG() else { throw CharacterLibraryError.missingAvatar }
            return try store.createCharacter(form: form, image: image)
        }.value
        if image != nil {
            avatarRevisions[saved.avatar, default: 0] += 1
        }
        upsert([saved])
        if character == nil || form["tags"]?.stringValue != nil {
            updateSettings { settings in
                var tags = TagLibrary(settings: settings)
                _ = tags.syncCardTags(for: saved, createMissing: true, replaceExisting: character != nil)
                settings = tags.settings
            }
        }
        return saved
    }

    /// Each selected file is independent: report failures and keep successful
    /// imports, including two cards with the same name (ST assigns a new filename).
    public func importCharacters(from urls: [URL]) async {
        guard let store, !isWritingCharacter else { return }
        isWritingCharacter = true
        defer { isWritingCharacter = false }
        let result = await Task.detached(priority: .userInitiated) { () -> ([TavernCharacter], [String]) in
            var imported: [TavernCharacter] = []
            var failures: [String] = []
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    let data = try Data(contentsOf: url)
                    guard let image = AppDataBootstrap.defaultAvatarPNG() else { throw CharacterLibraryError.missingAvatar }
                    imported.append(try store.importCharacter(data: data, fileName: url.lastPathComponent, defaultImage: image))
                } catch {
                    failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            return (imported, failures)
        }.value
        upsert(result.0)
        if !result.0.isEmpty {
            updateSettings { settings in
                var tags = TagLibrary(settings: settings)
                tags.syncAllCharacters(result.0, createMissing: true)
                settings = tags.settings
            }
        }
        if !result.1.isEmpty { errorMessage = result.1.joined(separator: "\n") }
    }

    public func exportCharacterPNG(_ character: TavernCharacter) async throws -> Data {
        guard let store else { throw CharacterLibraryError.unavailable }
        let avatar = character.avatar
        return try await Task.detached(priority: .userInitiated) {
            try store.exportCharacterPNG(avatar: avatar)
        }.value
    }

    public func exportCharacterJSON(_ character: TavernCharacter) async throws -> Data {
        guard let store else { throw CharacterLibraryError.unavailable }
        let avatar = character.avatar
        return try await Task.detached(priority: .userInitiated) {
            try store.exportCharacterJSON(avatar: avatar)
        }.value
    }

    public func duplicateCharacter(_ character: TavernCharacter) async throws -> TavernCharacter {
        guard let store, !isWritingCharacter else { throw CharacterLibraryError.unavailable }
        isWritingCharacter = true
        defer { isWritingCharacter = false }
        let avatar = character.avatar
        let duplicated = try await Task.detached(priority: .userInitiated) {
            try store.duplicateCharacter(avatar: avatar)
        }.value
        upsert([duplicated])
        updateSettings { settings in
            var tags = TagLibrary(settings: settings)
            tags.copyTags(from: avatar, to: duplicated.avatar)
            settings = tags.settings
        }
        return duplicated
    }

    public func deleteCharacter(_ character: TavernCharacter, deleteChats: Bool) async throws {
        guard let store, !isWritingCharacter else { throw CharacterLibraryError.unavailable }
        isWritingCharacter = true
        defer { isWritingCharacter = false }
        let avatar = character.avatar
        try await Task.detached(priority: .userInitiated) {
            try store.deleteCharacter(avatar: avatar, deleteChats: deleteChats)
        }.value
        characters.removeAll { $0.avatar == avatar }
        avatarRevisions.removeValue(forKey: avatar)
        chatPreviews.removeValue(forKey: "c:" + avatar)
        updateSettings { settings in
            var tags = TagLibrary(settings: settings)
            tags.removeAvatar(avatar)
            settings = tags.settings
            RegexLibrary.setCharacterScriptsAllowed(false, for: avatar, in: &settings)
            var profiles = ConnectionProfileLibrary(settings: settings)
            profiles.setProfileID(nil, forCharacter: avatar)
            settings = profiles.settings
            var quickReplies = QuickReplyLibrary(settings: settings)
            var configs = quickReplies.characterConfigs
            if configs.removeValue(forKey: avatar) != nil {
                quickReplies.characterConfigs = configs
                settings = quickReplies.settings
            }
        }
    }

    private func upsert(_ imported: [TavernCharacter]) {
        guard !imported.isEmpty else { return }
        var byAvatar = Dictionary(characters.map { ($0.avatar, $0) }, uniquingKeysWith: { first, _ in first })
        for character in imported { byAvatar[character.avatar] = character }
        characters = byAvatar.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func replace(_ character: TavernCharacter) {
        if let index = characters.firstIndex(where: { $0.avatar == character.avatar }) {
            characters[index] = character
        }
    }
}

private enum CharacterLibraryError: LocalizedError {
    case unavailable
    case missingAvatar

    var errorDescription: String? {
        switch self {
        case .unavailable: "La biblioteca está ocupada."
        case .missingAvatar: "No se encontró la imagen predeterminada."
        }
    }
}

extension TavernGroup {
    /// Makes `chat` the group's current chat, adding it to its list if new.
    mutating func select(chat id: String) {
        chatID = id
        if !chats.contains(id) {
            chats.append(id)
        }
    }
}
