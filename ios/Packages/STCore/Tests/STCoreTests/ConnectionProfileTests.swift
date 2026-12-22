import Foundation
import Testing
@testable import STCore

@Suite("Connection Manager profiles")
struct ConnectionProfileTests {
    @Test func captureFromSettingsCoversAllProvidersAndUpdatePreservesUnknownFields() {
        var deepSeekSettings: JSONObject = [
            "oai_settings": [
                "chat_completion_source": "deepseek",
                "deepseek_model": "deepseek-v4-flash",
                "custom_url": "https://ignored.example/v1",
                "preset_settings_openai": "Roleplay",
                "reverse_proxy": "https://proxy.example",
                "reasoning_effort": "high",
                "stream_openai": true,
                "show_thoughts": true,
            ],
        ]
        let dsProfile = ConnectionProfileLibrary.capture(from: deepSeekSettings, name: "DeepSeek RP")
        #expect(dsProfile.name == "DeepSeek RP")
        #expect(dsProfile.mode == "cc")
        #expect(dsProfile.api == "deepseek")
        #expect(dsProfile.provider == .deepSeek)
        #expect(dsProfile.apiUrl.isEmpty)
        #expect(dsProfile.model == "deepseek-v4-flash")
        #expect(dsProfile.preset == "Roleplay")
        #expect(dsProfile.proxy == "https://proxy.example")
        #expect(dsProfile.reasoningEffort == "high")
        #expect(dsProfile.stream)
        #expect(dsProfile.showThoughts)

        // OpenCode Go detection & capture.
        var goOAI = JSONObject()
        ChatProvider.openCodeGo.apply(to: &goOAI)
        goOAI["custom_model"] = "glm-5"
        goOAI["stream_openai"] = false
        goOAI["show_thoughts"] = false
        let goSettings: JSONObject = ["oai_settings": .object(goOAI)]
        let goProfile = ConnectionProfileLibrary.capture(from: goSettings, name: "Go")
        #expect(goProfile.api == "opencodeGo")
        #expect(goProfile.provider == .openCodeGo)
        #expect(goProfile.apiUrl == OpenCodeGo.chatBaseURL.absoluteString)
        #expect(goProfile.model == "glm-5")
        #expect(!goProfile.stream)
        #expect(!goProfile.showThoughts)

        // NanoGPT detection & capture.
        var nanoOAI = JSONObject()
        ChatProvider.nanoGPT.apply(to: &nanoOAI)
        nanoOAI["custom_model"] = "deepseek-v4"
        let nanoSettings: JSONObject = ["oai_settings": .object(nanoOAI)]
        let nanoProfile = ConnectionProfileLibrary.capture(from: nanoSettings, name: "NanoGPT")
        #expect(nanoProfile.api == "nanogpt")
        #expect(nanoProfile.provider == .nanoGPT)
        #expect(nanoProfile.apiUrl == NanoGPT.chatBaseURL.absoluteString)
        #expect(nanoProfile.model == "deepseek-v4")

        // Updating an existing profile preserves unknown keys in raw.
        var seeded = dsProfile
        seeded.raw["regex-preset"] = "custom-regex-id"
        var lib = ConnectionProfileLibrary()
        lib.upsert(seeded)
        deepSeekSettings["oai_settings"]?["deepseek_model"] = "deepseek-v4-pro"
        let updated = lib.updateProfile(withID: seeded.id, from: deepSeekSettings)
        #expect(updated?.model == "deepseek-v4-pro")
        #expect(updated?.raw["regex-preset"] == "custom-regex-id")
    }

    @Test func applyProfileUpdatesProviderURLModelFlagsAndLinkedPreset() throws {
        let root = try TestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DataStore(root: root)
        try store.directories.createMissing()

        let storyPreset: JSONObject = [
            "temperature": 0.65,
            "top_p": 0.9,
            "openai_max_tokens": 700,
            "stream_openai": false,
            "show_thoughts": false,
            "wi_format": "[Lore: {0}]",
        ]
        _ = try PresetLibrary.savePreset(storyPreset, named: "StoryPreset", to: store)

        let openAIProfile = ConnectionProfile(
            name: "OpenAI Story",
            api: "custom",
            apiUrl: "https://api.openai.com/v1",
            model: "gpt-5.6-terra",
            preset: "StoryPreset",
            proxy: "",
            reasoningEffort: "medium",
            stream: true,
            showThoughts: true
        )
        let goProfile = ConnectionProfile(
            name: "OpenCode Go",
            api: "opencodeGo",
            apiUrl: "",
            model: "glm-5",
            preset: "",
            proxy: "",
            reasoningEffort: "auto",
            stream: false,
            showThoughts: false
        )

        var lib = ConnectionProfileLibrary(settings: [
            "oai_settings": [
                "chat_completion_source": "deepseek",
                "deepseek_model": "deepseek-v4-flash",
                "temp_openai": 1.0,
            ],
        ])
        lib.upsert(openAIProfile)
        lib.upsert(goProfile)

        // Applying OpenAI profile applies StoryPreset AND overrides stream/showThoughts from profile.
        let appliedOpenAI = lib.applyProfile(withID: openAIProfile.id, store: store)
        #expect(appliedOpenAI)
        #expect(lib.selectedProfileID == openAIProfile.id)

        let oai1 = ChatCompletionSettings(settings: lib.settings)
        #expect(ChatProvider.current(in: oai1) == .custom)
        #expect(oai1.customURL == "https://api.openai.com/v1")
        #expect(oai1.customModel == "gpt-5.6-terra")
        #expect(oai1.temperature == 0.65)
        #expect(oai1.topP == 0.9)
        #expect(oai1.maxTokens == 700)
        #expect(oai1.worldInfoFormat == "[Lore: {0}]")
        #expect(PresetLibrary.activePresetName(in: oai1.raw) == "StoryPreset")
        #expect(oai1.streaming)
        #expect(oai1.showThoughts)
        #expect(oai1.reasoningEffort == "medium")

        // Switching to Go profile updates provider, URL, model, and flags.
        let appliedGo = lib.applyProfile(withID: goProfile.id, store: store)
        #expect(appliedGo)
        #expect(lib.selectedProfileID == goProfile.id)
        let oai2 = ChatCompletionSettings(settings: lib.settings)
        #expect(ChatProvider.current(in: oai2) == .openCodeGo)
        #expect(oai2.customURL == OpenCodeGo.chatBaseURL.absoluteString)
        #expect(oai2.customModel == "glm-5")
        #expect(!oai2.streaming)
        #expect(!oai2.showThoughts)
    }

    @Test func promptPostProcessingIsRecordedAndAppliedLikeTheSlashCommand() {
        var oai = JSONObject()
        ChatProvider.nanoGPT.apply(to: &oai)
        oai["custom_prompt_post_processing"] = "merge"
        let merged = ConnectionProfileLibrary.capture(from: ["oai_settings": .object(oai)], name: "Merge")
        #expect(merged.promptPostProcessing == "merge")

        oai["custom_prompt_post_processing"] = ""
        let plain = ConnectionProfileLibrary.capture(from: ["oai_settings": .object(oai)], name: "Plain")
        #expect(plain.promptPostProcessing == "none")

        var settings: JSONObject = ["oai_settings": .object(oai)]
        ConnectionProfileLibrary.apply(profile: merged, to: &settings)
        #expect(ChatCompletionSettings(settings: settings).promptPostProcessing == "merge")
        ConnectionProfileLibrary.apply(profile: plain, to: &settings)
        #expect(ChatCompletionSettings(settings: settings).promptPostProcessing == "")

        // Profiles from before the field, and values the command rejects, leave it alone.
        var legacy = merged
        legacy.raw.removeValue(forKey: "prompt-post-processing")
        legacy.raw.removeValue(forKey: "examples-as-turns")
        var invalid = merged
        invalid.promptPostProcessing = "claude"
        settings["oai_settings"]?["custom_prompt_post_processing"] = "semi"
        ConnectionProfileLibrary.apply(profile: legacy, to: &settings)
        ConnectionProfileLibrary.apply(profile: invalid, to: &settings)
        #expect(ChatCompletionSettings(settings: settings).promptPostProcessing == "semi")

        // Examples as turns is an app field: recorded on capture, applied only when present.
        settings["oai_settings"]?["examples_as_turns"] = true
        let turns = ConnectionProfileLibrary.capture(from: settings, name: "Turns")
        #expect(turns.examplesAsTurns)
        ConnectionProfileLibrary.apply(profile: legacy, to: &settings)
        #expect(ChatCompletionSettings(settings: settings).examplesAsTurns, "legacy profiles keep the current value")
        ConnectionProfileLibrary.apply(profile: plain, to: &settings)
        #expect(!ChatCompletionSettings(settings: settings).examplesAsTurns)

        #expect(PromptProcessing(commandValue: " Single ") == .single)
        #expect(PromptProcessing(commandValue: "none") == PromptProcessing.none)
        #expect(PromptProcessing(commandValue: "") == nil)
        #expect(PromptProcessing.mergeTools.commandValue == "merge_tools")
    }

    @Test func characterAndChatBindingsResolveWithChatPriorityAndCleanUpOnDelete() {
        let p1 = ConnectionProfile(name: "Global", api: "deepseek", model: "deepseek-v4-flash")
        let p2 = ConnectionProfile(name: "Char", api: "opencodeGo", model: "glm-5")
        let p3 = ConnectionProfile(name: "Chat", api: "custom", apiUrl: "https://example.test/v1", model: "local")

        var lib = ConnectionProfileLibrary()
        lib.upsert(p1)
        lib.upsert(p2)
        lib.upsert(p3)
        lib.selectedProfileID = p1.id
        lib.setProfileID(p2.id, forCharacter: "Seraphina.png")

        var metadata = JSONObject()
        #expect(lib.boundProfile(forCharacter: "Seraphina.png", chatMetadata: metadata)?.id == p2.id)
        #expect(lib.boundProfile(forCharacter: "Other.png", chatMetadata: metadata) == nil)
        #expect(lib.resolvedProfile(forCharacter: "Other.png", chatMetadata: metadata)?.id == p1.id)

        ConnectionProfileLibrary.setChatProfileID(p3.id, in: &metadata)
        #expect(ConnectionProfileLibrary.chatProfileID(in: metadata) == p3.id)
        #expect(lib.resolvedProfile(forCharacter: "Seraphina.png", chatMetadata: metadata)?.id == p3.id)

        ConnectionProfileLibrary.setChatProfileID(nil, in: &metadata)
        #expect(ConnectionProfileLibrary.chatProfileID(in: metadata) == nil)
        #expect(lib.resolvedProfile(forCharacter: "Seraphina.png", chatMetadata: metadata)?.id == p2.id)

        // Duplication generates unique name and fresh ID.
        let dup = lib.duplicateProfile(withID: p2.id)
        #expect(dup != nil)
        #expect(dup?.id != p2.id)
        #expect(dup?.name == "Char copia")

        // Deleting a bound/selected profile clears selectedProfileID and characterProfiles entries.
        let deletedBound = lib.deleteProfile(withID: p2.id)
        #expect(deletedBound)
        #expect(lib.profileID(forCharacter: "Seraphina.png") == nil)
        let deletedSelected = lib.deleteProfile(withID: p1.id)
        #expect(deletedSelected)
        #expect(lib.selectedProfileID == nil)
    }

    @Test func legacyCamelCaseAndJSONImportExportRoundTrip() throws {
        // Legacy desktop key `connectionManager` is readable and writes canonically to `connection_manager`.
        let legacySettings: JSONObject = [
            "extension_settings": [
                "connectionManager": [
                    "selectedProfile": "p-1",
                    "profiles": [
                        [
                            "id": "p-1",
                            "mode": "cc",
                            "name": "Desktop Imported",
                            "api": "custom",
                            "api-url": "https://api.openai.com/v1",
                            "model": "gpt-5.6-terra",
                            "preset": "Default",
                        ],
                    ],
                ],
            ],
        ]
        var lib = ConnectionProfileLibrary(settings: legacySettings)
        #expect(lib.profiles.count == 1)
        #expect(lib.selectedProfile?.name == "Desktop Imported")
        #expect(lib.selectedProfile?.apiUrl == "https://api.openai.com/v1")

        // Single profile export & import (with collision deduplication).
        let singleData = ConnectionProfileLibrary.exportProfileData(lib.profiles[0])
        let importedSingle = try lib.importProfiles(from: singleData)
        #expect(importedSingle.count == 1)
        #expect(importedSingle[0].id != "p-1")
        #expect(importedSingle[0].name == "Desktop Imported copia")
        #expect(lib.settings["extension_settings"]?["connection_manager"] != nil)

        // Bundle export & array import round-trip.
        let bundleData = lib.exportAllProfilesData()
        var target = ConnectionProfileLibrary()
        let importedAll = try target.importProfiles(from: bundleData)
        #expect(importedAll.count == 2)
        #expect(target.profiles.map(\.name) == ["Desktop Imported", "Desktop Imported copia"])

        // Error handling for malformed or incomplete JSON.
        #expect(throws: ConnectionProfileError.invalidJSON) {
            _ = try ConnectionProfileLibrary.importProfiles(from: Data("{bad".utf8))
        }
        #expect(throws: ConnectionProfileError.emptyName) {
            _ = try ConnectionProfileLibrary.importProfiles(from: Data(#"{"api":"deepseek","name":"  "}"#.utf8))
        }
        #expect(throws: ConnectionProfileError.invalidProfile) {
            _ = try ConnectionProfileLibrary.importProfiles(from: Data("[]".utf8))
        }
    }
}
