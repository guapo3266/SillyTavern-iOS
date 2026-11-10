import Foundation

/// The `power_user` settings that shape generated text.
public struct OutputSettings: Sendable, Equatable {
    /// Text prepended to every reply (`user_prompt_bias`, "Start reply with").
    public var userPromptBias = ""
    public var collapseNewlines = false
    public var allowName1Display = false
    public var allowName2Display = false
    public var autoFixGeneratedMarkdown = true
    public var trimSentences = false
    public var trimSpaces = true
    public var disableGroupTrimming = false
    /// `custom_stopping_strings`: a JSON array as text.
    public var customStoppingStrings = ""
    public var customStoppingStringsMacro = true

    public init() {}

    /// Reads `power_user` from settings.json.
    public init(settings: JSONObject) {
        let source = settings["power_user"]?.objectValue ?? JSONObject()
        func flag(_ key: String, _ fallback: Bool) -> Bool {
            guard let value = source[key], !value.isNull else { return fallback }
            return value.isTruthy
        }
        func text(_ key: String) -> String {
            guard let value = source[key], !value.isNull else { return "" }
            return value.jsString
        }
        userPromptBias = text("user_prompt_bias")
        collapseNewlines = flag("collapse_newlines", false)
        allowName1Display = flag("allow_name1_display", false)
        allowName2Display = flag("allow_name2_display", false)
        autoFixGeneratedMarkdown = flag("auto_fix_generated_markdown", true)
        trimSentences = flag("trim_sentences", false)
        trimSpaces = flag("trim_spaces", true)
        disableGroupTrimming = flag("disable_group_trimming", false)
        customStoppingStrings = text("custom_stopping_strings")
        customStoppingStringsMacro = flag("custom_stopping_strings_macro", true)
    }

    /// `getCustomStoppingStrings`: the user's stop strings (Chat Completion uses only these).
    public func stoppingStrings(limit: Int? = nil, substitute: (String) -> String) -> [String] {
        guard !customStoppingStrings.isEmpty,
              let parsed = try? JSON.parse(customStoppingStrings),
              let array = parsed.arrayValue else {
            return []
        }
        var strings = array.compactMap { value -> String? in
            guard case .string(let text) = value, !text.isEmpty else { return nil }
            return text
        }
        if customStoppingStringsMacro {
            strings = strings.map(substitute)
        }
        if let limit, limit > 0 {
            strings = Array(strings.prefix(limit))
        }
        return strings
    }
}

/// `cleanUpMessage` and its helpers, for Chat Completion (no instruct sequences).
public struct MessageCleanup {
    public var settings: OutputSettings
    public var userName: String
    public var characterName: String
    /// Names of the other group members, when generating in a group.
    public var otherGroupMemberNames: [String]?
    public var substitute: (String) -> String
    /// Regex scripts: AI output or user input placement.
    public var applyRegex: (_ text: String, _ placement: RegexPlacement) -> String

    public init(
        settings: OutputSettings,
        userName: String,
        characterName: String,
        otherGroupMemberNames: [String]? = nil,
        substitute: @escaping (String) -> String,
        applyRegex: @escaping (String, RegexPlacement) -> String
    ) {
        self.settings = settings
        self.userName = userName
        self.characterName = characterName
        self.otherGroupMemberNames = otherGroupMemberNames
        self.substitute = substitute
        self.applyRegex = applyRegex
    }

    /// `cleanUpMessage`.
    ///
    /// - Parameter keepSpaces: an unfinished reasoning prefix is being continued
    ///   (`PromptReasoning.getLatestPrefix()`), so the final trim is skipped.
    public func cleanUp(
        _ input: String,
        isImpersonate: Bool,
        isContinue: Bool,
        displayIncompleteSentences: Bool = false,
        stoppingStrings: [String],
        includeUserPromptBias: Bool = true,
        trimNames: Bool = true,
        trimWrongNames: Bool = true,
        keepSpaces: Bool = false
    ) -> String {
        guard !input.isEmpty else { return "" }
        var text = input

        if includeUserPromptBias, !settings.userPromptBias.isEmpty, !isImpersonate, !isContinue {
            text = substitute(settings.userPromptBias) + text
        }

        // A stop string that the reply ends with, even partially, is cut off.
        for stop in stoppingStrings where !stop.isEmpty {
            let textUnits = Array(text.utf16)
            let stopUnits = Array(stop.utf16)
            var length = stopUnits.count
            while length > 0 {
                if textUnits.count >= length, Array(textUnits.suffix(length)) == Array(stopUnits.prefix(length)) {
                    text = String(decoding: textUnits.dropLast(length), as: UTF16.self)
                    break
                }
                length -= 1
            }
        }

        text = applyRegex(text, isImpersonate ? .userInput : .aiOutput)

        if settings.collapseNewlines {
            text = Self.collapseNewlines(text)
        }

        // Trailing whitespace on every line.
        text = RegexHelper.replace(#"[^\S\r\n]+$"#, in: text, multiline: true) { _ in "" }

        if trimWrongNames {
            let wrongName = isImpersonate
                ? (settings.allowName2Display ? "" : characterName)
                : (settings.allowName1Display ? "" : userName)
            if !wrongName.isEmpty {
                if ChatHistoryFormatting.startsWith(text, "\(wrongName):") {
                    text = ""
                }
                let source = text as NSString
                let range = source.range(of: "\n\(wrongName):", options: .literal)
                if range.location != NSNotFound {
                    text = source.substring(to: range.location)
                }
            }
        }

        let endOfText = (text as NSString).range(of: "<|endoftext|>", options: .literal)
        if endOfText.location != NSNotFound {
            text = (text as NSString).substring(to: endOfText.location)
        }

        if let others = otherGroupMemberNames, !settings.disableGroupTrimming {
            text = Self.cleanGroupMessage(text, otherNames: others.filter { $0 != characterName })
        }

        if !settings.allowName2Display {
            let pattern = "(^|\n)" + JSRegex.escape(characterName) + #":\s*"#
            if let regex = JSRegex(pattern: pattern, flags: "g") {
                text = regex.replace(in: text) { $0.groups[1] ?? "" }
            }
        }

        if isImpersonate {
            text = jsTrim(text)
        }

        if settings.autoFixGeneratedMarkdown {
            text = Self.fixMarkdown(text, forDisplay: false)
        }

        if trimNames {
            let nameToTrim = isImpersonate
                ? (settings.allowName1Display ? "" : userName)
                : (settings.allowName2Display ? "" : characterName)
            if !nameToTrim.isEmpty, ChatHistoryFormatting.startsWith(text, nameToTrim + ":") {
                text = jsTrimStart(ChatHistoryFormatting.replaceFirst(nameToTrim + ":", in: text, with: ""))
            }
        }

        if isImpersonate {
            text = jsTrim(text)
        }

        if !displayIncompleteSentences, settings.trimSentences {
            text = Self.trimToEndSentence(text)
        }

        if settings.trimSpaces, !keepSpaces {
            text = jsTrim(text)
        }
        return text
    }

    /// `collapseNewlines`.
    public static func collapseNewlines(_ text: String) -> String {
        RegexHelper.replace(#"\n+"#, in: text) { _ in "\n" }
    }

    /// `cleanGroupMessage`: cuts the reply where another member starts speaking.
    static func cleanGroupMessage(_ text: String, otherNames: [String]) -> String {
        var result = text
        for name in otherNames {
            guard let regex = JSRegex(pattern: "(^|\n)" + JSRegex.escape(name) + ":"),
                  let match = regex.matches(in: result).first else { continue }
            result = String(decoding: Array(result.utf16).prefix(match.offset), as: UTF16.self)
        }
        return result
    }

    /// `fixMarkdown`: removes spaces just inside `*`/`_` pairs; for display it
    /// also closes unpaired `*` and `"` on each line.
    public static func fixMarkdown(_ text: String, forDisplay: Bool) -> String {
        guard let format = JSRegex(pattern: #"([*_]{1,2})([\s\S]*?)\1"#, flags: "gm") else { return text }
        let spaces = #"[\t    -   　﻿]"#
        let inner = JSRegex(pattern: #"(\*|_)("# + spaces + #"+)|("# + spaces + #"+)(\*|_)"#, flags: "g")
        var units = Array(text.utf16)
        for match in format.matches(in: text).reversed() {
            let matchText = match.groups[0] ?? ""
            let replacement = inner?.replace(in: matchText) { ($0.groups[1] ?? "") + ($0.groups[4] ?? "") } ?? matchText
            units.replaceSubrange(match.offset..<(match.offset + match.length), with: Array(replacement.utf16))
        }
        var newText = String(decoding: units, as: UTF16.self)
        guard forDisplay else { return newText }

        var lines = newText.components(separatedBy: "\n")
        for index in lines.indices {
            for mark in ["*", "\""] {
                let line = lines[index]
                let count = line.components(separatedBy: mark).count - 1
                if count % 2 == 1 {
                    lines[index] = jsTrimEnd(line) + mark
                }
            }
        }
        newText = lines.joined(separator: "\n")
        return newText
    }

    /// `trimToEndSentence`: drops an unfinished trailing sentence.
    public static func trimToEndSentence(_ input: String) -> String {
        guard !input.isEmpty else { return "" }
        let punctuation: Set<Character> = [".", "!", "?", "*", "\"", ")", "}", "`", "]", "$", "。", "！", "？", "”", "）", "】", "’", "」", "_"]
        func isEmoji(_ character: Character) -> Bool {
            character.unicodeScalars.contains { $0.properties.isEmojiPresentation || ($0.properties.isEmoji && $0.value > 0x238C) }
        }
        let characters = Array(input)
        var last = -1
        for index in stride(from: characters.count - 1, through: 0, by: -1) {
            let character = characters[index]
            let emoji = isEmoji(character)
            if punctuation.contains(character) || emoji {
                if !emoji, index > 0, characters[index - 1].isWhitespace {
                    last = index - 1
                } else {
                    last = index
                }
                break
            }
        }
        guard last >= 0 else { return jsTrimEnd(input) }
        return jsTrimEnd(String(characters[...last]))
    }
}
