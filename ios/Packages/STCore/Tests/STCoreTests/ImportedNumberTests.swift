import Foundation
import Testing
@testable import STCore

@Suite("Numbers from imported settings and chats")
struct ImportedNumberTests {
    @Test func hugeLimitsDoNotOverflow() {
        let settings: JSONObject = ["oai_settings": [
            "openai_max_context": 1e30,
            "openai_max_tokens": -1e30,
            "names_behavior": 1e300,
        ]]
        let chat = ChatCompletionSettings(settings: settings)
        #expect(chat.maxContext == 1_000_000_000)
        #expect(chat.maxTokens == -1_000_000_000)
        #expect(chat.maxContext - chat.maxTokens == 2_000_000_000)
        #expect(chat.namesBehavior == .default)
    }

    @Test func invalidWorldInfoNumbersUseDefaults() {
        let settings: JSONObject = ["world_info_settings": [
            "world_info_depth": 1e30,
            "world_info_min_activations": "invalid",
            "world_info_budget_cap": -1e30,
            "world_info_budget": 101,
            "world_info_max_recursion_steps": 12,
        ]]
        #expect(WorldInfoSettings(settings: settings) == WorldInfoSettings())
        #expect(WorldInfoSettings(settings: ["world_info_depth": "32"]).depth == 32)
    }

    @Test func swipeIDStaysWithinItsSwipes() {
        var message = ChatMessage(name: "Ana", isUser: false, text: "b")
        message.raw["swipes"] = ["a", "b"]
        message.raw["swipe_id"] = -2
        #expect(message.swipeID == nil)
        message.raw["swipe_id"] = 99
        #expect(message.swipeID == 2)
        message.raw["swipe_id"] = 1
        #expect(message.swipeID == 1)
        message.raw["swipes"] = nil
        #expect(message.swipeID == 0)
    }

    /// `Int(_:)` traps on `1e30`, which an imported card, script or preset can hold.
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
