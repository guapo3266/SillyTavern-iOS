import Foundation
import Testing
@testable import STCore

@Suite("Generation")
struct GenerationTests {
    private static func seraphina() throws -> TavernCharacter {
        let url = TestSupport.defaultContent.appendingPathComponent("default_Seraphina.png")
        let raw = try CharacterCardPNG.read(fileAt: url)
        let card = try #require(try JSON.parse(raw).objectValue)
        return TavernCharacter(avatar: "default_Seraphina.png", card: card, rawJSON: raw)
    }

    private func cleanup(_ settings: OutputSettings = OutputSettings(), group: [String]? = nil) -> MessageCleanup {
        MessageCleanup(settings: settings, userName: "Alex", characterName: "Seraphina", otherGroupMemberNames: group, substitute: { $0 }, applyRegex: { text, _ in text })
    }

    // MARK: New chats

    @Test func greetingsBecomeSwipes() {
        let card: JSONObject = ["name": "Ana", "first_mes": "Hi {{user}}", "data": ["alternate_greetings": ["Yo", "Hey"]]]
        let ana = TavernCharacter(avatar: "Ana.png", card: card, rawJSON: "")
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let chat = ChatFactory.newChat(for: ana, now: now)
        #expect(chat.messages.count == 1)
        let greeting = chat.messages[0]
        #expect(greeting.text == "Hi {{user}}")
        #expect(greeting.swipes == ["Hi {{user}}", "Yo", "Hey"])
        #expect(greeting.swipeID == 0)
        #expect(greeting.raw["swipe_info"]?.arrayValue?.count == 3)
        #expect(ChatFactory.newChatName(characterName: "Ana", now: now, timeZone: TestSupport.utc) == "Ana - " + STFormat.humanizedDateTime(now, timeZone: TestSupport.utc))

        let silent = TavernCharacter(avatar: "B.png", card: ["name": "B", "first_mes": ""], rawJSON: "")
        #expect(ChatFactory.newChat(for: silent).messages.isEmpty)
    }

    // MARK: Cleanup

    @Test func stopStringsCutWholeAndPartialEndings() {
        let clean = cleanup()
        #expect(clean.cleanUp("Hello there.\nAlex:", isImpersonate: false, isContinue: false, stoppingStrings: ["\nAlex:"]) == "Hello there.")
        #expect(clean.cleanUp("Hello there.\nAl", isImpersonate: false, isContinue: false, stoppingStrings: ["\nAlex:"]) == "Hello there.")
        #expect(clean.cleanUp("Hello there.", isImpersonate: false, isContinue: false, stoppingStrings: ["\nAlex:"]) == "Hello there.")
    }

    @Test func namesAreTrimmed() {
        let clean = cleanup()
        #expect(clean.cleanUp("Seraphina: Welcome!", isImpersonate: false, isContinue: false, stoppingStrings: []) == "Welcome!")
        #expect(clean.cleanUp("Alex: I speak for you", isImpersonate: false, isContinue: false, stoppingStrings: []) == "")
        #expect(clean.cleanUp("Fine.\nAlex: hijack", isImpersonate: false, isContinue: false, stoppingStrings: []) == "Fine.")
        #expect(clean.cleanUp("Alex: my turn  ", isImpersonate: true, isContinue: false, stoppingStrings: []) == "my turn")
        #expect(clean.cleanUp("Line one   \nSeraphina: line two", isImpersonate: false, isContinue: false, stoppingStrings: []) == "Line one\nline two")
    }

    @Test func groupRepliesStopAtAnotherMember() {
        let clean = cleanup(group: ["Seraphina", "Lumen"])
        #expect(clean.cleanUp("I agree.\nLumen: Me too.", isImpersonate: false, isContinue: false, stoppingStrings: []) == "I agree.")
    }

    @Test func promptBiasStartsTheReply() {
        var settings = OutputSettings()
        settings.userPromptBias = "Sure, "
        #expect(cleanup(settings).cleanUp("here it is", isImpersonate: false, isContinue: false, stoppingStrings: []) == "Sure, here it is")
        #expect(cleanup(settings).cleanUp("here it is", isImpersonate: false, isContinue: true, stoppingStrings: []) == "here it is")
    }

    @Test func markdownFixesMatchSillyTavern() {
        let cases: [(String, String)] = [
            ("example * text*\n", "example *text*\n"),
            ("*example * text\n", "*example* text\n"),
            ("example *text *\n", "example *text*\n"),
            ("* example * text\n", "*example* text\n"),
            ("example * text* * harder problem *\n", "example *text* *harder problem*\n"),
            ("no marks here", "no marks here"),
            ("_ under _ and **bold **", "_under_ and **bold**"),
        ]
        for (input, expected) in cases {
            #expect(MessageCleanup.fixMarkdown(input, forDisplay: false) == expected, "\(input)")
        }
    }

    @Test func incompleteSentencesAreTrimmedLikeSillyTavern() {
        let cases: [(String, String)] = [
            ("Hello there. How are", "Hello there."),
            ("She smiled *warmly", "She smiled"),
            ("Done!", "Done!"),
            ("Wait \"quote\" and more", "Wait \"quote\""),
            ("Emoji end 😀 trailing words", "Emoji end 😀"),
            ("no punctuation at all", "no punctuation at all"),
            ("Ends with space . ", "Ends with space"),
            ("Japanese。続き", "Japanese。"),
        ]
        for (input, expected) in cases {
            #expect(MessageCleanup.trimToEndSentence(input) == expected, "\(input)")
        }
    }

    // MARK: YAML

    @Test func yamlCoversTheCustomEndpointFields() {
        #expect(SimpleYAML.parse("top_k: 40\nrepetition_penalty: 1.1\nprovider: \"x\"") == ["top_k": 40, "repetition_penalty": 1.1, "provider": "x"])
        #expect(SimpleYAML.parse("- top_k\n- min_p") == ["top_k", "min_p"])
        #expect(SimpleYAML.parse("{\"a\": 1}") == ["a": 1])
        #expect(SimpleYAML.parse("reasoning:\n  effort: high\n  exclude: false  # comment") == ["reasoning": ["effort": "high", "exclude": false]])
        #expect(SimpleYAML.parse("- a: 1\n  b: two\n- c: null") == [["a": 1, "b": "two"], ["c": nil]])
        #expect(SimpleYAML.parse("seed") == "seed")
        #expect(SimpleYAML.parse("") == nil)
    }

    // MARK: Requests

    private func settings(_ values: JSONObject) -> ChatCompletionSettings {
        var raw: JSONObject = ["chat_completion_source": "deepseek", "temp_openai": 0.8, "top_p_openai": 0, "openai_max_tokens": 500, "show_thoughts": true, "reasoning_effort": "medium", "stream_openai": true]
        for (key, value) in values.entries {
            raw[key] = value
        }
        return ChatCompletionSettings(raw)
    }

    @Test func deepSeekRequestsMatchTheServer() {
        let messages: [JSONObject] = [
            ["role": "system", "content": "Main"],
            ["role": "system", "content": "Hi", "name": "example_user"],
            ["role": "user", "content": "Hello"],
            ["role": "system", "content": "PHI"],
            ["role": "assistant", "content": "Prefill"],
        ]
        var context = ChatCompletionRequestContext(settings: settings([:]), model: "deepseek-v4-flash", type: "normal", messages: messages, names: PromptNames(charName: "Seraphina", userName: "Alex"))
        context.stopStrings = ["\nAlex:"]
        let plan = ChatCompletionRequestBuilder.build(context)
        let body = plan.body
        #expect(plan.stream)
        #expect(body.keys == ["messages", "model", "temperature", "max_tokens", "stream", "presence_penalty", "frequency_penalty", "top_p", "stop", "thinking", "reasoning_effort"])
        #expect(body["thinking"] == ["type": "enabled"])
        #expect(body["reasoning_effort"] == "high")
        #expect(body["top_p"] == .number(Double.ulpOfOne))
        #expect(body["stop"] == ["\nAlex:"])
        // Semi-strict merging: the example joins the system prompt, the
        // post-history system message becomes user and merges with "Hello".
        let wire = body["messages"]?.arrayValue ?? []
        #expect(wire.count == 3)
        #expect(wire.first == ["role": "system", "content": "Main\n\nAlex: Hi"])
        #expect(wire.count > 1 && wire[1] == ["role": "user", "content": "Hello\n\nPHI"])
        #expect(wire.last == ["role": "assistant", "content": "Prefill", "prefix": true])
    }

    @Test func deepSeekThinkingCanBeOff() {
        let context = ChatCompletionRequestContext(settings: settings(["show_thoughts": false, "reasoning_effort": "auto", "top_p_openai": 0.9]), model: "deepseek-v4-flash", type: "quiet", messages: [["role": "user", "content": "x"]], names: PromptNames(charName: "S", userName: "A"))
        let plan = ChatCompletionRequestBuilder.build(context)
        #expect(!plan.stream)
        #expect(plan.body["thinking"] == ["type": "disabled"])
        #expect(plan.body["reasoning_effort"] == nil)
        #expect(plan.body["top_p"] == 0.9)
    }

    @Test func openCodeGoTurnsThinkingOffWithTheToggle() {
        func body(_ values: JSONObject, model: String) -> JSONObject {
            var values = values
            values["chat_completion_source"] = "custom"
            if values["custom_url"] == nil {
                values["custom_url"] = "https://opencode.ai/inference/go/openai/v1"
            }
            let context = ChatCompletionRequestContext(settings: settings(values), model: model, type: "normal", messages: [["role": "user", "content": "Hi"]], names: PromptNames(charName: "C", userName: "U"))
            return ChatCompletionRequestBuilder.build(context).body
        }
        let hy4 = body(["show_thoughts": false], model: "hy4")
        #expect(hy4["thinking"] == ["type": "disabled"])
        #expect(hy4["reasoning_effort"] == nil, "MiniMax-style models leak thinking with it")
        let mimo = body(["show_thoughts": false], model: "mimo-v2.6-flash")
        #expect(mimo["thinking"] == ["type": "disabled"])
        #expect(mimo["reasoning_effort"] == "none")
        let flashFree = body(["show_thoughts": false], model: "hy4-flash-free")
        #expect(flashFree["thinking"] == ["type": "disabled"])
        #expect(flashFree["reasoning_effort"] == "none", "it ignores thinking and burns its budget reasoning")
        #expect(body(["show_thoughts": true], model: "hy4")["thinking"] == nil, "the model's own default")
        // The custom body still wins.
        let custom = body(["show_thoughts": false, "custom_include_body": "thinking:\n  type: enabled"], model: "hy4")
        #expect(custom["thinking"] == ["type": "enabled"])
        // Other OpenAI-compatible servers get nothing new.
        let other = body(["show_thoughts": false, "custom_url": "https://example.test/v1"], model: "hy4")
        #expect(other["thinking"] == nil)
    }

    @Test func includeHeadersGoOnlyToTheirServer() {
        var raw: JSONObject = [
            "chat_completion_source": "custom",
            "custom_url": "https://A.example:8443/v1",
            "custom_include_headers": "Authorization: Bearer secret-a",
        ]
        ChatCompletionSettings.bindIncludeHeaders(in: &raw)
        #expect(raw["custom_include_headers_server"] == "https://a.example:8443")

        func headers(_ raw: JSONObject) -> [String: String] {
            let context = ChatCompletionRequestContext(settings: ChatCompletionSettings(raw), model: "m", type: "normal", messages: [["role": "user", "content": "Hi"]], names: PromptNames(charName: "C", userName: "U"))
            return ChatCompletionRequestBuilder.build(context).headers
        }
        #expect(headers(raw)["Authorization"] == "Bearer secret-a")

        raw["custom_url"] = "https://b.example/v1"
        #expect(headers(raw).isEmpty, "another server gets none")
        raw.removeValue(forKey: "custom_include_headers_server")
        raw["custom_url"] = "https://a.example:8443/v1"
        #expect(headers(raw).isEmpty, "headers tied to no server go nowhere")

        // SillyTavern's headers stay with SillyTavern's server, not the app's.
        let merged = SillyTavernImport.mergeSettings(
            imported: ["oai_settings": ["custom_url": "https://st.example/v1", "custom_include_headers": "X-Key: 1"]],
            current: ["oai_settings": ["custom_url": "https://app.example/v1"]]
        )
        #expect(merged["oai_settings"]?["custom_url"] == "https://app.example/v1")
        #expect(merged["oai_settings"]?["custom_include_headers_server"] == "https://st.example")
    }

    @Test func customEndpointsApplyYAMLAndPostProcessing() {
        let custom = settings([
            "chat_completion_source": "custom",
            "custom_model": "kimi-k2",
            "custom_url": "https://example.test/v1/",
            "custom_include_body": "top_k: 20",
            "custom_exclude_body": "- frequency_penalty",
            "custom_include_headers": "X-Test: \"{{char}}\"",
            "custom_include_headers_server": "https://example.test",
            "custom_prompt_post_processing": "strict",
            "seed": 7,
        ])
        var context = ChatCompletionRequestContext(settings: custom, model: "kimi-k2", type: "normal", messages: [["role": "system", "content": "Main"], ["role": "assistant", "content": "Hi"]], names: PromptNames(charName: "Seraphina", userName: "Alex"))
        context.substitute = { $0.replacingOccurrences(of: "{{char}}", with: "Seraphina") }
        let plan = ChatCompletionRequestBuilder.build(context)
        #expect(plan.baseURL?.absoluteString == "https://example.test/v1")
        #expect(plan.headers == ["X-Test": "Seraphina"])
        #expect(plan.body["top_k"] == 20)
        #expect(plan.body["frequency_penalty"] == nil)
        #expect(plan.body["seed"] == 7)
        #expect(plan.body["reasoning_effort"] == nil, "kimi-k2 is not an OpenAI reasoning model")
        #expect(plan.body["messages"]?.arrayValue?.map { $0["role"]?.stringValue ?? "" } == ["system", "user", "assistant"])

        let wire = OpenAIChatWire(baseURL: OpenCodeGo.chatBaseURL, extraHeaders: ["x-opencode-session": "abc"])
        let request = wire.makeRequest(plan, apiKey: "k")
        #expect(request.url.absoluteString == "https://example.test/v1/chat/completions")
        #expect(request.headers["Authorization"] == "Bearer k")
        #expect(request.headers["x-opencode-session"] == "abc")
        #expect(request.headers["X-Test"] == "Seraphina")
    }

    @Test func examplesAsTurnsRunsBeforePostProcessing() {
        let messages: [JSONObject] = [
            ["role": "system", "content": "Main"],
            ["role": "system", "content": "[Example Chat]"],
            ["role": "system", "content": "Hi", "name": "example_user"],
            ["role": "system", "content": "*waves* Hello", "name": "example_assistant"],
            ["role": "system", "content": "[Start a new Chat]"],
            ["role": "assistant", "content": "Welcome."],
            ["role": "user", "content": "Hey", "name": "Alex"],
        ]
        func roles(_ raw: JSONObject) -> [String] {
            let context = ChatCompletionRequestContext(
                settings: settings(raw), model: "m", type: "normal", messages: messages,
                names: PromptNames(charName: "Seraphina", userName: "Alex")
            )
            let sent = ChatCompletionRequestBuilder.build(context).body["messages"]?.arrayValue ?? []
            return sent.map { "\($0["role"]?.stringValue ?? "")/\($0["name"]?.stringValue ?? "")" }
        }
        let base: JSONObject = ["chat_completion_source": "custom", "custom_url": "https://example.test/v1"]

        // Off by default: SillyTavern's named system messages.
        #expect(roles(base) == ["system/", "system/", "system/example_user", "system/example_assistant", "system/", "assistant/", "user/Alex"])

        var turns = base
        turns["examples_as_turns"] = true
        #expect(roles(turns) == ["system/", "system/", "user/", "assistant/", "system/", "assistant/", "user/Alex"])

        // With Merge on top the examples stay turns instead of folding into the system text.
        turns["custom_prompt_post_processing"] = "merge"
        #expect(roles(turns) == ["system/", "user/", "assistant/", "system/", "assistant/", "user/"])
    }

    // MARK: Author's Note

    @Test func authorsNoteFollowsItsInterval() {
        var metadata = JSONObject()
        AuthorsNote.applyDefaults(to: &metadata, settings: AuthorsNoteSettings())
        metadata[AuthorsNote.Key.prompt] = "Keep it short."
        metadata[AuthorsNote.Key.interval] = 3
        let user = ChatMessage(name: "Alex", isUser: true, text: "hi")
        let bot = ChatMessage(name: "Seraphina", isUser: false, text: "hello")
        let twoUsers = AuthorsNote.floatingPrompt(metadata: metadata, chat: [user, bot, user], characterFileName: nil, settings: AuthorsNoteSettings())
        #expect(!twoUsers.shouldAdd)
        #expect(twoUsers.prompt.value.isEmpty)
        let threeUsers = AuthorsNote.floatingPrompt(metadata: metadata, chat: [user, bot, user, bot, user], characterFileName: nil, settings: AuthorsNoteSettings())
        #expect(threeUsers.shouldAdd)
        #expect(threeUsers.prompt.value == "Keep it short.")
        #expect(threeUsers.prompt.position == 1)
        #expect(threeUsers.prompt.depth == 4)
    }

    // MARK: Planner and replies

    private func prepare(type: String = "normal", chat: [ChatMessage], settings extra: JSONObject = JSONObject()) throws -> (PreparedGeneration, [ChatMessage]) {
        let character = try Self.seraphina()
        var settingsJSON: JSONObject = ["power_user": ["persona_description": "Alex is a hiker.", "reasoning": ["auto_parse": true]]]
        for (key, value) in extra.entries {
            settingsJSON[key] = value
        }
        let oai = ChatCompletionSettings(["chat_completion_source": "deepseek", "openai_max_context": 32000, "openai_max_tokens": 400, "stream_openai": true, "show_thoughts": true])
        let state = MacroState()
        let macros = MacroContext(state: state, userName: "Alex", characterName: character.name, cardSource: CharacterCardSource(character: character))
        var input = GenerationInput(character: character, chat: chat, chatMetadata: JSONObject(), userName: "Alex", settings: settingsJSON, chatCompletion: oai, promptManager: PromptManagerState(settings: oai.raw))
        input.type = type
        let services = GenerationServices(
            macros: macros,
            counter: ChatMessageTokenCounter(tokenizer: nil, tiktokenRules: false),
            regex: RegexScriptRunner(scripts: []) { text, _, _ in text },
            loadWorld: { _ in nil }
        )
        return (GenerationPlanner.prepare(input, services: services), chat)
    }

    @Test func plannerBuildsADeepSeekRequestFromTheCard() throws {
        let greeting = ChatMessage(name: "Seraphina", isUser: false, text: "Welcome, {{user}}.")
        let message = ChatMessage(name: "Alex", isUser: true, text: "Where am I?")
        let (prepared, _) = try prepare(chat: [greeting, message])
        #expect(prepared.firstMessageText == "Welcome, Alex.")
        #expect(prepared.model == "deepseek-v4-flash")
        let messages = prepared.request.body["messages"]?.arrayValue ?? []
        let first = messages.first?["content"]?.stringValue ?? ""
        #expect(first.contains("Write Seraphina's next reply in a fictional chat between Seraphina and Alex."))
        #expect(first.contains("Alex is a hiker."))
        #expect(messages.last == ["role": "user", "content": "Where am I?"])
        #expect(messages.contains { $0["content"]?.stringValue == "Welcome, Alex." })
        #expect(prepared.request.body["thinking"] == ["type": "enabled"])
        #expect(prepared.chatMetadata[AuthorsNote.Key.interval] == 1)
    }

    @Test func streamedRepliesBecomeMessagesWithSwipes() throws {
        let chat = [ChatMessage(name: "Alex", isUser: true, text: "Hi")]
        let (prepared, _) = try prepare(chat: chat)
        var clock = Date(timeIntervalSince1970: 1_000)
        let session = ReplySession(
            prepared: prepared, type: "normal", chat: chat, cleanup: cleanup(),
            reasoningSettings: ReasoningSettings(template: .thinkXML), api: "deepseek",
            started: clock, now: { clock }
        )
        session.begin()
        #expect(session.chat.count == 2)
        #expect(session.chat[1].text == "...")
        clock += 1
        session.update(text: "Hello *there", reasoning: "Thinking")
        #expect(session.chat[1].text == "Hello *there*")
        #expect(session.reasoningPhase == .thinking)
        clock += 1
        session.finish(text: "Hello *there*. Welcome!", reasoning: "Thinking")
        let reply = session.chat[1]
        #expect(reply.text == "Hello *there*. Welcome!")
        #expect(reply.name == "Seraphina")
        #expect(reply.swipes == ["Hello *there*. Welcome!"])
        #expect(reply.swipeID == 0)
        #expect(reply.extra["reasoning"] == "Thinking")
        #expect(reply.extra["api"] == "deepseek")
        #expect(reply.extra["model"] == "deepseek-v4-flash")
        #expect(session.reasoningPhase == .done)
        #expect(reply.raw["swipe_info"]?[0]?["extra"]?["reasoning"] == "Thinking")
    }

    @Test func inlineReasoningIsParsedOutOfTheText() throws {
        let chat = [ChatMessage(name: "Alex", isUser: true, text: "Hi")]
        let (prepared, _) = try prepare(chat: chat)
        var settings = ReasoningSettings(template: .thinkXML)
        settings.autoParse = true
        let session = ReplySession(prepared: prepared, type: "normal", chat: chat, cleanup: cleanup(), reasoningSettings: settings, api: "custom")
        session.begin()
        session.update(text: "<think>Plan the answer", reasoning: "")
        #expect(session.chat[1].text.isEmpty)
        #expect(session.reasoning == "Plan the answer")
        session.finish(text: "<think>Plan the answer</think>\nHello!", reasoning: "")
        #expect(session.chat[1].text == "Hello!")
        #expect(session.chat[1].extra["reasoning"] == "Plan the answer")
        #expect(session.chat[1].extra["reasoning_type"] == "parsed")
    }

    @Test func continueAppendsToTheLastMessage() throws {
        let chat = [ChatMessage(name: "Alex", isUser: true, text: "Hi"), ChatMessage(name: "Seraphina", isUser: false, text: "Once upon")]
        var withSwipes = chat
        withSwipes[1].raw["swipe_id"] = 0
        withSwipes[1].raw["swipes"] = ["Once upon"]
        let (prepared, _) = try prepare(type: "continue", chat: withSwipes)
        #expect(prepared.continueMessage == "Once upon ")
        let session = ReplySession(prepared: prepared, type: "continue", chat: withSwipes, cleanup: cleanup(), reasoningSettings: ReasoningSettings(), api: "deepseek")
        session.begin()
        session.finish(text: "a time.", reasoning: "")
        #expect(session.chat.count == 2)
        #expect(session.chat[1].text == "Once upon a time.")
        #expect(session.chat[1].swipes == ["Once upon a time."])
    }

    @Test func nonStreamedImpersonationDoesNotTouchTheChat() throws {
        let chat = [ChatMessage(name: "Seraphina", isUser: false, text: "Speak.")]
        let (prepared, _) = try prepare(type: "impersonate", chat: chat)
        let session = ReplySession(prepared: prepared, type: "impersonate", chat: chat, cleanup: cleanup(), reasoningSettings: ReasoningSettings(), api: "deepseek")
        session.begin()
        session.update(text: "Alex: I look around.", reasoning: "", isFinal: true)
        #expect(session.impersonation == "I look around.")
        #expect(session.chat.count == 1)
    }

    @Test func cardPromptAndJailbreakPreservePresetOriginal() {
        let card: JSONObject = [
            "name": "Shikimori",
            "data": [
                "name": "Shikimori",
                "system_prompt": "{{original}}\n\nCard rules for {{char}} and {{user}}.",
                "post_history_instructions": "{{original}}\n[Card PHI for {{char}}.]",
            ],
        ]
        let character = TavernCharacter(avatar: "Shikimori.png", card: card, rawJSON: "")
        let chat = [ChatMessage(name: "Jonathan", isUser: true, text: "Hi")]

        func run(jailbreakContent: String) -> [JSONObject] {
            let oai = ChatCompletionSettings([
                "chat_completion_source": "custom",
                "custom_model": "hy4",
                "openai_max_context": 32_000,
                "openai_max_tokens": 400,
                "prompts": [
                    ["identifier": "main", "name": "Main Prompt", "system_prompt": true, "role": "system",
                     "content": "Preset main for {{char}} and {{user}}."],
                    ["identifier": "chatHistory", "name": "Chat History", "system_prompt": true, "marker": true],
                    ["identifier": "jailbreak", "name": "Post-History Instructions", "system_prompt": true, "role": "system",
                     "content": .string(jailbreakContent)],
                ],
                "prompt_order": [[
                    "character_id": 100_001,
                    "order": [
                        ["identifier": "main", "enabled": true],
                        ["identifier": "chatHistory", "enabled": true],
                        ["identifier": "jailbreak", "enabled": true],
                    ],
                ]],
            ])
            let macros = MacroContext(
                engine: MacroEngine.standard(),
                state: MacroState(),
                userName: "Jonathan",
                characterName: character.name,
                cardSource: CharacterCardSource(character: character)
            )
            let input = GenerationInput(
                character: character,
                chat: chat,
                chatMetadata: JSONObject(),
                userName: "Jonathan",
                settings: JSONObject(),
                chatCompletion: oai,
                promptManager: PromptManagerState(settings: oai.raw)
            )
            let services = GenerationServices(
                macros: macros,
                counter: ChatMessageTokenCounter(tokenizer: nil, tiktokenRules: false),
                regex: RegexScriptRunner(scripts: []) { text, _, _ in text },
                loadWorld: { _ in nil }
            )
            return GenerationPlanner.prepare(input, services: services).prompt.messages
        }

        let withBoth = run(jailbreakContent: "Preset PHI for {{char}}.")
        #expect(withBoth.map { $0["content"]?.stringValue ?? "" } == [
            "Preset main for Shikimori and Jonathan.\n\nCard rules for Shikimori and Jonathan.",
            "[Start a new Chat]",
            "Hi",
            "Preset PHI for Shikimori.\n[Card PHI for Shikimori.]",
        ])

        let withEmptyJailbreak = run(jailbreakContent: "")
        #expect(withEmptyJailbreak.map { $0["content"]?.stringValue ?? "" } == [
            "Preset main for Shikimori and Jonathan.\n\nCard rules for Shikimori and Jonathan.",
            "[Start a new Chat]",
            "Hi",
            "\n[Card PHI for Shikimori.]",
        ])
    }
}
