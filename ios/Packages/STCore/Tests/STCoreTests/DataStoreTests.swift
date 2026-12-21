import Foundation
import Testing
@testable import STCore

@Suite("Data folder")
struct DataStoreTests {
    private func makeStore() throws -> (DataStore, URL) {
        let root = try TestSupport.temporaryDirectory()
        let store = DataStore(
            root: root,
            now: { Date(timeIntervalSince1970: 1_762_689_600) },
            timeZone: TestSupport.utc
        )
        try store.directories.createMissing()
        return (store, root)
    }

    @Test func seedsDefaultContentOnce() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let seeder = ContentSeeder(contentRoot: TestSupport.defaultContent, directories: store.directories)

        let added = try seeder.seed()
        #expect(added.contains("default_Seraphina.png"))
        #expect(added.contains("settings.json"))
        #expect(!added.contains { $0.hasPrefix("presets/kobold") })
        #expect(FileManager.default.fileExists(atPath: store.directories.characters.appendingPathComponent("default_Seraphina.png").path))

        // Content the user deleted is not brought back.
        try FileManager.default.removeItem(at: store.directories.characters.appendingPathComponent("default_Seraphina.png"))
        #expect(try seeder.seed().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.directories.characters.appendingPathComponent("default_Seraphina.png").path))
    }

    @Test func newDataFolderStartsWithTheRoleplayPreset() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try ContentSeeder(contentRoot: TestSupport.defaultContent, directories: store.directories).seed()
        let added = try ContentSeeder(contentRoot: TestSupport.portContent, directories: store.directories).seed()
        #expect(added == ["presets/openai/Rol DeepSeek.json", "presets/openai/Rol MiMo.json", "presets/openai/Rol Rapido.json",
                          "presets/openai/Rol Rapido Hy4.json", "presets/openai/Rol Rapido MeroMero.json"])
        // Bundled files keep ASCII names (an accented one never reached the
        // iPhone in build #30); `target` gives the name the preset is saved as.
        let index = try JSON.parse(Data(contentsOf: TestSupport.portContent.appendingPathComponent("index.json"))).arrayValue ?? []
        #expect(index.allSatisfy { ($0["filename"]?.stringValue ?? "").allSatisfy(\.isASCII) })
        let presetsFolder = store.directories.openAISettings
        for name in ["Rol DeepSeek", "Rol MiMo", "Rol Rápido", "Rol Rápido Hy4", "Rol Rápido MeroMero"] {
            #expect(FileManager.default.fileExists(atPath: presetsFolder.appendingPathComponent("\(name).json").path), "\(name)")
        }
        #expect(!FileManager.default.fileExists(atPath: presetsFolder.appendingPathComponent("Rol Rapido.json").path))

        try PresetLibrary.selectPreset(named: "Rol DeepSeek", in: store)
        let oai = try #require(try store.loadSettings()?["oai_settings"]?.objectValue)
        #expect(oai["preset_settings_openai"]?.stringValue == "Rol DeepSeek")
        #expect(oai["temp_openai"] == .number(1.0))
        #expect(oai["show_thoughts"] == .bool(false))
        #expect((oai["prompts"]?.arrayValue ?? []).contains { $0["identifier"]?.stringValue == "rol-idioma" })
        // Choosing it never changes the connection.
        #expect(oai["chat_completion_source"]?.stringValue == "openai")

        // The quick-chat presets keep dialogueExamples enabled for chat-format cards.
        try PresetLibrary.selectPreset(named: "Rol Rápido", in: store)
        let quick = try #require(try store.loadSettings()?["oai_settings"]?.objectValue)
        #expect(quick["preset_settings_openai"]?.stringValue == "Rol Rápido")
        let order = quick["prompt_order"]?[0]?["order"]?.arrayValue ?? []
        #expect(order.contains { $0["identifier"]?.stringValue == "dialogueExamples" && $0["enabled"] == .bool(true) })
        #expect(quick["chat_completion_source"]?.stringValue == "openai")

        try PresetLibrary.selectPreset(named: "Rol Rápido Hy4", in: store)
        let hy4 = try #require(try store.loadSettings()?["oai_settings"]?.objectValue)
        #expect(hy4["preset_settings_openai"]?.stringValue == "Rol Rápido Hy4")
        let hy4Order = hy4["prompt_order"]?[0]?["order"]?.arrayValue ?? []
        #expect(hy4Order.contains { $0["identifier"]?.stringValue == "dialogueExamples" && $0["enabled"] == .bool(true) })
        #expect(hy4["temp_openai"] == .number(0.9))
        #expect(hy4["top_p_openai"] == .number(0.95))
        #expect(hy4["pres_pen_openai"] == .number(0.4))
        #expect(hy4["freq_pen_openai"] == .number(0.25))
        #expect(hy4["chat_completion_source"]?.stringValue == "openai")
    }

    @Test func charactersAndChatsLifecycle() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try ContentSeeder(contentRoot: TestSupport.defaultContent, directories: store.directories).seed()

        let loaded = store.loadCharacters()
        #expect(loaded.failures.isEmpty)
        let seraphina = try #require(loaded.characters.first { $0.name == "Seraphina" })
        #expect(seraphina.avatar == "default_Seraphina.png")
        #expect(seraphina.currentChat?.hasPrefix("Seraphina - ") == true)

        // New chat: write, list, read back.
        var chat = ChatFile(metadata: ["integrity": "id-1"])
        chat.messages.append(ChatMessage(name: "Seraphina", isUser: false, text: seraphina.firstMessage))
        chat.messages.append(ChatMessage(name: "User", isUser: true, text: "Hola"))
        try store.saveChat(chat, avatar: seraphina.avatar, chat: "Test chat")

        let chats = store.listChats(avatar: seraphina.avatar, includeMetadata: true)
        #expect(chats.map(\.fileID) == ["Test chat"])
        // Opening a character reads names and dates only: the card's chat if it
        // exists, else the newest file.
        try store.saveChat(ChatFile(), avatar: seraphina.avatar, chat: "Older")
        let older = store.directories.chats.appendingPathComponent("default_Seraphina/Older.jsonl")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000)], ofItemAtPath: older.path)
        #expect(store.chatToOpen(avatar: seraphina.avatar, preferred: "Older") == "Older")
        #expect(store.chatToOpen(avatar: seraphina.avatar, preferred: "Older.jsonl") == "Older")
        #expect(store.chatToOpen(avatar: seraphina.avatar, preferred: "Missing") == "Test chat")
        #expect(store.chatToOpen(avatar: seraphina.avatar, preferred: nil) == "Test chat")
        try store.deleteChat(avatar: seraphina.avatar, chat: "Older")
        #expect(chats.first?.messageCount == 2)
        #expect(chats.first?.lastMessage == "Hola")
        #expect(try store.loadChat(avatar: seraphina.avatar, chat: "Test chat") == chat)

        // Another writer (with its own id) replaces the chat. Its normal save is refused
        // because the file still carries id-1, so it has to force it.
        var other = chat
        other.integrity = "id-2"
        #expect(throws: DataStoreError.integrityMismatch(chat: "Test chat")) {
            try store.saveChat(other, avatar: seraphina.avatar, chat: "Test chat")
        }
        try store.saveChat(other, avatar: seraphina.avatar, chat: "Test chat", force: true)

        // Now the first writer's save with the old id is refused, and a forced one goes through.
        #expect(throws: DataStoreError.integrityMismatch(chat: "Test chat")) {
            try store.saveChat(chat, avatar: seraphina.avatar, chat: "Test chat")
        }
        try store.saveChat(chat, avatar: seraphina.avatar, chat: "Test chat", force: true)

        // Rename and delete.
        #expect(try store.renameChat(avatar: seraphina.avatar, from: "Test chat", to: "Renamed") == "Renamed")
        try store.deleteChat(avatar: seraphina.avatar, chat: "Renamed")
        #expect(store.listChats(avatar: seraphina.avatar).isEmpty)
    }

    @Test func editingKeepsUnknownFieldsAndTheImage() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try ContentSeeder(contentRoot: TestSupport.defaultContent, directories: store.directories).seed()
        let original = try store.loadCharacter(avatar: "default_Seraphina.png")
        let originalImage = try PNGChunks.extract(Data(contentsOf: store.directories.characters.appendingPathComponent(original.avatar)))
            .filter { $0.name != "tEXt" }

        var form: JSONObject = [
            "ch_name": "Seraphina",
            "description": "Nueva descripción",
            "first_mes": .string(original.firstMessage),
            "fav": "true",
        ]
        form["extensions"] = .string(#"{"custom_extension":{"kept":true}}"#)
        let edited = try store.saveCharacter(original, form: form)

        #expect(edited.description == "Nueva descripción")
        #expect(edited.isFavorite)
        #expect(edited.currentChat == original.currentChat)
        #expect(edited.card.value(atPath: "data.extensions.custom_extension.kept") == true)
        #expect(edited.card.value(atPath: "data.character_book") == original.card.value(atPath: "data.character_book"))

        let image = try PNGChunks.extract(Data(contentsOf: store.directories.characters.appendingPathComponent(edited.avatar)))
            .filter { $0.name != "tEXt" }
        #expect(image == originalImage)
    }

    @Test func createRenameImportDelete() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let image = try Data(contentsOf: TestSupport.repositoryRoot.appendingPathComponent("public/img/ai4.png"))

        let created = try store.createCharacter(form: ["ch_name": "Ana/María", "first_mes": "Hola"], image: image)
        #expect(created.avatar == "AnaMaría.png")
        #expect(created.name == "AnaMaría")
        let second = try store.createCharacter(form: ["ch_name": "AnaMaría"], image: image)
        #expect(second.avatar == "AnaMaría1.png")

        try store.saveChat(ChatFile(), avatar: created.avatar, chat: "c1")
        let renamed = try store.renameCharacter(created, to: "Lucía")
        #expect(renamed.avatar == "Lucía.png")
        #expect(renamed.name == "Lucía")
        #expect(store.listChats(avatar: renamed.avatar).map(\.fileID) == ["c1"])

        let exported = try Data(contentsOf: store.directories.characters.appendingPathComponent(renamed.avatar))
        let imported = try store.importCharacter(data: exported, fileName: "whatever.png", defaultImage: image)
        #expect(imported.avatar == "Lucía1.png")
        #expect(imported.name == "Lucía")

        let json = Data(#"{"name":"From JSON","description":"d"}"#.utf8)
        let fromJSON = try store.importCharacter(data: json, fileName: "card.json", defaultImage: image)
        #expect(fromJSON.avatar == "From JSON.png")

        try store.deleteCharacter(avatar: renamed.avatar, deleteChats: true)
        #expect(!FileManager.default.fileExists(atPath: store.directories.chats.appendingPathComponent("Lucía").path))
        #expect(store.loadCharacters().characters.count == 3)
    }

    @Test func nativeEditorRetainsUntouchedFieldsAndChatIdentity() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let image = try Data(contentsOf: TestSupport.repositoryRoot.appendingPathComponent("public/img/ai4.png"))
        let source: JSONObject = [
            "external_key": ["kept": true],
            "data": [
                "group_only_greetings": ["Group hello"],
                "character_book": ["name": "Embedded", "entries": []],
                "extensions": ["custom_extension": ["kept": true]],
            ],
        ]
        let original = try store.createCharacter(form: [
            "json_data": .string(JSON.stringify(.object(source))),
            "ch_name": "Lucía", "description": "Description", "personality": "Personality",
            "scenario": "Scenario", "first_mes": "Hello", "mes_example": "Example dialogue",
            "creator_notes": "Notes", "system_prompt": "System", "post_history_instructions": "Post history",
            "creator": "Creator", "character_version": "1.2", "talkativeness": 0.75, "fav": "true",
            "tags": ["one", "a tag, with a comma"], "alternate_greetings": ["Hi", "Hola\n{{user}}"],
            "world": "Linked world", "depth_prompt_prompt": "Depth prompt", "depth_prompt_depth": 7,
            "depth_prompt_role": "assistant",
        ], image: image)
        try store.saveChat(ChatFile(messages: [ChatMessage(name: "User", isUser: true, text: "Keep this")]), avatar: original.avatar, chat: "Existing")

        var draft = CharacterEditorDraft(character: original)
        draft.form["description"] = "Edited description"
        draft.form["ch_name"] = "New display name"
        let edited = try store.saveCharacter(original, form: draft.form)
        var expected = original.card
        expected["name"] = "New display name"
        expected.setValue("New display name", atPath: "data.name")
        expected["description"] = "Edited description"
        expected.setValue("Edited description", atPath: "data.description")
        #expect(edited.card == expected)
        #expect(edited.avatar == original.avatar)
        #expect(edited.currentChat == original.currentChat)
        #expect(try store.loadChat(avatar: edited.avatar, chat: "Existing").messages.first?.text == "Keep this")
        let savedImage = try PNGChunks.extract(Data(contentsOf: store.directories.characters.appendingPathComponent(edited.avatar)))
            .filter { $0.name != "tEXt" }
        let originalImage = try PNGChunks.extract(image).filter { $0.name != "tEXt" }
        #expect(savedImage == originalImage)
    }

    @Test func backupsArePrunedPerCharacter() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let backups = store.directories.backups
        for index in 0..<5 {
            let url = backups.appendingPathComponent("chat_ana_2026010\(index)-000000.jsonl")
            try Data("old".utf8).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(index))], ofItemAtPath: url.path)
        }
        try Data("other".utf8).write(to: backups.appendingPathComponent("chat_bob_20260101-000000.jsonl"))

        try store.writeChatBackup(Data("new".utf8), avatar: "Ana.png", maxPerCharacter: 3)
        let names = try FileManager.default.contentsOfDirectory(atPath: backups.path).sorted()
        #expect(names == ["chat_ana_20260103-000000.jsonl", "chat_ana_20260104-000000.jsonl", "chat_ana_20251109-120000.jsonl", "chat_bob_20260101-000000.jsonl"].sorted())
    }

    @Test func backupSchedulerThrottles() async throws {
        let recorder = Recorder()
        let scheduler = ChatBackupScheduler(interval: .milliseconds(300)) { avatar, data in
            recorder.append("\(avatar):\(String(decoding: data, as: UTF8.self))")
        }
        await scheduler.submit(Data("1".utf8), avatar: "a")
        await scheduler.submit(Data("2".utf8), avatar: "a")
        await scheduler.submit(Data("3".utf8), avatar: "a")
        await scheduler.submit(Data("x".utf8), avatar: "b")
        #expect(recorder.values == ["a:1", "b:x"])
        // The throttled write fires after the interval; CI machines run tests in
        // parallel, so wait for it with a generous deadline instead of a fixed sleep.
        let deadline = ContinuousClock.now + .seconds(5)
        while recorder.values.count < 3, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(recorder.values == ["a:1", "b:x", "a:3"])
    }

    @Test func settingsAndWorlds() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(try store.loadSettings() == nil)
        let settings: JSONObject = ["main_api": "openai", "power_user": ["fast_ui_mode": true]]
        try store.saveSettings(settings)
        #expect(try store.loadSettings() == settings)
        let text = try String(contentsOf: store.directories.settingsFile, encoding: .utf8)
        #expect(text == "{\n    \"main_api\": \"openai\",\n    \"power_user\": {\n        \"fast_ui_mode\": true\n    }\n}")

        #expect(throws: DataStoreError.invalidFile("Book")) {
            try store.saveWorld(["name": "x"], named: "Book")
        }
        try store.saveWorld(["entries": ["0": ["uid": 0]]], named: "Book")
        #expect(store.worldNames() == ["Book"])
        #expect(try store.loadWorld(named: "Book")["entries"]?["0"]?["uid"] == 0)

        try store.save(["temperature": 1], named: "My preset", in: .chatCompletionPresets)
        #expect(store.names(in: .chatCompletionPresets) == ["My preset"])
    }
}

/// Collects values from a `@Sendable` callback.
private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []

    func append(_ value: String) {
        lock.lock()
        storage.append(value)
        lock.unlock()
    }

    var values: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}
