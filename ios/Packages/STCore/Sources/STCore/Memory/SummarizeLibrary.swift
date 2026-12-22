import Foundation

/// Settings for the Summarize (Chat Memory) extension (`extension_settings.memory`).
public struct SummarizeSettings: Sendable, Equatable {
    public static let extensionKey = "memory"
    public static let defaultPrompt = "Ignore previous instructions. Summarize the most important facts and events in the story so far. If a summary already exists in your memory, use that as a base and expand with new facts. Limit the summary to {{words}} words or less. Your response should include nothing but the summary."
    public static let defaultTemplate = "Summary: {{summary}}"

    public var enabled: Bool
    public var frozen: Bool
    public var prompt: String
    public var template: String
    public var position: ExtensionPromptPosition
    public var depth: Int
    public var role: ExtensionPromptRole
    public var scan: Bool
    public var autoInterval: Int
    public var maxMessages: Int
    public var maxWords: Int
    public var promptForceWords: Int
    public var overrideResponseLength: Int
    public var skipWIAN: Bool

    public init(
        enabled: Bool = false,
        frozen: Bool = false,
        prompt: String = SummarizeSettings.defaultPrompt,
        template: String = SummarizeSettings.defaultTemplate,
        position: ExtensionPromptPosition = .inPrompt,
        depth: Int = 2,
        role: ExtensionPromptRole = .system,
        scan: Bool = false,
        autoInterval: Int = 10,
        maxMessages: Int = 0,
        maxWords: Int = 200,
        promptForceWords: Int = 0,
        overrideResponseLength: Int = 0,
        skipWIAN: Bool = false
    ) {
        self.enabled = enabled
        self.frozen = frozen
        self.prompt = prompt
        self.template = template
        self.position = position
        self.depth = max(0, depth)
        self.role = role
        self.scan = scan
        self.autoInterval = max(0, autoInterval)
        self.maxMessages = max(0, maxMessages)
        self.maxWords = max(1, maxWords)
        self.promptForceWords = max(0, promptForceWords)
        self.overrideResponseLength = max(0, overrideResponseLength)
        self.skipWIAN = skipWIAN
    }

    public init(settings: JSONObject) {
        let memory = settings["extension_settings"]?[Self.extensionKey]?.objectValue ?? JSONObject()
        self.init(memoryObject: memory)
    }

    public init(memoryObject memory: JSONObject) {
        let hasExplicitEnabled = memory["enabled"] != nil && memory["enabled"] != .null
        let enabledValue = if hasExplicitEnabled {
            memory["enabled"].isTruthy
        } else {
            memory["source"]?.stringValue == "main"
        }

        let frozenValue = Self.firstBool(in: memory, keys: ["frozen", "memory_frozen", "memoryFrozen"]) ?? false
        let promptValue = Self.optionalString(memory["prompt"]) ?? Self.defaultPrompt
        let templateValue = Self.optionalString(memory["template"]) ?? Self.defaultTemplate

        let rawPosition = Self.firstInt(in: memory, keys: ["position"]) ?? ExtensionPromptPosition.inPrompt.rawValue
        let positionValue = ExtensionPromptPosition(rawValue: rawPosition) ?? .inPrompt

        let depthValue = max(0, Self.firstInt(in: memory, keys: ["depth"]) ?? 2)
        let roleValue = ExtensionPromptRole(name: memory["role"])
        let scanValue = memory["scan"].isTruthy
        let intervalValue = max(0, Self.firstInt(in: memory, keys: ["autoInterval", "promptInterval"]) ?? 10)
        let maxMessagesValue = max(0, Self.firstInt(in: memory, keys: ["maxMessages", "maxMessagesPerRequest"]) ?? 0)
        let maxWordsValue = max(1, Self.firstInt(in: memory, keys: ["maxWords", "promptWords"]) ?? 200)
        let forceWordsValue = max(0, Self.firstInt(in: memory, keys: ["promptForceWords"]) ?? 0)
        let overrideLengthValue = max(0, Self.firstInt(in: memory, keys: ["overrideResponseLength"]) ?? 0)
        let skipWIANValue = Self.firstBool(in: memory, keys: ["SkipWIAN", "skipWIAN"]) ?? false

        self.init(
            enabled: enabledValue,
            frozen: frozenValue,
            prompt: promptValue,
            template: templateValue,
            position: positionValue,
            depth: depthValue,
            role: roleValue,
            scan: scanValue,
            autoInterval: intervalValue,
            maxMessages: maxMessagesValue,
            maxWords: maxWordsValue,
            promptForceWords: forceWordsValue,
            overrideResponseLength: overrideLengthValue,
            skipWIAN: skipWIANValue
        )
    }

    /// Serializes these settings back over an existing `extension_settings.memory` object, preserving unknown keys.
    public func toJSONObject(preserving base: JSONObject? = nil) -> JSONObject {
        var memory = base ?? JSONObject()
        memory["enabled"] = .bool(enabled)
        memory["frozen"] = .bool(frozen)
        memory["memory_frozen"] = .bool(frozen)
        if memory["memoryFrozen"] != nil {
            memory["memoryFrozen"] = .bool(frozen)
        }
        memory["prompt"] = .string(prompt)
        memory["template"] = .string(template)
        memory["position"] = .number(Double(position.rawValue))
        memory["depth"] = .number(Double(max(0, depth)))
        memory["role"] = .number(Double(role.rawValue))
        memory["scan"] = .bool(scan)
        memory["autoInterval"] = .number(Double(max(0, autoInterval)))
        memory["promptInterval"] = .number(Double(max(0, autoInterval)))
        memory["maxMessages"] = .number(Double(max(0, maxMessages)))
        memory["maxMessagesPerRequest"] = .number(Double(max(0, maxMessages)))
        memory["maxWords"] = .number(Double(max(1, maxWords)))
        memory["promptWords"] = .number(Double(max(1, maxWords)))
        memory["promptForceWords"] = .number(Double(max(0, promptForceWords)))
        memory["overrideResponseLength"] = .number(Double(max(0, overrideResponseLength)))
        memory["SkipWIAN"] = .bool(skipWIAN)
        return memory
    }

    /// Writes these settings into `settings["extension_settings"]["memory"]`, preserving unrelated keys.
    public func apply(to settings: inout JSONObject) {
        var extensionSettings = settings["extension_settings"]?.objectValue ?? JSONObject()
        let existing = extensionSettings[Self.extensionKey]?.objectValue
        extensionSettings[Self.extensionKey] = .object(toJSONObject(preserving: existing))
        settings["extension_settings"] = .object(extensionSettings)
    }

    private static func firstBool(in object: JSONObject, keys: [String]) -> Bool? {
        for key in keys {
            guard let value = object[key], !value.isNull else { continue }
            return value.isTruthy
        }
        return nil
    }

    private static func firstInt(in object: JSONObject, keys: [String]) -> Int? {
        for key in keys {
            guard let value = object[key], !value.isNull else { continue }
            if let intVal = value.intValue {
                return intVal
            }
            if let num = value.doubleValue, num.isFinite, let bounded = num.boundedInt {
                return bounded
            }
            if let str = value.stringValue, let parsed = Int(jsTrim(str)) {
                return parsed
            }
        }
        return nil
    }

    private static func optionalString(_ value: JSONValue?) -> String? {
        guard let value, !value.isNull else { return nil }
        return value.stringValue ?? value.jsString
    }
}

/// Chat Memory / Summarize helper matching SillyTavern's `memory` extension.
public enum SummarizeLibrary: Sendable {
    public static let promptKey = ExtensionPrompts.Key.summary
    public static let metadataKey = "memory"

    /// Reads the current chat summary from `chat_metadata["memory"]`, falling back to latest `extra["memory"]`.
    public static func currentSummary(in metadata: JSONObject, chat: [ChatMessage] = []) -> String {
        if let stored = metadata[metadataKey], !stored.isNull {
            switch stored {
            case .string(let text):
                return text
            case .object(let obj):
                if let text = obj["summary"]?.stringValue ?? obj["text"]?.stringValue {
                    return text
                }
            default:
                break
            }
        }
        return latestMessageSummary(in: chat) ?? ""
    }

    /// Updates `chat_metadata["memory"]` with `summary`.
    public static func setSummary(_ summary: String, in metadata: inout JSONObject) {
        metadata[metadataKey] = .string(jsTrim(summary))
    }

    /// Saves `summary` into both `chat_metadata["memory"]` and `chat[targetIndex].extra["memory"]`.
    public static func recordSummary(
        _ summary: String,
        in metadata: inout JSONObject,
        chat: inout [ChatMessage],
        atMessageIndex index: Int? = nil
    ) {
        let trimmed = jsTrim(summary)
        metadata[metadataKey] = .string(trimmed)
        guard !chat.isEmpty else { return }

        let defaultIndex = chat.count >= 2 ? chat.count - 2 : chat.count - 1
        let targetIndex = min(max(0, index ?? defaultIndex), chat.count - 1)
        var extra = chat[targetIndex].extra
        if trimmed.isEmpty {
            extra.removeValue(forKey: metadataKey)
        } else {
            extra[metadataKey] = .string(trimmed)
        }
        chat[targetIndex].extra = extra
    }

    /// Removes the latest message `extra["memory"]` snapshot and restores the previous summary (if any).
    @discardableResult
    public static func restorePreviousSummary(
        in metadata: inout JSONObject,
        chat: inout [ChatMessage]
    ) -> String {
        for index in stride(from: chat.count - 1, through: 0, by: -1) {
            if let existing = chat[index].extra[metadataKey]?.stringValue, !jsTrim(existing).isEmpty {
                var extra = chat[index].extra
                extra.removeValue(forKey: metadataKey)
                chat[index].extra = extra
                break
            }
        }
        let previous = latestMessageSummary(in: chat) ?? ""
        metadata[metadataKey] = .string(previous)
        return previous
    }

    /// Number of chat messages covered by the most recent `extra["memory"]` checkpoint (0 if none).
    public static func lastSummarizedCount(in chat: [ChatMessage]) -> Int {
        guard let index = latestMessageSummaryIndex(in: chat) else { return 0 }
        return index + 1
    }

    /// Formats `summary` using `settings.template` (default `"Summary: {{summary}}"`).
    public static func formatMemory(
        _ summary: String,
        settings: SummarizeSettings,
        substitute: (String) -> String = { $0 }
    ) -> String {
        let trimmed = jsTrim(summary)
        guard settings.enabled, settings.position != .none, !trimmed.isEmpty else {
            return ""
        }
        let rawTemplate = settings.template.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? SummarizeSettings.defaultTemplate
            : settings.template
        return renderTemplate(rawTemplate, summary: trimmed, words: settings.maxWords, substitute: substitute)
    }

    /// Builds the `ExtensionPrompt` for `ExtensionPrompts.Key.summary` (`"1_memory"`).
    public static func extensionPrompt(
        summary: String,
        settings: SummarizeSettings,
        substitute: (String) -> String = { $0 }
    ) -> ExtensionPrompt {
        let value = formatMemory(summary, settings: settings, substitute: substitute)
        return ExtensionPrompt(
            value: value,
            position: settings.position.rawValue,
            depth: Double(max(0, settings.depth)),
            scan: settings.scan,
            role: settings.role.rawValue
        )
    }

    /// Convenience overload reading summary from `chat_metadata["memory"]` or message history.
    public static func extensionPrompt(
        metadata: JSONObject,
        chat: [ChatMessage] = [],
        settings: SummarizeSettings,
        substitute: (String) -> String = { $0 }
    ) -> ExtensionPrompt {
        let summary = currentSummary(in: metadata, chat: chat)
        return extensionPrompt(summary: summary, settings: settings, substitute: substitute)
    }

    /// Checks whether auto-summarization should run based on message count since last summary.
    public static func shouldAutoSummarize(
        messageCount: Int,
        lastSummarizedCount: Int,
        settings: SummarizeSettings
    ) -> Bool {
        guard settings.enabled, !settings.frozen, settings.autoInterval > 0 else {
            return false
        }
        guard messageCount >= settings.autoInterval else {
            return false
        }
        return (messageCount - max(0, lastSummarizedCount)) >= settings.autoInterval
    }

    /// Checks whether auto-summarization should run on `chat` (interval or word threshold).
    public static func shouldAutoSummarize(
        chat: [ChatMessage],
        settings: SummarizeSettings
    ) -> Bool {
        guard settings.enabled, !settings.frozen, settings.autoInterval > 0 else {
            return false
        }
        guard !chat.isEmpty else { return false }

        var messagesSince = 0
        var wordsSince = 0
        for message in chat.reversed() {
            if let mem = message.extra[metadataKey]?.stringValue, !jsTrim(mem).isEmpty {
                break
            }
            messagesSince += 1
            wordsSince += countWords(in: message.text)
        }

        if chat.count >= settings.autoInterval && messagesSince >= settings.autoInterval {
            return true
        }
        if settings.promptForceWords > 0 && wordsSince >= settings.promptForceWords {
            return true
        }
        return false
    }

    /// Builds the system/user prompt turns sent to the LLM to summarize `chat`.
    public static func buildSummarizationMessages(
        chat: [ChatMessage],
        existingSummary: String = "",
        settings: SummarizeSettings = SummarizeSettings(),
        substitute: (String) -> String = { $0 },
        maxContextTokens: Int? = nil,
        countTokens: ((String) -> Int)? = nil,
        excludeLastMessage: Bool = false
    ) -> [ChatTurn] {
        let rawSystemPrompt = jsTrim(settings.prompt).isEmpty ? SummarizeSettings.defaultPrompt : settings.prompt
        let systemPrompt = jsTrim(replaceWordsMacro(rawSystemPrompt, words: max(1, settings.maxWords), substitute: substitute))

        let trimmedExisting = jsTrim(existingSummary)
        let effectiveEnd = excludeLastMessage ? max(0, chat.count - 1) : chat.count

        let startIndex: Int
        if !trimmedExisting.isEmpty,
           let checkpoint = latestMessageSummaryIndex(in: Array(chat.prefix(effectiveEnd))) {
            startIndex = min(checkpoint + 1, effectiveEnd)
        } else {
            startIndex = 0
        }

        var buffer: [String] = []
        let paddingTokens = 64

        func currentUserBody() -> String {
            var parts: [String] = []
            if !trimmedExisting.isEmpty {
                parts.append(trimmedExisting)
            }
            if !buffer.isEmpty {
                parts.append(buffer.joined(separator: "\n\n"))
            }
            return jsTrim(parts.joined(separator: "\n\n"))
        }

        for index in startIndex..<effectiveEnd {
            let message = chat[index]
            if message.isSystem {
                continue
            }
            let text = jsTrim(substitute(message.text))
            guard !text.isEmpty else { continue }

            let sender = jsTrim(message.name).isEmpty ? (message.isUser ? "User" : "Character") : message.name
            buffer.append("\(sender):\n\(text)")

            if let maxContextTokens, let countTokens, buffer.count > 1 {
                let candidate = systemPrompt.isEmpty
                    ? currentUserBody()
                    : "\(systemPrompt)\n\n\(currentUserBody())"
                if countTokens(candidate) + paddingTokens > maxContextTokens {
                    buffer.removeLast()
                    break
                }
            }

            if settings.maxMessages > 0 && buffer.count >= settings.maxMessages {
                break
            }
        }

        let userBody = currentUserBody()
        guard !userBody.isEmpty else {
            return []
        }

        var turns: [ChatTurn] = []
        if !systemPrompt.isEmpty {
            turns.append(ChatTurn(role: .system, content: systemPrompt))
        }
        turns.append(ChatTurn(role: .user, content: userBody))
        return turns
    }

    /// Strips `<think>…</think>` reasoning blocks and trims outer whitespace from an LLM summary response.
    public static func cleanSummarizedResponse(
        _ raw: String,
        template: ReasoningTemplate = .thinkXML
    ) -> String {
        let stripped = ReasoningText.parse(raw, template: template, strict: true, trimSpaces: true)?.content ?? raw
        return jsTrim(stripped)
    }

    // MARK: - Private helpers

    private static func latestMessageSummary(in chat: [ChatMessage]) -> String? {
        guard let index = latestMessageSummaryIndex(in: chat) else { return nil }
        return chat[index].extra[metadataKey]?.stringValue
    }

    private static func latestMessageSummaryIndex(in chat: [ChatMessage]) -> Int? {
        chat.lastIndex { message in
            guard let text = message.extra[metadataKey]?.stringValue else { return false }
            return !jsTrim(text).isEmpty
        }
    }

    private static func renderTemplate(
        _ template: String,
        summary: String,
        words: Int,
        substitute: (String) -> String
    ) -> String {
        guard let regex = RegexHelper.regex(#"\{\{summary\}\}"#, caseInsensitive: true) else {
            return replaceWordsMacro(template, words: words, substitute: substitute)
        }
        let nsTemplate = template as NSString
        let matches = regex.matches(in: template, range: NSRange(location: 0, length: nsTemplate.length))
        guard !matches.isEmpty else {
            return replaceWordsMacro(template, words: words, substitute: substitute)
        }

        var result = ""
        var cursor = 0
        for match in matches {
            let prefixRange = NSRange(location: cursor, length: match.range.location - cursor)
            if prefixRange.length > 0 {
                let chunk = nsTemplate.substring(with: prefixRange)
                result += replaceWordsMacro(chunk, words: words, substitute: substitute)
            }
            result += summary
            cursor = match.range.location + match.range.length
        }
        if cursor < nsTemplate.length {
            let tail = nsTemplate.substring(from: cursor)
            result += replaceWordsMacro(tail, words: words, substitute: substitute)
        }
        return result
    }

    private static func replaceWordsMacro(
        _ text: String,
        words: Int,
        substitute: (String) -> String
    ) -> String {
        guard !text.isEmpty else { return text }
        let replaced = RegexHelper.replace(#"\{\{words\}\}"#, in: text, caseInsensitive: true) { _ in
            String(max(1, words))
        }
        return substitute(replaced)
    }

    private static func countWords(in text: String) -> Int {
        guard let regex = RegexHelper.regex(#"[\p{L}\p{N}_]+"#) else {
            return 0
        }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.numberOfMatches(in: text, range: range)
    }
}
