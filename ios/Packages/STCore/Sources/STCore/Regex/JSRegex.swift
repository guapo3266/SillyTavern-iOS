import Foundation

/// A regular expression written for JavaScript, run with `NSRegularExpression`.
///
/// Regex scripts and World Info keys are typed by people for SillyTavern, so their
/// syntax is JavaScript's. ICU differs in a few places that matter in practice:
/// `\d`/`\w` are Unicode there and ASCII in JavaScript, `$` also matches before a
/// final line break, `[^]`, `[]`, a literal `{` or `[` inside a class, and `&&` in
/// classes. The pattern is rewritten so these behave as in JavaScript.
public struct JSRegex: @unchecked Sendable {
    public let source: String
    public let flags: String
    let regex: NSRegularExpression
    private let groupNames: [String]

    public var isGlobal: Bool { flags.contains("g") }
    public var hasNamedGroups: Bool { !groupNames.isEmpty }

    /// `new RegExp(pattern, flags)`. `nil` when JavaScript would throw.
    public init?(pattern: String, flags: String = "") {
        let allowed = Set("dgimsuvy")
        guard flags.allSatisfy({ allowed.contains($0) }), Set(flags).count == flags.count else {
            return nil
        }
        var options: NSRegularExpression.Options = []
        if flags.contains("i") { options.insert(.caseInsensitive) }
        if flags.contains("m") { options.insert(.anchorsMatchLines) }
        if flags.contains("s") { options.insert(.dotMatchesLineSeparators) }
        let translated = Self.translate(pattern, multiline: flags.contains("m"))
        guard let regex = try? NSRegularExpression(pattern: translated, options: options) else {
            return nil
        }
        source = pattern
        self.flags = flags
        self.regex = regex
        groupNames = Self.namedGroups(in: pattern)
    }

    /// `regexFromString` in `public/scripts/utils.js`: `/pattern/flags`, or a bare pattern.
    public init?(fromString input: String) {
        guard let parts = RegexHelper.firstMatch(#"(\/?)(.+)\1([a-z]*)"#, in: input, caseInsensitive: true),
              let body = parts[2] else {
            return nil
        }
        let flags = parts[3] ?? ""
        if !flags.isEmpty {
            let valid = Set("gmixXsuUAJ")
            let isValid = flags.allSatisfy { valid.contains($0) } && Set(flags).count == flags.count
            if !isValid {
                self.init(pattern: input)
                return
            }
        }
        self.init(pattern: body, flags: flags)
    }

    // MARK: Matching

    public struct Match {
        /// Index 0 is the whole match; `nil` for groups that did not take part.
        public var groups: [String?]
        public var named: [String: String]
        /// UTF-16 offset in the searched text.
        public var offset: Int
        public var length: Int
    }

    public func matches(in text: String, all: Bool? = nil) -> [Match] {
        let source = text as NSString
        let range = NSRange(location: 0, length: source.length)
        let results: [NSTextCheckingResult]
        if all ?? isGlobal {
            results = regex.matches(in: text, range: range)
        } else {
            results = regex.firstMatch(in: text, range: range).map { [$0] } ?? []
        }
        return results.map { result in
            var groups: [String?] = []
            for index in 0..<result.numberOfRanges {
                let groupRange = result.range(at: index)
                groups.append(groupRange.location == NSNotFound ? nil : source.substring(with: groupRange))
            }
            var named: [String: String] = [:]
            for name in groupNames {
                let groupRange = result.range(withName: name)
                if groupRange.location != NSNotFound {
                    named[name] = source.substring(with: groupRange)
                }
            }
            return Match(groups: groups, named: named, offset: result.range.location, length: result.range.length)
        }
    }

    /// `regex.test(text)`.
    public func test(_ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }

    /// `text.replace(regex, fn)`: every match with the `g` flag, else the first.
    public func replace(in text: String, _ transform: (Match) -> String) -> String {
        let found = matches(in: text)
        guard !found.isEmpty else {
            return text
        }
        let source = text as NSString
        var result = ""
        var cursor = 0
        for match in found {
            result += source.substring(with: NSRange(location: cursor, length: match.offset - cursor))
            result += transform(match)
            cursor = match.offset + match.length
        }
        result += source.substring(from: cursor)
        return result
    }

    // MARK: Translation

    static func translate(_ pattern: String, multiline: Bool) -> String {
        let units = Array(pattern.unicodeScalars)
        var output = ""
        var index = 0
        var inClass = false

        func peek(_ offset: Int) -> Unicode.Scalar? {
            index + offset < units.count ? units[index + offset] : nil
        }

        while index < units.count {
            let scalar = units[index]
            switch scalar {
            case "\\":
                guard let next = peek(1) else {
                    output += "\\\\"
                    index += 1
                    continue
                }
                index += 2
                switch next {
                case "d": output += inClass ? "0-9" : "[0-9]"
                case "D": output += inClass ? "\\D" : "[^0-9]"
                case "w": output += inClass ? "A-Za-z0-9_" : "[A-Za-z0-9_]"
                case "W": output += inClass ? "\\W" : "[^A-Za-z0-9_]"
                // Word boundaries use JavaScript's ASCII \w, not ICU's Unicode one.
                case "b" where !inClass:
                    output += "(?:(?<=[A-Za-z0-9_])(?![A-Za-z0-9_])|(?<![A-Za-z0-9_])(?=[A-Za-z0-9_]))"
                case "B" where !inClass:
                    output += "(?:(?<=[A-Za-z0-9_])(?=[A-Za-z0-9_])|(?<![A-Za-z0-9_])(?![A-Za-z0-9_]))"
                case "v": output += "\\x{0B}"
                case "0" where !(peek(0).map { ("0"..."9").contains($0) } ?? false):
                    output += "\\x{00}"
                default:
                    output += "\\" + String(next)
                }
                continue
            case "[":
                if inClass {
                    output += "\\["
                } else if peek(1) == "]" {
                    output += "(?!)" // [] never matches
                    index += 2
                    continue
                } else if peek(1) == "^", peek(2) == "]" {
                    output += "[\\s\\S]" // [^] matches anything
                    index += 3
                    continue
                } else {
                    inClass = true
                    output += "["
                    if peek(1) == "^" {
                        output += "^"
                        index += 1
                    }
                    // A "]" right after "[" or "[^" is literal in ICU but closes in JS; handled above.
                }
            case "]":
                if inClass {
                    inClass = false
                    output += "]"
                } else {
                    output += "\\]"
                }
            case "&" where inClass:
                output += "\\&"
            case "{" where !inClass:
                if let length = quantifierLength(units, at: index) {
                    output += String(String.UnicodeScalarView(units[index..<(index + length)]))
                    index += length
                    continue
                }
                output += "\\{"
            case "}" where !inClass:
                output += "\\}"
            case "$" where !inClass && !multiline:
                output += "\\z"
            default:
                output.unicodeScalars.append(scalar)
            }
            index += 1
        }
        return output
    }

    /// Length of `{n}`, `{n,}` or `{n,m}` at `index`, if there is one.
    private static func quantifierLength(_ units: [Unicode.Scalar], at index: Int) -> Int? {
        var position = index + 1
        var sawDigit = false
        while position < units.count, ("0"..."9").contains(units[position]) {
            position += 1
            sawDigit = true
        }
        guard sawDigit, position < units.count else {
            return nil
        }
        if units[position] == "," {
            position += 1
            while position < units.count, ("0"..."9").contains(units[position]) {
                position += 1
            }
        }
        guard position < units.count, units[position] == "}" else {
            return nil
        }
        return position - index + 1
    }

    private static func namedGroups(in pattern: String) -> [String] {
        guard let regex = RegexHelper.regex(#"\(\?<([A-Za-z_$][A-Za-z0-9_$]*)>"#) else {
            return []
        }
        let source = pattern as NSString
        return regex.matches(in: pattern, range: NSRange(location: 0, length: source.length)).compactMap { match in
            let range = match.range(at: 1)
            return range.location == NSNotFound ? nil : source.substring(with: range)
        }
    }

    /// Escapes text for use inside a pattern (`escapeRegex` in utils.js).
    public static func escape(_ text: String) -> String {
        var output = ""
        for character in text {
            if "\\^$.*+?()[]{}|/-".contains(character) {
                output.append("\\")
            }
            output.append(character)
        }
        return output
    }
}
