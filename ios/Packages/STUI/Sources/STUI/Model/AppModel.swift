import Foundation
import Observation
import STCore
import STPlatform

/// Moves a value across concurrency domains when the code guarantees a single owner.
struct Handoff<Value>: @unchecked Sendable {
    let value: Value
}

/// App-wide state: the data folder, settings.json, characters and the connection.
@MainActor
@Observable
public final class AppModel {
    public private(set) var characters: [TavernCharacter] = []
    public private(set) var isReady = false
    public var errorMessage: String?
    /// settings.json.
    public private(set) var settings = JSONObject()
    public private(set) var models: [String] = []
    public private(set) var isLoadingModels = false
    public private(set) var isWritingCharacter = false
    public private(set) var avatarRevisions: [String: Int] = [:]
    public private(set) var apiKeys: [Provider: String] = [:]
    public private(set) var personaAvatars: [String] = []
    public private(set) var isWritingPersona = false

    @ObservationIgnored public private(set) var store: DataStore?
    @ObservationIgnored let secrets = KeychainSecretStore()
    @ObservationIgnored let client: ChatHTTPClient
    @ObservationIgnored let tokenizers: TokenizerStore
    @ObservationIgnored let engine = MacroEngine.standard()
    @ObservationIgnored private var backupScheduler: ChatBackupScheduler?
    @ObservationIgnored private var settingsSave: Task<Void, Never>?
    @ObservationIgnored private var settingsWriter: SettingsWriter?
    @ObservationIgnored private var settingsRevision = 0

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
        for provider in Provider.allCases {
            apiKeys[provider] = (try? secrets.read(provider.secretKey)) ?? ""
        }
        Task { await load() }
    }

    /// Inject an already prepared data folder and transport for app integration tests.
    public init(store: DataStore, settings: JSONObject, characters: [TavernCharacter],
                client: ChatHTTPClient, tokenizers: TokenizerStore, apiKeys: [Provider: String] = [:]) {
        self.store = store
        self.client = client
        self.tokenizers = tokenizers
        self.apiKeys = apiKeys
        personaAvatars = store.personaAvatarNames()
        self.settings = Self.prepareSettings(settings, avatars: personaAvatars)
        self.characters = characters
        settingsWriter = SettingsWriter(store: store)
        isReady = true
    }

    nonisolated private static func prepareSettings(_ stored: JSONObject, avatars: [String]) -> JSONObject {
        var settings = stored
        settings["oai_settings"] = .object(Provider.normalize(ChatCompletionSettings(settings: settings).raw))
        var library = PersonaLibrary(settings: settings)
        library.migrateLegacyPersona(avatars: avatars)
        library.registerMissingAvatars(avatars)
        return library.settings
    }

    func load() async {
        let result = await Task.detached(priority: .userInitiated) { () -> Result<Handoff<(DataStore, JSONObject, [TavernCharacter], [String])>, Error> in
            do {
                let store = try AppDataBootstrap.prepare()
                let avatars = store.personaAvatarNames()
                let settings = Self.prepareSettings(try store.loadSettings() ?? JSONObject(), avatars: avatars)
                let characters = store.loadCharacters().characters
                    .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                return .success(Handoff(value: (store, settings, characters, avatars)))
            } catch {
                return .failure(error)
            }
        }.value
        switch result {
        case .success(let handoff):
            store = handoff.value.0
            settings = handoff.value.1
            characters = handoff.value.2
            personaAvatars = handoff.value.3
            settingsWriter = SettingsWriter(store: handoff.value.0)
            isReady = true
            scheduleSettingsSave()
        case .failure(let error):
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Settings

    public var chatSettings: ChatCompletionSettings { ChatCompletionSettings(settings: settings) }
    public var userName: String {
        let name = settings["username"]?.stringValue ?? ""
        return name.isEmpty ? "User" : name
    }
    public var provider: Provider { Provider.current(in: chatSettings) }

    public func setProvider(_ provider: Provider) {
        updateChatCompletion { provider.apply(to: &$0) }
        models = []
    }

    /// Edits `oai_settings` and saves settings.json shortly after.
    public func updateChatCompletion(_ change: (inout JSONObject) -> Void) {
        var raw = settings["oai_settings"]?.objectValue ?? JSONObject()
        change(&raw)
        settings["oai_settings"] = .object(raw)
        scheduleSettingsSave()
    }

    /// Edits `power_user`.
    public func updatePowerUser(_ change: (inout JSONObject) -> Void) {
        var raw = settings["power_user"]?.objectValue ?? JSONObject()
        change(&raw)
        settings["power_user"] = .object(raw)
        scheduleSettingsSave()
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

    // MARK: Keys and models

    public func apiKey(for provider: Provider) -> String {
        apiKeys[provider] ?? ""
    }

    public func setAPIKey(_ key: String, for provider: Provider) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != apiKey(for: provider) else { return }
        apiKeys[provider] = trimmed
        do {
            try secrets.write(trimmed, for: provider.secretKey)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func loadModels() async {
        let provider = provider
        guard let wire = provider.wire(settings: chatSettings, sessionID: UUID().uuidString) else { return }
        isLoadingModels = true
        defer { isLoadingModels = false }
        do {
            models = try await client.models(wire: wire, apiKey: apiKey(for: provider))
        } catch {
            models = []
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Characters

    public func avatarURL(for character: TavernCharacter) -> URL? {
        store?.directories.characters.appendingPathComponent(character.avatar)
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
        if !result.1.isEmpty { errorMessage = result.1.joined(separator: "\n") }
    }

    private func upsert(_ imported: [TavernCharacter]) {
        guard !imported.isEmpty else { return }
        var byAvatar = Dictionary(uniqueKeysWithValues: characters.map { ($0.avatar, $0) })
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
