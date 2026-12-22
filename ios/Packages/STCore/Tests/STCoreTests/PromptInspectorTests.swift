import Foundation
import Testing
@testable import STCore

@Suite("Prompt inspector dry-run breakdown")
struct PromptInspectorTests {
    private static func seraphina() throws -> TavernCharacter {
        let url = TestSupport.defaultContent.appendingPathComponent("default_Seraphina.png")
        let raw = try CharacterCardPNG.read(fileAt: url)
        let card = try #require(try JSON.parse(raw).objectValue)
        return TavernCharacter(avatar: "default_Seraphina.png", card: card, rawJSON: raw)
    }

    private func makeServices(
        character: TavernCharacter,
        chat: [ChatMessage],
        loadWorld: @escaping (String) -> JSONObject? = { _ in nil }
    ) -> GenerationServices {
        let state = MacroState()
        state.chat = chat
        let macros = MacroContext(
            state: state,
            userName: "Alex",
            characterName: character.name,
            cardSource: CharacterCardSource(character: character)
        )
        return GenerationServices(
            macros: macros,
            counter: ChatMessageTokenCounter(tokenizer: nil, tiktokenRules: false),
            regex: RegexScriptRunner(scripts: []) { text, _, _ in text },
            loadWorld: loadWorld
        )
    }

    @Test func dryRunPromptInspectionReportsTokensSectionsAndWireJSON() throws {
        let character = try Self.seraphina()
        let chat = [
            ChatMessage(name: "Seraphina", isUser: false, text: "Welcome, {{user}}."),
            ChatMessage(name: "Alex", isUser: true, text: "Tell me about the library."),
        ]
        let settings: JSONObject = [
            "power_user": [
                "persona_description": "Alex is a botanist.",
                "persona_description_position": 0,
            ],
        ]
        let oai = ChatCompletionSettings([
            "chat_completion_source": "deepseek",
            "openai_max_context": 32_000,
            "openai_max_tokens": 400,
            "squash_system_messages": true,
            "stream_openai": true,
        ])
        var input = GenerationInput(
            character: character,
            chat: chat,
            chatMetadata: JSONObject(),
            userName: "Alex",
            settings: settings,
            chatCompletion: oai,
            promptManager: PromptManagerState(settings: oai.raw)
        )
        // Even if the caller leaves dryRun false, PromptInspector forces dry-run mode.
        input.dryRun = false

        let report = PromptInspector.inspect(input, services: makeServices(character: character, chat: chat))

        #expect(report.errorDescription == nil)
        #expect(report.model == "deepseek-v4-flash")
        #expect(report.characterName == "Seraphina")
        #expect(report.maxContextTokens == 32_000)
        #expect(report.maxResponseTokens == 400)
        #expect(report.availableContextTokens == 31_600)
        #expect(report.totalPromptTokens > 0)
        // SillyTavern reserves 3 tokens to prime the reply.
        #expect(report.remainingBudgetTokens == 31_600 - 3 - report.totalPromptTokens)

        // Dry-run skips system message squashing, keeping prompt sections separate.
        #expect(report.sections.contains { $0.identifier == "main" && $0.role == "system" && $0.tokens > 0 })
        #expect(report.sections.contains { $0.identifier == "charDescription" })
        #expect(report.sections.contains { $0.identifier == "personaDescription" && $0.content.contains("Alex is a botanist.") })
        #expect(report.sections.contains { $0.isChatHistory && $0.content.contains("Tell me about the library.") })

        let parsedBody = try #require(try JSON.parse(report.prettyRequestJSON).objectValue)
        #expect(parsedBody["model"] == "deepseek-v4-flash")
        let wireMessages = parsedBody["messages"]?.arrayValue ?? []
        #expect(!wireMessages.isEmpty)
        #expect(parsedBody == report.requestBody)
    }

    @Test func wireJSONShowsSquashAndPostProcessingWhileSectionsStayApart() throws {
        let character = try Self.seraphina()
        let chat = [
            ChatMessage(name: "Seraphina", isUser: false, text: "Welcome, {{user}}."),
            ChatMessage(name: "Alex", isUser: true, text: "Tell me about the library."),
        ]
        let settings: JSONObject = [
            "power_user": [
                "persona_description": "Alex is a botanist.",
                "persona_description_position": 0,
            ],
        ]
        func report(_ oaiSettings: JSONObject) -> PromptInspectionReport {
            let oai = ChatCompletionSettings(oaiSettings)
            let input = GenerationInput(
                character: character,
                chat: chat,
                chatMetadata: JSONObject(),
                userName: "Alex",
                settings: settings,
                chatCompletion: oai,
                promptManager: PromptManagerState(settings: oai.raw)
            )
            return PromptInspector.inspect(input, services: makeServices(character: character, chat: chat))
        }
        func wire(_ report: PromptInspectionReport) -> [JSONObject] {
            (report.requestBody["messages"]?.arrayValue ?? []).compactMap(\.objectValue)
        }
        var oai: JSONObject = [
            "chat_completion_source": "custom",
            "custom_url": "https://example.test/v1",
            "openai_max_context": 32_000,
            "openai_max_tokens": 400,
        ]

        let plain = report(oai)
        let plainFirst = wire(plain).first?["content"]?.stringValue ?? ""
        #expect(!plainFirst.contains("Alex is a botanist."))

        // Squash: the sections stay apart, but the JSON is what a real generation sends.
        oai["squash_system_messages"] = true
        let squashed = report(oai)
        #expect(squashed.sections.contains { $0.identifier == "main" })
        #expect(squashed.sections.contains { $0.identifier == "personaDescription" })
        let squashedFirst = wire(squashed).first?["content"]?.stringValue ?? ""
        #expect(squashedFirst.hasPrefix(plainFirst))
        #expect(squashedFirst.contains("Alex is a botanist."))
        #expect(wire(squashed).count < wire(plain).count)

        // Post-processing runs before the JSON is shown: Strict leaves one system message.
        oai["squash_system_messages"] = false
        oai["custom_prompt_post_processing"] = "strict"
        let strict = wire(report(oai))
        #expect(strict.first?["role"] == "system")
        #expect(strict.dropFirst().allSatisfy { $0["role"]?.stringValue != "system" })
    }

    @Test func dryRunInspectionReportsActivatedWorldInfoWithoutMutatingTimedEffects() throws {
        let character = try Self.seraphina()
        let chat = [
            ChatMessage(name: "Alex", isUser: true, text: "Look at the moonlight on the gate."),
        ]
        let worldBook: JSONObject = [
            "entries": [
                "7": [
                    "uid": 7,
                    "comment": "Moon Gate Lore",
                    "key": ["moonlight"],
                    "content": "The Moon Gate opens for {{user}}.",
                    "position": 0,
                    "sticky": 3,
                ],
                "8": [
                    "uid": 8,
                    "comment": "Depth Whisper",
                    "key": ["moonlight"],
                    "content": "Moonlight chills the air.",
                    "position": 4,
                    "depth": 2,
                    "role": 0,
                ],
                "9": [
                    "uid": 9,
                    "comment": "Gate Outlet",
                    "key": ["moonlight"],
                    "content": "Outlet secret",
                    "position": 7,
                    "outletName": "lore_outlet",
                ],
            ],
        ]
        let settings: JSONObject = [
            "world_info": [
                "globalSelect": ["MoonLore"],
            ],
        ]
        let oai = ChatCompletionSettings([
            "chat_completion_source": "deepseek",
            "openai_max_context": 16_000,
            "openai_max_tokens": 500,
        ])
        let metadata = JSONObject()
        let input = GenerationInput(
            character: character,
            chat: chat,
            chatMetadata: metadata,
            userName: "Alex",
            settings: settings,
            chatCompletion: oai,
            promptManager: PromptManagerState(settings: oai.raw)
        )
        let services = makeServices(character: character, chat: chat) { name in
            name == "MoonLore" ? worldBook : nil
        }

        let report = PromptInspector.inspect(input, services: services)

        #expect(report.activatedWorldInfo.count == 3)
        let moonGate = try #require(report.activatedWorldInfo.first { $0.uid == "7" })
        #expect(moonGate.world == "MoonLore")
        #expect(moonGate.comment == "Moon Gate Lore")
        #expect(moonGate.keys == ["moonlight"])
        #expect(moonGate.content == "The Moon Gate opens for Alex.")
        #expect(moonGate.tokens > 0)

        #expect(report.sections.contains { $0.identifier == "worldInfoBefore" && $0.content.contains("The Moon Gate opens for Alex.") })
        #expect(report.extensionPrompts.contains { $0.key == ExtensionPrompts.Key.worldInfoDepth(depth: 2, role: 0) && $0.content.contains("Moonlight chills the air.") })
        #expect(report.extensionPrompts.contains { $0.key == ExtensionPrompts.Key.worldInfoOutlet("lore_outlet") && $0.content == "Outlet secret" })

        // Verify dryRun did not persist sticky timedEffects on GenerationPlanner directly.
        var dryCheck = input
        dryCheck.dryRun = true
        let dryPrepared = GenerationPlanner.prepare(dryCheck, services: makeServices(character: character, chat: chat) { $0 == "MoonLore" ? worldBook : nil })
        // SillyTavern creates the empty maps in a dry run too.
        let timedEffects = dryPrepared.chatMetadata["timedWorldInfo"]
        #expect(timedEffects?["sticky"]?.objectValue?.isEmpty == true)
        #expect(timedEffects?["cooldown"]?.objectValue?.isEmpty == true)
    }

    @Test func dryRunInspectionReportsActiveExtensionPrompts() throws {
        var character = try Self.seraphina()
        var card = character.card
        var data = card["data"]?.objectValue ?? JSONObject()
        var extensions = data["extensions"]?.objectValue ?? JSONObject()
        extensions["depth_prompt"] = [
            "prompt": "Stay sharp near {{user}}.",
            "depth": 2,
            "role": "system",
        ]
        data["extensions"] = .object(extensions)
        card["data"] = .object(data)
        character.card = card

        let chat = [
            ChatMessage(name: "Alex", isUser: true, text: "Hello there."),
        ]
        let metadata: JSONObject = [
            AuthorsNote.Key.prompt: "Keep the pacing tense.",
            AuthorsNote.Key.position: 1,
            AuthorsNote.Key.depth: 3,
            AuthorsNote.Key.role: 0,
            AuthorsNote.Key.interval: 1,
        ]
        let settings: JSONObject = [
            "power_user": [
                "persona_description": "Alex wears a dark cloak.",
                "persona_description_position": 4,
                "persona_description_depth": 1,
                "persona_description_role": 1,
            ],
        ]
        let oai = ChatCompletionSettings([
            "chat_completion_source": "deepseek",
            "openai_max_context": 16_000,
            "openai_max_tokens": 500,
        ])
        let input = GenerationInput(
            character: character,
            chat: chat,
            chatMetadata: metadata,
            userName: "Alex",
            settings: settings,
            chatCompletion: oai,
            promptManager: PromptManagerState(settings: oai.raw)
        )

        let report = PromptInspector.inspect(input, services: makeServices(character: character, chat: chat))

        let depthPrompt = try #require(report.extensionPrompts.first { $0.key == ExtensionPrompts.Key.depthPrompt })
        #expect(depthPrompt.position == .inChat)
        #expect(depthPrompt.depth == 2)
        #expect(depthPrompt.role == "system")
        #expect(depthPrompt.content == "Stay sharp near Alex.")
        #expect(depthPrompt.tokens > 0)

        let note = try #require(report.extensionPrompts.first { $0.key == ExtensionPrompts.Key.authorsNote })
        #expect(note.position == .inChat)
        #expect(note.depth == 3)
        #expect(note.role == "system")
        #expect(note.content == "Keep the pacing tense.")

        let persona = try #require(report.extensionPrompts.first { $0.key == ExtensionPrompts.Key.personaDescription })
        #expect(persona.position == .inChat)
        #expect(persona.depth == 1)
        #expect(persona.role == "user")
        #expect(persona.content == "Alex wears a dark cloak.")
    }

    @Test func dryRunInspectionSurfacesBudgetExceededErrorAndSupportsGroups() throws {
        let character = try Self.seraphina()
        let chat = [
            ChatMessage(name: "Alex", isUser: true, text: String(repeating: "word ", count: 120)),
        ]
        let tightSettings = ChatCompletionSettings([
            "chat_completion_source": "custom",
            "custom_model": "gpt-4o",
            "openai_max_context": 600,
            "openai_max_tokens": 560,
        ])
        let tightInput = GenerationInput(
            character: character,
            chat: chat,
            chatMetadata: JSONObject(),
            userName: "Alex",
            settings: JSONObject(),
            chatCompletion: tightSettings,
            promptManager: PromptManagerState(settings: tightSettings.raw)
        )
        let tightReport = PromptInspector.inspect(tightInput, services: makeServices(character: character, chat: chat))
        #expect(tightReport.errorDescription != nil)
        #expect(tightReport.availableContextTokens == 40)

        let roomySettings = ChatCompletionSettings([
            "chat_completion_source": "custom",
            "custom_model": "gpt-4o",
            "openai_max_context": 16_000,
            "openai_max_tokens": 500,
        ])
        var groupInput = GenerationInput(
            character: character,
            chat: chat,
            chatMetadata: JSONObject(),
            userName: "Alex",
            settings: JSONObject(),
            chatCompletion: roomySettings,
            promptManager: PromptManagerState(settings: roomySettings.raw)
        )
        groupInput.isGroup = true
        groupInput.groupMembers = [("Seraphina", false), ("Lumen", false)]
        groupInput.groupMemberNames = ["Seraphina", "Lumen"]
        groupInput.groupOverrides = ["description": "Group-overridden character summary."]
        groupInput.groupDepthPrompts = [(prompt: "Group depth note.", depth: 2, role: "system")]
        groupInput.groupCharacters = [character]

        let groupReport = PromptInspector.inspect(groupInput, services: makeServices(character: character, chat: chat))
        #expect(groupReport.errorDescription == nil)
        #expect(groupReport.sections.contains { $0.identifier == "charDescription" && $0.content.contains("Group-overridden character summary.") })
        #expect(groupReport.extensionPrompts.contains { $0.key == ExtensionPrompts.Key.depthPrompt(index: 0) && $0.content == "Group depth note." })
    }
}
