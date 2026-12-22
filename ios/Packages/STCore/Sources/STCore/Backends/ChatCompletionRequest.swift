import Foundation

/// What the request builder needs besides the assembled messages.
public struct ChatCompletionRequestContext {
    public var settings: ChatCompletionSettings
    /// `getChatCompletionModel`: `deepseek_model` or `custom_model`.
    public var model: String
    /// Generation type (`normal`, `quiet`, `continue`…).
    public var type: String
    public var messages: [JSONObject]
    public var names: PromptNames
    /// `getCustomStoppingStrings()`, macros already substituted.
    public var stopStrings: [String] = []
    /// `substituteParams`, for the custom endpoint's YAML fields.
    public var substitute: (String) -> String = { $0 }

    public init(settings: ChatCompletionSettings, model: String, type: String, messages: [JSONObject], names: PromptNames) {
        self.settings = settings
        self.model = model
        self.type = type
        self.messages = messages
        self.names = names
    }
}

/// The request as it leaves the device: what SillyTavern's server would send upstream.
public struct ChatCompletionRequestPlan: Sendable {
    /// `{base}/chat/completions` is appended by the wire; this is the base.
    public var baseURL: URL?
    public var body: JSONObject
    /// Sent when the server answers HTTP 400 to `body`: the same request without
    /// the field that turns thinking off, which some models do not take.
    public var fallbackBody: JSONObject? = nil
    /// Headers besides `Content-Type` and `Authorization`.
    public var headers: [String: String]
    public var stream: Bool
    /// Several replies at once (`n`), each becoming a swipe.
    public var canMultiSwipe: Bool
}

/// Builds Chat Completion requests the way SillyTavern does for the sources the app
/// supports: `createGenerationParameters` in public/scripts/openai.js, then the
/// `/generate` route in src/endpoints/backends/chat-completions.js.
public enum ChatCompletionRequestBuilder {
    static let reasoningEffortModels: Set<String> = [
        "o1", "o3-mini", "o3-mini-2025-01-31", "o4-mini", "o4-mini-2025-04-16", "o3", "o3-2025-04-16",
        "gpt-5", "gpt-5-2025-08-07", "gpt-5-mini", "gpt-5-mini-2025-08-07", "gpt-5-nano", "gpt-5-nano-2025-08-07",
        "gpt-5.1", "gpt-5.1-2025-11-13", "gpt-5.1-chat-latest", "gpt-5.2", "gpt-5.2-2025-12-11", "gpt-5.2-chat-latest",
        "gpt-5.3-chat-latest", "gpt-5.4", "gpt-5.4-2026-03-05", "gpt-5.4-mini", "gpt-5.4-mini-2026-03-17",
        "gpt-5.4-nano", "gpt-5.4-nano-2026-03-17", "gpt-5.5", "gpt-5.5-2026-04-23", "gpt-5.6", "gpt-5.6-sol",
        "gpt-5.6-terra", "gpt-5.6-luna", "gpt-6-astra",
    ]

    /// The app reaches NanoGPT as a custom endpoint; SillyTavern has a source of its own for it.
    static func servesNanoGPT(_ settings: ChatCompletionSettings) -> Bool {
        settings.source == "custom" && URL(string: jsTrim(settings.customURL)).map(NanoGPT.serves) == true
    }

    /// The client-side request (`generate_data`) and whether it streams.
    public static func generateData(_ context: ChatCompletionRequestContext) -> (data: JSONObject, stream: Bool, canMultiSwipe: Bool) {
        let settings = context.settings
        let source = settings.source
        let isNanoGPT = servesNanoGPT(settings)
        var messages = context.messages

        // DeepSeek's vision model only accepts images in user messages.
        if context.model.lowercased().contains("deepseek-v4-flash-vision-exp") {
            messages = messages.compactMap { message in
                guard ["system", "assistant"].contains(message["role"]?.stringValue ?? ""),
                      let parts = message["content"]?.arrayValue else {
                    return message
                }
                let kept = parts.filter { $0["type"]?.stringValue != "image_url" }
                guard !kept.isEmpty else { return nil }
                var copy = message
                copy["content"] = .array(kept)
                return copy
            }
        }

        let stream = settings.streaming && context.type != "quiet"
        let multiSwipeSources: Set<String> = ["openai", "azure_openai", "custom", "xai", "aimlapi", "moonshot"]
        let canMultiSwipe = settings.n > 1
            && !["quiet", "impersonate", "continue"].contains(context.type)
            && multiSwipeSources.contains(source)
            && !isNanoGPT

        var data = JSONObject()
        data["type"] = .string(context.type)
        data["messages"] = .array(messages.map(JSONValue.object))
        data["model"] = .string(context.model)
        data["temperature"] = .number(settings.temperature)
        data["frequency_penalty"] = .number(settings.frequencyPenalty)
        data["presence_penalty"] = .number(settings.presencePenalty)
        data["top_p"] = .number(settings.topP)
        data["max_tokens"] = settings.value("openai_max_tokens")
        data["stream"] = .bool(stream)
        if !context.stopStrings.isEmpty {
            data["stop"] = .array(context.stopStrings.map(JSONValue.string))
        }
        data["chat_completion_source"] = .string(source)
        if canMultiSwipe {
            data["n"] = settings.value("n")
        }
        data["user_name"] = .string(context.names.userName)
        data["char_name"] = .string(context.names.charName)
        data["group_names"] = .array(context.names.groupNames.map(JSONValue.string))
        data["include_reasoning"] = .bool(settings.showThoughts)
        if let effort = reasoningEffort(settings: settings, model: context.model) {
            data["reasoning_effort"] = .string(effort)
        }
        data["custom_prompt_post_processing"] = .string(settings.promptPostProcessing)
        let verbosity = settings.value("verbosity")
        if verbosity.isTruthy, verbosity.jsString != "auto" {
            data["verbosity"] = verbosity
        }

        if source == "custom" {
            data["custom_url"] = .string(settings.customURL)
            data["custom_include_body"] = .string(context.substitute(settings.value("custom_include_body").jsString))
            data["custom_exclude_body"] = .string(context.substitute(settings.value("custom_exclude_body").jsString))
            // Only to the server they were written for: they can hold credentials.
            let headers = settings.sendsIncludeHeaders ? settings.value("custom_include_headers").jsString : ""
            data["custom_include_headers"] = .string(context.substitute(headers))
        }
        if source == "deepseek" {
            // DeepSeek rejects a top_p of 0.
            if !(data["top_p"]?.isTruthy ?? false) {
                data["top_p"] = .number(Double.ulpOfOne)
            }
        }
        if isNanoGPT {
            data["top_k"] = .number(settings.topK)
            data["min_p"] = .number(settings.minP)
            data["repetition_penalty"] = .number(settings.repetitionPenalty)
            data["top_a"] = .number(settings.topA)
        }
        let seed = settings.seed
        if source == "custom", seed >= 0 {
            data["seed"] = .number(seed)
        }
        return (data, stream, canMultiSwipe)
    }

    /// `getReasoningEffort` for DeepSeek and custom endpoints.
    public static func reasoningEffort(settings: ChatCompletionSettings, model: String) -> String? {
        let effort = settings.reasoningEffort
        switch settings.source {
        case "deepseek":
            switch effort {
            case "auto": return nil
            case "min", "low": return "low"
            case "max": return "max"
            default: return "high"
            }
        case "custom":
            if model.range(of: #"^koboldcpp/(.+)$"#, options: .regularExpression) != nil {
                switch effort {
                case "auto": return nil
                case "min": return "minimal"
                case "max": return "xhigh"
                default: return effort
                }
            }
            switch effort {
            case "auto": return nil
            case "min": return "low"
            case "max": return "high"
            default: return effort.isEmpty ? nil : effort
            }
        default:
            return effort.isEmpty ? nil : effort
        }
    }

    /// The upstream request for DeepSeek (`sendDeepSeekRequest`) or a custom
    /// OpenAI-compatible endpoint (the generic branch of `/generate`).
    public static func build(_ context: ChatCompletionRequestContext) -> ChatCompletionRequestPlan {
        let (data, stream, canMultiSwipe) = generateData(context)
        var messages = (data["messages"]?.arrayValue ?? []).compactMap(\.objectValue)
        if context.settings.examplesAsTurns {
            messages = PromptConverters.examplesAsTurns(messages)
        }
        // `/generate` applies the user's post-processing for every source first.
        if let type = PromptProcessing(rawValue: data["custom_prompt_post_processing"]?.stringValue ?? ""), type != .none {
            messages = PromptConverters.postProcess(messages, type: type, names: context.names)
        }

        switch context.settings.source {
        case "deepseek":
            let processed = PromptConverters.addAssistantPrefix(
                PromptConverters.postProcess(messages, type: .semiTools, names: context.names),
                property: "prefix"
            )
            var body = JSONObject()
            body["messages"] = .array(processed.map(JSONValue.object))
            body["model"] = data["model"]
            body["temperature"] = data["temperature"]
            body["max_tokens"] = data["max_tokens"]
            body["stream"] = data["stream"]
            body["presence_penalty"] = data["presence_penalty"]
            body["frequency_penalty"] = data["frequency_penalty"]
            body["top_p"] = data["top_p"]
            body["stop"] = data["stop"]
            body["seed"] = data["seed"]
            let includeReasoning = data["include_reasoning"].isTruthy
            body["thinking"] = ["type": .string(includeReasoning ? "enabled" : "disabled")]
            if includeReasoning, let effort = data["reasoning_effort"], effort.isTruthy {
                body["reasoning_effort"] = effort
            }
            return ChatCompletionRequestPlan(baseURL: nil, body: body, headers: [:], stream: stream, canMultiSwipe: false)

        default:
            var bodyParams = JSONObject()
            var headers = JSONObject()
            mergeYAML(into: &bodyParams, data["custom_include_body"]?.stringValue)
            mergeYAML(into: &headers, data["custom_include_headers"]?.stringValue)
            let model = data["model"]?.stringValue ?? ""
            if model.lowercased().contains("gemma") {
                messages = PromptConverters.joiningAssistantRuns(messages)
            }
            if let effort = data["reasoning_effort"]?.stringValue, !effort.isEmpty {
                if reasoningEffortModels.contains(model) {
                    bodyParams["reasoning_effort"] = .string(model == "gpt-5.3-chat-latest" ? "medium" : (effort == "min" ? "minimal" : effort))
                }
                if model.range(of: #"^koboldcpp/(.+)$"#, options: .regularExpression) != nil {
                    bodyParams["reasoning_effort"] = .string(effort)
                }
            }
            if let verbosity = data["verbosity"], model.range(of: #"^(?:gpt-5|gpt-6-astra)"#, options: .regularExpression) != nil {
                bodyParams["verbosity"] = verbosity
            }
            if let stop = data["stop"]?.arrayValue, !stop.isEmpty {
                bodyParams["stop"] = .array(stop)
            }

            var body = JSONObject()
            body["messages"] = .array(messages.map(JSONValue.object))
            body["model"] = data["model"]
            body["temperature"] = data["temperature"]
            body["max_tokens"] = data["max_tokens"]
            body["stream"] = data["stream"]
            body["presence_penalty"] = data["presence_penalty"]
            body["frequency_penalty"] = data["frequency_penalty"]
            body["top_p"] = data["top_p"]
            body["top_k"] = data["top_k"]
            body["min_p"] = data["min_p"]
            body["top_a"] = data["top_a"]
            body["repetition_penalty"] = data["repetition_penalty"]
            body["stop"] = data["stop"]
            body["seed"] = data["seed"]
            body["n"] = data["n"]
            let base = URL(string: trimTrailingSlash(context.settings.customURL))
            // OpenCode Go's models think unless told not to. With the reasoning
            // toggle off, say so the way each one reads it; the custom body,
            // applied next, still has the last word.
            if let base, OpenCodeGo.serves(base), !data["include_reasoning"].isTruthy {
                for (key, value) in OpenCodeGo.thinkingOff(model: model).entries {
                    body[key] = value
                }
            }
            let isNanoGPT = servesNanoGPT(context.settings)
            if isNanoGPT, let provider = context.settings.nanoGPTProvider(for: model) {
                for (key, value) in NanoGPT.preferring(provider).entries {
                    body[key] = value
                }
            }
            let turnsThinkingOff = isNanoGPT && !data["include_reasoning"].isTruthy
            if turnsThinkingOff {
                for (key, value) in NanoGPT.thinkingOff.entries {
                    body[key] = value
                }
            }
            for (key, value) in bodyParams.entries {
                body[key] = value
            }
            excludeYAML(from: &body, data["custom_exclude_body"]?.stringValue)
            var fallbackBody: JSONObject?
            if turnsThinkingOff {
                // Only the app's own field: one the user wrote must fail in the open.
                var reduced = body
                for (key, value) in NanoGPT.thinkingOff.entries where body[key] == value && bodyParams[key] == nil {
                    reduced[key] = nil
                    fallbackBody = reduced
                }
            }

            var headerStrings: [String: String] = [:]
            for (key, value) in headers.entries {
                headerStrings[key] = value.isNull ? "" : value.jsString
            }
            return ChatCompletionRequestPlan(baseURL: base, body: body, fallbackBody: fallbackBody, headers: headerStrings, stream: stream, canMultiSwipe: canMultiSwipe)
        }
    }

    /// `mergeObjectWithYaml`.
    static func mergeYAML(into object: inout JSONObject, _ text: String?) {
        guard let text, !text.isEmpty, let parsed = SimpleYAML.parse(text) else { return }
        switch parsed {
        case .array(let items):
            for case .object(let item) in items {
                for (key, value) in item.entries {
                    object[key] = value
                }
            }
        case .object(let map):
            for (key, value) in map.entries {
                object[key] = value
            }
        default:
            break
        }
    }

    /// `excludeKeysByYaml`.
    static func excludeYAML(from object: inout JSONObject, _ text: String?) {
        guard let text, !text.isEmpty, let parsed = SimpleYAML.parse(text) else { return }
        switch parsed {
        case .array(let keys):
            for key in keys {
                object[key.jsString] = nil
            }
        case .object(let map):
            for key in map.keys {
                object[key] = nil
            }
        case .string(let key):
            object[key] = nil
        default:
            break
        }
    }

    private static func trimTrailingSlash(_ text: String) -> String {
        var result = jsTrim(text)
        while result.hasSuffix("/") {
            result.removeLast()
        }
        return result
    }
}
