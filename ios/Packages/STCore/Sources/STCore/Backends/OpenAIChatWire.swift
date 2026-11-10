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

        return HTTPRequestSpec(
            url: baseURL.appendingPathComponent("chat").appendingPathComponent("completions"),
            method: "POST",
            headers: headers,
            body: try encoder.encode(body)
        )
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
            body: JSON.stringifyData(.object(plan.body))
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
        let payload = event.data
        if payload == "[DONE]" {
            return .done
        }
        guard let chunk = try? JSONDecoder().decode(StreamChunk.self, from: Data(payload.utf8)) else {
            return nil
        }
        if let message = chunk.error?.message {
            throw ChatBackendError.api(message: message)
        }

        let choices = chunk.choices ?? []
        let first = choices.first
        var delta = ChatStreamDelta()
        delta.finishReason = first?.finish_reason?.value

        switch flavor {
        case .deepSeek:
            delta.content = first?.delta?.content?.value ?? ""
            delta.reasoning = Self.firstNonEmpty(in: choices) { $0.reasoning_content } ?? ""
        case .generic:
            delta.content = first?.delta?.content?.value
                ?? first?.message?.content?.value
                ?? first?.text?.value
                ?? ""
            delta.reasoning = Self.firstNonEmpty(in: choices) { $0.reasoning_content }
                ?? Self.firstNonEmpty(in: choices) { $0.reasoning }
                ?? ""
        }

        return delta.isEmpty ? nil : .delta(delta)
    }

    /// The first non-empty value of a delta field across all choices, like the
    /// `choices.filter(...)[0]` lookups in `getStreamingReply`.
    private static func firstNonEmpty(
        in choices: [StreamChunk.Choice],
        _ field: (StreamChunk.Choice.Delta) -> LenientString?
    ) -> String? {
        for choice in choices {
            if let delta = choice.delta, let text = field(delta)?.value, !text.isEmpty {
                return text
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

/// A string field that tolerates other JSON types. Some backends send arrays or
/// objects where a string is expected; that must not invalidate the whole chunk.
private struct LenientString: Decodable {
    var value: String?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        value = try? container.decode(String.self)
    }
}

private struct StreamChunk: Decodable {
    struct Choice: Decodable {
        struct Delta: Decodable {
            var content: LenientString?
            var reasoning_content: LenientString?
            var reasoning: LenientString?
        }

        struct Message: Decodable {
            var content: LenientString?
        }

        var delta: Delta?
        var message: Message?
        var text: LenientString?
        var finish_reason: LenientString?
    }

    var choices: [Choice]?
    var error: ErrorEnvelope.Payload?
}

private struct ModelList: Decodable {
    struct Model: Decodable {
        var id: String
    }

    var data: [Model]
}
