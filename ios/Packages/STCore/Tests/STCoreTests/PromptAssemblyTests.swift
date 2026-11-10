import Foundation
import Testing
@testable import STCore

/// The token rule the golden harness uses: a quarter of the UTF-16 length of the
/// message's values joined by blank lines, minus 2 unless `full`.
final class QuarterLengthCounter: ChatTokenCounting {
    func countMessage(_ fields: [(key: String, value: String)], full: Bool) -> Int {
        let length = fields.map(\.value).joined(separator: "\n\n").utf16.count
        let count = (length + 3) / 4
        return full ? count : count - 2
    }
}

@Suite("Chat Completion prompt assembly matches SillyTavern")
struct PromptAssemblyTests {
    /// Scenarios run through SillyTavern's own openai.js code by ios/Tools/golden/prompt-assembly.mjs.
    private static let assembly: JSONValue = {
        let url = TestSupport.fixtures.appendingPathComponent("prompt-assembly.json")
        return (try? JSON.parse(Data(contentsOf: url))) ?? .null
    }()

    private static let converters: JSONValue = {
        let url = TestSupport.fixtures.appendingPathComponent("prompt-converters.json")
        return (try? JSON.parse(Data(contentsOf: url))) ?? .null
    }()

    /// The harness's macro stand-in: `{{name}}` from dynamic macros, `{{original}}`,
    /// then the scenario's fixed values; anything else stays.
    static func substitute(macros: [String: String]) -> ChatCompletionEnvironment.Substitute {
        { text, original, dynamic in
            guard let text, !text.isEmpty else { return "" }
            return RegexHelper.replace(#"\{\{([a-zA-Z]+)\}\}"#, in: text) { groups in
                let key = groups[1] ?? ""
                if let value = dynamic[key] { return value }
                if key == "original" { return original ?? "" }
                return macros[key] ?? (groups[0] ?? "")
            }
        }
    }

    private func run(_ scenario: JSONValue) -> ChatCompletionResult {
        let oai = scenario["oai"]?.objectValue ?? JSONObject()
        let powerUser = scenario["powerUser"]
        let isGroup = scenario["group"]?.boolValue ?? false
        let userName = scenario["name1"]?.stringValue ?? ""
        let characterName = scenario["name2"]?.stringValue ?? ""
        let groupMembers = scenario["groupMembers"]?.arrayValue?.compactMap(\.stringValue) ?? []
        var macros: [String: String] = [:]
        for (key, value) in scenario["macros"]?.objectValue?.entries ?? [] {
            macros[key] = value.stringValue
        }

        let settings = ChatCompletionSettings(oai)
        var environment = ChatCompletionEnvironment(
            settings: settings,
            promptManager: PromptManagerState(settings: oai),
            counter: QuarterLengthCounter(),
            substitute: Self.substitute(macros: macros)
        )
        environment.isGroup = isGroup
        environment.personaDescription = powerUser?["persona_description"]?.stringValue ?? ""
        environment.personaDescriptionPosition = powerUser?["persona_description_position"]?.intValue ?? 0
        environment.pinExamples = powerUser?["pin_examples"]?.boolValue ?? false

        let source = scenario["input"]
        var input = ChatCompletionInput()
        input.charDescription = source?["charDescription"]?.stringValue ?? ""
        input.charPersonality = source?["charPersonality"]?.stringValue ?? ""
        input.scenario = source?["scenario"]?.stringValue ?? ""
        input.worldInfoBefore = source?["worldInfoBefore"]?.stringValue ?? ""
        input.worldInfoAfter = source?["worldInfoAfter"]?.stringValue ?? ""
        input.bias = source?["bias"]?.stringValue
        input.type = source?["type"]?.stringValue ?? "normal"
        input.quietPrompt = source?["quietPrompt"]?.stringValue
        input.cyclePrompt = source?["cyclePrompt"]?.stringValue
        input.systemPromptOverride = source?["systemPromptOverride"]?.stringValue
        input.jailbreakPromptOverride = source?["jailbreakPromptOverride"]?.stringValue

        let chat = (scenario["chat"]?.arrayValue ?? []).compactMap(\.objectValue).map(ChatMessage.init(raw:))
        input.messages = ChatHistoryFormatting.historyPrompts(
            from: chat,
            namesBehavior: settings.namesBehavior,
            isGroup: isGroup,
            userName: userName,
            defaultMediaDisplay: powerUser?["media_display"]?.stringValue ?? "list"
        )
        input.messageExamples = ChatHistoryFormatting.examplePrompts(
            from: scenario["mesExamples"]?.arrayValue?.compactMap(\.stringValue) ?? [],
            userName: userName,
            characterName: characterName,
            groupMemberNames: groupMembers,
            isGroup: isGroup
        )
        for prompt in scenario["extensionPrompts"]?.arrayValue ?? [] {
            input.extensionPrompts.set(prompt["key"]?.stringValue ?? "", ExtensionPrompt(
                value: prompt["value"]?.stringValue ?? "",
                position: Int(prompt["position"].jsNumber),
                depth: prompt["depth"].jsNumber,
                scan: prompt["scan"].isTruthy,
                role: Int(prompt["role"].coalesce(0).jsNumber)
            ))
        }

        let assembler = ChatCompletionAssembler(environment: environment)
        return assembler.assemble(input, dryRun: scenario["dryRun"]?.boolValue ?? false)
    }

    @Test func scenariosFromSillyTavernsCode() {
        let scenarios = Self.assembly["scenarios"]?.arrayValue ?? []
        #expect(scenarios.count >= 20)
        for scenario in scenarios {
            let name = scenario["name"]?.stringValue ?? ""
            let result = run(scenario)
            let expected = JSON.stringify(scenario["expected"] ?? .array([]), indent: 1)
            let actual = JSON.stringify(.array(result.messages.map(JSONValue.object)), indent: 1)
            #expect(actual == expected, "\(name)\nexpected:\n\(expected)\nactual:\n\(actual)")
            let budgetError = scenario["budgetError"]?.boolValue ?? false
            #expect((result.error != nil) == budgetError, "\(name): error \(String(describing: result.error))")
        }
    }

    @Test func postProcessingMatchesPromptConverters() {
        let cases = Self.converters["cases"]?.arrayValue ?? []
        #expect(cases.count >= 40)
        let names = PromptNames(charName: "Seraphina", userName: "Alex", groupNames: ["Lumen"])
        for testCase in cases {
            let input = (testCase["input"]?.arrayValue ?? []).compactMap(\.objectValue)
            let type = PromptProcessing(rawValue: testCase["type"]?.stringValue ?? "") ?? PromptProcessing.none
            let output = PromptConverters.postProcess(input, type: type, names: names)
            let label = "sample \(testCase["sample"]?.intValue ?? -1), type '\(type.rawValue)'"
            #expect(
                JSON.stringify(.array(output.map(JSONValue.object))) == JSON.stringify(testCase["expected"] ?? .null),
                "\(label)"
            )
            let prefixed = PromptConverters.addAssistantPrefix(output, property: "prefix")
            #expect(
                JSON.stringify(.array(prefixed.map(JSONValue.object))) == JSON.stringify(testCase["prefixed"] ?? .null),
                "\(label) with prefix"
            )
        }
    }

    @Test func namesAreSanitizedLikeTheOpenAIAPIWants() {
        #expect(PromptManagerState.isValidName("Seraphina_2"))
        #expect(!PromptManagerState.isValidName("Señor López"))
        #expect(!PromptManagerState.isValidName(""))
        #expect(PromptManagerState.sanitizeName("Señor López") == "Se_or_L_pez")
        #expect(PromptManagerState.sanitizeName("😀x") == "__x")
        #expect(PromptManagerState.sanitizeName(String(repeating: "a", count: 70)).count == 64)
    }

    @Test func worldInfoFormatOnlyFillsTheFirstSlot() {
        #expect(ChatCompletionAssembler.formatWorldInfo("lore", format: "{0}") == "lore")
        #expect(ChatCompletionAssembler.formatWorldInfo("lore", format: "[{0}] {1} {00}") == "[lore] {1} {00}")
        #expect(ChatCompletionAssembler.formatWorldInfo("lore", format: "  ") == "lore")
        #expect(ChatCompletionAssembler.formatWorldInfo("", format: "{0}") == "")
    }

    @Test func promptManagerFillsMissingDefaults() {
        let settings: JSONObject = [
            "prompts": [["identifier": "main", "role": "system", "content": "Custom main", "system_prompt": true]],
            "prompt_order": [["character_id": 100001, "order": [["identifier": "main", "enabled": true], ["identifier": "gone", "enabled": true]]]],
        ]
        let state = PromptManagerState(settings: settings)
        #expect(state.prompts.count == PromptManagerState.defaultPrompts.count)
        #expect(state.prompt(withIdentifier: "main")?["content"]?.stringValue == "Custom main")
        #expect(state.order.map(\.identifier) == ["main"])
        #expect(!state.isDisabled("main"))
        #expect(!state.isDisabled("jailbreak"))

        let empty = PromptManagerState(settings: JSONObject())
        #expect(empty.order == PromptManagerState.defaultOrder)
        #expect(empty.isDisabled("enhanceDefinitions"))
    }

    @Test func extensionPromptsSortByKeyAndFilterByDepthAndRole() {
        var prompts = ExtensionPrompts()
        prompts.set("b", value: "  second  ", position: .inChat, depth: 2, role: 0)
        prompts.set("a", value: "first", position: .inChat, depth: 2, role: 0)
        prompts.set("c", value: "other role", position: .inChat, depth: 2, role: 1)
        prompts.set("d", value: "other depth", position: .inChat, depth: 3, role: 0)
        prompts.set("10", value: "numeric key", position: .inPrompt, depth: 0)
        prompts.set("2", value: "numeric key", position: .inPrompt, depth: 0)
        let joined = prompts.prompt(position: .inChat, depth: 2, role: 0, wrap: false) { $0.uppercased() }
        #expect(joined == "FIRST\nSECOND")
        #expect(prompts.prompt(position: .inChat, depth: 2, role: 0) { $0 } == "\nfirst\nsecond\n")
        #expect(prompts.objectKeyOrder == ["2", "10", "b", "a", "c", "d"])
        #expect(prompts.inChatDepths == [2, 3])
    }
}
