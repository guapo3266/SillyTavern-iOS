import Foundation
import Testing
@testable import STCore

@Suite("Macro engine matches SillyTavern")
struct MacroEngineTests {
    /// Cases extracted from tests/frontend/MacroEngine.e2e.js by ios/Tools/golden/macro-cases.mjs.
    private static let fixture: JSONValue = {
        let url = TestSupport.fixtures.appendingPathComponent("macro-engine-cases.json")
        return (try? JSON.parse(Data(contentsOf: url))) ?? .null
    }()

    private func makeEnvironment(_ input: String, variables: JSONValue?) -> MacroEnvironment {
        let state = MacroState()
        state.chatID = "test-chat"
        for (name, value) in variables?["local"]?.objectValue?.entries ?? [] {
            state.localVariables.set(name, value)
        }
        for (name, value) in variables?["global"]?.objectValue?.entries ?? [] {
            state.globalVariables.set(name, value)
        }
        let env = MacroEnvironment(content: input, state: state)
        env.user = "User"
        env.char = "Character"
        // No group chat: {{group}} is the character, {{notChar}} the user.
        env.group = "Character"
        env.groupNotMuted = "Character"
        env.notChar = "User"
        return env
    }

    @Test func casesFromSillyTavernsTestSuite() {
        let engine = MacroEngine.standard()
        let cases = Self.fixture["cases"]?.arrayValue ?? []
        #expect(cases.count > 250)

        var failures: [String] = []
        for testCase in cases {
            let input = testCase["input"]?.stringValue ?? ""
            let expected = testCase["expected"]?.stringValue ?? ""
            let kind = testCase["kind"]?.stringValue ?? "toBe"
            let env = makeEnvironment(input, variables: testCase["variables"])
            let output = engine.evaluate(input, env: env)
            let passed = kind == "toBe" ? output == expected : output != expected
            if !passed {
                let name = testCase["name"]?.stringValue ?? ""
                failures.append("• \(name)\n    input:    \(JSON.stringify(.string(input)))\n    expected: \(kind == "toBe" ? "" : "not ")\(JSON.stringify(.string(expected)))\n    actual:   \(JSON.stringify(.string(output)))")
            }
        }
        #expect(failures.isEmpty, "\(failures.count) of \(cases.count) cases differ:\n\(failures.prefix(60).joined(separator: "\n"))")
    }

    @Test func pickIsDeterministicPerPosition() {
        let engine = MacroEngine.standard()
        let input = "{{pick::a::b::c::d::e::f}} {{pick::a::b::c::d::e::f}}"
        let first = engine.evaluate(input, env: makeEnvironment(input, variables: nil))
        let second = engine.evaluate(input, env: makeEnvironment(input, variables: nil))
        #expect(first == second)
    }

    @Test func seedRandomMatchesTheJavaScriptPackage() {
        // Values printed by `require('seedrandom')('hello')()` and friends.
        var hello = SeedRandom(seed: "hello")
        #expect(hello.nextDouble() == 0.5463663768140734)
        #expect(hello.nextDouble() == 0.4397379377059223)
        var number = SeedRandom(seed: "123456")
        #expect(number.nextDouble() == 0.56277354784758)
    }

    @Test func stringHashMatchesGetStringHash() {
        // Values printed by getStringHash() in public/scripts/utils.js.
        #expect(STHash.stringHash("") == 3_338_908_027_751_811)
        #expect(STHash.stringHash("hello") == 4_625_896_200_565_286)
        #expect(STHash.stringHash("Añá 😀") == 6_920_691_475_021_376)
    }

    @Test func variablesFollowSillyTavernsConversions() {
        let scope = VariableScope()
        scope.set("n", "5")
        #expect(scope.get("n") == 5)
        #expect(scope.add("n", "2") == 7)
        #expect(scope.add("text", "abc") == "abc")
        #expect(scope.add("text", "def") == "abcdef")
        scope.set("list", "[1,2]")
        scope.add("list", "x")
        #expect(scope.get("list") == #"[1,2,"x"]"#)
        scope.set("obj", "v", index: "key")
        #expect(scope.get("obj") == #"{"key":"v"}"#)
        #expect(scope.get("obj", index: "key") == "v")
        scope.set("arr", "z", index: "2")
        #expect(scope.get("arr") == #"[null,null,"z"]"#)
        #expect(scope.get("missing") == "")
        #expect(scope.get("spaces").isTruthy == false)
        scope.set("spaces", "   ")
        #expect(scope.get("spaces") == "   ")
    }

    @Test func momentFormats() {
        let date = Date(timeIntervalSince1970: 1_762_689_600) // 2025-11-09 12:00:00 UTC, a Sunday
        let utc = TimeZone(identifier: "UTC")!
        #expect(MomentFormat.format(date, "LT", timeZone: utc) == "12:00 PM")
        #expect(MomentFormat.format(date, "LL", timeZone: utc) == "November 9, 2025")
        #expect(MomentFormat.format(date, "dddd", timeZone: utc) == "Sunday")
        #expect(MomentFormat.format(date, "YYYY-MM-DD [at] HH:mm", timeZone: utc) == "2025-11-09 at 12:00")
        #expect(MomentFormat.humanize(milliseconds: 3 * 3_600_000) == "3 hours")
        #expect(MomentFormat.humanize(milliseconds: 10_000) == "a few seconds")
        #expect(MomentFormat.humanize(milliseconds: -2 * 86_400_000, withSuffix: true) == "2 days ago")
    }

    @Test func originalMacroSurvivesWhenUnsetAndConsumesOnceWhenSet() {
        let engine = MacroEngine.standard()
        let withoutOriginal = makeEnvironment("{{original}}\n\nHello {{char}}", variables: nil)
        #expect(engine.evaluate("{{original}}\n\nHello {{char}}", env: withoutOriginal) == "{{original}}\n\nHello Character")

        let withOriginal = makeEnvironment("{{original}} / {{original}} / {{char}}", variables: nil)
        withOriginal.setOriginal("Preset prompt")
        #expect(engine.evaluate("{{original}} / {{original}} / {{char}}", env: withOriginal) == "Preset prompt /  / Character")

        let withEmptyOriginal = makeEnvironment("{{original}}kept", variables: nil)
        withEmptyOriginal.setOriginal("")
        #expect(engine.evaluate("{{original}}kept", env: withEmptyOriginal) == "kept")
    }
}
