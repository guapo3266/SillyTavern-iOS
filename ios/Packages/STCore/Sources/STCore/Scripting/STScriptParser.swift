import Foundation

// MARK: - Parser

struct STScriptParser {
    private let text: String
    private let chars: [Character]
    private var index: Int = 0
    private var flags: STScriptParserFlags
    private var jumpedEscapeSequence = false

    private static let splitCommands: [String: Int?] = [
        "times": 1,
        "let": 1,
        "var": 1,
        "if": nil,
        "while": nil,
        "run": 1,
    ]

    private static let rawQuoteCommands: Set<String> = [
        "send", "sendas", "sys", "nar",
    ]

    init(text: String, flags: STScriptParserFlags) {
        self.text = text
        self.chars = Array(text)
        self.flags = flags
    }

    mutating func parseRoot() throws -> STScriptClosure {
        try parseClosure(isRoot: true, singleBrace: false)
    }

    private var isAtEnd: Bool { index >= chars.count }

    private var currentChar: Character? {
        index < chars.count ? chars[index] : nil
    }

    private mutating func take(_ count: Int = 1) -> String {
        guard count > 0, index < chars.count else { return "" }
        let end = min(index + count, chars.count)
        let slice = String(chars[index..<end])
        index = end
        jumpedEscapeSequence = false
        return slice
    }

    private mutating func discardWhitespace() {
        while index < chars.count, chars[index].isWhitespace {
            index += 1
            jumpedEscapeSequence = false
        }
    }

    private func startsWith(_ literal: String, at pos: Int) -> Bool {
        let pattern = Array(literal)
        guard pos >= 0, pos + pattern.count <= chars.count else { return false }
        for offset in 0..<pattern.count {
            if chars[pos + offset] != pattern[offset] { return false }
        }
        return true
    }

    private mutating func testSymbol(_ sequence: String, offset: Int = 0) -> Bool {
        if !flags.strictEscaping {
            return testSymbolLoose(sequence, offset: offset)
        }
        let escapeOffset = jumpedEscapeSequence ? -1 : 0
        var escapePos = index + offset + escapeOffset
        var escapes = 0
        while escapePos >= 0, escapePos < chars.count, chars[escapePos] == "\\" {
            escapes += 1
            escapePos += 1
        }
        guard startsWith(sequence, at: escapePos) else { return false }
        if escapes == 0 { return true }
        if !jumpedEscapeSequence, offset == 0 {
            index += 1
            jumpedEscapeSequence = true
        }
        return false
    }

    private mutating func testSymbolLoose(_ sequence: String, offset: Int = 0) -> Bool {
        let escapeOffset = jumpedEscapeSequence ? -1 : 0
        let pos = index + offset + escapeOffset
        let hasEscape = pos >= 0 && pos < chars.count && chars[pos] == "\\"
        let targetPos = pos + (hasEscape ? 1 : 0)
        guard startsWith(sequence, at: targetPos) else { return false }
        if !hasEscape { return true }
        if !jumpedEscapeSequence, offset == 0 {
            index += 1
            jumpedEscapeSequence = true
        }
        return false
    }

    private mutating func testWhitespace(offset: Int = 0) -> Bool {
        let pos = index + offset
        guard pos >= 0, pos < chars.count else { return false }
        return chars[pos].isWhitespace
    }

    private func isInsideMacroBraces() -> Bool {
        var depth = 0
        var cursor = 0
        while cursor + 1 < index, cursor + 1 < chars.count {
            if chars[cursor] == "{", chars[cursor + 1] == "{" {
                depth += 1
                cursor += 2
            } else if chars[cursor] == "}", chars[cursor + 1] == "}" {
                depth = max(0, depth - 1)
                cursor += 2
            } else {
                cursor += 1
            }
        }
        return depth > 0
    }

    private mutating func testClosureStart() -> (isClosure: Bool, singleBrace: Bool) {
        if testSymbol("{:") {
            return (true, false)
        }
        guard startsWith("{", at: index), !startsWith("{{", at: index), !startsWith("{:", at: index) else {
            return (false, false)
        }
        // Only treat `{ ... }` as a command block when the trimmed interior starts with `/`
        // (or is a comment `/*` / `//`), keeping JSON literals `{}` / `{"a":1}` intact.
        var scan = index + 1
        while scan < chars.count, chars[scan].isWhitespace {
            scan += 1
        }
        guard scan < chars.count, chars[scan] == "/" else {
            return (false, false)
        }
        return (true, true)
    }

    private mutating func testClosureEnd(isRoot: Bool, singleBrace: Bool) throws -> Bool {
        if isRoot {
            return isAtEnd
        }
        if isAtEnd {
            throw STScriptError.unclosedClosure(position: index)
        }
        if singleBrace {
            if isInsideMacroBraces() {
                return false
            }
            return testSymbol("}") && !startsWith("}}", at: index)
        }
        return testSymbol(":}")
    }

    private mutating func testCommandEnd(isRootClosure: Bool, singleBraceClosure: Bool) throws -> Bool {
        if try testClosureEnd(isRoot: isRootClosure, singleBrace: singleBraceClosure) {
            return true
        }
        if testSymbol("|") && !isInsideMacroBraces() {
            return true
        }
        return false
    }

    private mutating func testNamedArgument() -> Bool {
        var cursor = index
        guard cursor < chars.count, isWordChar(chars[cursor]) else { return false }
        while cursor < chars.count, isWordChar(chars[cursor]) {
            cursor += 1
        }
        return cursor < chars.count && chars[cursor] == "="
    }

    private func isWordChar(_ ch: Character) -> Bool {
        ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_")
    }

    private mutating func parseClosure(isRoot: Bool, singleBrace: Bool) throws -> STScriptClosure {
        if !isRoot {
            _ = take(singleBrace ? 1 : 2)
        }
        let textStart = index
        var parameterDefaults: [STScriptNamedArgument] = []
        var commands: [STScriptCommand] = []
        var injectPipe = true

        discardWhitespace()
        while testNamedArgument() {
            let arg = try parseNamedArgument(isRootClosure: isRoot, singleBraceClosure: singleBrace)
            parameterDefaults.append(arg)
            discardWhitespace()
        }

        while !(try testClosureEnd(isRoot: isRoot, singleBrace: singleBrace)) {
            if testSymbol("/*") {
                try skipBlockComment()
            } else if startsWith("//", at: index) || startsWith("/#", at: index) {
                skipComment(isRootClosure: isRoot, singleBraceClosure: singleBrace)
            } else if startsWith("/parser-flag ", at: index) {
                try parseParserFlag(isRootClosure: isRoot, singleBraceClosure: singleBrace)
            } else if testSymbol("/:") && !testSymbol(":}", offset: 1) {
                let cmd = try parseRunShorthand(isRootClosure: isRoot, singleBraceClosure: singleBrace)
                commands.append(cmd)
                injectPipe = true
            } else if testSymbol("/break"), isBreakBoundary(at: index + 6) {
                let cmd = try parseBreak(isRootClosure: isRoot, singleBraceClosure: singleBrace)
                commands.append(cmd)
            } else if testSymbol("/") {
                var cmd = try parseCommand(isRootClosure: isRoot, singleBraceClosure: singleBrace)
                cmd.injectPipe = injectPipe
                commands.append(cmd)
                injectPipe = true
            } else {
                while !(try testCommandEnd(isRootClosure: isRoot, singleBraceClosure: singleBrace)) {
                    _ = take()
                }
            }

            discardWhitespace()
            if testSymbol("|") {
                _ = take()
                if testSymbol("|") {
                    injectPipe = false
                    _ = take()
                }
            }
            discardWhitespace()
        }

        let rawText = String(chars[textStart..<index])
        if !isRoot {
            _ = take(singleBrace ? 1 : 2)
        }
        var executeNow = false
        if !isRoot, testSymbol("()") {
            _ = take(2)
            executeNow = true
        }
        return STScriptClosure(
            parameterDefaults: parameterDefaults,
            commands: commands,
            executeNow: executeNow,
            rawText: rawText
        )
    }

    private func isBreakBoundary(at pos: Int) -> Bool {
        if pos >= chars.count { return true }
        let ch = chars[pos]
        return ch.isWhitespace || ch == "|"
    }

    private mutating func skipBlockComment() throws {
        _ = take(2) // /*
        while true {
            if isAtEnd {
                throw STScriptError.unclosedBlockComment(position: index)
            }
            if testSymbol("/*") {
                try skipBlockComment()
                continue
            }
            if testSymbol("*|") {
                _ = take(2)
                return
            }
            _ = take()
        }
    }

    private mutating func skipComment(isRootClosure: Bool, singleBraceClosure: Bool) {
        _ = take(2) // // or /#
        while !isAtEnd {
            if testSymbol("|") {
                return
            }
            if !isRootClosure, singleBraceClosure ? startsWith("}", at: index) : startsWith(":}", at: index) {
                return
            }
            // Allow single-line `// comment\n/nextCommand` when no pipe terminates the comment line.
            if chars[index] == "\n" {
                var probe = index + 1
                while probe < chars.count, chars[probe].isWhitespace {
                    probe += 1
                }
                if probe < chars.count, chars[probe] == "/" {
                    return
                }
            }
            _ = take()
        }
    }

    private mutating func parseParserFlag(isRootClosure: Bool, singleBraceClosure: Bool) throws {
        _ = take("/parser-flag ".count)
        let args = try parseUnnamedArguments(split: true, splitCount: nil, rawQuotes: false, isRootClosure: isRootClosure, singleBraceClosure: singleBraceClosure)
        let values = args.compactMap { arg -> String? in
            if case .text(let s) = arg { return s }
            return nil
        }
        if let flagName = values.first?.uppercased() {
            let enabled = values.count > 1 ? isTrueBoolean(values[1]) : true
            switch flagName {
            case "STRICT_ESCAPING": flags.strictEscaping = enabled
            case "REPLACE_GETVAR": flags.replaceGetvar = enabled
            default: break
            }
        }
    }

    private mutating func parseRunShorthand(isRootClosure: Bool, singleBraceClosure: Bool) throws -> STScriptCommand {
        let start = index + 2
        _ = take(2) // /:
        let target: String
        if testSymbol("\"") {
            target = try parseQuotedValue(isRootClosure: isRootClosure, singleBraceClosure: singleBraceClosure)
        } else {
            target = try parseUnquotedToken(isRootClosure: isRootClosure, singleBraceClosure: singleBraceClosure)
        }
        discardWhitespace()
        var named: [STScriptNamedArgument] = []
        while testNamedArgument() {
            named.append(try parseNamedArgument(isRootClosure: isRootClosure, singleBraceClosure: singleBraceClosure))
            discardWhitespace()
        }
        discardWhitespace()
        guard try testCommandEnd(isRootClosure: isRootClosure, singleBraceClosure: singleBraceClosure) else {
            throw STScriptError.unexpectedCharacter(command: ":", position: index + 1)
        }
        return STScriptCommand(
            name: "run",
            injectPipe: true,
            isRunShorthand: true,
            namedArguments: named,
            unnamedArguments: [.text(target)],
            flags: flags,
            startOffset: start,
            endOffset: index
        )
    }

    private mutating func parseBreak(isRootClosure: Bool, singleBraceClosure: Bool) throws -> STScriptCommand {
        let start = index + 1
        _ = take("/break".count)
        discardWhitespace()
        var unnamed: [STScriptArgumentValue] = []
        if !(try testCommandEnd(isRootClosure: isRootClosure, singleBraceClosure: singleBraceClosure)) {
            unnamed = try parseUnnamedArguments(
                split: false,
                splitCount: nil,
                rawQuotes: false,
                isRootClosure: isRootClosure,
                singleBraceClosure: singleBraceClosure
            )
        }
        return STScriptCommand(
            name: "break",
            injectPipe: true,
            isBreak: true,
            unnamedArguments: unnamed,
            flags: flags,
            startOffset: start,
            endOffset: index
        )
    }

    private mutating func parseCommand(isRootClosure: Bool, singleBraceClosure: Bool) throws -> STScriptCommand {
        let start = index + 1
        _ = take() // /
        var name = ""
        while let ch = currentChar, !ch.isWhitespace, !(try testCommandEnd(isRootClosure: isRootClosure, singleBraceClosure: singleBraceClosure)) {
            name.append(take())
        }
        let lowerName = name.lowercased()
        discardWhitespace()

        var named: [STScriptNamedArgument] = []
        while testNamedArgument() {
            named.append(try parseNamedArgument(isRootClosure: isRootClosure, singleBraceClosure: singleBraceClosure))
            discardWhitespace()
        }
        discardWhitespace()

        var unnamed: [STScriptArgumentValue] = []
        if !(try testCommandEnd(isRootClosure: isRootClosure, singleBraceClosure: singleBraceClosure)) {
            let rawArg = named.last(where: { $0.name.lowercased() == "raw" })?.value
            let rawQuotes: Bool = {
                guard Self.rawQuoteCommands.contains(lowerName) else { return false }
                if case .text(let value)? = rawArg {
                    return !isFalseBoolean(value)
                }
                return true
            }()
            let shouldSplit = Self.splitCommands.keys.contains(lowerName)
            let splitCount = Self.splitCommands[lowerName] ?? nil
            unnamed = try parseUnnamedArguments(
                split: shouldSplit,
                splitCount: splitCount,
                rawQuotes: rawQuotes,
                isRootClosure: isRootClosure,
                singleBraceClosure: singleBraceClosure
            )
        }

        guard try testCommandEnd(isRootClosure: isRootClosure, singleBraceClosure: singleBraceClosure) else {
            throw STScriptError.unexpectedCharacter(command: name, position: index + 1)
        }
        return STScriptCommand(
            name: lowerName,
            injectPipe: true,
            namedArguments: named,
            unnamedArguments: unnamed,
            flags: flags,
            startOffset: start,
            endOffset: index
        )
    }

    private mutating func parseNamedArgument(isRootClosure: Bool, singleBraceClosure: Bool) throws -> STScriptNamedArgument {
        var key = ""
        while let ch = currentChar, isWordChar(ch) {
            key.append(take())
        }
        _ = take() // =
        let closureCheck = testClosureStart()
        let value: STScriptArgumentValue
        if closureCheck.isClosure {
            value = .closure(try parseClosure(isRoot: false, singleBrace: closureCheck.singleBrace))
        } else if testSymbol("\"") {
            value = .text(try parseQuotedValue(isRootClosure: isRootClosure, singleBraceClosure: singleBraceClosure))
        } else if testSymbol("[") {
            value = .text(try parseBracketValue())
        } else {
            value = .text(try parseUnquotedToken(isRootClosure: isRootClosure, singleBraceClosure: singleBraceClosure))
        }
        return STScriptNamedArgument(name: key, value: value)
    }

    private mutating func parseUnnamedArguments(
        split: Bool,
        splitCount: Int?,
        rawQuotes: Bool,
        isRootClosure: Bool,
        singleBraceClosure: Bool
    ) throws -> [STScriptArgumentValue] {
        var activeSplit = split
        var items: [(value: STScriptArgumentValue, isQuoted: Bool)] = []
        var buffer = jumpedEscapeSequence ? take() : ""
        var isList = activeSplit

        if !activeSplit, !rawQuotes, testSymbol("\"") {
            let quoted = try parseQuotedValue(isRootClosure: isRootClosure, singleBraceClosure: singleBraceClosure)
            items.append((.text(quoted), true))
            isList = true
        }

        while !(try testCommandEnd(isRootClosure: isRootClosure, singleBraceClosure: singleBraceClosure)) {
            if activeSplit, let splitCount, items.count >= splitCount {
                activeSplit = false
                if testSymbol("\"") {
                    let quoted = try parseQuotedValue(isRootClosure: isRootClosure, singleBraceClosure: singleBraceClosure)
                    items.append((.text(quoted), true))
                }
            }
            let closureCheck = testClosureStart()
            if closureCheck.isClosure {
                isList = true
                if !buffer.isEmpty {
                    items.append((.text(buffer), false))
                    buffer = ""
                }
                let closure = try parseClosure(isRoot: false, singleBrace: closureCheck.singleBrace)
                items.append((.closure(closure), false))
                if activeSplit { discardWhitespace() }
            } else if activeSplit {
                if testSymbol("\"") {
                    let quoted = try parseQuotedValue(isRootClosure: isRootClosure, singleBraceClosure: singleBraceClosure)
                    items.append((.text(quoted), true))
                } else if testSymbol("[") {
                    let listText = try parseBracketValue()
                    items.append((.text(listText), false))
                } else if !testWhitespace() {
                    let token = try parseUnquotedToken(isRootClosure: isRootClosure, singleBraceClosure: singleBraceClosure)
                    items.append((.text(token), false))
                } else {
                    discardWhitespace()
                    continue
                }
                discardWhitespace()
            } else {
                buffer.append(take())
            }
        }

        if isList, !buffer.isEmpty {
            items.append((.text(buffer), false))
            buffer = ""
        }

        if isList {
            if let first = items.first, case .text(let s) = first.value, !first.isQuoted {
                let trimmed = jsTrimStart(s)
                if trimmed.isEmpty {
                    items.removeFirst()
                } else {
                    items[0].value = .text(trimmed)
                }
            }
            if let last = items.last, case .text(let s) = last.value, !last.isQuoted {
                let trimmed = jsTrimEnd(s)
                if trimmed.isEmpty {
                    items.removeLast()
                } else {
                    items[items.count - 1].value = .text(trimmed)
                }
            }
            if split, let splitCount, splitCount + 1 < items.count {
                var joined = ""
                for idx in splitCount..<items.count {
                    if case .text(let text) = items[idx].value {
                        joined += items[idx].isQuoted ? "\"\(text)\"" : text
                    }
                }
                var collapsed = Array(items.prefix(splitCount)).map(\.value)
                collapsed.append(.text(joined))
                return collapsed
            }
            return items.map(\.value)
        }

        return [.text(jsTrim(buffer))]
    }

    private mutating func parseQuotedValue(isRootClosure: Bool, singleBraceClosure: Bool) throws -> String {
        _ = take() // opening "
        var value = ""
        while true {
            if isAtEnd {
                throw STScriptError.unclosedQuote(position: index)
            }
            if !flags.strictEscaping, try testCommandEnd(isRootClosure: isRootClosure, singleBraceClosure: singleBraceClosure) {
                throw STScriptError.unclosedQuote(position: index)
            }
            if testSymbol("\"") {
                _ = take()
                return value
            }
            value.append(take())
        }
    }

    private mutating func parseBracketValue() throws -> String {
        var value = take() // [
        while true {
            if isAtEnd {
                throw STScriptError.invalidArgument("Lista sin cerrar en posición \(index).")
            }
            if testSymbol("]") {
                value.append(take())
                return value
            }
            value.append(take())
        }
    }

    private mutating func parseUnquotedToken(isRootClosure: Bool, singleBraceClosure: Bool) throws -> String {
        var value = jumpedEscapeSequence ? take() : ""
        while !isAtEnd, !testWhitespace(), !(try testCommandEnd(isRootClosure: isRootClosure, singleBraceClosure: singleBraceClosure)) {
            value.append(take())
        }
        return value
    }
}
