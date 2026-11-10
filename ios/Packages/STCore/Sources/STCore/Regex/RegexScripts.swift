import Foundation

/// Where a regex script applies (`regex_placement`).
public enum RegexPlacement: Int, Sendable, CaseIterable {
    case markdownDisplay = 0
    case userInput = 1
    case aiOutput = 2
    case slashCommand = 3
    case worldInfo = 5
    case reasoning = 6
}

/// A regex script (`RegexScriptData`), as a view over its JSON.
public struct RegexScript: Sendable, Equatable {
    public var raw: JSONObject

    public init(raw: JSONObject) {
        self.raw = raw
    }

    public var id: String { raw["id"]?.stringValue ?? "" }
    public var name: String { raw["scriptName"]?.stringValue ?? "" }
    public var findRegex: String { raw["findRegex"]?.stringValue ?? "" }
    public var replaceString: String { raw["replaceString"].map { $0.isNull ? "" : $0.jsString } ?? "" }
    public var trimStrings: [String] { raw["trimStrings"]?.arrayValue?.map(\.jsString) ?? [] }
    public var placements: [Int] { raw["placement"]?.arrayValue?.compactMap { Int(exactly: $0.jsNumber) } ?? [] }
    public var isDisabled: Bool { raw["disabled"].isTruthy }
    public var markdownOnly: Bool { raw["markdownOnly"].isTruthy }
    public var promptOnly: Bool { raw["promptOnly"].isTruthy }
    public var runOnEdit: Bool { raw["runOnEdit"].isTruthy }
}

/// Runs regex scripts (`public/scripts/extensions/regex/engine.js`).
public final class RegexScriptRunner {
    /// Evaluates macros the way `substituteParams` would.
    public typealias MacroEvaluator = (_ text: String, _ characterOverride: String?, _ postProcess: ((String) -> String)?) -> String

    /// Scripts in SillyTavern's order: global, then preset, then character-scoped.
    /// Only allowed preset and scoped scripts belong here.
    public var scripts: [RegexScript]
    public var isEnabled = true
    private let evaluateMacros: MacroEvaluator
    private var cache: [String: JSRegex] = [:]

    public init(scripts: [RegexScript], evaluateMacros: @escaping MacroEvaluator) {
        self.scripts = scripts
        self.evaluateMacros = evaluateMacros
    }

    /// `getRegexedString`.
    public func apply(
        _ text: String,
        placement: RegexPlacement,
        characterOverride: String? = nil,
        isMarkdown: Bool = false,
        isPrompt: Bool = false,
        isEdit: Bool = false,
        depth: Int? = nil
    ) -> String {
        guard isEnabled, !text.isEmpty else {
            return text
        }
        var result = text
        for script in scripts {
            let applies = (script.markdownOnly && isMarkdown)
                || (script.promptOnly && isPrompt)
                || (!script.markdownOnly && !script.promptOnly && !isMarkdown && !isPrompt)
            guard applies else {
                continue
            }
            if isEdit, !script.runOnEdit {
                continue
            }
            if let depth {
                let minimum = script.raw["minDepth"].map { $0.isNull ? Double.nan : $0.jsNumber } ?? .nan
                if !minimum.isNaN, minimum >= -1, Double(depth) < minimum {
                    continue
                }
                let maximum = script.raw["maxDepth"].map { $0.isNull ? Double.nan : $0.jsNumber } ?? .nan
                if !maximum.isNaN, maximum >= 0, Double(depth) > maximum {
                    continue
                }
            }
            if script.placements.contains(placement.rawValue) {
                result = run(script, on: result, characterOverride: characterOverride)
            }
        }
        return result
    }

    /// `runRegexScript`.
    public func run(_ script: RegexScript, on text: String, characterOverride: String? = nil) -> String {
        guard !script.isDisabled, !script.findRegex.isEmpty, !text.isEmpty else {
            return text
        }
        let pattern: String
        switch script.raw["substituteRegex"].jsNumber {
        case 1:
            pattern = evaluateMacros(script.findRegex, nil, nil)
        case 2:
            pattern = evaluateMacros(script.findRegex, nil, Self.sanitizeRegexMacro)
        default:
            pattern = script.findRegex
        }
        guard let regex = compiled(pattern) else {
            return text
        }

        let template = RegexHelper.replace("\\{\\{match\\}\\}", in: script.replaceString, caseInsensitive: true) { _ in "$0" }
        return regex.replace(in: text) { match in
            let filled = RegexHelper.replace(#"\$(\d+)|\$<([^>]+)>"#, in: template) { groups in
                var value: String?
                if let number = groups[1], let index = Int(number) {
                    // `$N` reads the replacer's arguments: the match, its groups, then
                    // the offset, the whole string and the named groups object.
                    let captureCount = match.groups.count - 1
                    if index <= captureCount {
                        value = match.groups[index]
                    } else if index == captureCount + 1 {
                        value = match.offset == 0 ? nil : String(match.offset)
                    } else if index == captureCount + 2 {
                        value = text
                    } else if index == captureCount + 3, regex.hasNamedGroups {
                        value = "[object Object]"
                    }
                } else if let name = groups[2] {
                    value = match.named[name]
                }
                guard let value, !value.isEmpty else {
                    return ""
                }
                return filterTrimStrings(value, script: script, characterOverride: characterOverride)
            }
            return evaluateMacros(filled, nil, nil)
        }
    }

    private func filterTrimStrings(_ text: String, script: RegexScript, characterOverride: String?) -> String {
        var result = text
        for trim in script.trimStrings {
            let substituted = evaluateMacros(trim, characterOverride, nil)
            if !substituted.isEmpty {
                result = result.replacingOccurrences(of: substituted, with: "")
            }
        }
        return result
    }

    private func compiled(_ pattern: String) -> JSRegex? {
        if let cached = cache[pattern] {
            return cached
        }
        guard let regex = JSRegex(fromString: pattern) else {
            return nil
        }
        if cache.count > 1000 {
            cache.removeAll()
        }
        cache[pattern] = regex
        return regex
    }

    /// `sanitizeRegexMacro`: escapes macro values inserted into a pattern.
    static func sanitizeRegexMacro(_ value: String) -> String {
        var output = ""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\n": output += "\\n"
            case "\r": output += "\\r"
            case "\t": output += "\\t"
            case "\u{0B}": output += "\\v"
            case "\u{0C}": output += "\\f"
            case "\u{00}": output += "\\0"
            case ".", "^", "$", "*", "+", "?", "{", "}", "[", "]", "\\", "/", "|", "(", ")":
                output += "\\" + String(scalar)
            default:
                output.unicodeScalars.append(scalar)
            }
        }
        return output
    }

    /// Collects the scripts that apply: global ones, the active preset's when the
    /// user allowed them, and the character's when allowed (`getRegexScripts({ allowedOnly: true })`).
    public static func collectScripts(
        extensionSettings: JSONObject,
        presetAPI: String,
        presetName: String?,
        preset: JSONObject?,
        character: TavernCharacter?
    ) -> [RegexScript] {
        func scripts(_ value: JSONValue?) -> [RegexScript] {
            value?.arrayValue?.compactMap { $0.objectValue.map(RegexScript.init(raw:)) } ?? []
        }
        var result = scripts(extensionSettings["regex"])

        if let presetName,
           extensionSettings["preset_allowed_regex"]?[presetAPI]?.arrayValue?.contains(.string(presetName)) == true {
            result += scripts(preset?.value(atPath: "extensions.regex_scripts"))
        }
        if let character,
           extensionSettings["character_allowed_regex"]?.arrayValue?.contains(.string(character.avatar)) == true {
            result += scripts(character.card.value(atPath: "data.extensions.regex_scripts"))
        }
        return result
    }
}
