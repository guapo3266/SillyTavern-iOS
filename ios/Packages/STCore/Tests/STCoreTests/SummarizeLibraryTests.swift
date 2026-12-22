import Foundation
import Testing
@testable import STCore

@Suite("Summarize library")
struct SummarizeLibraryTests {
    @Test func settingsDefaultsLegacyAliasesAndUnknownFieldPreservation() {
        let defaults = SummarizeSettings()
        #expect(defaults.enabled == false)
        #expect(defaults.frozen == false)
        #expect(defaults.template == "Summary: {{summary}}")
        #expect(defaults.prompt == SummarizeSettings.defaultPrompt)
        #expect(defaults.position == .inPrompt)
        #expect(defaults.depth == 2)
        #expect(defaults.role == .system)
        #expect(defaults.scan == false)
        #expect(defaults.autoInterval == 10)
        #expect(defaults.maxMessages == 0)
        #expect(defaults.maxWords == 200)

        var settings: JSONObject = [
            "extension_settings": .object([
                "other_extension": .bool(true),
                "memory": .object([
                    "memoryFrozen": .bool(true),
                    "promptInterval": .number(6),
                    "maxMessagesPerRequest": .number(12),
                    "promptWords": .number(150),
                    "role": .string("assistant"),
                    "position": .number(1),
                    "depth": .number(4),
                    "scan": .bool(true),
                    "source": .string("main"),
                    "custom_preserve": .string("keep-value"),
                ]),
            ]),
        ]

        var parsed = SummarizeSettings(settings: settings)
        #expect(parsed.enabled == true)
        #expect(parsed.frozen == true)
        #expect(parsed.autoInterval == 6)
        #expect(parsed.maxMessages == 12)
        #expect(parsed.maxWords == 150)
        #expect(parsed.role == .assistant)
        #expect(parsed.position == .inChat)
        #expect(parsed.depth == 4)
        #expect(parsed.scan == true)

        parsed.enabled = false
        parsed.frozen = false
        parsed.template = "[Memory: {{summary}}]"
        parsed.autoInterval = 8
        parsed.apply(to: &settings)

        let memoryObj = settings["extension_settings"]?["memory"]?.objectValue
        #expect(memoryObj?["source"]?.stringValue == "main")
        #expect(memoryObj?["custom_preserve"]?.stringValue == "keep-value")
        #expect(memoryObj?["memoryFrozen"]?.boolValue == false)
        #expect(settings["extension_settings"]?["other_extension"]?.boolValue == true)

        let reparsed = SummarizeSettings(settings: settings)
        #expect(reparsed.enabled == false)
        #expect(reparsed.frozen == false)
        #expect(reparsed.template == "[Memory: {{summary}}]")
        #expect(reparsed.autoInterval == 8)
    }

    @Test func chatMetadataAndPerMessageHistorySyncAndRestore() {
        var metadata = JSONObject()
        let msg0 = ChatMessage(name: "User", isUser: true, text: "We arrive at the tavern.")
        var msg1 = ChatMessage(name: "Innkeeper", isUser: false, text: "Welcome travelers.")
        msg1.extra = ["memory": .string("They reached the tavern.")]
        var chat = [msg0, msg1]

        // Falls back to extra["memory"] when chat_metadata["memory"] is absent.
        #expect(SummarizeLibrary.currentSummary(in: metadata, chat: chat) == "They reached the tavern.")
        #expect(SummarizeLibrary.lastSummarizedCount(in: chat) == 2)

        // Recording new summary stamps both chat_metadata["memory"] and target message extra["memory"].
        let msg2 = ChatMessage(name: "User", isUser: true, text: "A dragon attacks!")
        let msg3 = ChatMessage(name: "Innkeeper", isUser: false, text: "Take cover!")
        chat.append(contentsOf: [msg2, msg3])

        SummarizeLibrary.recordSummary("The tavern is attacked by a dragon.", in: &metadata, chat: &chat)
        #expect(metadata["memory"]?.stringValue == "The tavern is attacked by a dragon.")
        #expect(chat[2].extra["memory"]?.stringValue == "The tavern is attacked by a dragon.")
        #expect(SummarizeLibrary.lastSummarizedCount(in: chat) == 3)

        // Manual override in metadata takes precedence; restoring pops latest checkpoint back to earlier one.
        SummarizeLibrary.setSummary("Edited summary", in: &metadata)
        #expect(SummarizeLibrary.currentSummary(in: metadata, chat: chat) == "Edited summary")

        let restored = SummarizeLibrary.restorePreviousSummary(in: &metadata, chat: &chat)
        #expect(restored == "They reached the tavern.")
        #expect(metadata["memory"]?.stringValue == "They reached the tavern.")
        #expect(chat[2].extra["memory"] == nil)

        let cleared = SummarizeLibrary.restorePreviousSummary(in: &metadata, chat: &chat)
        #expect(cleared == "")
        #expect(metadata["memory"]?.stringValue == "")
    }

    @Test func extensionPromptFormattingAndAutoSummarizeThresholds() {
        var settings = SummarizeSettings()
        settings.enabled = false
        settings.position = .inChat
        settings.depth = 3
        settings.role = .assistant
        settings.scan = true
        settings.template = "Context for {{char}} ({{words}} words): {{summary}}"
        settings.maxWords = 150

        // Disabled settings emit empty ExtensionPrompt and never auto-summarize.
        let disabledPrompt = SummarizeLibrary.extensionPrompt(summary: "Key fact", settings: settings)
        #expect(disabledPrompt.value == "")
        #expect(!SummarizeLibrary.shouldAutoSummarize(messageCount: 20, lastSummarizedCount: 0, settings: settings))

        // Enabled injects templated prompt with macro substitution.
        settings.enabled = true
        let activePrompt = SummarizeLibrary.extensionPrompt(
            summary: "Alice found the {{unknown_macro_literal}} key.",
            settings: settings,
            substitute: { $0.replacingOccurrences(of: "{{char}}", with: "Alice") }
        )
        #expect(SummarizeLibrary.promptKey == "1_memory")
        #expect(activePrompt.value == "Context for Alice (150 words): Alice found the {{unknown_macro_literal}} key.")
        #expect(activePrompt.position == ExtensionPromptPosition.inChat.rawValue)
        #expect(activePrompt.depth == 3)
        #expect(activePrompt.role == ExtensionPromptRole.assistant.rawValue)
        #expect(activePrompt.scan == true)

        // Auto-summarize boundary checks.
        settings.autoInterval = 5
        #expect(!SummarizeLibrary.shouldAutoSummarize(messageCount: 4, lastSummarizedCount: 0, settings: settings))
        #expect(SummarizeLibrary.shouldAutoSummarize(messageCount: 5, lastSummarizedCount: 0, settings: settings))
        #expect(!SummarizeLibrary.shouldAutoSummarize(messageCount: 8, lastSummarizedCount: 5, settings: settings))
        #expect(SummarizeLibrary.shouldAutoSummarize(messageCount: 10, lastSummarizedCount: 5, settings: settings))
        #expect(!SummarizeLibrary.shouldAutoSummarize(messageCount: 3, lastSummarizedCount: 5, settings: settings))

        settings.frozen = true
        #expect(!SummarizeLibrary.shouldAutoSummarize(messageCount: 10, lastSummarizedCount: 0, settings: settings))

        settings.frozen = false
        settings.autoInterval = 0
        #expect(!SummarizeLibrary.shouldAutoSummarize(messageCount: 10, lastSummarizedCount: 0, settings: settings))
    }

    @Test func summarizationMessagesWindowingTokenBudgetAndThinkStripping() {
        var m0 = ChatMessage(name: "User", isUser: true, text: "Opening line")
        m0.extra = ["memory": .string("Earlier summary.")]
        var m1 = ChatMessage(name: "Narrator", isUser: false, text: "Hidden note")
        m1.isSystem = true
        let m2 = ChatMessage(name: "Alice", isUser: false, text: "Turn two for {{user}}.")
        let m3 = ChatMessage(name: "User", isUser: true, text: "Turn three.")
        let m4 = ChatMessage(name: "Alice", isUser: false, text: "Turn four very long trailing message.")
        let chat = [m0, m1, m2, m3, m4]

        var settings = SummarizeSettings(
            enabled: true,
            prompt: "Summarize in <= {{words}} words for {{user}}.",
            maxMessages: 2,
            maxWords: 80
        )

        let turns = SummarizeLibrary.buildSummarizationMessages(
            chat: chat,
            existingSummary: "Earlier summary.",
            settings: settings,
            substitute: { $0.replacingOccurrences(of: "{{user}}", with: "Bob") }
        )
        #expect(turns.count == 2)
        #expect(turns[0].role == .system)
        #expect(turns[0].content == "Summarize in <= 80 words for Bob.")
        #expect(turns[1].role == .user)
        // Starts after m0 checkpoint, skips system m1, caps at maxMessages = 2 (m2 & m3).
        #expect(turns[1].content.contains("Earlier summary."))
        #expect(turns[1].content.contains("Alice:\nTurn two for Bob."))
        #expect(turns[1].content.contains("User:\nTurn three."))
        #expect(!turns[1].content.contains("Hidden note"))
        #expect(!turns[1].content.contains("Turn four"))

        // Token budget trim stops before exceeding limit while preserving at least first entry.
        settings.maxMessages = 0
        let budgeted = SummarizeLibrary.buildSummarizationMessages(
            chat: chat,
            existingSummary: "Earlier summary.",
            settings: settings,
            maxContextTokens: 120,
            countTokens: { $0.count }
        )
        #expect(budgeted.count == 2)
        #expect(!budgeted[1].content.contains("Turn four"))

        // Response cleaner strips <think>...</think> reasoning blocks.
        let cleaned = SummarizeLibrary.cleanSummarizedResponse("  <think>internal plan</think>\nAlice and Bob explored the ruins.  ")
        #expect(cleaned == "Alice and Bob explored the ruins.")
    }
}
