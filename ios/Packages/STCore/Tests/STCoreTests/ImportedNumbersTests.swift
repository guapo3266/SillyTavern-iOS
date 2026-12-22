import Foundation
import Testing
@testable import STCore

/// Imported cards, scripts and presets can hold any number; `Int(_:)` traps on `1e30`.
@Suite("Huge imported numbers")
struct ImportedNumbersTests {
    @Test func hugeNumbersAreBoundedInsteadOfTrapping() {
        let card: JSONObject = ["data": ["extensions": ["depth_prompt": ["prompt": "x", "depth": 1e30]]]]
        #expect(TavernCharacter(avatar: "a.png", card: card, rawJSON: "").depthPrompt.depth == 1_000_000_000)

        var script = RegexScript(name: "s", findRegex: "a")
        script.raw["substituteRegex"] = 1e30
        #expect(script.substituteRegex == 1_000_000_000)

        let reasoning = ReasoningSettings(settings: ["power_user": ["reasoning": ["max_additions": 1e30]]])
        #expect(reasoning.maxAdditions == 1_000_000_000)
    }
}
