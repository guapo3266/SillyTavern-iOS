import Foundation
import Testing
@testable import STCore

@Suite("Regex scripts match SillyTavern")
struct RegexScriptTests {
    /// Cases run through public/scripts/extensions/regex/engine.js by ios/Tools/golden/regex-scripts.mjs.
    private static let fixture: JSONValue = {
        let url = TestSupport.fixtures.appendingPathComponent("regex-scripts.json")
        return (try? JSON.parse(Data(contentsOf: url))) ?? .null
    }()

    /// The harness's macro stand-in: `{{char}}` (or the override), `{{user}}`,
    /// with the post-processing applied to each value.
    private func evaluator(macros: [String: String]) -> RegexScriptRunner.MacroEvaluator {
        { text, characterOverride, postProcess in
            RegexHelper.replace(#"\{\{([a-zA-Z]+)\}\}"#, in: text) { groups in
                let key = groups[1] ?? ""
                let post = postProcess ?? { $0 }
                if key == "char", let characterOverride, !characterOverride.isEmpty {
                    return post(characterOverride)
                }
                if let value = macros[key] {
                    return post(value)
                }
                return groups[0] ?? ""
            }
        }
    }

    @Test func casesFromSillyTavernsEngine() {
        let cases = Self.fixture["cases"]?.arrayValue ?? []
        #expect(cases.count > 40)
        for testCase in cases {
            var macros: [String: String] = [:]
            for (key, value) in testCase["macros"]?.objectValue?.entries ?? [] {
                macros[key] = value.stringValue
            }
            let scripts = (testCase["scripts"]?.arrayValue ?? []).compactMap(\.objectValue).map(RegexScript.init(raw:))
            let runner = RegexScriptRunner(scripts: scripts, evaluateMacros: evaluator(macros: macros))
            let options = testCase["options"]
            let placement = RegexPlacement(rawValue: testCase["placement"]?.intValue ?? 2) ?? .aiOutput
            let output = runner.apply(
                testCase["input"]?.stringValue ?? "",
                placement: placement,
                characterOverride: options?["characterOverride"]?.stringValue,
                isMarkdown: options?["isMarkdown"]?.boolValue ?? false,
                isPrompt: options?["isPrompt"]?.boolValue ?? false,
                isEdit: options?["isEdit"]?.boolValue ?? false,
                depth: options?["depth"]?.intValue
            )
            let expected = testCase["expected"]?.stringValue ?? ""
            #expect(output == expected, "\(testCase["name"]?.stringValue ?? "")")
        }
    }

    @Test func regexFromStringParsesSlashesAndFlags() throws {
        let withFlags = try #require(JSRegex(fromString: "/a.b/gi"))
        #expect(withFlags.source == "a.b")
        #expect(withFlags.flags == "gi")
        let bare = try #require(JSRegex(fromString: "a/b"))
        #expect(bare.flags.isEmpty)
        #expect(JSRegex(fromString: "/(open/") == nil)
        #expect(JSRegex(fromString: "/a/x") == nil, "x is a flag regexFromString accepts and RegExp rejects")
    }
}

@Suite("Reasoning")
struct ReasoningTests {
    private let deepSeek = ReasoningTemplate(name: "DeepSeek", prefix: "<think>\n", suffix: "\n</think>", separator: "\n\n")

    @Test func parsesALeadingBlock() throws {
        let parsed = try #require(ReasoningText.parse("  <think>\nPlan it.\n</think>\n\nThe answer.", template: deepSeek))
        #expect(parsed.reasoning == "Plan it.")
        #expect(parsed.content == "The answer.")
    }

    @Test func strictModeNeedsTheBlockFirst() throws {
        let strict = try #require(ReasoningText.parse("Hello <think>x</think>", template: .thinkXML))
        #expect(strict.reasoning.isEmpty)
        #expect(strict.content == "Hello <think>x</think>")
        let loose = try #require(ReasoningText.parse("Hello <think>x</think>", template: .thinkXML, strict: false))
        #expect(loose.reasoning == "x")
        #expect(loose.content == "Hello")
    }

    @Test func templatesWithoutDelimitersDoNotParse() {
        #expect(ReasoningText.parse("<think>x</think>", template: ReasoningTemplate(prefix: "", suffix: "", separator: "")) == nil)
    }

    @Test func formatWrapsReasoningBeforeContent() {
        let text = ReasoningText.format(reasoning: "why", content: "what", template: deepSeek) { $0 }
        #expect(text == "<think>\nwhy\n</think>\n\nwhat")
        #expect(ReasoningText.format(reasoning: "", content: "what", template: deepSeek) { $0 } == "what")
    }

    @Test func promptReasoningRespectsTheLimit() {
        var settings = ReasoningSettings(template: .thinkXML)
        settings.addToPrompts = true
        settings.maxAdditions = 1
        let reasoning = PromptReasoning(settings: settings) { $0 }
        #expect(reasoning.addToMessage("Newest", reasoning: "r1", isPrefix: false, duration: nil) == "<think>r1</think>\nNewest")
        #expect(reasoning.isLimitReached)
        #expect(reasoning.addToMessage("Older", reasoning: "r2", isPrefix: false, duration: nil) == "Older")
        #expect(reasoning.addToMessage("Any", reasoning: PromptReasoning.placeholder, isPrefix: true, duration: nil) == "Any")
    }

    @Test func continuedReasoningIsAnOpenPrefix() {
        let reasoning = PromptReasoning(settings: ReasoningSettings(template: .thinkXML)) { $0 }
        let text = reasoning.addToMessage("", reasoning: "half a thought", isPrefix: true, duration: 1500)
        #expect(text == "<think>half a thought")
        #expect(reasoning.prefixIncomplete)
        #expect(reasoning.prefixDuration == 1500)
        #expect(reasoning.removePrefix(text + " and more") == " and more")
    }

    @Test func extractsReasoningFromResponses() {
        let response: JSONValue = ["choices": [["message": ["content": "Hi", "reasoning_content": "Because.", "reasoning": "Other"]]]]
        #expect(ReasoningText.extract(from: response, source: "deepseek") == "Because.")
        #expect(ReasoningText.extract(from: response, source: "openrouter") == "Other")
        #expect(ReasoningText.extract(from: response, source: "custom") == "Because.")
        #expect(ReasoningText.extract(from: ["choices": []], source: "custom") == "")
    }

    @Test func settingsReadPowerUser() {
        let settings = ReasoningSettings(settings: ["power_user": ["reasoning": [
            "name": "DeepSeek", "prefix": "<think>\n", "suffix": "\n</think>", "separator": "\n\n",
            "auto_parse": true, "add_to_prompts": true, "max_additions": 3,
        ]]])
        #expect(settings.template == deepSeek)
        #expect(settings.autoParse)
        #expect(settings.addToPrompts)
        #expect(settings.maxAdditions == 3)
        #expect(ReasoningSettings(settings: JSONObject()).template == .thinkXML)
    }
}
