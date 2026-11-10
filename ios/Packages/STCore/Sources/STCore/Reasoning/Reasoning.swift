import Foundation

/// Where a message's reasoning came from (`ReasoningType`).
public enum ReasoningType: String, Sendable {
    /// Sent by the model in its own field.
    case model
    /// Cut out of the message text with the template's prefix and suffix.
    case parsed
    case manual
    case edited
}

/// A reasoning template (`reasoning/*.json`): how reasoning is wrapped in text.
public struct ReasoningTemplate: Sendable, Equatable {
    public var name: String
    public var prefix: String
    public var suffix: String
    public var separator: String

    public init(name: String = "", prefix: String, suffix: String, separator: String) {
        self.name = name
        self.prefix = prefix
        self.suffix = suffix
        self.separator = separator
    }

    public init(json: JSONObject) {
        func text(_ key: String) -> String {
            guard let value = json[key], !value.isNull else { return "" }
            return value.jsString
        }
        self.init(name: text("name"), prefix: text("prefix"), suffix: text("suffix"), separator: text("separator"))
    }

    /// `Think XML`, SillyTavern's default.
    public static let thinkXML = ReasoningTemplate(name: "Think XML", prefix: "<think>", suffix: "</think>", separator: "\n")
}

/// Reasoning settings (`power_user.reasoning`).
public struct ReasoningSettings: Sendable, Equatable {
    public var template: ReasoningTemplate
    /// Cut `<think>…</think>`-style blocks out of replies.
    public var autoParse = false
    /// Send earlier reasoning back to the model.
    public var addToPrompts = false
    public var autoExpand = false
    public var showHidden = false
    /// How many recent messages keep their reasoning in the prompt.
    public var maxAdditions = 1

    public init(template: ReasoningTemplate = .thinkXML) {
        self.template = template
    }

    /// Reads `power_user.reasoning` from settings.json.
    public init(settings: JSONObject) {
        let source = settings["power_user"]?["reasoning"]?.objectValue ?? JSONObject()
        func text(_ key: String, _ fallback: String) -> String {
            guard let value = source[key], !value.isNull else { return fallback }
            return value.jsString
        }
        template = ReasoningTemplate(
            name: text("name", "Think XML"),
            prefix: text("prefix", "<think>"),
            suffix: text("suffix", "</think>"),
            separator: text("separator", "\n")
        )
        autoParse = source["auto_parse"].isTruthy
        addToPrompts = source["add_to_prompts"].isTruthy
        autoExpand = source["auto_expand"].isTruthy
        showHidden = source["show_hidden"].isTruthy
        let additions = source["max_additions"].coalesce(1).jsNumber
        maxAdditions = additions.isFinite ? Int(additions) : 1
    }
}

/// Adds earlier reasoning to prompt messages (`PromptReasoning`).
public final class PromptReasoning {
    /// Legacy placeholder for hidden reasoning; never sent.
    public static let placeholder = "\u{200B}"

    public let settings: ReasoningSettings
    private let substitute: (String) -> String
    public private(set) var counter = 0
    /// UTF-16 length of the reasoning added to the message being continued.
    public private(set) var prefixLength = -1
    public private(set) var prefixReasoning = ""
    public private(set) var prefixReasoningFormatted = ""
    public private(set) var prefixDuration: Double?
    /// The continued message was only reasoning, so the reply continues the reasoning.
    public private(set) var prefixIncomplete = false

    public init(settings: ReasoningSettings, substitute: @escaping (String) -> String) {
        self.settings = settings
        self.substitute = substitute
    }

    public var isLimitReached: Bool {
        !settings.addToPrompts || counter >= settings.maxAdditions
    }

    /// `addToMessage`.
    public func addToMessage(_ content: String, reasoning: String, isPrefix: Bool, duration: Double?) -> String {
        if !isPrefix, !settings.addToPrompts || counter >= settings.maxAdditions {
            return content
        }
        guard !reasoning.isEmpty, reasoning != Self.placeholder else {
            return content
        }
        counter += 1
        let prefix = substitute(settings.template.prefix)
        let separator = substitute(settings.template.separator)
        let suffix = substitute(settings.template.suffix)

        if isPrefix, content.isEmpty {
            let formatted = prefix + reasoning
            prefixReasoning = reasoning
            prefixReasoningFormatted = formatted
            prefixLength = formatted.utf16.count
            prefixDuration = duration
            prefixIncomplete = true
            return formatted
        }
        let formatted = prefix + reasoning + suffix + separator
        if isPrefix {
            prefixReasoning = reasoning
            prefixReasoningFormatted = formatted
            prefixLength = formatted.utf16.count
            prefixDuration = duration
            prefixIncomplete = false
        }
        return formatted + content
    }

    /// `removePrefix`.
    public func removePrefix(_ content: String) -> String {
        guard prefixLength > 0 else { return content }
        let units = Array(content.utf16)
        guard prefixLength < units.count else { return "" }
        return String(decoding: units[prefixLength...], as: UTF16.self)
    }
}

/// Reasoning in text and in API responses.
public enum ReasoningText {
    /// `parseReasoningFromString`: splits a `prefix…suffix` block from the text.
    /// `strict` requires the block at the start (after whitespace). Returns `nil`
    /// when the template has no prefix or suffix; otherwise, without a match, the
    /// reasoning is empty and the content unchanged.
    public static func parse(
        _ text: String,
        template: ReasoningTemplate,
        strict: Bool = true,
        trimSpaces: Bool = true
    ) -> (reasoning: String, content: String)? {
        guard !template.prefix.isEmpty, !template.suffix.isEmpty else { return nil }
        let pattern = (strict ? #"^\s*?"# : "") + JSRegex.escape(template.prefix) + "(.*?)" + JSRegex.escape(template.suffix)
        guard let regex = JSRegex(pattern: pattern, flags: "s"), let match = regex.matches(in: text).first else {
            return (reasoning: "", content: text)
        }
        let source = text as NSString
        var content = source.replacingCharacters(in: NSRange(location: match.offset, length: match.length), with: "")
        var reasoning = match.groups.count > 1 ? (match.groups[1] ?? "") : ""
        if trimSpaces {
            reasoning = jsTrim(reasoning)
            content = jsTrim(content)
        }
        return (reasoning: reasoning, content: content)
    }

    /// `formatReasoning`: `prefix + reasoning + suffix + separator + content`.
    public static func format(
        reasoning: String,
        content: String,
        template: ReasoningTemplate,
        substitute: (String) -> String
    ) -> String {
        guard !reasoning.isEmpty, !template.prefix.isEmpty, !template.suffix.isEmpty else {
            return content
        }
        return substitute(template.prefix) + reasoning + substitute(template.suffix) + substitute(template.separator) + content
    }

    /// `extractReasoningFromData` for a non-streamed Chat Completion response.
    public static func extract(from response: JSONValue, source: String) -> String {
        let message = response["choices"]?[0]?["message"]
        func text(_ value: JSONValue?) -> String? {
            guard let value, !value.isNull else { return nil }
            return value.jsString
        }
        switch source {
        case "deepseek", "xai":
            return text(message?["reasoning_content"]) ?? ""
        case "openrouter":
            return text(message?["reasoning"]) ?? text(message?["reasoning_content"]) ?? ""
        default:
            return text(message?["reasoning_content"]) ?? text(message?["reasoning"]) ?? ""
        }
    }
}
