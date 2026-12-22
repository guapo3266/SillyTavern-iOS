import Foundation

/// The OpenAI-compatible `/chat/completions` wire format.
///
/// Covers DeepSeek, OpenAI-compatible custom endpoints and the OpenCode Go models
/// served in this format. Request shaping follows
/// `src/endpoints/backends/chat-completions.js`; stream decoding follows
/// `getStreamingReply` in `public/scripts/openai.js`.
public struct OpenAIChatWire: Equatable, Sendable {
    public enum Flavor: String, Codable, Sendable, CaseIterable {
        /// Plain OpenAI-compatible endpoint (ST's "Custom" source).
        case generic
        /// DeepSeek: adds the `thinking` switch and reads `reasoning_content`.
        case deepSeek
    }

    /// ST talks to the beta host because prefix completion (assistant prefill) lives there.
    public static let deepSeekBaseURL = URL(string: "https://api.deepseek.com/beta")!

    /// Root of the API, without the trailing `/chat/completions`.
    public var baseURL: URL
    public var flavor: Flavor
    public var extraHeaders: [String: String]
    /// Where the model list lives, for backends that do not serve it at `{baseURL}/models`.
    public var modelListURL: URL?
    /// The NanoGPT provider to try first in the simple requests (summaries).
    /// The ones `ChatCompletionRequestBuilder` builds already carry it.
    public var preferredProvider: String?

    public init(
        baseURL: URL,
        flavor: Flavor = .generic,
        extraHeaders: [String: String] = [:],
        modelListURL: URL? = nil
    ) {
        self.baseURL = baseURL
        self.flavor = flavor
        self.extraHeaders = extraHeaders
        self.modelListURL = modelListURL
    }

    // MARK: Requests

    public func makeRequest(_ request: ChatGenerationRequest, apiKey: String?) throws -> HTTPRequestSpec {
        var body = RequestBody(
            model: request.model,
            messages: request.messages,
            stream: request.stream,
            temperature: request.temperature,
            max_tokens: request.maxTokens
        )
        if flavor == .deepSeek {
            body.thinking = RequestBody.Thinking(type: request.includeReasoning ? "enabled" : "disabled")
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]

        var headers = baseHeaders(apiKey: apiKey)
        headers["Content-Type"] = "application/json"
        if request.stream {
            headers["Accept"] = "text/event-stream"
        }

        var data = try encoder.encode(body)
        if let preferredProvider, case .object(var object) = try JSON.parse(data) {
            for (key, value) in NanoGPT.preferring(preferredProvider).entries { object[key] = value }
            data = JSON.stringifyData(.object(object))
        }
        var fallback: Data?
        // These two think unless told not to, and the tokens are spent either
        // way: a summary with a short limit came back empty.
        if !request.includeReasoning, let off = thinkingOff(model: request.model),
           case .object(var object) = try JSON.parse(data) {
            // NanoGPT's always-thinking models reject the field.
            if NanoGPT.serves(baseURL) { fallback = data }
            for (key, value) in off.entries { object[key] = value }
            data = JSON.stringifyData(.object(object))
        }

        return HTTPRequestSpec(
            url: baseURL.appendingPathComponent("chat").appendingPathComponent("completions"),
            method: "POST",
            headers: headers,
            body: data,
            fallbackBody: fallback
        )
    }

    private func thinkingOff(model: String) -> JSONObject? {
        if NanoGPT.serves(baseURL) { return NanoGPT.thinkingOff }
        if OpenCodeGo.serves(baseURL) { return OpenCodeGo.thinkingOff(model: model) }
        return nil
    }

    /// A request built by `ChatCompletionRequestBuilder`. The body is serialized
    /// like `JSON.stringify`; the plan's headers go after the wire's own.
    public func makeRequest(_ plan: ChatCompletionRequestPlan, apiKey: String?) -> HTTPRequestSpec {
        var headers = baseHeaders(apiKey: apiKey)
        headers["Content-Type"] = "application/json"
        if plan.stream {
            headers["Accept"] = "text/event-stream"
        }
        for (key, value) in plan.headers {
            headers[key] = value
        }
        let base = plan.baseURL ?? baseURL
        return HTTPRequestSpec(
            url: base.appendingPathComponent("chat").appendingPathComponent("completions"),
            method: "POST",
            headers: headers,
            body: JSON.stringifyData(.object(plan.body)),
            fallbackBody: plan.fallbackBody.map { JSON.stringifyData(.object($0)) }
        )
    }

    /// The model list request: `GET {baseURL}/models` unless `modelListURL` says otherwise.
    public func makeModelListRequest(apiKey: String?) -> HTTPRequestSpec {
        HTTPRequestSpec(
            url: modelListURL ?? baseURL.appendingPathComponent("models"),
            method: "GET",
            headers: baseHeaders(apiKey: apiKey)
        )
    }

    private func baseHeaders(apiKey: String?) -> [String: String] {
        var headers = extraHeaders
        if let apiKey, !apiKey.isEmpty {
            headers["Authorization"] = "Bearer \(apiKey)"
        }
        return headers
    }

    // MARK: Responses

    /// Decodes one stream event. Returns `nil` for events that carry nothing usable.
    /// - Throws: `ChatBackendError.api` when the event is an error report.
    public func decode(_ event: ServerSentEvent) throws -> ChatStreamSignal? {
        let payload = event.data.trimmingCharacters(in: .whitespacesAndNewlines)
        if payload == "[DONE]" {
            return .done
        }
        guard let root = JSON.tryParse(payload), case .object(let object) = root else {
            return nil
        }
        if let message = Self.extractErrorMessage(from: root) {
            throw ChatBackendError.api(message: message)
        }
        let delta = decodeDelta(from: object)
        return delta.isEmpty ? nil : .delta(delta)
    }

    /// Decodes a non-streamed JSON completion response (also used when a server
    /// answers a streaming request with `application/json` or a raw JSON body).
    public func decodeCompletion(_ data: Data) throws -> ChatStreamDelta {
        let root: JSONValue
        do {
            root = try JSON.parse(data)
        } catch {
            throw ChatBackendError.invalidResponse
        }
        if let message = Self.extractErrorMessage(from: root) {
            throw ChatBackendError.api(message: message)
        }
        guard case .object(let object) = root else {
            throw ChatBackendError.invalidResponse
        }
        return decodeDelta(from: object)
    }

    /// Pulls a human-readable error message from `{"error": ...}` envelopes
    /// (object with `message`/`error` or bare string).
    public static func extractErrorMessage(from root: JSONValue) -> String? {
        guard let error = root["error"], error.isTruthy else { return nil }
        if let message = error["message"]?.stringValue, !message.isEmpty {
            return message
        }
        if let nested = error["error"]?.stringValue, !nested.isEmpty {
            return nested
        }
        if let bare = error.stringValue, !bare.isEmpty {
            return bare
        }
        let fallback = JSON.stringify(error)
        return fallback.isEmpty ? "Unknown error" : fallback
    }

    /// Extracts text from either a JSON string or an array of OpenAI content
    /// parts (`[{"type": "text", "text": "..."}]`).
    public static func extractText(from value: JSONValue?) -> String? {
        guard let value, !value.isNull else { return nil }
        if let text = value.stringValue {
            return text
        }
        if let parts = value.arrayValue {
            var joined = ""
            for part in parts {
                if let text = part["text"]?.stringValue {
                    joined += text
                } else if let text = part["content"]?.stringValue {
                    joined += text
                } else if let text = part.stringValue {
                    joined += text
                }
            }
            return joined.isEmpty ? nil : joined
        }
        return nil
    }

    private func decodeDelta(from object: JSONObject) -> ChatStreamDelta {
        let choices = object["choices"]?.arrayValue ?? []
        let first = choices.first
        var delta = ChatStreamDelta()
        delta.finishReason = first?["finish_reason"]?.stringValue

        switch flavor {
        case .deepSeek:
            delta.content = Self.extractText(from: first?["delta"]?["content"])
                ?? Self.extractText(from: first?["message"]?["content"])
                ?? ""
            delta.reasoning = Self.firstNonEmptyReasoning(in: choices, keys: ["reasoning_content"]) ?? ""
        case .generic:
            delta.content = Self.extractText(from: first?["delta"]?["content"])
                ?? Self.extractText(from: first?["message"]?["content"])
                ?? Self.extractText(from: first?["text"])
                ?? ""
            delta.reasoning = Self.firstNonEmptyReasoning(
                in: choices,
                keys: ["reasoning_content", "reasoning", "reasoning_text", "thinking"]
            ) ?? ""
        }

        return delta
    }

    /// The first non-empty reasoning field across all choices, like the
    /// `choices.filter(...)[0]` lookups in `getStreamingReply`.
    private static func firstNonEmptyReasoning(in choices: [JSONValue], keys: [String]) -> String? {
        for key in keys {
            for choice in choices {
                if let text = extractText(from: choice["delta"]?[key]), !text.isEmpty {
                    return text
                }
                if let text = extractText(from: choice["message"]?[key]), !text.isEmpty {
                    return text
                }
            }
        }
        return nil
    }

    /// Decodes the body of a model list response into model ids, in server order.
    public func decodeModelList(_ data: Data) throws -> [String] {
        guard let list = try? JSONDecoder().decode(ModelList.self, from: data) else {
            if let message = (try? JSONDecoder().decode(ErrorEnvelope.self, from: data))?.error?.message {
                throw ChatBackendError.api(message: message)
            }
            throw ChatBackendError.invalidResponse
        }
        return list.data.map(\.id)
    }
}

// MARK: - Wire shapes

private struct RequestBody: Encodable {
    struct Thinking: Encodable {
        var type: String
    }

    var model: String
    var messages: [ChatTurn]
    var stream: Bool
    var temperature: Double?
    var max_tokens: Int?
    var thinking: Thinking?
}

private struct ModelList: Decodable {
    struct Model: Decodable {
        var id: String
    }

    var data: [Model]
}
