import Foundation

/// How names are sent in Chat Completion (`character_names_behavior`).
public enum CharacterNamesBehavior: Int, Sendable {
    case none = -1
    /// Prefix names only in groups and for forced avatars.
    case `default` = 0
    /// Send names in the `name` field.
    case completion = 1
    /// Prefix every message with the speaker's name.
    case content = 2
}

/// Chat Completion settings (`oai_settings`), as a view over the JSON stored in
/// settings.json and in presets.
///
/// SillyTavern loads each key as `settings[key] ?? default_settings[key]`; the
/// accessors here do the same, so unknown keys survive untouched in `raw`.
public struct ChatCompletionSettings: Sendable {
    public var raw: JSONObject

    public init(_ raw: JSONObject = JSONObject()) {
        self.raw = raw
    }

    /// `settings.json` keeps these under `oai_settings`.
    public init(settings: JSONObject) {
        self.raw = settings["oai_settings"]?.objectValue ?? JSONObject()
    }

    public func value(_ key: String) -> JSONValue {
        raw[key].coalesce(Self.defaults[key] ?? .null)
    }

    private func string(_ key: String) -> String {
        let value = value(key)
        return value.isNull ? "" : value.jsString
    }

    private func number(_ key: String) -> Double {
        value(key).jsNumber
    }

    private func flag(_ key: String) -> Bool {
        value(key).isTruthy
    }

    public var source: String { string("chat_completion_source") }
    // Imported presets can hold any number (`1e30`), where `Int(_:)` stops the app.
    public var maxContext: Int { number("openai_max_context").finiteOr(4095).boundedInt ?? 4095 }
    public var maxTokens: Int { number("openai_max_tokens").finiteOr(300).boundedInt ?? 300 }
    public var namesBehavior: CharacterNamesBehavior {
        CharacterNamesBehavior(rawValue: number("names_behavior").finiteOr(0).boundedInt ?? 0) ?? .default
    }
    public var sendIfEmpty: String { string("send_if_empty") }
    public var impersonationPrompt: String { string("impersonation_prompt") }
    public var newChatPrompt: String { string("new_chat_prompt") }
    public var newGroupChatPrompt: String { string("new_group_chat_prompt") }
    public var newExampleChatPrompt: String { string("new_example_chat_prompt") }
    public var continueNudgePrompt: String { string("continue_nudge_prompt") }
    public var worldInfoFormat: String { string("wi_format") }
    public var scenarioFormat: String { string("scenario_format") }
    public var personalityFormat: String { string("personality_format") }
    public var groupNudgePrompt: String { string("group_nudge_prompt") }
    public var assistantPrefill: String { string("assistant_prefill") }
    public var assistantImpersonation: String { string("assistant_impersonation") }
    public var squashSystemMessages: Bool { flag("squash_system_messages") }
    public var continuePrefill: Bool { flag("continue_prefill") }
    public var continuePostfix: String {
        let value = string("continue_postfix")
        return ["", " ", "\n", "\n\n"].contains(value) ? value : " "
    }
    public var mediaInlining: Bool { flag("media_inlining") }
    public var inlineImageQuality: String {
        let value = value("inline_image_quality")
        return value.isTruthy ? value.jsString : "auto"
    }
    /// `custom_prompt_post_processing`.
    public var promptPostProcessing: String { string("custom_prompt_post_processing") }
    /// `examples_as_turns`, not in SillyTavern: dialogue examples go as real
    /// user and assistant turns (`PromptConverters.examplesAsTurns`).
    public var examplesAsTurns: Bool { flag("examples_as_turns") }
    public var streaming: Bool { flag("stream_openai") }
    public var temperature: Double { number("temp_openai") }
    public var frequencyPenalty: Double { number("freq_pen_openai") }
    public var presencePenalty: Double { number("pres_pen_openai") }
    public var topP: Double { number("top_p_openai") }
    public var topK: Double { number("top_k_openai") }
    public var minP: Double { number("min_p_openai") }
    public var topA: Double { number("top_a_openai") }
    public var repetitionPenalty: Double { number("repetition_penalty_openai") }
    public var seed: Double { number("seed") }
    public var n: Double { number("n") }
    public var showThoughts: Bool { flag("show_thoughts") }
    public var reasoningEffort: String { string("reasoning_effort") }
    public var deepSeekModel: String { string("deepseek_model") }
    public var customModel: String { string("custom_model") }
    public var customURL: String { string("custom_url") }

    /// The server `custom_include_headers` were written for (a key of the
    /// port; SillyTavern ignores it). Headers can carry credentials, such as
    /// an `Authorization` that replaces the key, so they go to that server only.
    public static let includeHeadersServerKey = "custom_include_headers_server"

    /// Whether `custom_include_headers` were written for the server `custom_url` points at.
    public var sendsIncludeHeaders: Bool {
        guard let origin = Self.serverOrigin(of: customURL) else { return false }
        return value(Self.includeHeadersServerKey).stringValue == origin
    }

    /// `scheme://host[:port]` of an http(s) URL, lowercased; nil for anything else.
    public static func serverOrigin(of urlString: String) -> String? {
        guard let url = URL(string: jsTrim(urlString)),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        let port = url.port.map { ":\($0)" } ?? ""
        return "\(scheme)://\(host)\(port)"
    }

    /// Ties the headers in `oaiSettings` to `urlString`'s server, `custom_url`'s
    /// by default. Without headers or a valid server, they are tied to none.
    public static func bindIncludeHeaders(in oaiSettings: inout JSONObject, to urlString: String? = nil) {
        let headers = oaiSettings["custom_include_headers"]?.stringValue ?? ""
        let url = urlString ?? oaiSettings["custom_url"]?.stringValue ?? ""
        if !jsTrim(headers).isEmpty, let origin = serverOrigin(of: url) {
            oaiSettings[includeHeadersServerKey] = .string(origin)
        } else {
            oaiSettings.removeValue(forKey: includeHeadersServerKey)
        }
    }
    public var biasPresetSelected: String { string("bias_preset_selected") }

    /// The subset of `default_settings` in openai.js that the app reads.
    public static let defaults: JSONObject = [
        "preset_settings_openai": "Default",
        "temp_openai": 1.0,
        "freq_pen_openai": 0,
        "pres_pen_openai": 0,
        "top_p_openai": 1.0,
        "top_k_openai": 0,
        "min_p_openai": 0,
        "top_a_openai": 0,
        "repetition_penalty_openai": 1,
        "stream_openai": false,
        "openai_max_context": 4095,
        "openai_max_tokens": 300,
        "prompts": .array(PromptManagerState.defaultPrompts.map(JSONValue.object)),
        "prompt_order": [],
        "send_if_empty": "",
        "impersonation_prompt": "[Write your next reply from the point of view of {{user}}, using the chat history so far as a guideline for the writing style of {{user}}. Don't write as {{char}} or system. Don't describe actions of {{char}}.]",
        "new_chat_prompt": "[Start a new Chat]",
        "new_group_chat_prompt": "[Start a new group chat. Group members: {{group}}]",
        "new_example_chat_prompt": "[Example Chat]",
        "continue_nudge_prompt": "[Continue your last message without repeating its original content.]",
        "bias_preset_selected": "Default (none)",
        "wi_format": "{0}",
        "group_nudge_prompt": "[Write the next reply only as {{char}}.]",
        "scenario_format": "{{scenario}}",
        "personality_format": "{{personality}}",
        "deepseek_model": "deepseek-v4-flash",
        "custom_model": "",
        "custom_url": "",
        "custom_include_body": "",
        "custom_exclude_body": "",
        "custom_include_headers": "",
        "chat_completion_source": "openai",
        "assistant_prefill": "",
        "assistant_impersonation": "",
        "use_sysprompt": false,
        "squash_system_messages": false,
        "media_inlining": true,
        "inline_image_quality": "auto",
        "continue_prefill": false,
        "function_calling": false,
        "names_behavior": 0,
        "continue_postfix": " ",
        "custom_prompt_post_processing": "",
        "show_thoughts": true,
        "reasoning_effort": "auto",
        "verbosity": "auto",
        "seed": -1,
        "n": 1,
        "bind_preset_to_connection": true,
    ]
}

extension Double {
    func finiteOr(_ fallback: Double) -> Double {
        isFinite ? self : fallback
    }
}
