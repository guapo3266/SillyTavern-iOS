import Foundation
import Testing
@testable import STCore

@Suite("Regex library CRUD, scoping, import/export, and live preview")
struct RegexLibraryTests {
    @Test func draftMutatesAllFieldsAndPreservesUnknownKeys() {
        let original = RegexScript(raw: [
            "id": "script-1",
            "scriptName": "Initial",
            "findRegex": "/foo/g",
            "replaceString": "bar",
            "trimStrings": ["baz"],
            "placement": [1, 2],
            "disabled": false,
            "markdownOnly": false,
            "promptOnly": true,
            "runOnEdit": true,
            "substituteRegex": 2,
            "minDepth": 1,
            "maxDepth": 5,
            "customMeta": ["author": "tester", "version": 3],
        ])

        var draft = original.draft
        draft.name = "Updated"
        draft.findRegex = "/hello/gi"
        draft.replaceString = "hi {{user}}"
        draft.trimStrings = ["[", "]"]
        draft.setPlacement(.userInput, enabled: false)
        draft.setPlacement(.reasoning, enabled: true)
        draft.isDisabled = true
        draft.markdownOnly = true
        draft.promptOnly = false
        draft.runOnEdit = false
        draft.substituteRegex = 1
        draft.minDepth = nil
        draft.maxDepth = 10

        let updated = draft.script
        #expect(updated.id == "script-1")
        #expect(updated.name == "Updated")
        #expect(updated.findRegex == "/hello/gi")
        #expect(updated.replaceString == "hi {{user}}")
        #expect(updated.trimStrings == ["[", "]"])
        #expect(updated.placements == [RegexPlacement.aiOutput.rawValue, RegexPlacement.reasoning.rawValue])
        #expect(updated.isDisabled == true)
        #expect(updated.markdownOnly == true)
        #expect(updated.promptOnly == false)
        #expect(updated.runOnEdit == false)
        #expect(updated.substituteRegex == 1)
        #expect(updated.minDepth == nil)
        #expect(updated.raw["minDepth"] == .null)
        #expect(updated.maxDepth == 10)
        #expect(updated.raw["customMeta"] == ["author": "tester", "version": 3])
    }

    @Test func globalScriptsCRUDPreservesOtherExtensionSettings() {
        var settings: JSONObject = [
            "username": "Alex",
            "extension_settings": [
                "disabledExtensions": ["tts"],
                "regex": [],
            ],
        ]

        let first = RegexLibrary.create(name: "First", findRegex: "/a/g", replaceString: "b")
        let second = RegexLibrary.create(name: "Second", findRegex: "/c/g", replaceString: "d")
        var scripts = RegexLibrary.globalScripts(in: settings)
        #expect(scripts.isEmpty)

        RegexLibrary.upsert(first, in: &scripts)
        RegexLibrary.upsert(second, in: &scripts)
        RegexLibrary.setGlobalScripts(scripts, in: &settings)

        #expect(RegexLibrary.globalScripts(in: settings).map(\.name) == ["First", "Second"])
        #expect(settings["extension_settings"]?["disabledExtensions"] == ["tts"])
        #expect(settings["username"] == "Alex")

        var disabled = first
        disabled.raw["disabled"] = true
        RegexLibrary.upsert(disabled, in: &scripts)
        RegexLibrary.setGlobalScripts(scripts, in: &settings)
        #expect(RegexLibrary.globalScripts(in: settings).first?.isDisabled == true)

        RegexLibrary.delete(id: first.id, from: &scripts)
        RegexLibrary.setGlobalScripts(scripts, in: &settings)
        #expect(RegexLibrary.globalScripts(in: settings).map(\.id) == [second.id])
    }

    @Test func characterScopedScriptsAndPermissionsIntegrateWithCollectorAndDataStore() throws {
        let root = try TestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DataStore(root: root)
        try store.directories.createMissing()
        let image = try Data(contentsOf: TestSupport.defaultContent.appendingPathComponent("user-default.png"))

        var initialForm = CharacterEditorDraft().form
        initialForm["ch_name"] = "Seraphina"
        initialForm["extensions"] = .string(JSON.stringify(.object([
            "custom_vendor": ["kept": true],
        ])))
        let created = try store.createCharacter(form: initialForm, image: image)

        let charScript = RegexLibrary.create(
            name: "Strip OOC",
            findRegex: "/\\(OOC:.*?\\)/g",
            replaceString: "",
            placements: [RegexPlacement.aiOutput.rawValue]
        )
        let form = RegexLibrary.characterForm(for: created, scripts: [charScript])
        let saved = try store.saveCharacter(created, form: form)

        #expect(RegexLibrary.characterScripts(in: saved).map(\.name) == ["Strip OOC"])
        #expect(saved.card.value(atPath: "data.extensions.custom_vendor.kept") == true)

        var settings = JSONObject()
        #expect(!RegexLibrary.isCharacterScriptsAllowed(avatar: saved.avatar, in: settings))

        let extBefore = settings["extension_settings"]?.objectValue ?? JSONObject()
        #expect(RegexScriptRunner.collectScripts(
            extensionSettings: extBefore,
            presetAPI: "openai",
            presetName: nil,
            preset: nil,
            character: saved
        ).isEmpty)

        RegexLibrary.setCharacterScriptsAllowed(true, for: saved.avatar, in: &settings)
        #expect(RegexLibrary.isCharacterScriptsAllowed(avatar: saved.avatar, in: settings))

        let extAllowed = settings["extension_settings"]?.objectValue ?? JSONObject()
        let collected = RegexScriptRunner.collectScripts(
            extensionSettings: extAllowed,
            presetAPI: "openai",
            presetName: nil,
            preset: nil,
            character: saved
        )
        #expect(collected.map(\.id) == [charScript.id])

        RegexLibrary.setCharacterScriptsAllowed(false, for: saved.avatar, in: &settings)
        #expect(!RegexLibrary.isCharacterScriptsAllowed(avatar: saved.avatar, in: settings))

        let clearedForm = RegexLibrary.characterForm(for: saved, scripts: [])
        let cleared = try store.saveCharacter(saved, form: clearedForm)
        #expect(RegexLibrary.characterScripts(in: cleared).isEmpty)
        #expect(cleared.card.value(atPath: "data.extensions.custom_vendor.kept") == true)
    }

    @Test func presetScopedScriptsAndAllowedToggleMatchCollectScripts() {
        var preset: JSONObject = [
            "temp_openai": 0.9,
            "extensions": [
                "other": "keep",
            ],
        ]
        let script = RegexLibrary.create(name: "PresetRule", findRegex: "/foo/g", replaceString: "bar")
        RegexLibrary.setPresetScripts([script], in: &preset)

        #expect(RegexLibrary.presetScripts(in: preset).map(\.id) == [script.id])
        #expect(preset.value(atPath: "extensions.other") == "keep")

        var settings = JSONObject()
        #expect(!RegexLibrary.isPresetScriptsAllowed(presetName: "Roleplay", in: settings))

        let extDisallowed = settings["extension_settings"]?.objectValue ?? JSONObject()
        #expect(RegexScriptRunner.collectScripts(
            extensionSettings: extDisallowed,
            presetAPI: "openai",
            presetName: "Roleplay",
            preset: preset,
            character: nil
        ).isEmpty)

        RegexLibrary.setPresetScriptsAllowed(true, for: "Roleplay", in: &settings)
        #expect(RegexLibrary.isPresetScriptsAllowed(presetName: "Roleplay", in: settings))
        #expect(settings["extension_settings"]?["preset_allowed_regex"]?["openai"] == ["Roleplay"])

        let extAllowed = settings["extension_settings"]?.objectValue ?? JSONObject()
        let collected = RegexScriptRunner.collectScripts(
            extensionSettings: extAllowed,
            presetAPI: "openai",
            presetName: "Roleplay",
            preset: preset,
            character: nil
        )
        #expect(collected.map(\.id) == [script.id])

        RegexLibrary.setPresetScriptsAllowed(false, for: "Roleplay", in: &settings)
        #expect(!RegexLibrary.isPresetScriptsAllowed(presetName: "Roleplay", in: settings))
    }

    @Test func duplicatingAndReorderingScripts() {
        let a = RegexLibrary.create(name: "A", findRegex: "/a/g", replaceString: "1")
        let b = RegexLibrary.create(name: "B", findRegex: "/b/g", replaceString: "2")
        let c = RegexLibrary.create(name: "C", findRegex: "/c/g", replaceString: "3")
        let d = RegexLibrary.create(name: "D", findRegex: "/d/g", replaceString: "4")

        var scripts = [a, b, c, d]
        RegexLibrary.move(&scripts, fromOffsets: IndexSet(integer: 0), toOffset: 3)
        #expect(scripts.map(\.name) == ["B", "C", "A", "D"])

        RegexLibrary.move(&scripts, fromOffsets: IndexSet(integer: 3), toOffset: 1)
        #expect(scripts.map(\.name) == ["B", "D", "C", "A"])

        RegexLibrary.move(&scripts, fromOffsets: IndexSet([0, 2]), toOffset: 4)
        #expect(scripts.map(\.name) == ["D", "A", "B", "C"])

        var custom = a.raw
        custom["extraKey"] = "keep"
        let dup = RegexLibrary.duplicate(RegexScript(raw: custom))
        #expect(dup.id != a.id)
        #expect(!dup.id.isEmpty)
        #expect(dup.name == "A (Copy)")
        #expect(dup.raw["extraKey"] == "keep")

        RegexLibrary.delete(atOffsets: IndexSet(integer: 1), from: &scripts)
        #expect(scripts.map(\.name) == ["D", "B", "C"])
    }

    @Test func importAndExportSingleAndArrayJSON() throws {
        var raw = RegexLibrary.create(name: "Clean", findRegex: "/\\s+/g", replaceString: " ").raw
        raw["id"] = "original-id"
        raw["customFlag"] = true
        let original = RegexScript(raw: raw)

        let singleData = RegexLibrary.exportJSON(original)
        let singleImported = try RegexLibrary.importScripts(from: singleData)
        #expect(singleImported.count == 1)
        #expect(singleImported[0].id != "original-id")
        #expect(!singleImported[0].id.isEmpty)
        #expect(singleImported[0].name == "Clean")
        #expect(singleImported[0].raw["customFlag"] == true)

        let second = RegexLibrary.create(name: "Two", findRegex: "/x/g", replaceString: "y")
        let arrayData = RegexLibrary.exportJSON([original, second])
        let arrayImported = try RegexLibrary.importScripts(from: arrayData)
        #expect(arrayImported.count == 2)
        #expect(arrayImported[0].id != original.id)
        #expect(arrayImported[1].id != second.id)
        #expect(arrayImported[0].id != arrayImported[1].id)
        #expect(arrayImported.map(\.name) == ["Clean", "Two"])

        #expect(throws: RegexLibraryError.invalidJSON) {
            _ = try RegexLibrary.importScripts(from: "{not valid")
        }
        #expect(throws: RegexLibraryError.missingScriptName) {
            _ = try RegexLibrary.importScripts(from: #"{"findRegex":"/a/g"}"#)
        }
        #expect(throws: RegexLibraryError.invalidScriptObject) {
            _ = try RegexLibrary.importScripts(from: #"["bad"]"#)
        }
        #expect(RegexLibrary.exportFileName(for: original) == "regex-clean.json")
        #expect(RegexLibrary.exportFileName(for: RegexScript(name: "Mi Script v1.2", findRegex: "a")) == "regex-mi_script_v1_2.json")
    }

    @Test func livePreviewIgnoresDisabledAndAppliesMacrosAndTrims() {
        let disabledScript = RegexLibrary.create(
            name: "Quote Format",
            findRegex: #"/{{char}}:\s*"(.+?)"/g"#,
            replaceString: "{{user}} heard: «$1»",
            trimStrings: ["(quietly) "],
            placements: [RegexPlacement.worldInfo.rawValue],
            isDisabled: true,
            markdownOnly: true,
            promptOnly: true,
            substituteRegex: 2,
            minDepth: 5,
            maxDepth: 10
        )

        let output = RegexLibrary.preview(
            script: disabledScript,
            sampleText: #"S.e?: "(quietly) hello""#,
            userName: "Alex",
            characterName: "S.e?"
        )
        #expect(output == "Alex heard: «hello»")
        #expect(RegexLibrary.parseTrimStrings("one\r\n\ntwo\n") == ["one", "two"])
        #expect(RegexLibrary.parseDepth("  -1 ") == -1)
        #expect(RegexLibrary.parseDepth("   ") == nil)
    }
}
