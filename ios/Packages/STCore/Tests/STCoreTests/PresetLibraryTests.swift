import Foundation
import Testing
@testable import STCore

@Suite("Chat Completion presets and Prompt Manager")
struct PresetLibraryTests {
    @Test func applyingBundledDefaultPresetPreservesConnectionSettings() throws {
        let defaultPresetURL = TestSupport.defaultContent.appendingPathComponent("presets/openai/Default.json")
        let defaultPreset = try #require(try JSON.parse(Data(contentsOf: defaultPresetURL)).objectValue)

        var oai: JSONObject = [
            "chat_completion_source": "custom",
            "custom_url": "https://opencode.ai/zen/go/v1",
            "custom_model": "glm-5",
            "deepseek_model": "deepseek-v4-flash",
            "reverse_proxy": "https://proxy.example/v1",
            "proxy_password": "secret-password",
            "custom_prompt_post_processing": "strict",
            "temp_openai": 0.42,
            "top_p_openai": 0.5,
            "openai_max_tokens": 999,
            "stream_openai": false,
            "custom_unknown_setting": "kept",
        ]

        PresetLibrary.apply(preset: defaultPreset, name: "Default", to: &oai)

        #expect(oai["preset_settings_openai"] == "Default")
        // Connection fields stay untouched.
        #expect(oai["chat_completion_source"] == "custom")
        #expect(oai["custom_url"] == "https://opencode.ai/zen/go/v1")
        #expect(oai["custom_model"] == "glm-5")
        #expect(oai["deepseek_model"] == "deepseek-v4-flash")
        #expect(oai["reverse_proxy"] == "https://proxy.example/v1")
        #expect(oai["proxy_password"] == "secret-password")
        #expect(oai["custom_prompt_post_processing"] == "strict")
        #expect(oai["custom_unknown_setting"] == "kept")

        // Preset fields from Default.json are applied to oai_settings.
        #expect(oai["temp_openai"] == 1)
        #expect(oai["top_p_openai"] == 1)
        #expect(oai["top_k_openai"] == 0)
        #expect(oai["freq_pen_openai"] == 0)
        #expect(oai["pres_pen_openai"] == 0)
        #expect(oai["openai_max_context"] == 4095)
        #expect(oai["openai_max_tokens"] == 300)
        #expect(oai["stream_openai"] == true)
        #expect(oai["media_inlining"] == true)

        let state = PromptManagerState(settings: oai)
        #expect(state.prompts.count == 12)
        #expect(state.order.count == 12)
        #expect(state.enabled(for: "main"))
        #expect(!state.enabled(for: "enhanceDefinitions"))
    }

    @Test func applyHandlesLegacyAndCustomBodyAndClearsStaleExtensions() {
        var oai: JSONObject = [
            "chat_completion_source": "deepseek",
            "deepseek_model": "deepseek-v4-flash",
            "extensions": ["regex_scripts": [["id": "old"]]],
        ]

        let preset: JSONObject = [
            "temperature": 0.85,
            "top_p": 0.92,
            "top_k": 40,
            "frequency_penalty": 0.3,
            "presence_penalty": -0.2,
            "openai_max_context": 16_384,
            "openai_max_tokens": 1024,
            "wrap_in_quotes": true,
            "names_behavior": 2,
            "send_if_empty": "...",
            "impersonation_prompt": "Be {{user}}",
            "new_chat_prompt": "[New]",
            "new_group_chat_prompt": "[Group]",
            "new_example_chat_prompt": "[Example]",
            "continue_nudge_prompt": "[Continue]",
            "bias_preset_selected": "Anti-bond",
            "wi_format": "[Lore: {0}]",
            "scenario_format": "Scene: {{scenario}}",
            "personality_format": "Traits: {{personality}}",
            "group_nudge_prompt": "Reply as {{char}}",
            "stream_openai": false,
            "squash_system_messages": true,
            "image_inlining": false,
            "continue_prefill": true,
            "continue_postfix": "\n",
            "function_calling": true,
            "show_thoughts": false,
            "reasoning_effort": "high",
            "enable_web_search": true,
            "seed": 1234,
            "n": 2,
            "custom_include_body": "top_k: 40",
            "custom_exclude_body": "- frequency_penalty",
            "custom_include_headers": "X-Preset: 1",
            "extensions": ["regex_scripts": [["id": "preset-script", "scriptName": "Test"]]],
            "chat_completion_source": "openai",
            "custom_url": "https://wrong.example",
            "custom_model": "wrong-model",
        ]

        PresetLibrary.apply(preset: preset, name: "CustomPreset", to: &oai)

        #expect(oai["preset_settings_openai"] == "CustomPreset")
        #expect(oai["chat_completion_source"] == "deepseek")
        #expect(oai["deepseek_model"] == "deepseek-v4-flash")
        #expect(oai["custom_url"] == nil)
        #expect(oai["custom_model"] == nil)

        let view = ChatCompletionSettings(oai)
        #expect(view.temperature == 0.85)
        #expect(view.topP == 0.92)
        #expect(view.topK == 40)
        #expect(view.frequencyPenalty == 0.3)
        #expect(view.presencePenalty == -0.2)
        #expect(view.maxContext == 16_384)
        #expect(view.maxTokens == 1024)
        #expect(oai["wrap_in_quotes"] == true)
        #expect(view.namesBehavior == .content)
        #expect(view.sendIfEmpty == "...")
        #expect(view.impersonationPrompt == "Be {{user}}")
        #expect(view.newChatPrompt == "[New]")
        #expect(view.newGroupChatPrompt == "[Group]")
        #expect(view.newExampleChatPrompt == "[Example]")
        #expect(view.continueNudgePrompt == "[Continue]")
        #expect(view.biasPresetSelected == "Anti-bond")
        #expect(view.worldInfoFormat == "[Lore: {0}]")
        #expect(view.scenarioFormat == "Scene: {{scenario}}")
        #expect(view.personalityFormat == "Traits: {{personality}}")
        #expect(view.groupNudgePrompt == "Reply as {{char}}")
        #expect(!view.streaming)
        #expect(view.squashSystemMessages)
        #expect(!view.mediaInlining)
        #expect(view.continuePrefill)
        #expect(view.continuePostfix == "\n")
        #expect(oai["function_calling"] == true)
        #expect(!view.showThoughts)
        #expect(view.reasoningEffort == "high")
        #expect(oai["enable_web_search"] == true)
        #expect(view.seed == 1234)
        #expect(view.n == 2)
        #expect(oai["custom_include_body"] == "top_k: 40")
        #expect(oai["custom_exclude_body"] == "- frequency_penalty")
        #expect(oai["custom_include_headers"] == "X-Preset: 1")
        #expect(oai.value(atPath: "extensions.regex_scripts")?.arrayValue?.first?["id"] == "preset-script")

        // Switching to a preset without extensions clears prior preset extensions.
        PresetLibrary.apply(preset: ["temperature": 1.0], name: "Plain", to: &oai)
        #expect(oai["extensions"] == .object(JSONObject()))
    }

    @Test func extractPresetOmitsConnectionFieldsAndRoundTrips() throws {
        var library = PresetLibrary(settings: [
            "oai_settings": [
                "preset_settings_openai": "MyPreset",
                "chat_completion_source": "custom",
                "custom_url": "https://private.endpoint/v1",
                "custom_model": "private-model",
                "reverse_proxy": "https://proxy.example",
                "proxy_password": "top-secret",
                "deepseek_model": "deepseek-v4-flash",
                "temp_openai": 0.7,
                "top_p_openai": 0.9,
                "top_k_openai": 32,
                "freq_pen_openai": 0.15,
                "pres_pen_openai": 0.25,
                "openai_max_context": 8192,
                "openai_max_tokens": 512,
                "seed": 77,
                "names_behavior": 1,
                "squash_system_messages": true,
                "continue_prefill": true,
                "continue_postfix": "\n\n",
                "wi_format": "WI: {0}",
                "custom_include_body": "min_p: 0.05",
            ],
        ])

        let extracted = library.extractPreset()
        #expect(extracted["temperature"] == 0.7)
        #expect(extracted["top_p"] == 0.9)
        #expect(extracted["top_k"] == 32)
        #expect(extracted["frequency_penalty"] == 0.15)
        #expect(extracted["presence_penalty"] == 0.25)
        #expect(extracted["custom_include_body"] == "min_p: 0.05")
        #expect(extracted["chat_completion_source"] == nil)
        #expect(extracted["custom_url"] == nil)
        #expect(extracted["custom_model"] == nil)
        #expect(extracted["reverse_proxy"] == nil)
        #expect(extracted["proxy_password"] == nil)
        #expect(extracted["deepseek_model"] == nil)

        var targetOAI: JSONObject = [
            "chat_completion_source": "deepseek",
            "deepseek_model": "deepseek-v4-flash",
        ]
        PresetLibrary.apply(preset: extracted, name: "Imported", to: &targetOAI)
        #expect(targetOAI["preset_settings_openai"] == "Imported")
        #expect(targetOAI["chat_completion_source"] == "deepseek")
        #expect(targetOAI["deepseek_model"] == "deepseek-v4-flash")
        #expect(targetOAI["temp_openai"] == 0.7)
        #expect(targetOAI["top_p_openai"] == 0.9)
        #expect(targetOAI["top_k_openai"] == 32)
        #expect(targetOAI["freq_pen_openai"] == 0.15)
        #expect(targetOAI["pres_pen_openai"] == 0.25)
        #expect(targetOAI["openai_max_context"] == 8192)
        #expect(targetOAI["openai_max_tokens"] == 512)
        #expect(targetOAI["seed"] == 77)
        #expect(targetOAI["names_behavior"] == 1)
        #expect(targetOAI["squash_system_messages"] == true)
        #expect(targetOAI["continue_prefill"] == true)
        #expect(targetOAI["continue_postfix"] == "\n\n")
        #expect(targetOAI["wi_format"] == "WI: {0}")
        #expect(targetOAI["custom_include_body"] == "min_p: 0.05")

        // Mutating through PresetLibrary updates settings["oai_settings"].
        library.apply(preset: ["temperature": 1.1], named: "Updated")
        #expect(library.selectedPresetName == "Updated")
        #expect(library.oaiSettings["temp_openai"] == 1.1)
    }

    @Test func dataStoreSaveLoadUniqueNameAndDelete() throws {
        let root = try TestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DataStore(root: root)
        try store.directories.createMissing()

        let preset: JSONObject = ["temperature": 0.75, "openai_max_tokens": 400]
        let savedName = try PresetLibrary.savePreset(preset, named: "  Story/Mode  ", to: store)
        #expect(savedName == "StoryMode")
        #expect(PresetLibrary.presetNames(in: store) == ["StoryMode"])
        #expect(try PresetLibrary.loadPreset(named: "StoryMode", from: store) == preset)

        let copy1 = PresetLibrary.uniquePresetName(base: "StoryMode", existing: PresetLibrary.presetNames(in: store))
        #expect(copy1 == "StoryMode copia")
        _ = try PresetLibrary.savePreset(preset, named: copy1, to: store)
        let copy2 = PresetLibrary.uniquePresetName(base: "StoryMode", existing: PresetLibrary.presetNames(in: store))
        #expect(copy2 == "StoryMode copia 2")

        #expect(throws: DataStoreError.invalidName("   ")) {
            try PresetLibrary.savePreset(preset, named: "   ", to: store)
        }

        try PresetLibrary.deletePreset(named: "StoryMode", from: store)
        #expect(PresetLibrary.presetNames(in: store) == ["StoryMode copia"])
    }

    @Test func promptManagerOrderMutationsAndToggle() {
        var state = PromptManagerState(settings: JSONObject())
        let initialIDs = state.order.map(\.identifier)
        #expect(initialIDs.count == 12)
        #expect(state.enabled(for: "main"))
        #expect(!state.enabled(for: "enhanceDefinitions"))

        // Toggle enabled.
        state.toggleEnabled(for: "enhanceDefinitions")
        #expect(state.enabled(for: "enhanceDefinitions"))
        state.setEnabled(false, for: "nsfw")
        #expect(!state.enabled(for: "nsfw"))

        // Move entry forward: index 0 ("main") after index 2 ("personaDescription").
        state.move(fromOffsets: IndexSet(integer: 0), toOffset: 3)
        #expect(state.order[0].identifier == initialIDs[1])
        #expect(state.order[1].identifier == initialIDs[2])
        #expect(state.order[2].identifier == "main")

        // Move entry backward: index 2 ("main") back to 0.
        state.move(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        #expect(state.order.map(\.identifier) == initialIDs)

        // Multi-index move.
        state.move(fromOffsets: IndexSet([0, 2]), toOffset: 4)
        #expect(state.order[0].identifier == initialIDs[1])
        #expect(state.order[1].identifier == initialIDs[3])
        #expect(state.order[2].identifier == initialIDs[0])
        #expect(state.order[3].identifier == initialIDs[2])

        // Reorder by identifier list keeps enabled states and appends any omitted entries.
        state.reorder(["jailbreak", "main"])
        #expect(state.order[0] == PromptOrderEntry(identifier: "jailbreak", enabled: true))
        #expect(state.order[1] == PromptOrderEntry(identifier: "main", enabled: true))
        #expect(state.order.count == 12)
        #expect(state.order.first { $0.identifier == "enhanceDefinitions" }?.enabled == true)
        #expect(state.order.first { $0.identifier == "nsfw" }?.enabled == false)
    }

    @Test func customPromptCreationEditingDeletionAndPromptAssembly() {
        var state = PromptManagerState(settings: JSONObject())
        let created = state.createCustomPrompt(
            name: "Style Note",
            role: "user",
            content: "Write vividly.",
            injectionPosition: .absolute,
            injectionDepth: 2,
            injectionOrder: 50,
            forbidOverrides: false,
            injectionTrigger: ["normal", "regenerate"],
            enabled: true
        )
        let customID = created["identifier"]?.stringValue ?? ""
        #expect(UUID(uuidString: customID) != nil)
        #expect(created["system_prompt"] == .bool(false))
        #expect(created["marker"] == .bool(false))
        #expect(state.prompt(withIdentifier: customID) != nil)
        #expect(state.order.last == PromptOrderEntry(identifier: customID, enabled: true))

        // Edit via upsertPrompt while preserving extra unknown keys.
        var extra = created
        extra["custom_meta"] = "kept"
        _ = state.upsertPrompt(extra)
        let edited = state.upsertPrompt([
            "identifier": .string(customID),
            "name": "Style Note Updated",
            "role": "system",
            "content": "Be concise.",
            "injection_position": .number(0),
            "injection_trigger": .array([]),
        ])
        #expect(edited["custom_meta"] == "kept")
        #expect(edited["name"] == "Style Note Updated")
        #expect(state.prompt(withIdentifier: customID)?["content"] == "Be concise.")

        // Verify the custom relative prompt is included by ChatCompletionAssembler.
        let env = ChatCompletionEnvironment(
            settings: ChatCompletionSettings(),
            promptManager: state,
            counter: ChatMessageTokenCounter(tokenizer: nil, tiktokenRules: false)
        ) { text, _, _ in text ?? "" }
        let result = ChatCompletionAssembler(environment: env).assemble(ChatCompletionInput())
        #expect(result.messages.contains { $0["content"] == "Be concise." && $0["role"] == "system" })

        // Deletion refuses built-in system prompts and markers.
        #expect(!state.deletePrompt(withIdentifier: "main"))
        #expect(!state.deletePrompt(withIdentifier: "nsfw"))
        #expect(!state.deletePrompt(withIdentifier: "jailbreak"))
        #expect(!state.deletePrompt(withIdentifier: "enhanceDefinitions"))
        #expect(!state.deletePrompt(withIdentifier: "chatHistory"))
        #expect(!state.deletePrompt(withIdentifier: "worldInfoBefore"))
        #expect(state.prompt(withIdentifier: "main") != nil)
        #expect(state.prompt(withIdentifier: "chatHistory") != nil)

        // Deletion succeeds for custom prompts and removes from both prompts and order.
        #expect(state.deletePrompt(withIdentifier: customID))
        #expect(state.prompt(withIdentifier: customID) == nil)
        #expect(!state.order.contains { $0.identifier == customID })
    }

    @Test func roundTripSerializationUnderGlobalOrderID() throws {
        var oai: JSONObject = [
            "prompt_order": [
                ["character_id": 100000, "order": [["identifier": "main", "enabled": true]]],
            ],
        ]

        var state = PromptManagerState(settings: oai)
        let custom = state.createCustomPrompt(
            name: "In-Chat Reminder",
            role: "assistant",
            content: "Stay in character.",
            injectionPosition: .absolute,
            injectionDepth: 1,
            injectionOrder: 200,
            forbidOverrides: true,
            injectionTrigger: ["normal"],
            enabled: true
        )
        let customID = try #require(custom["identifier"]?.stringValue)

        _ = state.upsertPrompt([
            "identifier": "main",
            "content": "Custom Main",
            "forbid_overrides": true,
        ])
        state.setEnabled(false, for: "nsfw")
        state.move(fromOffsets: IndexSet(integer: state.order.count - 1), toOffset: 1)

        state.write(to: &oai)

        // Existing non-global order (100000) survives alongside 100001.
        let orders = try #require(oai["prompt_order"]?.arrayValue)
        #expect(orders.contains { $0["character_id"].jsString == "100000" })
        #expect(orders.contains { $0["character_id"].jsString == PromptManagerState.globalOrderID })

        // Round-trip through JSON stringification and parsing.
        let reparsedData = JSON.stringifyData(.object(oai), indent: 4)
        let reparsedOAI = try #require(try JSON.parse(reparsedData).objectValue)
        let restored = PromptManagerState(settings: reparsedOAI)

        #expect(restored.order == state.order)
        #expect(restored.order[1] == PromptOrderEntry(identifier: customID, enabled: true))
        #expect(!restored.enabled(for: "nsfw"))
        #expect(restored.prompt(withIdentifier: "main")?["content"] == "Custom Main")
        #expect(restored.prompt(withIdentifier: "main")?["forbid_overrides"] == true)

        let customDef = PromptDefinition(json: try #require(restored.prompt(withIdentifier: customID)))
        #expect(customDef.name == "In-Chat Reminder")
        #expect(customDef.role == "assistant")
        #expect(customDef.content == "Stay in character.")
        #expect(customDef.systemPrompt == false)
        #expect(customDef.injectionPosition == 1)
        #expect(customDef.injectionDepth == 1)
        #expect(customDef.injectionOrder == 200)
        #expect(customDef.forbidOverrides)
        #expect(customDef.injectionTrigger == ["normal"])

        // System prompt reset restores default content.
        var resettable = restored
        #expect(resettable.resetSystemPrompt(withIdentifier: "main"))
        #expect(resettable.prompt(withIdentifier: "main")?["content"] == PromptManagerState.defaultPrompts[0]["content"])
    }
}
