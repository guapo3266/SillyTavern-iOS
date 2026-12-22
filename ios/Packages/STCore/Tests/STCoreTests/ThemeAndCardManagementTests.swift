import Foundation
import Testing
@testable import STCore

@Suite("Themes, backgrounds, tags, and card/persona management")
struct ThemeAndCardManagementTests {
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

    private func samplePNG() throws -> Data {
        try Data(contentsOf: TestSupport.repositoryRoot.appendingPathComponent("public/img/ai4.png"))
    }

    // MARK: - Themes

    @Test func themeColorParsesAndFormatsCSS() {
        let parsed = ThemeColor(cssString: "rgba(225, 138, 36, 1)")
        #expect(parsed != nil)
        #expect(parsed?.cssRGBA == "rgba(225, 138, 36, 1)")

        let translucent = ThemeColor(cssString: "rgba(30, 30, 30, 0.9)")
        #expect(translucent?.cssRGBA == "rgba(30, 30, 30, 0.9)")

        let hex = ThemeColor(cssString: "#1E2832")
        #expect(hex?.cssRGBA == "rgba(30, 40, 50, 1)")

        let shortHex = ThemeColor(cssString: "#abc")
        #expect(shortHex?.cssRGBA == "rgba(170, 187, 204, 1)")

        #expect(ThemeColor(cssString: "not-a-color") == nil)
    }

    @Test func themeApplyAndExtractPreservesNonThemePowerUserKeys() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let azureURL = TestSupport.defaultContent.appendingPathComponent("themes/Azure.json")
        guard case .object(let azureJSON) = try JSON.parse(Data(contentsOf: azureURL)) else {
            Issue.record("Failed to parse Azure.json")
            return
        }

        var settings: JSONObject = [
            "power_user": [
                "tokenizer": 99,
                "personas": ["me.png": "Alex"],
                "theme": "Dark Lite",
            ]
        ]

        var theme = ThemeSettings(settings: settings)
        theme.apply(theme: azureJSON, named: "Azure")

        #expect(theme.themeName == "Azure")
        #expect(theme.mainTextColor.cssRGBA == "rgba(171, 198, 223, 1)")
        #expect(theme.italicsTextColor.cssRGBA == "rgba(255, 255, 255, 1)")
        #expect(theme.quoteTextColor.cssRGBA == "rgba(111, 133, 253, 1)")
        #expect(theme.blurStrength == 11)
        #expect(theme.shadowWidth == 5)
        #expect(theme.fontScale == 1)
        #expect(theme.chatDisplay == 1)
        #expect(theme.waifuMode == false)
        #expect(theme.powerUser["tokenizer"] == 99)
        #expect(theme.powerUser["personas"]?["me.png"] == "Alex")

        // Mutate visual keys, extract theme JSON, save/load in DataStore, and re-apply.
        theme.quoteTextColor = ThemeColor(red: 0.2, green: 0.8, blue: 0.4, alpha: 1)
        theme.fontScale = 1.25
        theme.blurStrength = 16
        theme.shadowWidth = 4
        theme.chatDisplay = 2
        theme.waifuMode = true

        let extracted = theme.extractTheme(named: "Custom Night")
        try store.save(extracted, named: "Custom Night", in: .themes)
        #expect(store.names(in: .themes) == ["Custom Night"])

        let reloadedJSON = try store.load("Custom Night", from: .themes)
        var target = ThemeSettings(settings: JSONObject())
        target.apply(theme: reloadedJSON, named: "Custom Night")

        #expect(target.themeName == "Custom Night")
        #expect(target.quoteTextColor.cssRGBA == theme.quoteTextColor.cssRGBA)
        #expect(target.fontScale == 1.25)
        #expect(target.blurStrength == 16)
        #expect(target.shadowWidth == 4)
        #expect(target.chatDisplay == 2)
        #expect(target.waifuMode == true)

        settings = target.settings
        #expect(settings["power_user"]?["theme"] == "Custom Night")
    }

    // MARK: - Backgrounds

    @Test func backgroundSaveDeleteURLAndSettingsResolution() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let image = try samplePNG()
        let savedName = try store.saveBackground(image, named: "tavern:day?.png")
        #expect(savedName == "tavernday.png")
        #expect(store.backgroundNames() == ["tavernday.png"])
        let url = try #require(store.backgroundURL(named: savedName))
        #expect(try Data(contentsOf: url) == image)

        #expect(throws: DataStoreError.invalidName("../escape.png")) {
            try store.saveBackground(image, named: "../escape.png")
        }
        #expect(store.backgroundURL(named: "../settings.json") == nil)
        #expect(throws: DataStoreError.invalidName("../settings.json")) {
            try store.deleteBackground(named: "../settings.json")
        }

        // Settings read/write for canonical `settings["background"]` and legacy `settings["bg"]["image"]`.
        var bgSettings = BackgroundSettings(settings: ["bg": ["image": "legacy night.jpg"]])
        #expect(bgSettings.globalBackground == "legacy night.jpg")

        bgSettings.globalBackground = "tavern day.png"
        bgSettings.fitting = .cover
        #expect(bgSettings.globalBackground == "tavern day.png")
        #expect(bgSettings.settings["background"]?["url"] == .string("url(\"backgrounds/tavern%20day.png\")"))
        #expect(bgSettings.settings["background"]?["fitting"] == "cover")

        var metadata = JSONObject()
        #expect(bgSettings.effectiveBackground(chatMetadata: metadata) == "tavern day.png")

        BackgroundSettings.setChatBackground("locked scene.jpg", metadata: &metadata)
        #expect(BackgroundSettings.chatBackground(in: metadata) == "locked scene.jpg")
        #expect(bgSettings.effectiveBackground(chatMetadata: metadata) == "locked scene.jpg")

        BackgroundSettings.setChatBackground(nil, metadata: &metadata)
        #expect(BackgroundSettings.chatBackground(in: metadata) == nil)
        #expect(bgSettings.effectiveBackground(chatMetadata: metadata) == "tavern day.png")

        bgSettings.globalBackground = nil
        #expect(bgSettings.globalBackground == nil)

        try store.deleteBackground(named: savedName)
        #expect(store.backgroundNames().isEmpty)
        #expect(store.backgroundURL(named: savedName) == nil)
    }

    // MARK: - Character Export, Duplicate, Delete

    @Test func characterExportPNGAndJSONClearPrivateFields() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let image = try samplePNG()
        let created = try store.createCharacter(form: [
            "ch_name": "Evelyn",
            "description": "A curious scholar",
            "personality": "Sharp",
            "scenario": "Library",
            "first_mes": "Hello!",
            "mes_example": "<START>\n{{user}}: Hi\n{{char}}: Hello",
            "fav": "true",
            "tags": ["Fantasy", "Scholar"],
            "extensions": #"{"custom":{"keep":"yes"}}"#,
        ], image: image)

        let exportedPNG = try store.exportCharacterPNG(avatar: created.avatar)
        #expect(exportedPNG.starts(with: PNGChunks.signature))

        // Image chunks remain intact while `chara` & `ccv3` strip private fields.
        let originalPixels = try PNGChunks.extract(image).filter { $0.name != "tEXt" }
        let exportedChunks = try PNGChunks.extract(exportedPNG)
        #expect(exportedChunks.filter { $0.name != "tEXt" } == originalPixels)

        let textChunks = try exportedChunks.filter { $0.name == "tEXt" }.map { try PNGText.decode($0.data) }
        let charaChunk = try #require(textChunks.first { $0.keyword == "chara" })
        let ccv3Chunk = try #require(textChunks.first { $0.keyword == "ccv3" })

        guard case .object(let charaJSON) = try JSON.parse(LenientBase64.decode(charaChunk.text)),
              case .object(let ccv3JSON) = try JSON.parse(LenientBase64.decode(ccv3Chunk.text)) else {
            Issue.record("Expected valid JSON in chara and ccv3 chunks")
            return
        }
        #expect(charaJSON["fav"] == false)
        #expect(charaJSON.value(atPath: "data.extensions.fav") == false)
        #expect(charaJSON["chat"] == nil)
        #expect(charaJSON.value(atPath: "data.extensions.custom.keep") == "yes")

        #expect(ccv3JSON["spec"] == "chara_card_v3")
        #expect(ccv3JSON["spec_version"] == "3.0")
        #expect(ccv3JSON["fav"] == false)
        #expect(ccv3JSON["chat"] == nil)

        // Export JSON uses 4-space indent, keeps V2/V3 shape, and clears private fields.
        let exportedJSONData = try store.exportCharacterJSON(avatar: created.avatar)
        let exportedJSONString = String(decoding: exportedJSONData, as: UTF8.self)
        #expect(exportedJSONString.contains("\n    \"name\": \"Evelyn\""))

        guard case .object(let cardObject) = try JSON.parse(exportedJSONData) else {
            Issue.record("Expected JSON object from exportCharacterJSON")
            return
        }
        #expect(cardObject["fav"] == false)
        #expect(cardObject.value(atPath: "data.extensions.fav") == false)
        #expect(cardObject["chat"] == nil)
        // The card keeps the V1 fields at the top level, so the validator stops
        // at 1, as SillyTavern's does. The rest alone is V3: the PNG's `ccv3`
        // chunk is the one read back.
        var validator = TavernCardValidator(card: cardObject)
        let version = validator.validate()
        #expect(version == 1)
        var specCard = JSONObject()
        for key in ["spec", "spec_version", "data"] {
            specCard[key] = cardObject[key]
        }
        var specValidator = TavernCardValidator(card: specCard)
        let specVersion = specValidator.validate()
        #expect(specVersion == 3)
    }

    @Test func characterDuplicateAndDeleteWithAndWithoutChats() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let image = try samplePNG()
        let hero = try store.createCharacter(form: [
            "ch_name": "Hero",
            "description": "Brave knight",
            "first_mes": "Hail, traveler!",
            "tags": ["Knight"],
        ], image: image)

        var oldChat = ChatFile(metadata: [:], messages: [
            ChatMessage(name: "Hero", isUser: false, text: "Hail, traveler!"),
            ChatMessage(name: "User", isUser: true, text: "Secret history"),
        ])
        oldChat.integrity = "orig-1"
        try store.saveChat(oldChat, avatar: hero.avatar, chat: "OldSession")

        // Duplicate uses SillyTavern's `_1`, `_2` suffix and starts a fresh chat without copying prior history.
        let dup1 = try store.duplicateCharacter(avatar: hero.avatar)
        #expect(dup1.avatar == "Hero_1.png")
        #expect(dup1.name == "Hero")
        #expect(dup1.description == "Brave knight")
        let dup1Chats = store.listChats(avatar: dup1.avatar)
        #expect(dup1Chats.count == 1)
        #expect(dup1Chats.first?.fileID == dup1.currentChat)
        let dup1LoadedChat = try store.loadChat(avatar: dup1.avatar, chat: try #require(dup1.currentChat))
        #expect(dup1LoadedChat.messages.count == 1)
        #expect(dup1LoadedChat.messages.first?.text == "Hail, traveler!")

        let dup2 = try store.duplicateCharacter(avatar: hero.avatar)
        #expect(dup2.avatar == "Hero_2.png")

        let dup3 = try store.duplicateCharacter(avatar: dup1.avatar)
        #expect(dup3.avatar == "Hero_3.png")

        // Delete keeping chats: PNG removed, chat directory preserved.
        try store.deleteCharacter(avatar: dup1.avatar, deleteChats: false)
        #expect(!FileManager.default.fileExists(atPath: store.directories.characters.appendingPathComponent(dup1.avatar).path))
        #expect(FileManager.default.fileExists(atPath: store.directories.chats.appendingPathComponent(dup1.chatFolderName).path))
        #expect(store.listChats(avatar: dup1.avatar).count == 1)

        // Delete including chats: both PNG and chat directory removed.
        try store.deleteCharacter(avatar: hero.avatar, deleteChats: true)
        #expect(!FileManager.default.fileExists(atPath: store.directories.characters.appendingPathComponent(hero.avatar).path))
        #expect(!FileManager.default.fileExists(atPath: store.directories.chats.appendingPathComponent(hero.chatFolderName).path))
    }

    // MARK: - Persona Duplicate & Bundle

    @Test func personaDuplicateAndBundleExportImport() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let avatarPNG = try Data(contentsOf: TestSupport.defaultContent.appendingPathComponent("user-default.png"))
        try store.savePersonaAvatar(avatarPNG, named: "alex.png", overwrite: false)

        var sourcePersona = Persona(avatar: "alex.png", name: "Alex")
        sourcePersona.title = "Scout"
        sourcePersona.description = "Keen eyes"
        sourcePersona.position = 4
        sourcePersona.depth = 3
        sourcePersona.role = 1
        sourcePersona.lorebook = "Eldoria"
        sourcePersona.descriptor["connections"] = [["type": "character", "id": "Seraphina.png"]]

        var library = PersonaLibrary(settings: JSONObject())
        library.upsert(sourcePersona)
        library.toggleDefault("alex.png")

        let duplicate = library.duplicate(avatar: "alex.png", newAvatar: "alex_copy.png")
        let duplicated = try #require(duplicate)
        #expect(duplicated.avatar == "alex_copy.png")
        #expect(duplicated.name == "Alex")
        #expect(duplicated.title == "Scout")
        #expect(duplicated.description == "Keen eyes")
        #expect(duplicated.position == 4)
        #expect(duplicated.depth == 3)
        #expect(duplicated.role == 1)
        #expect(duplicated.lorebook == "Eldoria")
        #expect(duplicated.descriptor["connections"]?.arrayValue?.isEmpty == true)

        // Cannot duplicate onto an existing or invalid avatar name.
        #expect(library.duplicate(avatar: "alex.png", newAvatar: "alex_copy.png") == nil)
        #expect(library.duplicate(avatar: "alex.png", newAvatar: "../bad.png") == nil)
        #expect(library.duplicate(avatar: "missing.png", newAvatar: "x.png") == nil)

        try store.duplicatePersonaAvatar(from: "alex.png", to: "alex_copy.png")
        #expect(store.personaAvatarNames().sorted() == ["alex.png", "alex_copy.png"])

        // Export and import bundle into settings that already contain `alex.png` with different name.
        let bundleData = library.exportBundleData()
        var target = PersonaLibrary(settings: [
            "power_user": [
                "personas": ["alex.png": "Existing Alex"],
                "persona_descriptions": ["alex.png": ["description": "Keep existing"]],
            ]
        ])
        let importResult = try target.importBundleData(bundleData)
        #expect(importResult.importedAvatars == ["alex_copy.png"])
        #expect(importResult.skippedAvatars == ["alex.png"])
        #expect(target.powerUser["personas"]?["alex.png"] == "Existing Alex")
        #expect(target.powerUser["persona_descriptions"]?["alex.png"]?["description"] == "Keep existing")
        #expect(target.powerUser["personas"]?["alex_copy.png"] == "Alex")
        #expect(target.defaultAvatar == "alex.png")
    }

    // MARK: - TagLibrary

    @Test func tagLibrarySyncCRUDToggleAndFiltering() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let image = try samplePNG()
        let alice = try store.createCharacter(form: [
            "ch_name": "Alice",
            "tags": ["Sci-Fi", "Hero", "ROOT"],
        ], image: image)
        let bob = try store.createCharacter(form: [
            "ch_name": "Bob",
            "tags": ["Fantasy", "sci-fi"],
        ], image: image)

        var tags = TagLibrary(settings: JSONObject())
        tags.syncAllCharacters([alice, bob])

        // Case-insensitive deduplication and exclusion of "ROOT".
        #expect(tags.tags.map(\.name) == ["Sci-Fi", "Hero", "Fantasy"])
        #expect(tags.tagNames(for: alice.avatar) == ["Sci-Fi", "Hero"])
        #expect(tags.tagNames(for: bob.avatar) == ["Sci-Fi", "Fantasy"])

        let sciFi = try #require(tags.tag(named: "sci-fi"))
        let heroTag = try #require(tags.tag(named: "Hero"))
        let fantasy = try #require(tags.tag(named: "Fantasy"))

        // Filter characters (AND semantics for selected, OR for excluded).
        #expect(tags.filterCharacters([alice, bob], matchingTagIDs: [sciFi.id]).map(\.avatar) == [alice.avatar, bob.avatar])
        #expect(tags.filterCharacters([alice, bob], matchingTagIDs: [sciFi.id, heroTag.id]).map(\.avatar) == [alice.avatar])
        #expect(tags.filterCharacters([alice, bob], matchingTagIDs: [sciFi.id], excludedTagIDs: [fantasy.id]).map(\.avatar) == [alice.avatar])

        // Toggle, create, rename, color, delete with merge.
        #expect(tags.toggleTag(fantasy.id, for: alice.avatar) == true)
        #expect(tags.hasTag(fantasy.id, on: alice.avatar) == true)
        #expect(tags.toggleTag(fantasy.id, for: alice.avatar) == false)
        #expect(tags.hasTag(fantasy.id, on: alice.avatar) == false)

        let created = tags.createTag(named: "Noir", color: "rgba(40, 40, 60, 1)")
        let noir = try #require(created)
        let renamed = tags.renameTag(id: noir.id, to: "Cyber Noir")
        #expect(renamed)
        tags.setTagColor(id: noir.id, color: "rgba(20, 120, 200, 1)")
        #expect(tags.tag(id: noir.id)?.name == "Cyber Noir")
        #expect(tags.tag(id: noir.id)?.color == "rgba(20, 120, 200, 1)")

        // Unused tag is excluded from filterTags(for:).
        #expect(!tags.filterTags(for: [alice, bob]).contains { $0.id == noir.id })

        // Delete Hero and merge its assignments into Cyber Noir.
        tags.deleteTag(id: heroTag.id, mergeInto: noir.id)
        #expect(tags.tag(id: heroTag.id) == nil)
        #expect(tags.hasTag(noir.id, on: alice.avatar) == true)
        #expect(tags.filterTags(for: [alice, bob]).contains { $0.id == noir.id })
    }
}
