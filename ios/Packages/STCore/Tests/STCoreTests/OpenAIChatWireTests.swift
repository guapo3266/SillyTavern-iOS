import Foundation
import Testing
import STCore

/// What the wire is expected to put on the network, decoded back for assertions.
private struct SentBody: Decodable, Equatable {
    struct Thinking: Decodable, Equatable {
        var type: String
    }

    var model: String
    var messages: [ChatTurn]
    var stream: Bool
    var temperature: Double?
    var max_tokens: Int?
    var thinking: Thinking?
}

@Suite("OpenAI-compatible chat wire")
struct OpenAIChatWireTests {
    private let deepSeek = OpenAIChatWire(baseURL: OpenAIChatWire.deepSeekBaseURL, flavor: .deepSeek)
    private let generic = OpenAIChatWire(baseURL: URL(string: "https://example.test/v1")!)

    private func request(includeReasoning: Bool = false, stream: Bool = true) -> ChatGenerationRequest {
        ChatGenerationRequest(
            messages: [
                ChatTurn(role: .system, content: "Be brief."),
                ChatTurn(role: .user, content: "Hola"),
            ],
            model: "test-model",
            temperature: 0.7,
            maxTokens: 300,
            stream: stream,
            includeReasoning: includeReasoning
        )
    }

    private func sentBody(_ spec: HTTPRequestSpec) throws -> SentBody {
        let data = try #require(spec.body)
        return try JSONDecoder().decode(SentBody.self, from: data)
    }

    private func signal(_ wire: OpenAIChatWire, _ json: String) throws -> ChatStreamSignal? {
        try wire.decode(ServerSentEvent(data: json))
    }

    // MARK: Requests

    @Test func deepSeekRequestTargetsBetaChatCompletions() throws {
        let spec = try deepSeek.makeRequest(request(), apiKey: "sk-test")
        #expect(spec.url.absoluteString == "https://api.deepseek.com/beta/chat/completions")
        #expect(spec.method == "POST")
        #expect(spec.headers["Authorization"] == "Bearer sk-test")
        #expect(spec.headers["Content-Type"] == "application/json")
        #expect(spec.headers["Accept"] == "text/event-stream")
    }

    @Test func requestBodyCarriesModelMessagesAndSamplers() throws {
        let body = try sentBody(try generic.makeRequest(request(), apiKey: nil))
        #expect(body.model == "test-model")
        #expect(body.stream == true)
        #expect(body.temperature == 0.7)
        #expect(body.max_tokens == 300)
        #expect(body.messages == [
            ChatTurn(role: .system, content: "Be brief."),
            ChatTurn(role: .user, content: "Hola"),
        ])
    }

    @Test func unsetSamplersAreOmitted() throws {
        let minimal = ChatGenerationRequest(messages: [ChatTurn(role: .user, content: "Hi")], model: "m")
        let spec = try generic.makeRequest(minimal, apiKey: nil)
        let text = String(decoding: try #require(spec.body), as: UTF8.self)
        #expect(!text.contains("temperature"))
        #expect(!text.contains("max_tokens"))
    }

    @Test func deepSeekSendsThinkingSwitch() throws {
        let enabled = try sentBody(try deepSeek.makeRequest(request(includeReasoning: true), apiKey: "k"))
        #expect(enabled.thinking == SentBody.Thinking(type: "enabled"))

        let disabled = try sentBody(try deepSeek.makeRequest(request(includeReasoning: false), apiKey: "k"))
        #expect(disabled.thinking == SentBody.Thinking(type: "disabled"))
    }

    @Test func genericRequestHasNoThinkingSwitch() throws {
        let spec = try generic.makeRequest(request(includeReasoning: true), apiKey: nil)
        let text = String(decoding: try #require(spec.body), as: UTF8.self)
        #expect(!text.contains("thinking"))
    }

    @Test func missingKeySendsNoAuthorizationHeader() throws {
        #expect(try generic.makeRequest(request(), apiKey: nil).headers["Authorization"] == nil)
        #expect(try generic.makeRequest(request(), apiKey: "").headers["Authorization"] == nil)
    }

    @Test func nonStreamingRequestDoesNotAskForEventStream() throws {
        let spec = try generic.makeRequest(request(stream: false), apiKey: nil)
        #expect(spec.headers["Accept"] == nil)
        #expect(try sentBody(spec).stream == false)
    }

    @Test func extraHeadersAreSent() throws {
        let wire = OpenAIChatWire(
            baseURL: URL(string: "https://example.test/v1")!,
            extraHeaders: ["x-opencode-session": "chat-1"]
        )
        #expect(try wire.makeRequest(request(), apiKey: "k").headers["x-opencode-session"] == "chat-1")
        #expect(wire.makeModelListRequest(apiKey: "k").headers["x-opencode-session"] == "chat-1")
    }

    @Test func modelListRequest() {
        let spec = generic.makeModelListRequest(apiKey: "k")
        #expect(spec.url.absoluteString == "https://example.test/v1/models")
        #expect(spec.method == "GET")
        #expect(spec.headers["Authorization"] == "Bearer k")
        #expect(spec.body == nil)
    }

    // MARK: Stream decoding

    @Test func doneMarkerEndsTheStream() throws {
        #expect(try signal(generic, "[DONE]") == .done)
    }

    @Test func contentDelta() throws {
        let json = #"{"choices":[{"index":0,"delta":{"content":"Hola"},"finish_reason":null}]}"#
        #expect(try signal(generic, json) == .delta(ChatStreamDelta(content: "Hola")))
    }

    @Test func deepSeekReasoningDelta() throws {
        let json = #"{"choices":[{"delta":{"content":null,"reasoning_content":"Pienso"}}]}"#
        #expect(try signal(deepSeek, json) == .delta(ChatStreamDelta(reasoning: "Pienso")))
    }

    @Test func genericReasoningFallsBackToReasoningField() throws {
        let json = #"{"choices":[{"delta":{"reasoning":"Hmm"}}]}"#
        #expect(try signal(generic, json) == .delta(ChatStreamDelta(reasoning: "Hmm")))
    }

    @Test func genericContentFallsBackToMessageAndText() throws {
        let message = #"{"choices":[{"message":{"content":"full"}}]}"#
        #expect(try signal(generic, message) == .delta(ChatStreamDelta(content: "full")))

        let text = #"{"choices":[{"text":"legacy"}]}"#
        #expect(try signal(generic, text) == .delta(ChatStreamDelta(content: "legacy")))
    }

    @Test func finishReasonIsReported() throws {
        let json = #"{"choices":[{"delta":{"content":""},"finish_reason":"stop"}]}"#
        #expect(try signal(generic, json) == .delta(ChatStreamDelta(finishReason: "stop")))
    }

    @Test func emptyAndUnparseableChunksAreSkipped() throws {
        #expect(try signal(generic, #"{"choices":[{"delta":{"role":"assistant","content":""}}]}"#) == nil)
        #expect(try signal(generic, #"{"choices":[]}"#) == nil)
        #expect(try signal(generic, "not json") == nil)
    }

    @Test func nonStringContentDoesNotBreakTheChunk() throws {
        let json = #"{"choices":[{"delta":{"content":[{"type":"text"}],"reasoning_content":"ok"}}]}"#
        #expect(try signal(generic, json) == .delta(ChatStreamDelta(reasoning: "ok")))
    }

    @Test func arrayContentPartsAndCompletionJSONDecode() throws {
        let partChunk = #"{"choices":[{"delta":{"content":[{"type":"text","text":"Hola "},{"type":"text","text":"mundo"}]}}]}"#
        #expect(try signal(generic, partChunk) == .delta(ChatStreamDelta(content: "Hola mundo")))

        let nonStream = Data(#"{"choices":[{"message":{"content":"Listo","reasoning_text":"Plan"},"finish_reason":"stop"}]}"#.utf8)
        #expect(try generic.decodeCompletion(nonStream) == ChatStreamDelta(content: "Listo", reasoning: "Plan", finishReason: "stop"))
    }

    @Test func errorChunkThrows() {
        let object = #"{"error":{"message":"Insufficient Balance","type":"unknown_error"}}"#
        #expect(throws: ChatBackendError.api(message: "Insufficient Balance")) {
            _ = try signal(generic, object)
        }

        let bare = #"{"error":"rate limited"}"#
        #expect(throws: ChatBackendError.api(message: "rate limited")) {
            _ = try signal(generic, bare)
        }
    }

    // MARK: Model list

    @Test func modelListDecoding() throws {
        let data = Data(#"{"object":"list","data":[{"id":"deepseek-chat"},{"id":"deepseek-reasoner"}]}"#.utf8)
        #expect(try generic.decodeModelList(data) == ["deepseek-chat", "deepseek-reasoner"])
    }

    @Test func modelListErrorsSurfaceTheServerMessage() {
        let data = Data(#"{"error":{"message":"Authentication Fails"}}"#.utf8)
        #expect(throws: ChatBackendError.api(message: "Authentication Fails")) {
            _ = try generic.decodeModelList(data)
        }
        #expect(throws: ChatBackendError.invalidResponse) {
            _ = try generic.decodeModelList(Data("<html>".utf8))
        }
    }

    // MARK: Errors

    @Test func httpErrorDescriptionPrefersTheServerMessage() {
        let error = ChatBackendError.http(status: 401, body: #"{"error":{"message":"Authentication Fails"}}"#)
        #expect(error.errorDescription == "HTTP 401: Authentication Fails")
        #expect(ChatBackendError.http(status: 502, body: "").errorDescription == "HTTP 502")
        #expect(ChatBackendError.http(status: 500, body: "boom").errorDescription == "HTTP 500: boom")
    }
}
