import Foundation

/// Names the server uses when rewriting prompts (`getPromptNames`).
public struct PromptNames: Sendable, Equatable {
    public var charName: String
    public var userName: String
    public var groupNames: [String]

    public init(charName: String, userName: String, groupNames: [String] = []) {
        self.charName = charName
        self.userName = userName
        self.groupNames = groupNames
    }

    func startsWithGroupName(_ text: String) -> Bool {
        groupNames.contains { ChatHistoryFormatting.startsWith(text, "\($0): ") }
    }
}

/// Prompt post-processing types (`custom_prompt_post_processing`).
public enum PromptProcessing: String, Sendable, CaseIterable {
    case none = ""
    /// Deprecated alias of `merge`.
    case claude
    case merge
    case mergeTools = "merge_tools"
    case semi
    case semiTools = "semi_tools"
    case strict
    case strictTools = "strict_tools"
    case single
}

/// Server-side prompt rewriting (`src/prompt-converters.js`).
public enum PromptConverters {
    /// `promptPlaceholder` as default/config.yaml ships it (the code's own
    /// fallback, "Let's get started.", only applies without a config file).
    public static let placeholder = "[Start a new chat]"

    /// `postProcessPrompt`.
    public static func postProcess(_ messages: [JSONObject], type: PromptProcessing, names: PromptNames) -> [JSONObject] {
        switch type {
        case .merge, .claude: merge(messages, names: names)
        case .mergeTools: merge(messages, names: names, tools: true)
        case .semi: merge(messages, names: names, strict: true)
        case .semiTools: merge(messages, names: names, strict: true, tools: true)
        case .strict: merge(messages, names: names, strict: true, placeholders: true)
        case .strictTools: merge(messages, names: names, strict: true, placeholders: true, tools: true)
        case .single: merge(messages, names: names, strict: true, single: true)
        case .none: messages
        }
    }

    /// `addAssistantPrefix`: marks a trailing assistant message as a prefill.
    public static func addAssistantPrefix(_ messages: [JSONObject], hasTools: Bool = false, property: String) -> [JSONObject] {
        guard let last = messages.last else { return messages }
        let anyTools = hasTools || messages.contains { $0["role"]?.stringValue == "tool" }
        guard !anyTools, last["role"]?.stringValue == "assistant" else { return messages }
        var result = messages
        result[result.count - 1][property] = .bool(true)
        return result
    }

    /// `mergeMessages`: merges consecutive messages of the same role, puts names
    /// into the text, and in strict mode keeps a single leading system message.
    public static func merge(
        _ input: [JSONObject],
        names: PromptNames,
        strict: Bool = false,
        placeholders: Bool = false,
        single: Bool = false,
        tools: Bool = false
    ) -> [JSONObject] {
        var media: [String: JSONValue] = [:]
        var messages = input

        for index in messages.indices {
            var message = messages[index]
            var content: String
            switch message["content"] {
            case .array(let parts)?:
                content = parts.map { part -> String in
                    let type = part["type"]?.stringValue
                    if type == "text" {
                        // `join` turns a missing text into an empty string.
                        return part["text"].map { $0.isNull ? "" : $0.jsString } ?? ""
                    }
                    if let type, ["image_url", "video_url", "audio_url"].contains(type) {
                        let token = "\u{E000}\(UUID().uuidString)\u{E001}"
                        media[token] = part
                        return token
                    }
                    return ""
                }.joined(separator: "\n\n")
            case let value? where value.isTruthy:
                content = value.jsString
            default:
                content = ""
            }
            let role = message["role"]?.stringValue ?? ""
            let name = message["name"]?.stringValue ?? ""

            if role == "system", name == "example_assistant", !names.charName.isEmpty,
               !ChatHistoryFormatting.startsWith(content, "\(names.charName): "), !names.startsWithGroupName(content) {
                content = "\(names.charName): \(content)"
            }
            if role == "system", name == "example_user", !names.userName.isEmpty,
               !ChatHistoryFormatting.startsWith(content, "\(names.userName): ") {
                content = "\(names.userName): \(content)"
            }
            if !name.isEmpty, role != "system", !ChatHistoryFormatting.startsWith(content, "\(name): ") {
                content = "\(name): \(content)"
            }
            var currentRole = role
            if role == "tool", !tools {
                currentRole = "user"
                message["role"] = "user"
            }
            if single {
                if currentRole == "assistant", !names.charName.isEmpty,
                   !ChatHistoryFormatting.startsWith(content, "\(names.charName): "), !names.startsWithGroupName(content) {
                    content = "\(names.charName): \(content)"
                }
                if currentRole == "user", !names.userName.isEmpty, !ChatHistoryFormatting.startsWith(content, "\(names.userName): ") {
                    content = "\(names.userName): \(content)"
                }
                message["role"] = "user"
            }
            message["content"] = .string(content)
            message["name"] = nil
            if !tools {
                message["tool_calls"] = nil
                message["tool_call_id"] = nil
            }
            messages[index] = message
        }

        var merged: [JSONObject] = []
        for message in messages {
            let role = message["role"]?.stringValue
            let content = message["content"]?.stringValue ?? ""
            if let last = merged.last, last["role"]?.stringValue == role, !content.isEmpty, role != "tool" {
                let previous = last["content"]?.stringValue ?? ""
                merged[merged.count - 1]["content"] = .string(previous + "\n\n" + content)
            } else {
                merged.append(message)
            }
        }

        if merged.isEmpty {
            merged.append(["role": "user", "content": .string(placeholder)])
        }

        if !media.isEmpty {
            for index in merged.indices {
                guard let content = merged[index]["content"]?.stringValue,
                      media.keys.contains(where: { content.contains($0) }) else {
                    continue
                }
                var parts: [JSONValue] = []
                for piece in content.components(separatedBy: "\n\n") {
                    if let part = media[piece] {
                        parts.append(part)
                    } else if case .object(var last)? = parts.last, last["type"]?.stringValue == "text" {
                        last["text"] = .string((last["text"]?.stringValue ?? "") + "\n\n" + piece)
                        parts[parts.count - 1] = .object(last)
                    } else {
                        parts.append(["type": "text", "text": .string(piece)])
                    }
                }
                merged[index]["content"] = .array(parts)
            }
        }

        guard strict else { return merged }
        for index in merged.indices where index > 0 && merged[index]["role"]?.stringValue == "system" {
            merged[index]["role"] = "user"
        }
        if !merged.isEmpty, placeholders {
            let first = merged[0]["role"]?.stringValue
            if first == "system", merged.count == 1 || merged[1]["role"]?.stringValue != "user" {
                merged.insert(["role": "user", "content": .string(placeholder)], at: 1)
            } else if first != "system", first != "user" {
                merged.insert(["role": "user", "content": .string(placeholder)], at: 0)
            }
        }
        return merge(merged, names: names, strict: false, placeholders: placeholders, single: false, tools: tools)
    }
}
