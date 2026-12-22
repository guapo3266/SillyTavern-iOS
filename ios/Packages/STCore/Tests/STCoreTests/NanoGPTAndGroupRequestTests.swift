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

    // MARK: Providers

    private static let meroMero = "Gemma-4-31B-MeroMero-v2"

    @Test func theChosenProviderIsPreferredForItsModelOnly() throws {
        var chosen = JSONObject()
        NanoGPT.setProvider("arliai", for: Self.meroMero, in: &chosen)
        let sent = plan(chosen)
        #expect(sent.body["provider"] == ["order": ["arliai"]])
        #expect(sent.headers.isEmpty)
        let fallback = try #require(sent.fallbackBody)
        #expect(fallback["provider"] == ["order": ["arliai"]])

        #expect(plan(chosen, model: "tencent/hy4").body["provider"] == nil)
        #expect(plan(chosen, url: "https://example.test/v1").body["provider"] == nil)
        #expect(plan().body["provider"] == nil)

        NanoGPT.setProvider("novita", for: "tencent/hy4", in: &chosen)
        #expect(plan(chosen, model: "tencent/hy4").body["provider"] == ["order": ["novita"]])
        #expect(plan(chosen).body["provider"] == ["order": ["arliai"]], "the other model keeps its own")

        NanoGPT.setProvider(nil, for: Self.meroMero, in: &chosen)
        #expect(plan(chosen).body["provider"] == nil)
    }

    @Test func anAvoidedProviderIsNeverUsed() {
        let meroMero = Self.meroMero
        var chosen = JSONObject()
        NanoGPT.setAvoided(true, "kitani", for: meroMero, in: &chosen)
        #expect(plan(chosen).body["provider"] == ["ignore": ["kitani"]])
        #expect(plan(chosen, model: "tencent/hy4").body["provider"] == nil)

        NanoGPT.setProvider("arliai", for: meroMero, in: &chosen)
        #expect(plan(chosen).body["provider"] == ["order": ["arliai"], "ignore": ["kitani"]])
        #expect(plan(chosen).fallbackBody?["provider"] == ["order": ["arliai"], "ignore": ["kitani"]])

        // Avoiding the chosen one goes back to automatic; choosing an avoided one allows it.
        NanoGPT.setAvoided(true, "arliai", for: meroMero, in: &chosen)
        #expect(plan(chosen).body["provider"] == ["ignore": ["kitani", "arliai"]])
        NanoGPT.setProvider("kitani", for: meroMero, in: &chosen)
        #expect(plan(chosen).body["provider"] == ["order": ["kitani"], "ignore": ["arliai"]])

        NanoGPT.setAvoided(false, "arliai", for: meroMero, in: &chosen)
        NanoGPT.setProvider(nil, for: meroMero, in: &chosen)
        #expect(plan(chosen).body["provider"] == nil)
    }

    @Test func aProviderWrittenInTheCustomBodyWins() {
        var chosen: JSONObject = ["custom_include_body": "provider:\n  only:\n    - aoru"]
        NanoGPT.setProvider("arliai", for: Self.meroMero, in: &chosen)
        #expect(plan(chosen).body["provider"]?["only"] == ["aoru"])
        #expect(plan(chosen).body["provider"]?["order"] == nil)
    }

    /// SillyTavern keeps one provider, for the model it had selected.
    @Test func sillyTavernsProviderCountsForItsModel() {
        var raw: JSONObject = ["nanogpt_model": .string(Self.meroMero), "nanogpt_provider": "aoru"]
        #expect(ChatCompletionSettings(raw).nanoGPTProvider(for: Self.meroMero) == "aoru")
        #expect(ChatCompletionSettings(raw).nanoGPTProvider(for: "tencent/hy4") == nil)
        NanoGPT.setProvider(nil, for: Self.meroMero, in: &raw)
        #expect(ChatCompletionSettings(raw).nanoGPTProvider(for: Self.meroMero) == nil, "automatic was chosen in the app")
    }

    @Test func summariesPreferTheProviderToo() throws {
        var raw: JSONObject = ["custom_model": .string(Self.meroMero)]
        ChatProvider.nanoGPT.apply(to: &raw)
        NanoGPT.setProvider("arliai", for: Self.meroMero, in: &raw)
        NanoGPT.setAvoided(true, "kitani", for: Self.meroMero, in: &raw)
        let wire = try #require(ChatProvider.nanoGPT.wire(settings: ChatCompletionSettings(raw), sessionID: "chat"))
        let request = ChatGenerationRequest(messages: [ChatTurn(role: .user, content: "Hola")], model: Self.meroMero, stream: false)
        let sent = try wire.makeRequest(request, apiKey: "fixture")
        for data in [try #require(sent.body), try #require(sent.fallbackBody)] {
            #expect(try JSON.parse(data)["provider"] == ["order": ["arliai"], "ignore": ["kitani"]])
        }
        NanoGPT.setProvider(nil, for: Self.meroMero, in: &raw)
        NanoGPT.setAvoided(false, "kitani", for: Self.meroMero, in: &raw)
        let automatic = try #require(ChatProvider.nanoGPT.wire(settings: ChatCompletionSettings(raw), sessionID: "chat"))
        let plain = try automatic.makeRequest(request, apiKey: "fixture")
        #expect(try JSON.parse(try #require(plain.body))["provider"] == nil)
    }

    @Test func providerListsAreReadQuickestFirst() throws {
        let list = """
        {"supportsProviderSelection":true,"providers":[
          {"provider":"aoru","displayName":"Aoru AI","available":true,"ttftMs":14089,"tps":10.6,"uptime":{"uptimePct":93.12}},
          {"provider":"nuevo"},
          {"provider":"arliai","displayName":"ArliAI","available":true,"ttftMs":10614,"tps":18.3,"uptime":{"uptimePct":98.43}},
          {"provider":"caido","displayName":"Caído","available":false,"ttftMs":1},
          {"provider":"aoru","displayName":"Repetido"},
          {"provider":"raro","displayName":"","ttftMs":-5,"tps":"x","uptime":{"uptimePct":900}},
          {"displayName":"Sin id"}
        ]}
        """
        let providers = try NanoGPT.decodeProviders(Data(list.utf8))
        #expect(providers.map(\.id) == ["arliai", "aoru", "nuevo", "raro"])
        #expect(providers.map(\.name) == ["ArliAI", "Aoru AI", "nuevo", "raro"])
        #expect(providers.first == NanoGPTProvider(id: "arliai", name: "ArliAI", firstWordSeconds: 10.614, tokensPerSecond: 18.3, uptimePercent: 98.43))
        #expect(providers.last == NanoGPTProvider(id: "raro", name: "raro", firstWordSeconds: nil, tokensPerSecond: nil, uptimePercent: nil))

        let fixed = #"{"supportsProviderSelection":false,"providers":[{"provider":"x"}]}"#
        #expect(try NanoGPT.decodeProviders(Data(fixed.utf8)).isEmpty)
        #expect(throws: ChatBackendError.self) { try NanoGPT.decodeProviders(Data("<html>".utf8)) }
    }

    @Test func providerURLsEscapeTheModel() {
        #expect(NanoGPT.providersURL(model: "tencent/hy4")?.absoluteString == "https://nano-gpt.com/api/models/tencent%2Fhy4/providers")
        #expect(NanoGPT.providersURL(model: "Gemma-4-31B-MeroMero-v2:thinking")?.absoluteString == "https://nano-gpt.com/api/models/Gemma-4-31B-MeroMero-v2%3Athinking/providers")
        #expect(NanoGPT.providersURL(model: "") == nil)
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
