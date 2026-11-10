import Foundation

// Lexer and parser of SillyTavern's macro language
// (public/scripts/macros/engine/MacroLexer.js and MacroParser.js).
//
// The original uses Chevrotain: a multi-mode lexer plus an LL(k) parser with error
// recovery. Macros typed by people are often malformed ("{{ hehe", "{{char}}}"), and
// what the output looks like then depends on exactly how Chevrotain splits tokens and
// recovers, so both are reproduced here rather than approximated. Offsets are UTF-16
// code units, like JavaScript string indices, because {{pick}} seeds on them.

enum MacroTokenKind: Equatable {
    case plaintext
    case plaintextOpenBrace
    case start
    case end
    case flag
    case filterFlag
    case doubleSlash
    case macroIdentifier
    case doubleColon
    case colon
    case equals
    case quote
    case identifier
    case unknown
    case localPrefix
    case globalPrefix
    case varIdentifier
    case increment
    case decrement
    case varOperator
}

struct MacroToken {
    var kind: MacroTokenKind
    /// First code unit.
    var start: Int
    /// Last code unit (inclusive), like Chevrotain's `endOffset`.
    var end: Int
}

/// A text as UTF-16 code units, sliced like a JavaScript string.
struct MacroText {
    let units: [UInt16]

    init(_ string: String) {
        units = Array(string.utf16)
    }

    init(units: [UInt16]) {
        self.units = units
    }

    var count: Int { units.count }

    subscript(_ index: Int) -> UInt16? {
        index >= 0 && index < units.count ? units[index] : nil
    }

    /// `text.slice(start, endExclusive)`.
    func slice(_ start: Int, _ endExclusive: Int? = nil) -> String {
        let lower = max(0, min(start, units.count))
        let upper = max(lower, min(endExclusive ?? units.count, units.count))
        return String(decoding: units[lower..<upper], as: UTF16.self)
    }

    func image(of token: MacroToken) -> String {
        slice(token.start, token.end + 1)
    }
}

/// JavaScript's `\s`.
func isJSWhitespace(_ unit: UInt16) -> Bool {
    switch unit {
    case 0x09...0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF:
        return true
    default:
        return false
    }
}

private func isASCIILetter(_ unit: UInt16) -> Bool {
    (unit >= 0x41 && unit <= 0x5A) || (unit >= 0x61 && unit <= 0x7A)
}

/// JavaScript's `\w`.
private func isWordCharacter(_ unit: UInt16) -> Bool {
    isASCIILetter(unit) || (unit >= 0x30 && unit <= 0x39) || unit == 0x5F
}

// MARK: - Lexer

enum MacroLexer {
    private enum Mode {
        case plaintext
        case macroDefinition
        case identifierEnd
        case arguments
        case variableIdentifier
        case afterVariableIdentifier
        case variableValue
    }

    private struct Match {
        var kind: MacroTokenKind?
        var length: Int
        var pop = false
        var push: Mode?
    }

    static func tokenize(_ text: MacroText) -> [MacroToken] {
        var tokens: [MacroToken] = []
        var modes: [Mode] = [.plaintext]
        var position = 0
        let count = text.count

        while position < count {
            let mode = modes.last ?? .plaintext
            if let match = self.match(mode, in: text, at: position) {
                if let kind = match.kind {
                    tokens.append(MacroToken(kind: kind, start: position, end: position + match.length - 1))
                }
                // Chevrotain pops before pushing when a token does both.
                if match.pop, modes.count > 1 {
                    modes.removeLast()
                }
                if let push = match.push {
                    modes.append(push)
                }
                position += match.length
            } else {
                // Lexing error: drop characters until a token of the current mode matches.
                position += 1
                while position < count, self.match(mode, in: text, at: position) == nil {
                    position += 1
                }
            }
        }
        return tokens
    }

    private static func match(_ mode: Mode, in text: MacroText, at position: Int) -> Match? {
        let current = text[position]
        let next = text[position + 1]
        let isDoubleOpen = current == 0x7B && next == 0x7B
        let isDoubleClose = current == 0x7D && next == 0x7D

        switch mode {
        case .plaintext:
            // (?:[^{]|\{(?!\{))+
            var length = 0
            while let unit = text[position + length], !(unit == 0x7B && text[position + length + 1] == 0x7B) {
                length += 1
            }
            if length > 0 {
                return Match(kind: .plaintext, length: length)
            }
            // \{(?=\{\{)
            if current == 0x7B, next == 0x7B, text[position + 2] == 0x7B {
                return Match(kind: .plaintextOpenBrace, length: 1)
            }
            if isDoubleOpen {
                return Match(kind: .start, length: 2, push: .macroDefinition)
            }
            return nil

        case .macroDefinition:
            if isDoubleClose {
                return Match(kind: .end, length: 2, pop: true)
            }
            if current == 0x2F, next == 0x2F {
                return Match(kind: .doubleSlash, length: 2, push: .arguments)
            }
            if current == 0x2E {
                return Match(kind: .localPrefix, length: 1, push: .variableIdentifier)
            }
            if current == 0x24 {
                return Match(kind: .globalPrefix, length: 1, push: .variableIdentifier)
            }
            if let unit = current, [0x21, 0x3F, 0x7E, 0x23, 0x2F].contains(unit) { // ! ? ~ # /
                return Match(kind: .flag, length: 1)
            }
            if current == 0x3E { // >
                return Match(kind: .filterFlag, length: 1)
            }
            if let length = whitespaceLength(text, position) {
                return Match(kind: nil, length: length)
            }
            if let length = identifierLength(text, position) {
                return Match(kind: .macroIdentifier, length: length, push: .identifierEnd)
            }
            return Match(kind: nil, length: 0, pop: true)

        case .identifierEnd:
            if isDoubleClose {
                return Match(kind: nil, length: 0, pop: true)
            }
            if let length = whitespaceLength(text, position) {
                return Match(kind: nil, length: length, pop: true, push: .arguments)
            }
            if let unit = current, unit == 0x3A || unit == 0x7C || unit == 0x7D { // : | }
                return Match(kind: nil, length: 0, pop: true, push: .arguments)
            }
            return nil

        case .arguments:
            if isDoubleOpen {
                return Match(kind: .start, length: 2, push: .macroDefinition)
            }
            if current == 0x3A, next == 0x3A {
                return Match(kind: .doubleColon, length: 2)
            }
            if current == 0x3A {
                return Match(kind: .colon, length: 1)
            }
            if current == 0x3D {
                return Match(kind: .equals, length: 1)
            }
            if current == 0x22 {
                return Match(kind: .quote, length: 1)
            }
            if let length = identifierLength(text, position) {
                return Match(kind: .identifier, length: length)
            }
            if let length = whitespaceLength(text, position) {
                return Match(kind: nil, length: length)
            }
            if current != nil, !isDoubleClose {
                return Match(kind: .unknown, length: 1)
            }
            return Match(kind: nil, length: 0, pop: true)

        case .variableIdentifier:
            if let length = whitespaceLength(text, position) {
                return Match(kind: nil, length: length)
            }
            if let length = variableIdentifierLength(text, position) {
                return Match(kind: .varIdentifier, length: length, pop: true, push: .afterVariableIdentifier)
            }
            return Match(kind: nil, length: 0, pop: true)

        case .afterVariableIdentifier:
            if let length = whitespaceLength(text, position) {
                return Match(kind: nil, length: length)
            }
            let third = text[position + 2]
            switch (current, next) {
            case (0x2B, 0x2B): return Match(kind: .increment, length: 2)
            case (0x2D, 0x2D): return Match(kind: .decrement, length: 2)
            default: break
            }
            let operators: [(units: [UInt16], length: Int)] = [
                ([0x3F, 0x3F, 0x3D], 3), // ??=
                ([0x3F, 0x3F], 2), // ??
                ([0x7C, 0x7C, 0x3D], 3), // ||=
                ([0x7C, 0x7C], 2), // ||
                ([0x2D, 0x3D], 2), // -=
                ([0x3D, 0x3D], 2), // ==
                ([0x21, 0x3D], 2), // !=
                ([0x3E, 0x3D], 2), // >=
                ([0x3E], 1), // >
                ([0x3C, 0x3D], 2), // <=
                ([0x3C], 1), // <
                ([0x2B, 0x3D], 2), // +=
                ([0x3D], 1), // =
            ]
            let window = [current, next, third]
            for candidate in operators {
                let matches = candidate.units.enumerated().allSatisfy { index, unit in window[index] == unit }
                if matches {
                    return Match(kind: .varOperator, length: candidate.length, pop: true, push: .variableValue)
                }
            }
            if isDoubleClose {
                return Match(kind: nil, length: 0, pop: true)
            }
            return Match(kind: nil, length: 0, pop: true)

        case .variableValue:
            if isDoubleOpen {
                return Match(kind: .start, length: 2, push: .macroDefinition)
            }
            if let length = identifierLength(text, position) {
                return Match(kind: .identifier, length: length)
            }
            if let length = whitespaceLength(text, position) {
                return Match(kind: nil, length: length)
            }
            if current != nil, !isDoubleClose {
                return Match(kind: .unknown, length: 1)
            }
            return Match(kind: nil, length: 0, pop: true)
        }
    }

    private static func whitespaceLength(_ text: MacroText, _ position: Int) -> Int? {
        var length = 0
        while let unit = text[position + length], isJSWhitespace(unit) {
            length += 1
        }
        return length > 0 ? length : nil
    }

    /// `[a-zA-Z][\w-_]*`
    static func identifierLength(_ text: MacroText, _ position: Int) -> Int? {
        guard let first = text[position], isASCIILetter(first) else {
            return nil
        }
        var length = 1
        while let unit = text[position + length], isWordCharacter(unit) || unit == 0x2D {
            length += 1
        }
        return length
    }

    /// `[a-zA-Z](?:[\w\-_]*[\w])?`: hyphens allowed inside, not at the end.
    static func variableIdentifierLength(_ text: MacroText, _ position: Int) -> Int? {
        guard var length = identifierLength(text, position) else {
            return nil
        }
        while length > 1, text[position + length - 1] == 0x2D {
            length -= 1
        }
        return length
    }
}

// MARK: - Syntax tree

/// A piece of an argument or variable value: a token or a nested macro.
enum MacroElement {
    case token(MacroToken)
    case macro(MacroNode)

    var range: (start: Int, end: Int)? {
        switch self {
        case .token(let token): (token.start, token.end)
        case .macro(let node): node.location
        }
    }
}

struct MacroArgument {
    var elements: [MacroElement] = []
    /// Separator tokens before the argument (`::`, `:`), kept for flattening.
    var separators: [MacroToken] = []

    /// Offsets spanned by the argument's tokens and nested macros (whitespace
    /// around them is not part of any token, so it is excluded).
    var location: (start: Int, end: Int)? {
        var start = Int.max
        var end = Int.min
        for element in elements {
            guard let range = element.range else {
                continue
            }
            start = min(start, range.start)
            end = max(end, range.end)
        }
        return start == Int.max ? nil : (start, end)
    }
}

struct MacroVariableExpression {
    var scope: MacroToken
    var identifier: MacroToken?
    var operatorToken: MacroToken?
    var value: [MacroElement]?
}

final class MacroNode {
    enum Body {
        case none
        case regular(identifier: MacroToken, arguments: [MacroArgument])
        case variable(MacroVariableExpression)
    }

    let startToken: MacroToken
    var flags: [MacroToken] = []
    var body: Body = .none
    /// `nil` when the macro was never closed (Chevrotain inserted a virtual end token
    /// or gave up); such a macro is shown as plain text.
    var endToken: MacroToken?
    /// Last real token consumed, for the node's location.
    var lastToken: MacroToken

    init(start: MacroToken) {
        startToken = start
        lastToken = start
    }

    var isComplete: Bool {
        endToken != nil
    }

    /// Chevrotain's node location: first to last real token.
    var location: (start: Int, end: Int) {
        (startToken.start, (endToken ?? lastToken).end)
    }
}

enum MacroDocumentElement {
    case plaintext(MacroToken)
    case macro(MacroNode)
}

// MARK: - Parser

/// Recursive descent over the token list, following `MacroParser.js` and the parts
/// of Chevrotain's error recovery that change the output.
struct MacroParser {
    private enum Context {
        case document
        case argument
        case variableValue

        /// Tokens that may follow a macro in this context. When a macro's `}}` is
        /// missing and the next token is one of these, Chevrotain "inserts" the end,
        /// which leaves the macro incomplete.
        var follows: Set<MacroTokenKind> {
            switch self {
            case .document: [.plaintext, .plaintextOpenBrace, .start]
            case .argument: [.identifier, .unknown, .colon, .equals, .quote, .start, .doubleColon, .end]
            case .variableValue: [.identifier, .unknown, .start, .end]
            }
        }
    }

    private let tokens: [MacroToken]
    private var index = 0

    static func parse(_ text: MacroText) -> [MacroDocumentElement] {
        var parser = MacroParser(tokens: MacroLexer.tokenize(text))
        return parser.parseDocument()
    }

    private init(tokens: [MacroToken]) {
        self.tokens = tokens
    }

    private func kind(at offset: Int = 0) -> MacroTokenKind? {
        let position = index + offset
        return position < tokens.count ? tokens[position].kind : nil
    }

    private static let macroBodyStarts: Set<MacroTokenKind> = [
        .flag, .filterFlag, .localPrefix, .globalPrefix, .doubleSlash, .macroIdentifier,
    ]

    private mutating func parseDocument() -> [MacroDocumentElement] {
        var elements: [MacroDocumentElement] = []
        while index < tokens.count {
            let token = tokens[index]
            switch token.kind {
            case .plaintext, .plaintextOpenBrace:
                elements.append(.plaintext(token))
                index += 1
            case .start:
                // LL(2): a macro only when the next token can begin a macro body.
                if let next = kind(at: 1), Self.macroBodyStarts.contains(next) {
                    elements.append(.macro(parseMacro(in: .document)))
                } else {
                    elements.append(.plaintext(token))
                    index += 1
                }
            default:
                // In-repetition recovery: skip tokens that cannot start a document item.
                // Their text still reaches the output through the gaps between items.
                index += 1
            }
        }
        return elements
    }

    private mutating func parseMacro(in context: Context) -> MacroNode {
        let node = MacroNode(start: tokens[index])
        index += 1

        while let kind = kind(), kind == .flag || kind == .filterFlag {
            node.flags.append(tokens[index])
            node.lastToken = tokens[index]
            index += 1
        }

        switch kind() {
        case .localPrefix?, .globalPrefix?:
            guard let expression = parseVariableExpression(node) else {
                return node
            }
            node.body = .variable(expression)
        case .doubleSlash?, .macroIdentifier?:
            let identifier = tokens[index]
            node.lastToken = identifier
            index += 1
            let arguments = parseArguments(node)
            node.body = .regular(identifier: identifier, arguments: arguments)
        default:
            // No viable alternative: the macro is abandoned as it stands.
            return node
        }

        if kind() == .end {
            node.endToken = tokens[index]
            node.lastToken = tokens[index]
            index += 1
        } else if let next = kind(), !context.follows.contains(next), kind(at: 1) == .end {
            // Single-token deletion: drop the stray token and close the macro.
            index += 1
            node.endToken = tokens[index]
            node.lastToken = tokens[index]
            index += 1
        }
        return node
    }

    private static let argumentTokens: Set<MacroTokenKind> = [.identifier, .unknown, .colon, .equals, .quote]

    private mutating func parseArguments(_ node: MacroNode) -> [MacroArgument] {
        guard let first = kind() else {
            return []
        }
        if first == .doubleColon {
            var arguments: [MacroArgument] = []
            var separator = tokens[index]
            index += 1
            while true {
                var argument = parseArgument(node, allowingDoubleColons: false)
                argument.separators.append(separator)
                arguments.append(argument)
                guard kind() == .doubleColon else {
                    break
                }
                separator = tokens[index]
                node.lastToken = separator
                index += 1
            }
            return arguments
        }
        if first == .colon || first == .start || Self.argumentTokens.contains(first) {
            var separators: [MacroToken] = []
            if first == .colon {
                separators.append(tokens[index])
                node.lastToken = tokens[index]
                index += 1
            }
            var argument = parseArgument(node, allowingDoubleColons: true)
            argument.separators = separators
            return [argument]
        }
        return []
    }

    private mutating func parseArgument(_ node: MacroNode, allowingDoubleColons: Bool) -> MacroArgument {
        var argument = MacroArgument()
        while let kind = kind() {
            if kind == .start {
                let nested = parseMacro(in: .argument)
                argument.elements.append(.macro(nested))
                node.lastToken = nested.lastToken
            } else if Self.argumentTokens.contains(kind) || (allowingDoubleColons && kind == .doubleColon) {
                argument.elements.append(.token(tokens[index]))
                node.lastToken = tokens[index]
                index += 1
            } else {
                break
            }
        }
        return argument
    }

    private mutating func parseVariableExpression(_ node: MacroNode) -> MacroVariableExpression? {
        let scope = tokens[index]
        node.lastToken = scope
        index += 1
        var expression = MacroVariableExpression(scope: scope)

        if kind() == .varIdentifier {
            expression.identifier = tokens[index]
            node.lastToken = tokens[index]
            index += 1
        } else {
            let operatorStarts: Set<MacroTokenKind> = [.increment, .decrement, .varOperator, .end]
            if let next = kind(), operatorStarts.contains(next) {
                // Single-token insertion: an empty variable name.
            } else if kind(at: 1) == .varIdentifier {
                index += 1 // single-token deletion
                expression.identifier = tokens[index]
                node.lastToken = tokens[index]
                index += 1
            } else {
                return nil
            }
        }

        switch kind() {
        case .increment?, .decrement?:
            expression.operatorToken = tokens[index]
            node.lastToken = tokens[index]
            index += 1
        case .varOperator?:
            expression.operatorToken = tokens[index]
            node.lastToken = tokens[index]
            index += 1
            var value: [MacroElement] = []
            while let kind = kind() {
                if kind == .start {
                    let nested = parseMacro(in: .variableValue)
                    value.append(.macro(nested))
                    node.lastToken = nested.lastToken
                } else if kind == .identifier || kind == .unknown {
                    value.append(.token(tokens[index]))
                    node.lastToken = tokens[index]
                    index += 1
                } else {
                    break
                }
            }
            expression.value = value
        default:
            break
        }
        return expression
    }
}
