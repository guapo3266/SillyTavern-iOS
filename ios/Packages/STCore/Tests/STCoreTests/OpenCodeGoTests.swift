import Foundation
import Testing
import STCore

@Suite("OpenCode Go")
struct OpenCodeGoTests {
    private let request = ChatGenerationRequest(
        messages: [ChatTurn(role: .user, content: "Hola")],
        model: "kimi-k3"
    )

    @Test func chatRequestUsesTheDocumentedEndpointAndSessionHeader() throws {
        let wire = OpenCodeGo.adapting(OpenAIChatWire(baseURL: OpenCodeGo.chatBaseURL), sessionID: "chat-42")
        let spec = try wire.makeRequest(request, apiKey: "key")

        #expect(spec.url.absoluteString == "https://opencode.ai/inference/go/openai/v1/chat/completions")
        #expect(spec.headers["x-opencode-session"] == "chat-42")
        #expect(spec.headers["Authorization"] == "Bearer key")
    }

    @Test func modelListUsesTheDocumentedEndpoint() {
        let wire = OpenCodeGo.adapting(OpenAIChatWire(baseURL: OpenCodeGo.chatBaseURL), sessionID: "chat-42")
        let spec = wire.makeModelListRequest(apiKey: "key")

        #expect(spec.url.absoluteString == "https://opencode.ai/inference/go/v1/models")
        #expect(spec.headers["x-opencode-session"] == "chat-42")
    }

    @Test func sessionHeaderIsStableAcrossRequestsOfOneConversation() throws {
        let wire = OpenCodeGo.adapting(OpenAIChatWire(baseURL: OpenCodeGo.chatBaseURL), sessionID: "chat-42")
        let first = try wire.makeRequest(request, apiKey: "key")
        let second = try wire.makeRequest(request, apiKey: "key")
        #expect(first.headers["x-opencode-session"] == second.headers["x-opencode-session"])
    }

    @Test func otherBackendsAreLeftAlone() {
        let deepSeek = OpenAIChatWire(baseURL: OpenAIChatWire.deepSeekBaseURL, flavor: .deepSeek)
        #expect(OpenCodeGo.adapting(deepSeek, sessionID: "chat-42") == deepSeek)
        #expect(!OpenCodeGo.serves(OpenAIChatWire.deepSeekBaseURL))
        #expect(!OpenCodeGo.serves(URL(string: "https://notopencode.ai/v1")!))
    }

    @Test func customEndpointOnOpenCodeStillGetsTheSessionHeader() {
        // The same host typed in by hand as a generic OpenAI-compatible endpoint.
        let typed = OpenAIChatWire(baseURL: URL(string: "https://OpenCode.ai/inference/go/openai/v1")!)
        let wire = OpenCodeGo.adapting(typed, sessionID: "chat-7")
        #expect(wire.extraHeaders["x-opencode-session"] == "chat-7")
        #expect(wire.modelListURL == OpenCodeGo.modelListURL)
    }

    @Test func anExplicitModelListURLIsKept() {
        let custom = URL(string: "https://opencode.ai/somewhere/models")!
        let wire = OpenCodeGo.adapting(
            OpenAIChatWire(baseURL: OpenCodeGo.chatBaseURL, modelListURL: custom),
            sessionID: "chat-1"
        )
        #expect(wire.modelListURL == custom)
    }

    @Test func emptySessionSendsNoHeader() {
        let wire = OpenCodeGo.adapting(OpenAIChatWire(baseURL: OpenCodeGo.chatBaseURL), sessionID: "")
        #expect(wire.extraHeaders["x-opencode-session"] == nil)
    }
}
