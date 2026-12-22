import Foundation

/// Chat Completion preset management (`OpenAI Settings/*.json` and `oai_settings`).
public struct PresetLibrary: Sendable {
    public var settings: JSONObject

    public init(settings: JSONObject = JSONObject()) {
        self.settings = settings
    }

    public var oaiSettings: JSONObject {
        get { settings["oai_settings"]?.objectValue ?? JSONObject() }
        set { settings["oai_settings"] = .object(newValue) }
    }

    public var selectedPresetName: String {
        get { Self.activePresetName(in: oaiSettings) }
        set {
            var oai = oaiSettings
            oai["preset_settings_openai"] = .string(newValue)
            oaiSettings = oai
        }
    }

    public mutating func apply(preset: JSONObject, named name: String) {
        var oai = oaiSettings
        Self.apply(preset: preset, name: name, to: &oai)
        oaiSettings = oai
    }

    public func extractPreset() -> JSONObject {
        Self.extractPreset(from: oaiSettings)
    }

    // MARK: - Key tables

    /// Keys tied to the API connection/provider/model that `apply(preset:name:to:)` preserves.
    public static let connectionKeys: Set<String> = [
        "chat_completion_source",
        "group_models",
        "sort_models",
        "show_external_models",
        "bypass_status_check",
        "reverse_proxy",
        "proxy_password",
        "custom_url",
        "custom_model",
        "custom_prompt_post_processing",
        "deepseek_model",
        "openai_model",
        "claude_model",
        "openrouter_model",
        "openrouter_use_fallback",
        "openrouter_providers",
        "openrouter_quantizations",
        "openrouter_allow_fallbacks",
        "openrouter_middleout",
        "ai21_model",
        "mistralai_model",
        "cohere_model",
        "perplexity_model",
        "groq_model",
        "chutes_model",
        "siliconflow_model",
        "siliconflow_endpoint",
        "minimax_model",
        "minimax_endpoint",
        "electronhub_model",
        "nanogpt_model",
        "nanogpt_provider",
        "nanogpt_payg_override",
        "nanogpt_providers",
        "nanogpt_avoided_providers",
        "aimlapi_model",
        "xai_model",
        "pollinations_model",
        "pollinations_endpoint",
        "moonshot_model",
        "fireworks_model",
        "cometapi_model",
        "google_model",
        "vertexai_model",
        "vertexai_auth_mode",
        "vertexai_region",
        "vertexai_express_project_id",
        "zai_model",
        "zai_endpoint",
        "workers_ai_model",
        "workers_ai_account_id",
        "azure_base_url",
        "azure_deployment_name",
        "azure_api_version",
        "azure_openai_model",
    ]

    /// Keys whose names differ between preset files (`OpenAI Settings/*.json`) and `oai_settings`.
    public static let mappedKeys: [(presetKey: String, settingsKey: String)] = [
        ("temperature", "temp_openai"),
        ("frequency_penalty", "freq_pen_openai"),
        ("presence_penalty", "pres_pen_openai"),
        ("top_p", "top_p_openai"),
        ("top_k", "top_k_openai"),
        ("top_a", "top_a_openai"),
        ("min_p", "min_p_openai"),
        ("repetition_penalty", "repetition_penalty_openai"),
    ]

    /// Non-connection preset keys stored under the same key name in preset files and `oai_settings`.
    public static let sharedPresetKeys: [String] = [
        "openai_max_context",
        "openai_max_tokens",
        "max_context_unlocked",
        "wrap_in_quotes",
        "names_behavior",
        "send_if_empty",
        "impersonation_prompt",
        "new_chat_prompt",
        "new_group_chat_prompt",
        "new_example_chat_prompt",
        "continue_nudge_prompt",
        "bias_preset_selected",
        "wi_format",
        "scenario_format",
        "personality_format",
        "group_nudge_prompt",
        "stream_openai",
        "prompts",
        "prompt_order",
        "assistant_prefill",
        "assistant_impersonation",
        "use_sysprompt",
        "squash_system_messages",
        "media_inlining",
        "inline_image_quality",
        "continue_prefill",
        "continue_postfix",
        "function_calling",
        "tool_call_recurse_limit",
        "tool_reasoning_mode",
        "show_thoughts",
        "reasoning_effort",
        "verbosity",
        "enable_web_search",
        "request_images",
        "request_image_aspect_ratio",
        "request_image_resolution",
        "seed",
        "n",
        "custom_include_body",
        "custom_exclude_body",
        "custom_include_headers",
    ]

    // MARK: - Apply & extract

    public static func activePresetName(in oaiSettings: JSONObject) -> String {
        let name = oaiSettings["preset_settings_openai"]?.stringValue ?? ""
        return name.isEmpty ? "Default" : name
    }

    /// Applies a Chat Completion preset into `oai_settings` while preserving connection-specific keys.
    public static func apply(preset: JSONObject, name: String, to oaiSettings: inout JSONObject) {
        let migrated = migratePreset(preset, name: name)
        oaiSettings["preset_settings_openai"] = .string(name)

        for (presetKey, settingsKey) in mappedKeys {
            guard !connectionKeys.contains(settingsKey) else { continue }
            if let value = migrated[presetKey] ?? migrated[settingsKey], !value.isNull {
                oaiSettings[settingsKey] = value
            }
        }

        for key in sharedPresetKeys where !connectionKeys.contains(key) {
            guard let value = migrated[key], !value.isNull else { continue }
            if key == "prompts" || key == "prompt_order" {
                guard case .array = value else { continue }
            }
            oaiSettings[key] = value
        }

        if let extensions = migrated["extensions"]?.objectValue {
            oaiSettings["extensions"] = .object(extensions)
        } else if oaiSettings["extensions"] != nil {
            oaiSettings["extensions"] = .object(JSONObject())
        }
    }

    /// Extracts a SillyTavern-compatible Chat Completion preset `JSONObject` from `oai_settings`.
    public static func extractPreset(from oaiSettings: JSONObject) -> JSONObject {
        var preset = JSONObject()

        for (presetKey, settingsKey) in mappedKeys {
            if let value = oaiSettings[settingsKey] ?? ChatCompletionSettings.defaults[settingsKey], !value.isNull {
                preset[presetKey] = value
            }
        }

        for key in sharedPresetKeys {
            if key == "prompts" {
                if let prompts = oaiSettings["prompts"]?.arrayValue, !prompts.isEmpty {
                    preset["prompts"] = .array(prompts)
                } else {
                    let state = PromptManagerState(settings: oaiSettings)
                    preset["prompts"] = .array(state.prompts.map(JSONValue.object))
                }
                continue
            }
            if key == "prompt_order" {
                if let orders = oaiSettings["prompt_order"]?.arrayValue, !orders.isEmpty {
                    preset["prompt_order"] = .array(orders)
                } else {
                    var serialized = oaiSettings
                    PromptManagerState(settings: oaiSettings).write(to: &serialized)
                    if let orders = serialized["prompt_order"] {
                        preset["prompt_order"] = orders
                    }
                }
                continue
            }
            if let value = oaiSettings[key] ?? ChatCompletionSettings.defaults[key], !value.isNull {
                preset[key] = value
            }
        }

        if let extensions = oaiSettings["extensions"]?.objectValue, !extensions.isEmpty {
            preset["extensions"] = .object(extensions)
        }

        return preset
    }

    /// Runs SillyTavern's preset migrations (`migrateChatCompletionSettings` and `registerPromptManagerMigration`).
    private static func migratePreset(_ preset: JSONObject, name: String) -> JSONObject {
        var result = preset

        if result["media_inlining"] == nil {
            if let legacy = result["image_inlining"] ?? result["video_inlining"] ?? result["audio_inlining"], !legacy.isNull {
                result["media_inlining"] = legacy
            }
        }
        if result["names_behavior"] == nil, result["names_in_completion"] == .bool(true) {
            result["names_behavior"] = .number(1)
        }
        if result["use_sysprompt"] == nil,
           result["claude_use_sysprompt"] == .bool(true) || result["use_makersuite_sysprompt"] == .bool(true) {
            result["use_sysprompt"] = .bool(true)
        }

        if name != "Default",
           result["main_prompt"] != nil || result["nsfw_prompt"] != nil || result["jailbreak_prompt"] != nil {
            var prompts = result["prompts"]?.arrayValue?.compactMap(\.objectValue) ?? []
            if prompts.isEmpty {
                prompts = PromptManagerState.defaultPrompts
            }
            func setLegacy(_ legacyKey: String, identifier: String) {
                guard let text = result[legacyKey], !text.isNull, text.isTruthy,
                      let index = prompts.firstIndex(where: { $0["identifier"].jsString == identifier }) else {
                    return
                }
                prompts[index]["content"] = text
            }
            setLegacy("main_prompt", identifier: "main")
            setLegacy("nsfw_prompt", identifier: "nsfw")
            setLegacy("jailbreak_prompt", identifier: "jailbreak")
            result["prompts"] = .array(prompts.map(JSONValue.object))
        }

        return result
    }

    // MARK: - DataStore helpers

    public static func presetNames(in store: DataStore) -> [String] {
        store.names(in: .chatCompletionPresets)
    }

    public static func loadPreset(named name: String, from store: DataStore) throws -> JSONObject {
        try store.load(name, from: .chatCompletionPresets)
    }

    @discardableResult
    public static func savePreset(_ preset: JSONObject, named name: String, to store: DataStore) throws -> String {
        let sanitized = STFormat.sanitizeFileName(name.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !sanitized.isEmpty else {
            throw DataStoreError.invalidName(name)
        }
        try store.save(preset, named: sanitized, in: .chatCompletionPresets)
        return sanitized
    }

    public static func deletePreset(named name: String, from store: DataStore) throws {
        try store.delete(name, from: .chatCompletionPresets)
    }

    /// Makes `name` the active preset in `settings.json`, as choosing it in
    /// the preset list does. Does nothing before the first settings exist.
    public static func selectPreset(named name: String, in store: DataStore) throws {
        guard let settings = try store.loadSettings() else { return }
        var library = PresetLibrary(settings: settings)
        library.apply(preset: try loadPreset(named: name, from: store), named: name)
        try store.saveSettings(library.settings)
    }

    public static func uniquePresetName(base: String, existing: [String]) -> String {
        let trimmed = STFormat.sanitizeFileName(base.trimmingCharacters(in: .whitespacesAndNewlines))
        let stem = trimmed.isEmpty ? "Preset" : trimmed
        let existingSet = Set(existing)
        let firstCandidate = "\(stem) copia"
        if !existingSet.contains(firstCandidate) {
            return firstCandidate
        }
        var suffix = 2
        while existingSet.contains("\(firstCandidate) \(suffix)") {
            suffix += 1
        }
        return "\(firstCandidate) \(suffix)"
    }
}

// MARK: - PromptManagerState mutations & serialization

extension PromptManagerState {
    public static let defaultPromptIdentifiers: Set<String> = Set(defaultPrompts.map { $0["identifier"].jsString })

    public static func isMarker(_ prompt: JSONObject) -> Bool {
        prompt["marker"].isTruthy
    }

    public static func isSystem(_ prompt: JSONObject) -> Bool {
        prompt["system_prompt"].isTruthy || defaultPromptIdentifiers.contains(prompt["identifier"].jsString)
    }

    public static func isDeletable(_ prompt: JSONObject) -> Bool {
        !isSystem(prompt) && !isMarker(prompt)
    }

    /// Template for creating a new custom prompt before saving it into `PromptManagerState`.
    public static func newCustomPromptTemplate(
        name: String = "",
        role: String = "system",
        content: String = ""
    ) -> JSONObject {
        [
            "identifier": .string(UUID().uuidString.lowercased()),
            "name": .string(name),
            "role": .string(role.isEmpty ? "system" : role),
            "content": .string(content),
            "system_prompt": .bool(false),
            "marker": .bool(false),
            "injection_position": .number(Double(PromptInjectionPosition.relative.rawValue)),
            "injection_depth": .number(4),
            "injection_order": .number(100),
            "forbid_overrides": .bool(false),
            "injection_trigger": .array([]),
        ]
    }

    public func isMarker(_ identifier: String) -> Bool {
        prompt(withIdentifier: identifier).map(Self.isMarker) ?? false
    }

    public func canDelete(_ identifier: String) -> Bool {
        prompt(withIdentifier: identifier).map(Self.isDeletable) ?? false
    }

    public func enabled(for identifier: String) -> Bool {
        order.first { $0.identifier == identifier }?.enabled ?? false
    }

    public mutating func setEnabled(_ enabled: Bool, for identifier: String) {
        if let index = order.firstIndex(where: { $0.identifier == identifier }) {
            order[index].enabled = enabled
        } else if prompt(withIdentifier: identifier) != nil {
            order.append(PromptOrderEntry(identifier: identifier, enabled: enabled))
        }
    }

    public mutating func toggleEnabled(for identifier: String) {
        if let index = order.firstIndex(where: { $0.identifier == identifier }) {
            order[index].enabled.toggle()
        } else if prompt(withIdentifier: identifier) != nil {
            order.append(PromptOrderEntry(identifier: identifier, enabled: true))
        }
    }

    /// Moves entries in `order`, matching SwiftUI `Array.move(fromOffsets:toOffset:)` without importing SwiftUI.
    public mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        let valid = source.filter { order.indices.contains($0) }
        guard !valid.isEmpty else { return }
        let moving = valid.map { order[$0] }
        let clampedDestination = min(max(destination, 0), order.count)
        let removedBeforeDestination = valid.filter { $0 < clampedDestination }.count
        let validSet = Set(valid)
        var remaining: [PromptOrderEntry] = []
        remaining.reserveCapacity(order.count - valid.count)
        for (index, entry) in order.enumerated() where !validSet.contains(index) {
            remaining.append(entry)
        }
        let insertAt = min(max(clampedDestination - removedBeforeDestination, 0), remaining.count)
        remaining.insert(contentsOf: moving, at: insertAt)
        order = remaining
    }

    /// Reorders `order` to match the given identifier sequence, keeping existing `enabled` flags and trailing unmentioned entries.
    public mutating func reorder(_ identifiers: [String]) {
        var existingByID: [String: PromptOrderEntry] = [:]
        for entry in order where existingByID[entry.identifier] == nil {
            existingByID[entry.identifier] = entry
        }
        var seen = Set<String>()
        var reordered: [PromptOrderEntry] = []
        reordered.reserveCapacity(max(identifiers.count, order.count))
        for identifier in identifiers where !seen.contains(identifier) {
            if let existing = existingByID[identifier] {
                reordered.append(existing)
                seen.insert(identifier)
            } else if prompt(withIdentifier: identifier) != nil {
                reordered.append(PromptOrderEntry(identifier: identifier, enabled: true))
                seen.insert(identifier)
            }
        }
        for entry in order where !seen.contains(entry.identifier) {
            reordered.append(entry)
            seen.insert(entry.identifier)
        }
        order = reordered
    }

    /// Inserts or updates a prompt `JSONObject`. New prompts are appended to both `prompts` and `order`.
    @discardableResult
    public mutating func upsertPrompt(_ prompt: JSONObject, enabled: Bool? = nil) -> JSONObject {
        var updated = prompt
        var identifier = updated["identifier"]?.stringValue ?? ""
        if identifier.isEmpty {
            identifier = UUID().uuidString.lowercased()
            updated["identifier"] = .string(identifier)
        }
        if let index = prompts.firstIndex(where: { $0["identifier"].jsString == identifier }) {
            var merged = prompts[index]
            for (key, value) in updated.entries {
                merged[key] = value
            }
            prompts[index] = merged
            updated = merged
            if let enabled {
                setEnabled(enabled, for: identifier)
            }
        } else {
            prompts.append(updated)
            if let orderIndex = order.firstIndex(where: { $0.identifier == identifier }) {
                if let enabled {
                    order[orderIndex].enabled = enabled
                }
            } else {
                order.append(PromptOrderEntry(identifier: identifier, enabled: enabled ?? true))
            }
        }
        return updated
    }

    /// Creates a custom prompt (`system_prompt: false`, `marker: false`, new UUID) and adds it to both `prompts` and `order`.
    @discardableResult
    public mutating func createCustomPrompt(
        name: String,
        role: String = "system",
        content: String = "",
        injectionPosition: PromptInjectionPosition = .relative,
        injectionDepth: Double = 4,
        injectionOrder: Double = 100,
        forbidOverrides: Bool = false,
        injectionTrigger: [String] = [],
        enabled: Bool = true
    ) -> JSONObject {
        let prompt: JSONObject = [
            "identifier": .string(UUID().uuidString.lowercased()),
            "name": .string(name),
            "role": .string(role.isEmpty ? "system" : role),
            "content": .string(content),
            "system_prompt": .bool(false),
            "marker": .bool(false),
            "injection_position": .number(Double(injectionPosition.rawValue)),
            "injection_depth": .number(injectionDepth),
            "injection_order": .number(injectionOrder),
            "forbid_overrides": .bool(forbidOverrides),
            "injection_trigger": .array(injectionTrigger.map(JSONValue.string)),
        ]
        return upsertPrompt(prompt, enabled: enabled)
    }

    /// Deletes a custom prompt from `prompts` and `order`. Refuses deletion of system or marker prompts.
    @discardableResult
    public mutating func deletePrompt(withIdentifier identifier: String) -> Bool {
        guard let prompt = prompt(withIdentifier: identifier), Self.isDeletable(prompt) else {
            return false
        }
        prompts.removeAll { $0["identifier"].jsString == identifier }
        order.removeAll { $0.identifier == identifier }
        return true
    }

    /// Restores a built-in system prompt to its default definition.
    @discardableResult
    public mutating func resetSystemPrompt(withIdentifier identifier: String) -> Bool {
        guard let defaults = Self.defaultPrompts.first(where: { $0["identifier"].jsString == identifier }),
              let index = prompts.firstIndex(where: { $0["identifier"].jsString == identifier }) else {
            return false
        }
        prompts[index] = defaults
        return true
    }

    /// Serializes `prompts` and `prompt_order` (under `character_id: "100001"`) back into `oai_settings`.
    public func write(to oaiSettings: inout JSONObject) {
        oaiSettings["prompts"] = .array(prompts.map(JSONValue.object))
        let encodedOrder: [JSONValue] = order.map {
            .object([
                "identifier": .string($0.identifier),
                "enabled": .bool($0.enabled),
            ])
        }
        var orders = oaiSettings["prompt_order"]?.arrayValue ?? []
        if let index = orders.firstIndex(where: { $0["character_id"].jsString == Self.globalOrderID }) {
            var entry = orders[index].objectValue ?? JSONObject()
            entry["order"] = .array(encodedOrder)
            orders[index] = .object(entry)
        } else {
            orders.append(.object([
                "character_id": .number(100001),
                "order": .array(encodedOrder),
            ]))
        }
        oaiSettings["prompt_order"] = .array(orders)
    }

    /// Returns a copy of `oaiSettings` with `prompts` and `prompt_order` serialized.
    public func serialized(into oaiSettings: JSONObject) -> JSONObject {
        var copy = oaiSettings
        write(to: &copy)
        return copy
    }
}
