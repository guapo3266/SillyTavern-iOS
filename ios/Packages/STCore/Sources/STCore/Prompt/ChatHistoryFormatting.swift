import Foundation

/// Turns chat messages and example dialogue into prompt assembly input.
public enum ChatHistoryFormatting {
    /// `setOpenAIMessages`: the chat as Chat Completion messages, newest first.
    ///
    /// - Parameters:
    ///   - chat: messages that go into the prompt, oldest first, with their text
    ///     already processed (regex, reasoning, file content).
    ///   - userName: `name1`.
    ///   - defaultMediaDisplay: `power_user.media_display`.
    public static func historyPrompts(
        from chat: [ChatMessage],
        namesBehavior: CharacterNamesBehavior,
        isGroup: Bool,
        userName: String,
        defaultMediaDisplay: String = "list"
    ) -> [ChatHistoryPrompt] {
        chat.reversed().map { message in
            let extra = message.extra
            let isNarrator = extra["type"]?.stringValue == "narrator"
            var role = message.isUser ? "user" : "assistant"
            if isNarrator {
                role = "system"
            }
            var content = message.text
            switch namesBehavior {
            case .default:
                let forced = message.raw["force_avatar"].isTruthy
                if (isGroup && message.name != userName) || (forced && message.name != userName && !isNarrator) {
                    content = "\(message.name): \(content)"
                }
            case .content:
                if !isNarrator {
                    content = "\(message.name): \(content)"
                }
            case .none, .completion:
                break
            }
            content = removingCarriageReturns(content)

            let media = (extra["media"]?.arrayValue ?? []).compactMap { item -> ChatMediaItem? in
                guard let object = item.objectValue else { return nil }
                let url = object["url"].map { $0.isNull ? "" : $0.jsString } ?? ""
                let type = object["type"]?.stringValue ?? ""
                return ChatMediaItem(url: url, type: type)
            }
            return ChatHistoryPrompt(
                role: role,
                content: content,
                name: message.raw["name"].flatMap { $0.isNull ? nil : $0.jsString },
                media: media,
                mediaDisplay: mediaDisplay(extra: extra, fallback: defaultMediaDisplay),
                mediaIndex: mediaIndex(extra: extra)
            )
        }
    }

    /// `getMediaDisplay`.
    static func mediaDisplay(extra: JSONObject, fallback: String) -> String {
        let stored = extra["media_display"]
        let value = stored.isTruthy ? stored.jsString : (fallback.isEmpty ? "list" : fallback)
        return ["list", "gallery"].contains(value) ? value : "list"
    }

    /// `getMediaIndex`.
    static func mediaIndex(extra: JSONObject) -> Int {
        guard let media = extra["media"]?.arrayValue else {
            return 0
        }
        let value = extra["media_index"].jsNumber
        guard !value.isNaN, value >= 0, value < Double(media.count) else {
            return 0
        }
        // A fractional index selects nothing in JavaScript.
        return Int(exactly: value) ?? -1
    }

    /// `setOpenAIMessageExamples`: example blocks (each starting with `<START>`)
    /// as lists of messages.
    public static func examplePrompts(
        from blocks: [String],
        userName: String,
        characterName: String,
        groupMemberNames: [String] = [],
        isGroup: Bool = false
    ) -> [[ExampleMessage]] {
        blocks.map { block in
            let replaced = removingCarriageReturns(replaceFirst(caseInsensitive: "<START>", in: block, with: "{Example Dialogue:}"))
            return parseExample(replaced, userName: userName, characterName: characterName, groupMemberNames: groupMemberNames, isGroup: isGroup)
        }
    }

    /// `parseExampleIntoIndividual`. The first line is skipped: it is always the
    /// `{Example Dialogue:}` header.
    public static func parseExample(
        _ text: String,
        appendNamesForGroup: Bool = true,
        userName: String,
        characterName: String,
        groupMemberNames: [String] = [],
        isGroup: Bool = false
    ) -> [ExampleMessage] {
        let groupBotNames = groupMemberNames.map { "\($0):" }
        let lines = text.components(separatedBy: "\n")
        var result: [ExampleMessage] = []
        var current: [String] = []
        var inUser = false
        var inBot = false
        var botName = characterName

        func addMessage(name: String, systemName: String) {
            var parsed = jsTrim(replaceFirst(name + ":", in: current.joined(separator: "\n"), with: ""))
            if appendNamesForGroup, isGroup {
                parsed = "\(name): \(parsed)"
            }
            result.append(ExampleMessage(role: "system", content: parsed, name: systemName))
            current = []
        }

        for line in lines.dropFirst() {
            if startsWith(line, userName + ":") {
                inUser = true
                if inBot {
                    addMessage(name: botName, systemName: "example_assistant")
                }
                inBot = false
            } else if startsWith(line, characterName + ":") || groupBotNames.contains(where: { startsWith(line, $0) }) {
                if !startsWith(line, characterName + ":"), !groupBotNames.isEmpty {
                    botName = line.components(separatedBy: ":").first ?? ""
                }
                inBot = true
                if inUser {
                    addMessage(name: userName, systemName: "example_user")
                }
                inUser = false
            }
            current.append(line)
        }
        if inUser {
            addMessage(name: userName, systemName: "example_user")
        } else if inBot {
            addMessage(name: botName, systemName: "example_assistant")
        }
        return result
    }

    // MARK: JavaScript string helpers

    /// `text.replace(/\r/gm, '')`.
    public static func removingCarriageReturns(_ text: String) -> String {
        guard text.utf8.contains(0x0D) else { return text }
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: text.unicodeScalars.lazy.filter { $0 != "\r" })
        return String(scalars)
    }

    /// `text.startsWith(prefix)`, comparing UTF-16 units.
    static func startsWith(_ text: String, _ prefix: String) -> Bool {
        text.utf16.starts(with: prefix.utf16)
    }

    /// `text.replace(needle, replacement)` with a string needle: first occurrence only.
    static func replaceFirst(_ needle: String, in text: String, with replacement: String) -> String {
        let source = text as NSString
        let range = source.range(of: needle, options: .literal)
        guard range.location != NSNotFound else { return text }
        return source.replacingCharacters(in: range, with: replacement)
    }

    /// `text.replace(/needle/i, replacement)` for an ASCII needle.
    static func replaceFirst(caseInsensitive needle: String, in text: String, with replacement: String) -> String {
        let source = text as NSString
        let range = source.range(of: needle, options: [.literal, .caseInsensitive])
        guard range.location != NSNotFound else { return text }
        return source.replacingCharacters(in: range, with: replacement)
    }
}
