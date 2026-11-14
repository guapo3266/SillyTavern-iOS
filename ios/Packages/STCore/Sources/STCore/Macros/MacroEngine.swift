import Foundation

// The macro engine: walks the syntax tree and resolves macros
// (public/scripts/macros/engine/MacroEngine.js, MacroCstWalker.js, MacroRegistry.js).

public struct MacroFlags: Sendable, Equatable {
    public var immediate = false
    public var delayed = false
    public var reevaluate = false
    public var filter = false
    public var closingBlock = false
    /// `#`: keep the whitespace of scoped content.
    public var preserveWhitespace = false

    init(symbols: [String] = []) {
        for symbol in symbols {
            switch symbol {
            case "!": immediate = true
            case "?": delayed = true
            case "~": reevaluate = true
            case ">": filter = true
            case "/": closingBlock = true
            case "#": preserveWhitespace = true
            default: break
            }
        }
    }
}

public enum MacroValueType: Sendable {
    case string
    case integer
    case number
    case boolean

    func accepts(_ value: String) -> Bool {
        let trimmed = jsTrim(value)
        switch self {
        case .string:
            return true
        case .integer:
            let body = trimmed.hasPrefix("-") ? trimmed.dropFirst() : Substring(trimmed)
            return !body.isEmpty && body.allSatisfy { $0.isASCII && $0.isNumber }
        case .number:
            return JSNumberFormat.parse(trimmed).isFinite
        case .boolean:
            return isTrueBoolean(trimmed) || isFalseBoolean(trimmed)
        }
    }
}

/// A macro failing in a way that should leave its text in place.
struct MacroRuntimeError: Error {
    var message: String
}

/// What a macro handler receives (`MacroExecutionContext`).
public struct MacroInvocation {
    public let name: String
    /// Every argument, unresolved when the macro delays resolution.
    public let args: [String]
    /// Positional arguments up to the macro's maximum.
    public let unnamedArgs: [String]
    /// Arguments beyond the positional ones, for list macros.
    public let list: [String]?
    public let flags: MacroFlags
    public let isScoped: Bool
    /// The text between the braces, with nested macros resolved.
    public let raw: String
    public let rawOriginal: String
    public let rawArgs: [String]
    /// Position of the macro in the top-level text; seeds {{pick}}.
    public let globalOffset: Int
    public let env: MacroEnvironment
    let engine: MacroEngine

    public func argument(_ index: Int) -> String? {
        index < unnamedArgs.count ? unnamedArgs[index] : nil
    }

    /// Resolves macros in `text` with the same environment.
    public func resolve(_ text: String, offsetDelta: Int = 0) -> String {
        engine.evaluate(text, env: env, contextOffset: globalOffset + offsetDelta)
    }

    public func trimContent(_ content: String, trimIndent: Bool = true) -> String {
        MacroEngine.trimScopedContent(content, trimIndent: trimIndent)
    }
}

public typealias MacroHandler = (MacroInvocation) throws -> String

public struct MacroDefinition {
    public var name: String
    public var aliases: [String] = []
    public var minArgs = 0
    public var maxArgs = 0
    public var argumentTypes: [[MacroValueType]] = []
    /// `nil` for macros without a list tail.
    public var list: (min: Int, max: Int?)?
    public var strictArgs = true
    /// Arguments reach the handler unresolved (control flow such as {{if}}).
    public var delayArgResolution = false
    public var handler: MacroHandler
    /// Set on alias entries: the primary name.
    var aliasOf: String?

    public init(
        name: String,
        aliases: [String] = [],
        required: Int = 0,
        optional: Int = 0,
        types: [[MacroValueType]] = [],
        list: (min: Int, max: Int?)? = nil,
        strictArgs: Bool = true,
        delayArgResolution: Bool = false,
        handler: @escaping MacroHandler
    ) {
        self.name = name
        self.aliases = aliases
        minArgs = required
        maxArgs = required + optional
        argumentTypes = types
        self.list = list
        self.strictArgs = strictArgs
        self.delayArgResolution = delayArgResolution
        self.handler = handler
    }

    func acceptsArgumentCount(_ count: Int) -> Bool {
        guard let list else {
            return count >= minArgs && count <= maxArgs
        }
        if count < minArgs + list.min {
            return false
        }
        if let maximum = list.max, max(0, count - maxArgs) > maximum {
            return false
        }
        return true
    }
}

/// Registered macros, looked up case-insensitively.
public final class MacroRegistry {
    private var macros: [String: MacroDefinition] = [:]

    public init() {}

    public func register(_ definition: MacroDefinition) {
        macros[definition.name.lowercased()] = definition
        for alias in definition.aliases {
            var entry = definition
            entry.name = alias
            entry.aliasOf = definition.name
            macros[alias.lowercased()] = entry
        }
    }

    public func unregister(_ name: String) {
        macros[name.lowercased()] = nil
    }

    public func macro(named name: String) -> MacroDefinition? {
        let trimmed = jsTrim(name)
        guard !trimmed.isEmpty else {
            return nil
        }
        return macros[trimmed.lowercased()]
    }

    /// The primary definition, following aliases.
    public func primaryMacro(named name: String) -> MacroDefinition? {
        guard let definition = macro(named: name) else {
            return nil
        }
        if let primary = definition.aliasOf {
            return macro(named: primary)
        }
        return definition
    }

    public var allNames: [String] {
        Array(macros.keys)
    }
}

/// Per-evaluation macros supplied by the caller (`dynamicMacros`).
public enum DynamicMacro {
    case value(String)
    case function((MacroInvocation) -> String)
    case definition(MacroDefinition)
}

/// `MacroEnv`: what macros can see during one evaluation.
public final class MacroEnvironment {
    public var content: String
    public var contentHash: Int64
    public var user = ""
    public var char = ""
    public var group = ""
    public var groupNotMuted = ""
    public var notChar = ""
    /// Character card fields, resolved lazily (`getCharacterCardFieldsLazy`).
    public var character: CharacterCardFields?
    public var model = ""
    /// Applied to every macro result.
    public var postProcess: (String) -> String = { $0 }
    /// Keys are lowercased.
    public var dynamicMacros: [String: DynamicMacro] = [:]
    /// Chat state, variables, settings and clock shared with the rest of the app.
    public let state: MacroState

    private var original: String?
    private var originalConsumed = false

    public init(content: String, state: MacroState) {
        self.content = content
        contentHash = STHash.stringHash(content)
        self.state = state
    }

    /// `{{original}}` is substituted once per evaluation.
    public func setOriginal(_ text: String?) {
        original = text
        originalConsumed = false
    }

    func consumeOriginal() throws -> String {
        guard let original else {
            throw MacroRuntimeError(message: "{{original}} requires an original prompt.")
        }
        guard !originalConsumed else {
            return ""
        }
        originalConsumed = true
        return original
    }
}

/// Lazily resolved card fields of the active character.
public final class CharacterCardFields {
    private let resolvers: [String: () -> String]
    private let greetingsResolver: () -> [String]
    private var cache: [String: String] = [:]
    private var greetingsCache: [String]?

    public init(resolvers: [String: () -> String], alternateGreetings: @escaping () -> [String]) {
        self.resolvers = resolvers
        greetingsResolver = alternateGreetings
    }

    public convenience init(values: [String: String], alternateGreetings: [String] = []) {
        self.init(resolvers: values.mapValues { value in { value } }, alternateGreetings: { alternateGreetings })
    }

    /// One of: system, jailbreak, description, personality, scenario, persona,
    /// mesExamples, version, charDepthPrompt, creatorNotes, firstMessage.
    public subscript(_ field: String) -> String {
        if let cached = cache[field] {
            return cached
        }
        let value = resolvers[field]?() ?? ""
        cache[field] = value
        return value
    }

    public var alternateGreetings: [String] {
        if let greetingsCache {
            return greetingsCache
        }
        let value = greetingsResolver()
        greetingsCache = value
        return value
    }
}

// MARK: - Engine

public final class MacroEngine {
    public static let elseMarker = "\u{0000}\u{001F}ELSE\u{001F}\u{0000}"

    public let registry: MacroRegistry

    public init(registry: MacroRegistry) {
        self.registry = registry
    }

    /// An engine with every built-in macro.
    public static func standard() -> MacroEngine {
        let registry = MacroRegistry()
        MacroLibrary.registerAll(in: registry)
        return MacroEngine(registry: registry)
    }

    /// `MacroEngine.evaluate`.
    public func evaluate(_ input: String, env: MacroEnvironment, contextOffset: Int = 0) -> String {
        guard !input.isEmpty else {
            return ""
        }
        let text = MacroText(Self.preProcess(input))
        let elements = MacroParser.parse(text)
        let evaluated = evaluateDocument(text, elements: elements, contextOffset: contextOffset, env: env)
        return Self.postProcess(evaluated)
    }

    // MARK: Processors

    static func preProcess(_ text: String) -> String {
        var result = text
        // {{time_UTC-10}} → {{time::UTC-10}}
        result = RegexHelper.replace(#"\{\{time_(UTC[+-]\d+)\}\}"#, in: result, caseInsensitive: true) { groups in
            "{{time::\(groups[1] ?? "")}}"
        }
        let markers: [(String, String)] = [
            ("<USER>", "{{user}}"), ("<BOT>", "{{char}}"), ("<CHAR>", "{{char}}"),
            ("<GROUP>", "{{group}}"), ("<CHARIFNOTGROUP>", "{{charIfNotGroup}}"),
        ]
        for (marker, replacement) in markers where result.range(of: marker, options: .caseInsensitive) != nil {
            result = result.replacingOccurrences(of: marker, with: replacement, options: .caseInsensitive)
        }
        return result
    }

    static func postProcess(_ text: String) -> String {
        var result = text
        // \{ → {, \} → }
        result = RegexHelper.replace(#"\\([{}])"#, in: result) { groups in groups[1] ?? "" }
        // The legacy {{trim}} also eats the line breaks around it.
        result = RegexHelper.replace(#"(?:\r?\n)*\{\{trim\}\}(?:\r?\n)*"#, in: result, caseInsensitive: true) { _ in "" }
        return result.replacingOccurrences(of: elseMarker, with: "")
    }

    /// `normalizeMacroResult`.
    public static func normalize(_ value: JSONValue?) -> String {
        switch value {
        case nil, .null?: ""
        case .string(let text)?: text
        case .number(let number)?: JSNumberFormat.string(from: number)
        case .bool(let flag)?: flag ? "true" : "false"
        case let value?: JSON.stringify(value)
        }
    }

    /// `trimScopedContent`: trims, and removes the first non-empty line's indentation
    /// from every line.
    public static func trimScopedContent(_ content: String, trimIndent: Bool = true) -> String {
        guard !content.isEmpty else {
            return ""
        }
        guard trimIndent else {
            return jsTrim(content)
        }
        let lines = content.components(separatedBy: "\n")
        func indentation(_ line: String) -> Int {
            line.prefix { $0 == " " || $0 == "\t" }.count
        }
        var baseIndent = 0
        for line in lines where !jsTrim(line).isEmpty {
            baseIndent = indentation(line)
            break
        }
        guard baseIndent > 0 else {
            return jsTrim(content)
        }
        let dedented = lines.map { line -> String in
            if indentation(line) >= baseIndent {
                return String(line.dropFirst(baseIndent))
            }
            return jsTrimStart(line)
        }
        return jsTrim(dedented.joined(separator: "\n"))
    }

    // MARK: Walking

    private struct Item {
        enum Kind {
            case plaintext
            case macro(MacroNode)
        }

        var kind: Kind
        var start: Int
        var end: Int
        var scopedContent: (start: Int, end: Int, closingEnd: Int)?
        var keepRaw = false
    }

    private func evaluateDocument(_ text: MacroText, elements: [MacroDocumentElement], contextOffset: Int, env: MacroEnvironment) -> String {
        var items = collectItems(elements)
        items = processScopedMacros(items, text: text)
        guard !items.isEmpty else {
            return text.slice(0)
        }

        var result = ""
        var cursor = 0
        for item in items {
            if item.start > cursor {
                result += text.slice(cursor, item.start)
            }
            switch item.kind {
            case .plaintext:
                result += text.slice(item.start, item.end + 1)
                cursor = item.end + 1
            case .macro(let node):
                if item.keepRaw {
                    result += text.slice(item.start, item.end + 1)
                    cursor = item.end + 1
                } else {
                    result += evaluateMacro(node, text: text, contextOffset: contextOffset, env: env, scoped: item.scopedContent)
                    if let scoped = item.scopedContent, scoped.closingEnd > item.end {
                        cursor = scoped.closingEnd + 1
                    } else {
                        cursor = item.end + 1
                    }
                }
            }
        }
        if cursor < text.count {
            result += text.slice(cursor)
        }
        return result
    }

    private func collectItems(_ elements: [MacroDocumentElement]) -> [Item] {
        var items: [Item] = []
        for element in elements {
            switch element {
            case .plaintext(let token):
                items.append(Item(kind: .plaintext, start: token.start, end: token.end))
            case .macro(let node):
                if node.isComplete {
                    items.append(Item(kind: .macro(node), start: node.location.start, end: node.location.end))
                } else {
                    flatten(node, into: &items)
                }
            }
        }
        items.sort { lhs, rhs in
            lhs.start != rhs.start ? lhs.start < rhs.start : lhs.end < rhs.end
        }
        return items
    }

    /// An unclosed macro becomes plain text, except for complete macros nested in it.
    private func flatten(_ node: MacroNode, into items: inout [Item]) {
        func addToken(_ token: MacroToken) {
            items.append(Item(kind: .plaintext, start: token.start, end: token.end))
        }
        func addElements(_ elements: [MacroElement]) {
            for element in elements {
                switch element {
                case .token(let token):
                    addToken(token)
                case .macro(let nested):
                    if nested.isComplete {
                        items.append(Item(kind: .macro(nested), start: nested.location.start, end: nested.location.end))
                    } else {
                        flatten(nested, into: &items)
                    }
                }
            }
        }

        addToken(node.startToken)
        node.flags.forEach(addToken)
        switch node.body {
        case .none:
            break
        case .regular(let identifier, let arguments):
            addToken(identifier)
            for argument in arguments {
                argument.separators.forEach(addToken)
                addElements(argument.elements)
            }
        case .variable(let expression):
            addToken(expression.scope)
            if let identifier = expression.identifier {
                addToken(identifier)
            }
            if let operatorToken = expression.operatorToken {
                addToken(operatorToken)
            }
            addElements(expression.value ?? [])
        }
    }

    // MARK: Scoped macros

    private struct MacroInfo {
        var name: String
        var isClosing: Bool
        var argumentCount: Int
        var start: Int
        var end: Int
    }

    /// `extractMacroInfo`: `nil` for variable expressions and incomplete macros.
    private func macroInfo(_ node: MacroNode, text: MacroText) -> MacroInfo? {
        guard let endToken = node.endToken, case .regular(let identifier, let arguments) = node.body else {
            return nil
        }
        let name = text.image(of: identifier)
        var isClosing = node.flags.contains { text[$0.start] == 0x2F }
        // {{///}} lexes as the comment macro with a "/" argument; treat it as closing.
        if !isClosing, name == "//", let firstArgument = arguments.first,
           let firstElement = firstArgument.elements.min(by: { ($0.range?.start ?? .max) < ($1.range?.start ?? .max) }),
           case .token(let token) = firstElement, text.image(of: token).hasPrefix("/") {
            isClosing = true
        }
        return MacroInfo(name: name, isClosing: isClosing, argumentCount: arguments.count, start: node.startToken.start, end: endToken.end)
    }

    private func canAcceptScopedContent(_ info: MacroInfo) -> Bool {
        guard let definition = registry.primaryMacro(named: info.name) else {
            return true
        }
        if definition.list != nil {
            return false
        }
        let count = info.argumentCount + 1
        return count >= definition.minArgs && count <= definition.maxArgs
    }

    /// `processScopedMacros`: pairs `{{name}}…{{/name}}` and turns the content in
    /// between into the opening macro's last argument.
    private func processScopedMacros(_ items: [Item], text: MacroText) -> [Item] {
        var items = items
        struct Entry {
            var index: Int
            var info: MacroInfo
            var matched = false
        }
        var entries: [Entry] = []
        for (index, item) in items.enumerated() {
            if case .macro(let node) = item.kind, let info = macroInfo(node, text: text) {
                entries.append(Entry(index: index, info: info))
            }
        }

        var pairs: [(opening: Int, closing: Int)] = []
        var insideScope = Set<Int>()

        for position in entries.indices {
            let open = entries[position]
            if open.info.isClosing || entries[position].matched || insideScope.contains(open.index) {
                continue
            }
            // Find the matching closing macro, tracking nesting of the same name.
            var depth = 1
            var closingPosition: Int?
            for candidate in (position + 1)..<entries.count where !entries[candidate].matched {
                let info = entries[candidate].info
                guard info.name.lowercased() == open.info.name.lowercased() else {
                    continue
                }
                if info.isClosing {
                    depth -= 1
                    if depth == 0 {
                        closingPosition = candidate
                        break
                    }
                } else if canAcceptScopedContent(info) {
                    depth += 1
                }
            }
            guard let closingPosition else {
                continue
            }
            if !canAcceptScopedContent(open.info) {
                items[open.index].keepRaw = true
                items[entries[closingPosition].index].keepRaw = true
                entries[position].matched = true
                entries[closingPosition].matched = true
                continue
            }
            entries[position].matched = true
            entries[closingPosition].matched = true
            let closingIndex = entries[closingPosition].index
            pairs.append((open.index, closingIndex))
            for inside in (open.index + 1)..<closingIndex {
                insideScope.insert(inside)
            }
        }

        for entry in entries where entry.info.isClosing && !entry.matched {
            items[entry.index].keepRaw = true
        }
        guard !pairs.isEmpty else {
            return items
        }

        var removed = Set<Int>()
        for pair in pairs {
            let opening = items[pair.opening]
            let closing = items[pair.closing]
            items[pair.opening].scopedContent = (opening.end + 1, closing.start - 1, closing.end)
            for index in (pair.opening + 1)...pair.closing {
                removed.insert(index)
            }
        }
        return items.enumerated().filter { !removed.contains($0.offset) }.map(\.element)
    }

    // MARK: Evaluating a macro

    private func evaluateMacro(
        _ node: MacroNode,
        text: MacroText,
        contextOffset: Int,
        env: MacroEnvironment,
        scoped: (start: Int, end: Int, closingEnd: Int)?
    ) -> String {
        if case .variable(let expression) = node.body {
            return evaluateVariableExpression(expression, text: text, contextOffset: contextOffset, env: env)
        }
        guard case .regular(let identifier, let arguments) = node.body, let endToken = node.endToken else {
            return text.slice(node.location.start, node.location.end + 1)
        }

        let name = text.image(of: identifier)
        let flags = MacroFlags(symbols: node.flags.map { text.image(of: $0) })
        let innerStart = node.startToken.end + 1
        let innerEnd = endToken.start - 1
        let delayResolution = registry.macro(named: name)?.delayArgResolution == true

        var args: [String] = []
        var rawArgs: [String] = []
        var evaluated: [(value: String, start: Int, end: Int)] = []

        for argument in arguments {
            guard let location = argument.location else {
                args.append("")
                rawArgs.append("")
                continue
            }
            let raw = text.slice(location.start, location.end + 1)
            rawArgs.append(raw)
            let value = delayResolution ? raw : evaluateRaw(raw, contextOffset: contextOffset + location.start, env: env)
            args.append(value)
            evaluated.append((value, location.start, location.end))
        }

        if let scoped {
            if scoped.start > scoped.end {
                args.append("")
                rawArgs.append("")
            } else {
                let raw = text.slice(scoped.start, scoped.end + 1)
                rawArgs.append(raw)
                var value: String
                if delayResolution {
                    value = raw
                } else {
                    value = evaluateRaw(raw, contextOffset: contextOffset + scoped.start, env: env)
                    if !flags.preserveWhitespace {
                        value = Self.trimScopedContent(value)
                    }
                }
                args.append(value)
                evaluated.append((value, scoped.start, scoped.end))
            }
        }

        evaluated.sort { $0.start < $1.start }
        var rawInner = ""
        if innerStart <= innerEnd {
            var cursor = innerStart
            for entry in evaluated {
                if entry.start > cursor {
                    rawInner += text.slice(cursor, entry.start)
                }
                rawInner += entry.value
                cursor = entry.end + 1
            }
            if cursor <= innerEnd {
                rawInner += text.slice(cursor, innerEnd + 1)
            }
        }

        let range = node.location
        let call = MacroCall(
            name: name,
            args: args,
            flags: flags,
            isScoped: scoped != nil,
            rawInner: rawInner,
            rawWithBraces: text.slice(range.start, range.end + 1),
            rawArgs: rawArgs,
            globalOffset: contextOffset + range.start
        )
        return resolve(call, env: env)
    }

    private func evaluateRaw(_ raw: String, contextOffset: Int, env: MacroEnvironment) -> String {
        guard !raw.isEmpty else {
            return ""
        }
        let text = MacroText(raw)
        let elements = MacroParser.parse(text)
        return evaluateDocument(text, elements: elements, contextOffset: contextOffset, env: env)
    }

    struct MacroCall {
        var name: String
        var args: [String]
        var flags: MacroFlags
        var isScoped: Bool
        var rawInner: String
        var rawWithBraces: String
        var rawArgs: [String]
        var globalOffset: Int
    }

    /// `#resolveMacro`: unknown macros and failures keep their text (with nested
    /// macros already resolved).
    private func resolve(_ call: MacroCall, env: MacroEnvironment) -> String {
        let raw = "{{\(call.rawInner)}}"
        guard !call.name.isEmpty else {
            return raw
        }

        var definition: MacroDefinition?
        if let dynamic = env.dynamicMacros[call.name.lowercased()] {
            switch dynamic {
            case .value(let value):
                definition = MacroDefinition(name: call.name) { _ in value }
            case .function(let function):
                definition = MacroDefinition(name: call.name) { invocation in function(invocation) }
            case .definition(var custom):
                custom.name = call.name
                definition = custom
            }
        }
        if definition == nil {
            definition = registry.macro(named: call.name)
        }
        guard let definition else {
            return raw
        }

        do {
            let result = try execute(definition, call: call, env: env)
            return env.postProcess(result)
        } catch {
            return raw
        }
    }

    private func execute(_ definition: MacroDefinition, call: MacroCall, env: MacroEnvironment) throws -> String {
        let args = call.args
        if !definition.acceptsArgumentCount(args.count), definition.strictArgs {
            throw MacroRuntimeError(message: "Macro \"\(definition.name)\" called with \(args.count) unnamed arguments.")
        }
        let unnamedCount = min(args.count, definition.maxArgs)
        let unnamed = Array(args.prefix(unnamedCount))
        let list: [String]? = definition.list == nil ? nil : (args.count > definition.maxArgs ? Array(args.dropFirst(definition.maxArgs)) : [])

        for (index, value) in unnamed.enumerated() where index < definition.argumentTypes.count {
            let types = definition.argumentTypes[index]
            if !types.isEmpty, !types.contains(where: { $0.accepts(value) }), definition.strictArgs {
                throw MacroRuntimeError(message: "Macro \"\(definition.name)\" argument \(index + 1) has the wrong type.")
            }
        }

        let invocation = MacroInvocation(
            name: definition.name,
            args: args,
            unnamedArgs: unnamed,
            list: list,
            flags: call.flags,
            isScoped: call.isScoped,
            raw: call.rawInner,
            rawOriginal: call.rawWithBraces,
            rawArgs: call.rawArgs,
            globalOffset: call.globalOffset,
            env: env,
            engine: self
        )
        return try definition.handler(invocation)
    }

    // MARK: Variable shorthand

    private func evaluateVariableExpression(
        _ expression: MacroVariableExpression,
        text: MacroText,
        contextOffset: Int,
        env: MacroEnvironment
    ) -> String {
        let isGlobal = text[expression.scope.start] == 0x24
        let name = expression.identifier.map { text.image(of: $0) } ?? ""
        let scope = isGlobal ? env.state.globalVariables : env.state.localVariables
        let operatorImage = expression.operatorToken.map { text.image(of: $0) }

        var cached: String?
        let value: () -> String = { [self] in
            if let cached {
                return cached
            }
            let resolved = self.evaluateVariableValue(expression.value ?? [], text: text, contextOffset: contextOffset, env: env)
            cached = resolved
            return resolved
        }
        func isFalsy(_ current: JSONValue?) -> Bool {
            guard let current, current.isTruthy else {
                return true
            }
            return isFalseBoolean(Self.normalize(current))
        }

        switch operatorImage {
        case nil:
            return Self.normalize(scope.get(name))
        case "++":
            return Self.normalize(scope.add(name, .number(1)))
        case "--":
            return Self.normalize(scope.add(name, .number(-1)))
        case "=":
            scope.set(name, .string(value()))
            return ""
        case "+=":
            scope.add(name, .string(value()))
            return ""
        case "-=":
            let number = JSNumberFormat.parse(value())
            if !number.isNaN {
                scope.add(name, .number(-number))
            }
            return ""
        case "||":
            let current = scope.get(name)
            return isFalsy(current) ? Self.normalize(.string(value())) : Self.normalize(current)
        case "??":
            return scope.has(name) ? Self.normalize(scope.get(name)) : value()
        case "||=":
            let current = scope.get(name)
            if isFalsy(current) {
                scope.set(name, .string(value()))
                return value()
            }
            return Self.normalize(current)
        case "??=":
            if !scope.has(name) {
                scope.set(name, .string(value()))
                return value()
            }
            return Self.normalize(scope.get(name))
        case "==":
            return Self.normalize(scope.get(name)) == value() ? "true" : "false"
        case "!=":
            return Self.normalize(scope.get(name)) != value() ? "true" : "false"
        case ">", ">=", "<", "<=":
            let current = scope.get(name).jsNumber
            let other = JSNumberFormat.parse(value())
            guard !current.isNaN, !other.isNaN else {
                return "false"
            }
            let result: Bool
            switch operatorImage {
            case ">": result = current > other
            case ">=": result = current >= other
            case "<": result = current < other
            default: result = current <= other
            }
            return result ? "true" : "false"
        default:
            return ""
        }
    }

    private func evaluateVariableValue(_ elements: [MacroElement], text: MacroText, contextOffset: Int, env: MacroEnvironment) -> String {
        let ranges = elements.compactMap(\.range)
        guard let start = ranges.map(\.start).min(), let end = ranges.map(\.end).max() else {
            return ""
        }
        let nested: [MacroNode] = elements.compactMap { element in
            if case .macro(let node) = element { node } else { nil }
        }.sorted { $0.location.start < $1.location.start }

        guard !nested.isEmpty else {
            return jsTrim(text.slice(start, end + 1))
        }
        var result = ""
        var cursor = start
        for node in nested {
            if node.location.start > cursor {
                result += text.slice(cursor, node.location.start)
            }
            result += evaluateMacro(node, text: text, contextOffset: contextOffset, env: env, scoped: nil)
            cursor = node.location.end + 1
        }
        if cursor <= end {
            result += text.slice(cursor, end + 1)
        }
        return jsTrim(result)
    }

    // MARK: Helpers for macros

    /// Splits `{{if}}` content on its top-level `{{else}}` (`splitOnTopLevelElse`).
    func splitOnTopLevelElse(_ content: String) -> (then: String, else: String?) {
        let text = MacroText(content)
        var depth = 0
        for element in MacroParser.parse(text) {
            guard case .macro(let node) = element, let info = macroInfo(node, text: text) else {
                continue
            }
            if info.name == "if", !info.isClosing, info.argumentCount == 1 {
                depth += 1
            } else if info.name == "if", info.isClosing {
                depth -= 1
            } else if info.name == "else", depth == 0 {
                return (text.slice(0, info.start), text.slice(info.end + 1))
            }
        }
        return (content, nil)
    }
}

