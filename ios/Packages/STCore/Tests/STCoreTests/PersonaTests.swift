import Foundation
import Testing
@testable import STCore

@Suite("Personas match SillyTavern")
struct PersonaTests {
    @Test func selectionAndLocksMatchOriginalJavaScript() throws {
        let path = TestSupport.fixtures.appendingPathComponent("personas.json")
        let cases = try #require(try JSON.parse(Data(contentsOf: path)).arrayValue)
        #expect(cases.count == 15)
        for item in cases {
            var library = PersonaLibrary(settings: try #require(item["settings"]?.objectValue))
            var metadata = item["metadata"]?.objectValue ?? JSONObject()
            var avatars = item["avatars"]?.arrayValue?.compactMap(\.stringValue) ?? []
            let character = item["character"]?.stringValue ?? "Ana.png"
            for action in item["actions"]?.arrayValue ?? [] {
                let avatar = action["avatar"]?.stringValue ?? ""
                switch action["kind"]?.stringValue {
                case "select": library.select(avatar, metadata: &metadata)
                case "load": library.loadForChat(avatars: avatars, character: character, metadata: &metadata, connectedChoice: item["choice"]?.stringValue)
                case "register": library.registerMissingAvatars(avatars)
                case "default": library.toggleDefault(avatar)
                case "connection":
                    library.select(avatar, metadata: &metadata)
                    library.setConnection(avatar, character: character, enabled: true)
                case "remove":
                    library.remove(avatar, metadata: &metadata)
                    avatars.removeAll { $0 == avatar }
                    library.loadForChat(avatars: avatars, character: character, metadata: &metadata)
                default: Issue.record("Unexpected action")
                }
            }
            #expect(library.settings == item["expected"]?["settings"]?.objectValue, "\(item["name"].jsString): settings")
            #expect(metadata == item["expected"]?["metadata"]?.objectValue, "\(item["name"].jsString): metadata")
            #expect(PersonaLibrary.avatarReference(library.selectedAvatar) == item["expected"]?["avatarReference"]?.stringValue)
        }
    }

    @Test func editingRetainsConnectionsAndForeignFields() {
        var library = PersonaLibrary(settings: ["power_user": ["personas": ["a.png": "Alice"], "persona_descriptions": [
            "a.png": ["description": "Before", "foreign": ["kept": true], "connections": [["type": "character", "id": "Ana.png"]]],
        ]], "other": ["keep": true]])
        var persona = library.personas[0]
        persona.description = "After"
        persona.name = "Alicia"
        library.upsert(persona)
        #expect(library.powerUser["persona_descriptions"]?["a.png"]?["foreign"]?["kept"] == true)
        #expect(library.connectedAvatars(to: "Ana.png") == ["a.png"])
        #expect(library.settings["other"]?["keep"] == true)
    }

    @Test func messageAvatarReferencesRoundTripWithoutResolvingExternalURLs() {
        for avatar in ["Alice.png", "A + &%#é😀.png"] {
            #expect(PersonaLibrary.avatarName(from: PersonaLibrary.avatarReference(avatar)) == avatar)
        }
        #expect(PersonaLibrary.avatarName(from: "User Avatars/Alice.png") == "Alice.png")
        for bad in ["https://example.com/avatar.png", "/thumbnail?type=avatar&file=Alice.png", "/thumbnail?type=persona&file=..%2Fsettings.json", "User Avatars/../settings.json"] {
            #expect(PersonaLibrary.avatarName(from: bad) == nil)
        }
    }

    @Test func upgradingTheSinglePersonaKeepsItsDescription() {
        var library = PersonaLibrary(settings: ["user_avatar": "user-default.png", "username": "Alex", "power_user": [
            "personas": [:], "persona_description": "Keep my description", "persona_description_position": 4,
            "persona_description_depth": 6, "persona_description_role": 2, "persona_description_lorebook": "World",
        ]])
        library.migrateLegacyPersona(avatars: ["user-default.png"])
        library.registerMissingAvatars(["user-default.png", "copied.png"])
        let migrated = library.personas.first { $0.avatar == "user-default.png" }
        #expect(migrated?.name == "Alex")
        #expect(migrated?.description == "Keep my description")
        #expect(migrated?.depth == 6)
        #expect(migrated?.role == 2)
        #expect(migrated?.lorebook == "World")
    }

    @Test func avatarsAndSettingsPersistWithoutAnOlderSnapshotWinning() async throws {
        let root = try TestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DataStore(root: root)
        try store.directories.createMissing()
        let image = try Data(contentsOf: TestSupport.defaultContent.appendingPathComponent("user-default.png"))
        try store.savePersonaAvatar(image, named: "Alice.png", overwrite: false)
        #expect(store.personaAvatarNames() == ["Alice.png"])
        #expect(throws: DataStoreError.alreadyExists("Alice.png")) { try store.savePersonaAvatar(image, named: "Alice.png", overwrite: false) }
        #expect(throws: DataStoreError.invalidName("../settings.json")) { try store.deletePersonaAvatar("../settings.json") }
        let writer = SettingsWriter(store: store)
        try await writer.save(["user_avatar": "Alice.png", "username": "Alice"], revision: 2)
        try await writer.save(["user_avatar": "old.png"], revision: 1)
        #expect(try store.loadSettings()?["user_avatar"] == "Alice.png")
        try store.deletePersonaAvatar("Alice.png")
        #expect(store.personaAvatarNames().isEmpty)
    }

    @Test func lateChatSaveCannotRestoreAnOldPersonaOrLoseMessages() async throws {
        let root = try TestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DataStore(root: root)
        try store.directories.createMissing()
        let writer = ChatWriter(store: store)
        let old = ChatFile(metadata: ["persona": "old.png"])
        let latest = ChatFile(metadata: ["persona": "new.png"], messages: [ChatMessage(name: "New", isUser: true, text: "Keep this")])
        _ = try await writer.save(latest, avatar: "Ana.png", chat: "Chat", revision: 2)
        #expect(try await writer.save(old, avatar: "Ana.png", chat: "Chat", revision: 1) == nil)
        #expect(try store.loadChat(avatar: "Ana.png", chat: "Chat") == latest)
        _ = try await writer.save(old, avatar: "Ana.png", chat: "Another", revision: 1)
        #expect(try store.loadChat(avatar: "Ana.png", chat: "Another") == old)
    }
}
