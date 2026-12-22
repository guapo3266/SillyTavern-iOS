import Foundation
import Testing
@testable import STCore

@Suite("Import from a SillyTavern user folder")
struct SillyTavernImportTests {
    private let old = Date(timeIntervalSince1970: 1_750_000_000)
    private let new = Date(timeIntervalSince1970: 1_760_000_000)

    private func makeStore() throws -> DataStore {
        let store = DataStore(root: try TestSupport.temporaryDirectory(), now: { Date(timeIntervalSince1970: 1_762_689_600) }, timeZone: TestSupport.utc)
        try store.directories.createMissing()
        return store
    }

    @Test func findsTheDataFolderWhateverWrapsIt() {
        let inside = ["characters/Ana.png", "worlds/Mundo.json", "settings.json"]
        #expect(SillyTavernImport.dataRoot(of: inside) == "")
        #expect(SillyTavernImport.dataRoot(of: inside.map { "default-user/" + $0 }) == "default-user")
        // A whole SillyTavern folder: its default themes do not outvote the user data.
        let repo = ["SillyTavern/default/content/themes/Dark.json"]
            + ["characters/A.png", "characters/B.png", "chats/A/1.jsonl", "settings.json"].map { "SillyTavern/data/default-user/" + $0 }
        #expect(SillyTavernImport.dataRoot(of: repo) == "SillyTavern/data/default-user")
        #expect(SillyTavernImport.dataRoot(of: ["notas.txt", "fotos/a.jpg"]) == nil)
    }

    @Test func keepsOnlyWhatTheAppReads() {
        func target(_ path: String) -> String? { SillyTavernImport.classify(path, root: "default-user")?.path }
        #expect(target("default-user/characters/Ana.png") == "characters/Ana.png")
        #expect(target("default-user/chats/Ana/2026-01-01.jsonl") == "chats/Ana/2026-01-01.jsonl")
        #expect(target("default-user/group chats/123.jsonl") == "group chats/123.jsonl")
        #expect(target("default-user/User Avatars/yo.png") == "User Avatars/yo.png")
        #expect(target("default-user/user/files/notas.txt") == "user/files/notas.txt")
        #expect(target("default-user/user/images/Ana/foto.png") == "user/images/Ana/foto.png")
        #expect(SillyTavernImport.classify("default-user/settings.json", root: "default-user")?.category == .settings)
        // Never: keys, backups, thumbnails, .bak copies, sprites, extensions, hidden files.
        for path in ["secrets.json", "backups/chat_Ana_1.jsonl", "thumbnails/avatar/Ana.png",
                     "characters/Ana.png.bak_20260802", "characters/Ana/joy.png", "extensions/x/settings.json",
                     "worlds/.DS_Store", "chats/Ana.jsonl", "content.log"] {
            #expect(target("default-user/" + path) == nil, "\(path)")
        }
        #expect(target("otra-carpeta/characters/Ana.png") == nil)
    }

    @Test func planSkipsTheRestAndImportKeepsTheNewerCopy() throws {
        let zip = try ZipArchive.encode([
            ZipEntry(path: "default-user/characters/Ana.png", data: Data("new card".utf8), modified: new),
            ZipEntry(path: "default-user/worlds/Mundo.json", data: Data(#"{"entries":{}}"#.utf8), modified: old),
            ZipEntry(path: "default-user/secrets.json", data: Data(#"{"api_key_deepseek":"x"}"#.utf8), modified: new),
            ZipEntry(path: "default-user/backups/chat_Ana_1.jsonl", data: Data("{}".utf8), modified: new),
        ])
        let plan = try SillyTavernImport.plan(zip: zip)
        #expect(plan.items.map(\.path).sorted() == ["characters/Ana.png", "worlds/Mundo.json"])
        #expect(plan.ignored == 2)
        #expect(plan.categories == [.characters, .worlds])

        let store = try makeStore()
        let card = store.directories.characters.appendingPathComponent("Ana.png")
        let world = store.directories.worlds.appendingPathComponent("Mundo.json")
        try Data("old card".utf8).write(to: card)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: card.path)
        try Data(#"{"entries":{"0":{}}}"#.utf8).write(to: world)
        try FileManager.default.setAttributes([.modificationDate: new], ofItemAtPath: world.path)

        let summary = try store.importSillyTavern(plan, categories: Set(SillyTavernImportCategory.allCases))
        #expect(summary.updated == 1)
        #expect(summary.unchanged == 1)
        #expect(summary.characterAvatars == ["Ana.png"])
        #expect(try Data(contentsOf: card) == Data("new card".utf8))
        // The app's lorebook was newer than the archive's: it stays.
        #expect(try Data(contentsOf: world) == Data(#"{"entries":{"0":{}}}"#.utf8))
        #expect(!FileManager.default.fileExists(atPath: store.directories.root.appendingPathComponent("secrets.json").path))
    }

    @Test func aReplacedActivePresetIsAppliedAgain() throws {
        let zip = try ZipArchive.encode([
            ZipEntry(path: "OpenAI Settings/Rol Rápido.json", data: Data(#"{"temperature":0.9}"#.utf8), modified: new),
            ZipEntry(path: "OpenAI Settings/Otro.json", data: Data(#"{"temperature":0.5}"#.utf8), modified: old),
        ])
        let store = try makeStore()
        for (name, date) in [("Rol Rápido", old), ("Otro", new)] {
            let file = store.directories.openAISettings.appendingPathComponent("\(name).json")
            try Data(#"{"temperature":1}"#.utf8).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        }

        let summary = try store.importSillyTavern(try SillyTavernImport.plan(zip: zip), categories: [.presets])
        #expect(summary.presetNames == ["Rol Rápido"])
        #expect(!summary.importedSettings)
        #expect(summary.presetToReapply(activePresetName: "Rol Rápido") == "Rol Rápido")
        // The settings may spell the accent decomposed.
        #expect(summary.presetToReapply(activePresetName: "Rol Ra\u{301}pido") == "Rol Rápido")
        // The app's copy of «Otro» was newer and stayed, so nothing to apply.
        #expect(summary.presetToReapply(activePresetName: "Otro") == nil)
        // Imported settings bring their own copy of the preset.
        var withSettings = summary
        withSettings.importedSettings = true
        #expect(withSettings.presetToReapply(activePresetName: "Rol Rápido") == nil)
    }

    @Test func importedSettingsKeepTheAppConnection() {
        let imported: JSONObject = [
            "username": "Yo",
            "oai_settings": .object(["chat_completion_source": "openrouter", "temp_openai": 0.7, "custom_model": "x"]),
            "power_user": .object(["sort_field": "name", "sort_order": "asc", "font_scale": 1.2]),
        ]
        let current: JSONObject = [
            "oai_settings": .object([
                "chat_completion_source": "deepseek",
                "deepseek_model": "deepseek-chat",
                "nanogpt_providers": ["m": "arliai"],
                "nanogpt_avoided_providers": ["m": ["kitani"]],
            ]),
            "power_user": .object([
                "sort_field": "date_last_chat",
                "sort_order": "desc",
                "ios_background_dim": 0.5,
                "ios_color_scheme": "dark",
                "ios_font_family": "serif",
            ]),
        ]
        let merged = SillyTavernImport.mergeSettings(imported: imported, current: current)
        let oai = merged["oai_settings"]?.objectValue
        #expect(merged["username"] == "Yo")
        #expect(oai?["chat_completion_source"] == "deepseek")
        #expect(oai?["deepseek_model"] == "deepseek-chat")
        #expect(oai?["temp_openai"] == 0.7)
        #expect(oai?["nanogpt_providers"] == ["m": "arliai"])
        #expect(oai?["nanogpt_avoided_providers"] == ["m": ["kitani"]])
        // Keys the app did not have come from SillyTavern.
        #expect(oai?["custom_model"] == "x")
        // The library order and iOS appearance keys are the app's; the rest of power_user is imported.
        let power = merged["power_user"]?.objectValue
        #expect(power?["sort_field"] == "date_last_chat")
        #expect(power?["sort_order"] == "desc")
        #expect(power?["ios_background_dim"] == 0.5)
        #expect(power?["ios_color_scheme"] == "dark")
        #expect(power?["ios_font_family"] == "serif")
        #expect(power?["font_scale"] == 1.2)
    }
}
