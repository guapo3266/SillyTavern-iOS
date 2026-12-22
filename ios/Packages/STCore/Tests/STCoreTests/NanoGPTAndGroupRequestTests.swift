import Foundation
import Testing
@testable import STCore

@Suite("NanoGPT and group requests")
struct NanoGPTAndGroupRequestTests {
    private func plan(_ extra: JSONObject = JSONObject(), model: String = "Gemma-4-31B-MeroMero-v2", url: String = NanoGPT.chatBaseURL.absoluteString, messages: [JSONObject] = [["role": "user", "content": "Hola"]]) -> ChatCompletionRequestPlan {
        var raw: JSONObject = ["chat_completion_source": "custom", "custom_url": .string(url), "custom_model": .string(model), "show_thoughts": false]
        for (key, value) in extra.entries {
            raw[key] = value
        }
        return ChatCompletionRequestBuilder.build(ChatCompletionRequestContext(
            settings: ChatCompletionSettings(raw),
            model: model,
            type: "normal",
            messages: messages,
            names: PromptNames(charName: "Esdeath", userName: "User")
        ))
    }

    // MARK: Samplers

    @Test func nanoGPTGetsTheSamplersItsSourceSendsInSillyTavern() {
        let neutral = plan().body
        #expect(neutral["top_k"] == 0)
        #expect(neutral["min_p"] == 0)
        #expect(neutral["top_a"] == 0)
        #expect(neutral["repetition_penalty"] == 1)

        let tuned = plan(["top_k_openai": 40, "min_p_openai": 0.05, "top_a_openai": 0.1, "repetition_penalty_openai": 1.1]).body
        #expect(tuned["top_k"] == 40)
        #expect(tuned["min_p"] == 0.05)
        #expect(tuned["top_a"] == 0.1)
        #expect(tuned["repetition_penalty"] == 1.1)
    }

    @Test func otherCustomEndpointsDoNotGetThem() {
        let body = plan(["top_k_openai": 40], url: "https://example.test/v1").body
        for key in ["top_k", "min_p", "top_a", "repetition_penalty", "reasoning"] {
            #expect(body[key] == nil, "\(key)")
        }
    }

    @Test func nanoGPTIsNotAMultiSwipeSource() {
        #expect(plan(["n": 3]).body["n"] == nil)
        #expect(plan(["n": 3], url: "https://example.test/v1").body["n"] == 3)
    }

    // MARK: Thinking

    @Test func reasoningOffTurnsThinkingOffWithAFallback() throws {
        let off = plan()
        #expect(off.body["reasoning"] == ["effort": "none"])
        let fallback = try #require(off.fallbackBody)
        #expect(fallback["reasoning"] == nil)
        #expect(fallback["messages"] == off.body["messages"])
        #expect(fallback["top_k"] == 0)

        let spec = OpenAIChatWire(baseURL: NanoGPT.chatBaseURL).makeRequest(off, apiKey: "fixture")
        let sent = try #require(spec.fallbackBody)
        #expect(try JSON.parse(sent)["reasoning"] == nil)
    }

    /// Summaries go out through this simpler request.
    @Test func simpleRequestsTurnThinkingOffToo() throws {
        func sent(_ base: URL, model: String = "m", reasoning: Bool = false) throws -> HTTPRequestSpec {
            try OpenAIChatWire(baseURL: base).makeRequest(
                ChatGenerationRequest(messages: [ChatTurn(role: .user, content: "Hola")], model: model, maxTokens: 200, stream: false, includeReasoning: reasoning),
                apiKey: "fixture"
            )
        }
        let nano = try sent(NanoGPT.chatBaseURL)
        let body = try JSON.parse(try #require(nano.body))
        #expect(body["reasoning"] == ["effort": "none"])
        #expect(body["max_tokens"] == 200)
        #expect(body["messages"]?.arrayValue?.count == 1)
        #expect(try JSON.parse(try #require(nano.fallbackBody))["reasoning"] == nil)

        let go = try sent(OpenCodeGo.chatBaseURL, model: "hy4-flash-free")
        let goBody = try JSON.parse(try #require(go.body))
        #expect(goBody["thinking"] == ["type": "disabled"])
        #expect(goBody["reasoning_effort"] == "none")
        #expect(go.fallbackBody == nil)

        let on = try sent(NanoGPT.chatBaseURL, reasoning: true)
        #expect(try JSON.parse(try #require(on.body))["reasoning"] == nil)
        #expect(on.fallbackBody == nil)
        let other = try sent(URL(string: "https://example.test/v1")!)
        #expect(try JSON.parse(try #require(other.body))["reasoning"] == nil)
    }

    @Test func reasoningOnOrWrittenByTheUserIsLeftAlone() {
        let on = plan(["show_thoughts": true])
        #expect(on.body["reasoning"] == nil)
        #expect(on.fallbackBody == nil)

        let own = plan(["custom_include_body": "reasoning:\n  effort: low"])
        #expect(own.body["reasoning"]?["effort"] == "low")
        #expect(own.fallbackBody == nil)

        let excluded = plan(["custom_exclude_body": "- reasoning"])
        #expect(excluded.body["reasoning"] == nil)
        #expect(excluded.fallbackBody == nil)
    }

    // MARK: Groups

    private static let groupChat: [JSONObject] = [
        ["role": "system", "content": "Main"],
        ["role": "user", "content": "Hola a las dos"],
        ["role": "assistant", "content": "Albedo: Llegas tarde."],
        ["role": "assistant", "content": "Esdeath: Déjalo."],
        ["role": "system", "content": "[Write the next reply only as Albedo.]"],
        ["role": "assistant", "content": "Albedo: Bien."],
    ]

    @Test func gemmaGetsOneTurnPerRunOfAssistantMessages() {
        let joined = (plan(messages: Self.groupChat).body["messages"]?.arrayValue ?? []).compactMap { $0["content"]?.stringValue }
        #expect(joined == [
            "Main",
            "Hola a las dos",
            "Albedo: Llegas tarde.\n\nEsdeath: Déjalo.",
            "[Write the next reply only as Albedo.]",
            "Albedo: Bien.",
        ])
        let untouched = plan(model: "hy4", messages: Self.groupChat).body["messages"]?.arrayValue
        #expect(untouched?.count == Self.groupChat.count)
    }

    @Test func joinedAssistantTurnsKeepTheirImages() {
        let image: JSONValue = ["type": "image_url", "image_url": ["url": "data:image/png;base64,AA"]]
        let joined = PromptConverters.joiningAssistantRuns([
            ["role": "assistant", "content": "Mira", "name": "Albedo"],
            ["role": "assistant", "content": .array([image]), "name": "Esdeath"],
            ["role": "assistant", "content": ""],
        ])
        #expect(joined.count == 1)
        #expect(joined.first?["content"] == .array([["type": "text", "text": "Mira"], image]))
        #expect(joined.first?["name"] == nil)
    }

    /// `getGroupNames()` reaches the converters, so an example that already
    /// names its speaker is not labeled again with the current character.
    @Test func groupMemberNamesReachThePostProcessing() {
        let card: JSONObject = [
            "name": "Esdeath",
            "data": ["name": "Esdeath", "mes_example": "<START>\n{{user}}: Hola\nAlbedo: Bienvenido."],
            "mes_example": "<START>\n{{user}}: Hola\nAlbedo: Bienvenido.",
        ]
        let character = TavernCharacter(avatar: "Esdeath.png", card: card, rawJSON: "")
        let oai = ChatCompletionSettings(["chat_completion_source": "deepseek", "openai_max_context": 32000, "openai_max_tokens": 400])
        let macros = MacroContext(state: MacroState(), userName: "Alex", characterName: "Esdeath", cardSource: CharacterCardSource(character: character))
        var input = GenerationInput(
            character: character,
            chat: [ChatMessage(name: "Alex", isUser: true, text: "Hola a las dos")],
            chatMetadata: JSONObject(),
            userName: "Alex",
            settings: JSONObject(),
            chatCompletion: oai,
            promptManager: PromptManagerState(settings: oai.raw)
        )
        input.isGroup = true
        input.groupMemberNames = ["Albedo", "Esdeath"]
        let services = GenerationServices(
            macros: macros,
            counter: ChatMessageTokenCounter(tokenizer: nil, tiktokenRules: false),
            regex: RegexScriptRunner(scripts: []) { text, _, _ in text },
            loadWorld: { _ in nil }
        )
        let body = GenerationPlanner.prepare(input, services: services).request.body
        let text = JSON.stringify(body["messages"] ?? .null)
        #expect(text.contains("Albedo: Bienvenido."))
        #expect(!text.contains("Esdeath: Albedo:"))
    }

    /// `cleanGroupMessage`: the reply ends where another member starts talking.
    @Test func groupRepliesStopAtAnotherMember() {
        let cleanup = MessageCleanup(
            settings: OutputSettings(),
            userName: "Alex",
            characterName: "Esdeath",
            otherGroupMemberNames: ["Albedo"],
            substitute: { $0 },
            applyRegex: { text, _ in text }
        )
        let reply = cleanup.cleanUp("Déjalo ya.\nAlbedo: No.", isImpersonate: false, isContinue: false, stoppingStrings: [])
        #expect(reply == "Déjalo ya.")
    }
}
