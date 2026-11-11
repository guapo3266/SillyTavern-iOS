import Foundation

// MARK: - Errors

/// Errors raised while parsing or executing STscript.
public enum STScriptError: Error, Equatable, Sendable, LocalizedError {
    case unclosedClosure(position: Int)
    case unclosedQuote(position: Int)
    case unclosedBlockComment(position: Int)
    case unclosedComment(position: Int)
    case unexpectedCharacter(command: String, position: Int)
    case variableNotFound(String)
    case variableAlreadyExists(String)
    case invalidCondition(String)
    case invalidArgument(String)

    public var errorDescription: String? {
        switch self {
        case .unclosedClosure(let pos): "Cierre de bloque pendiente en posición \(pos)."
        case .unclosedQuote(let pos): "Comillas sin cerrar en posición \(pos)."
        case .unclosedBlockComment(let pos): "Comentario de bloque sin cerrar en posición \(pos)."
        case .unclosedComment(let pos): "Comentario sin cerrar en posición \(pos)."
        case .unexpectedCharacter(let command, let pos): "Fin inesperado del comando /\(command) en posición \(pos)."
        case .variableNotFound(let name): "No existe la variable «\(name)»."
        case .variableAlreadyExists(let name): "La variable «\(name)» ya existe en este ámbito."
        case .invalidCondition(let reason): "Condición inválida: \(reason)"
        case .invalidArgument(let reason): "Argumento inválido: \(reason)"
        }
    }
}

// MARK: - AST Types

/// Parser flags adjusted via `/parser-flag`.
public struct STScriptParserFlags: Sendable, Equatable {
    public var strictEscaping: Bool
    public var replaceGetvar: Bool

    public init(strictEscaping: Bool = false, replaceGetvar: Bool = false) {
        self.strictEscaping = strictEscaping
        self.replaceGetvar = replaceGetvar
    }
}

/// One named argument assignment (`key=value`).
public struct STScriptNamedArgument: Sendable, Equatable {
    public var name: String
    public var value: STScriptArgumentValue

    public init(name: String, value: STScriptArgumentValue) {
        self.name = name
        self.value = value
    }
}

/// A parsed named or unnamed argument value.
public indirect enum STScriptArgumentValue: Sendable, Equatable {
    case text(String)
    case closure(STScriptClosure)
    case composite([STScriptArgumentValue])
}

/// One parsed slash command invocation inside a closure.
public struct STScriptCommand: Sendable, Equatable {
    public var name: String
    public var injectPipe: Bool
    public var isRunShorthand: Bool
    public var isBreak: Bool
    public var namedArguments: [STScriptNamedArgument]
    public var unnamedArguments: [STScriptArgumentValue]
    public var flags: STScriptParserFlags
    public var startOffset: Int
    public var endOffset: Int

    public init(
        name: String,
        injectPipe: Bool = true,
        isRunShorthand: Bool = false,
        isBreak: Bool = false,
        namedArguments: [STScriptNamedArgument] = [],
        unnamedArguments: [STScriptArgumentValue] = [],
        flags: STScriptParserFlags = STScriptParserFlags(),
        startOffset: Int = 0,
        endOffset: Int = 0
    ) {
        self.name = name
        self.injectPipe = injectPipe
        self.isRunShorthand = isRunShorthand
        self.isBreak = isBreak
        self.namedArguments = namedArguments
        self.unnamedArguments = unnamedArguments
        self.flags = flags
        self.startOffset = startOffset
        self.endOffset = endOffset
    }
}

/// A parsed top-level script or `{: ... :}` / `{ ... }` closure block.
public struct STScriptClosure: Sendable, Equatable {
    public var parameterDefaults: [STScriptNamedArgument]
    public var commands: [STScriptCommand]
    public var executeNow: Bool
    public var rawText: String

    public init(
        parameterDefaults: [STScriptNamedArgument] = [],
        commands: [STScriptCommand] = [],
        executeNow: Bool = false,
        rawText: String = ""
    ) {
        self.parameterDefaults = parameterDefaults
        self.commands = commands
        self.executeNow = executeNow
        self.rawText = rawText
    }
}

// MARK: - Execution Result & Host Bridge

/// An echoed toast/status entry recorded during STscript execution.
public struct STScriptEcho: Sendable, Equatable {
    public var text: String
    public var severity: String
    public var title: String?

    public init(text: String, severity: String = "info", title: String? = nil) {
        self.text = text
        self.severity = severity
        self.title = title
    }
}

/// Outcome of executing an STscript closure.
public struct STScriptResult: Sendable, Equatable {
    public var pipe: String
    public var isAborted: Bool
    public var isQuietlyAborted: Bool
    public var abortReason: String
    public var isBreak: Bool
    public var echoMessages: [STScriptEcho]

    public init(
        pipe: String = "",
        isAborted: Bool = false,
        isQuietlyAborted: Bool = false,
        abortReason: String = "",
        isBreak: Bool = false,
        echoMessages: [STScriptEcho] = []
    ) {
        self.pipe = pipe
        self.isAborted = isAborted
        self.isQuietlyAborted = isQuietlyAborted
        self.abortReason = abortReason
        self.isBreak = isBreak
        self.echoMessages = echoMessages
    }
}

/// Target scope for `/qr-set*` vs `/qr-chat-set*`.
public enum STScriptQRScope: Sendable, Equatable {
    case global
    case chat
}

/// Host application callbacks invoked by STscript app commands.
/// Unassigned callbacks cleanly perform no-ops (or fall back to context state when applicable).
public struct STScriptActions: Sendable {
    public var send: (@Sendable (_ text: String, _ name: String?, _ at: Int?, _ compact: Bool) async -> String)?
    public var sendAs: (@Sendable (_ text: String, _ name: String, _ avatar: String?, _ at: Int?, _ compact: Bool) async -> String)?
    public var sendSystem: (@Sendable (_ text: String, _ name: String?, _ at: Int?, _ compact: Bool) async -> String)?
    public var echo: (@Sendable (_ text: String, _ severity: String, _ title: String?) async -> Void)?
    public var input: (@Sendable (_ prompt: String, _ defaultValue: String) async -> String)?
    public var trigger: (@Sendable (_ member: String?, _ awaitCompletion: Bool) async -> Void)?
    public var continueGeneration: (@Sendable (_ prompt: String?, _ awaitCompletion: Bool) async -> Void)?
    public var swipe: (@Sendable (_ direction: String, _ awaitCompletion: Bool) async -> Void)?
    public var regenerate: (@Sendable (_ awaitCompletion: Bool) async -> Void)?
    public var impersonate: (@Sendable (_ prompt: String?, _ awaitCompletion: Bool) async -> Void)?
    public var cutMessages: (@Sendable (_ rangeText: String) async -> String)?
    public var deleteMessages: (@Sendable (_ count: Int?) async -> String)?
    public var editMessage: (@Sendable (_ index: Int?, _ text: String) async -> String)?
    public var getOrSetNote: (@Sendable (_ text: String?) async -> String)?
    public var getOrSetNoteDepth: (@Sendable (_ depth: Int?) async -> String)?
    public var getOrSetNoteRole: (@Sendable (_ role: String?) async -> String)?
    public var getOrSetMessageRole: (@Sendable (_ index: Int?, _ role: String?) async -> String)?
    public var getOrSetNoteFrequency: (@Sendable (_ frequency: Int?) async -> String)?
    public var selectPersona: (@Sendable (_ name: String, _ mode: String) async -> String)?
    public var selectCharacter: (@Sendable (_ nameOrAvatar: String) async -> String)?
    public var runQuickReply: (@Sendable (_ setName: String?, _ labelOrIndex: String, _ arguments: [String: String]) async -> String)?
    public var toggleQuickReplySet: (@Sendable (_ name: String, _ scope: STScriptQRScope, _ visible: Bool?, _ enable: Bool?) async -> Void)?
    public var summarize: (@Sendable (_ text: String?, _ quiet: Bool, _ source: String?, _ prompt: String?) async -> String)?
    public var onLocalVariablesChanged: (@Sendable (_ variables: JSONObject) async -> Void)?
    public var onGlobalVariablesChanged: (@Sendable (_ variables: JSONObject) async -> Void)?

    public init(
        send: (@Sendable (_ text: String, _ name: String?, _ at: Int?, _ compact: Bool) async -> String)? = nil,
        sendAs: (@Sendable (_ text: String, _ name: String, _ avatar: String?, _ at: Int?, _ compact: Bool) async -> String)? = nil,
        sendSystem: (@Sendable (_ text: String, _ name: String?, _ at: Int?, _ compact: Bool) async -> String)? = nil,
        echo: (@Sendable (_ text: String, _ severity: String, _ title: String?) async -> Void)? = nil,
        input: (@Sendable (_ prompt: String, _ defaultValue: String) async -> String)? = nil,
        trigger: (@Sendable (_ member: String?, _ awaitCompletion: Bool) async -> Void)? = nil,
        continueGeneration: (@Sendable (_ prompt: String?, _ awaitCompletion: Bool) async -> Void)? = nil,
        swipe: (@Sendable (_ direction: String, _ awaitCompletion: Bool) async -> Void)? = nil,
        regenerate: (@Sendable (_ awaitCompletion: Bool) async -> Void)? = nil,
        impersonate: (@Sendable (_ prompt: String?, _ awaitCompletion: Bool) async -> Void)? = nil,
        cutMessages: (@Sendable (_ rangeText: String) async -> String)? = nil,
        deleteMessages: (@Sendable (_ count: Int?) async -> String)? = nil,
        editMessage: (@Sendable (_ index: Int?, _ text: String) async -> String)? = nil,
        getOrSetNote: (@Sendable (_ text: String?) async -> String)? = nil,
        getOrSetNoteDepth: (@Sendable (_ depth: Int?) async -> String)? = nil,
        getOrSetNoteRole: (@Sendable (_ role: String?) async -> String)? = nil,
        getOrSetMessageRole: (@Sendable (_ index: Int?, _ role: String?) async -> String)? = nil,
        getOrSetNoteFrequency: (@Sendable (_ frequency: Int?) async -> String)? = nil,
        selectPersona: (@Sendable (_ name: String, _ mode: String) async -> String)? = nil,
        selectCharacter: (@Sendable (_ nameOrAvatar: String) async -> String)? = nil,
        runQuickReply: (@Sendable (_ setName: String?, _ labelOrIndex: String, _ arguments: [String: String]) async -> String)? = nil,
        toggleQuickReplySet: (@Sendable (_ name: String, _ scope: STScriptQRScope, _ visible: Bool?, _ enable: Bool?) async -> Void)? = nil,
        summarize: (@Sendable (_ text: String?, _ quiet: Bool, _ source: String?, _ prompt: String?) async -> String)? = nil,
        onLocalVariablesChanged: (@Sendable (_ variables: JSONObject) async -> Void)? = nil,
        onGlobalVariablesChanged: (@Sendable (_ variables: JSONObject) async -> Void)? = nil
    ) {
        self.send = send
        self.sendAs = sendAs
        self.sendSystem = sendSystem
        self.echo = echo
        self.input = input
        self.trigger = trigger
        self.continueGeneration = continueGeneration
        self.swipe = swipe
        self.regenerate = regenerate
        self.impersonate = impersonate
        self.cutMessages = cutMessages
        self.deleteMessages = deleteMessages
        self.editMessage = editMessage
        self.getOrSetNote = getOrSetNote
        self.getOrSetNoteDepth = getOrSetNoteDepth
        self.getOrSetNoteRole = getOrSetNoteRole
        self.getOrSetMessageRole = getOrSetMessageRole
        self.getOrSetNoteFrequency = getOrSetNoteFrequency
        self.selectPersona = selectPersona
        self.selectCharacter = selectCharacter
        self.runQuickReply = runQuickReply
        self.toggleQuickReplySet = toggleQuickReplySet
        self.summarize = summarize
        self.onLocalVariablesChanged = onLocalVariablesChanged
        self.onGlobalVariablesChanged = onGlobalVariablesChanged
    }
}

/// Pure Sendable execution state passed into `STScriptEngine.execute`.
public struct STScriptContext: Sendable, Equatable {
    public struct GroupMember: Sendable, Equatable {
        public var name: String
        public var muted: Bool

        public init(name: String, muted: Bool = false) {
            self.name = name
            self.muted = muted
        }
    }

    public var localVariables: JSONObject
    public var globalVariables: JSONObject
    public var character: TavernCharacter?
    public var chat: [ChatMessage]
    public var chatMetadata: JSONObject
    public var chatID: String
    public var userName: String
    public var characterName: String
    public var personaDescription: String
    public var powerUser: JSONObject
    public var inputText: String
    public var maxContext: Int
    public var maxResponse: Int
    public var groupMembers: [GroupMember]?
    public var model: String
    public var initialPipe: String
    public var arguments: [String: String]

    public init(
        localVariables: JSONObject = JSONObject(),
        globalVariables: JSONObject = JSONObject(),
        character: TavernCharacter? = nil,
        chat: [ChatMessage] = [],
        chatMetadata: JSONObject = JSONObject(),
        chatID: String = "",
        userName: String = "User",
        characterName: String = "",
        personaDescription: String = "",
        powerUser: JSONObject = JSONObject(),
        inputText: String = "",
        maxContext: Int = 4096,
        maxResponse: Int = 512,
        groupMembers: [GroupMember]? = nil,
        model: String = "",
        initialPipe: String = "",
        arguments: [String: String] = [:]
    ) {
        self.localVariables = localVariables
        self.globalVariables = globalVariables
        self.character = character
        self.chat = chat
        self.chatMetadata = chatMetadata
        self.chatID = chatID
        self.userName = userName
        self.characterName = characterName.isEmpty ? (character?.name ?? "") : characterName
        self.personaDescription = personaDescription
        self.powerUser = powerUser
        self.inputText = inputText
        self.maxContext = maxContext
        self.maxResponse = maxResponse
        self.groupMembers = groupMembers
        self.model = model
        self.initialPipe = initialPipe
        self.arguments = arguments
    }

    /// Builds a context directly from `settings.json` and `chat_metadata`, reading variables from SillyTavern's standard paths.
    public init(
        settings: JSONObject,
        chatMetadata: JSONObject,
        character: TavernCharacter? = nil,
        chat: [ChatMessage] = [],
        chatID: String = "",
        userName: String? = nil,
        characterName: String? = nil,
        inputText: String = "",
        groupMembers: [GroupMember]? = nil,
        model: String = "",
        arguments: [String: String] = [:]
    ) {
        let localVars = STScriptEngine.localVariables(in: chatMetadata)
        let globalVars = STScriptEngine.globalVariables(in: settings)
        let powerUser = settings["power_user"]?.objectValue ?? JSONObject()
        let oai = settings["oai_settings"]?.objectValue ?? JSONObject()
        let maxCtx = oai["openai_max_context"].coalesce(4096).jsNumber.finiteOr(4096).clampedInt ?? 4096
        let maxTok = oai["openai_max_tokens"].coalesce(512).jsNumber.finiteOr(512).clampedInt ?? 512
        let resolvedUser = userName ?? settings["username"]?.stringValue ?? settings["name"]?.stringValue ?? "User"
        let resolvedChar = characterName ?? character?.name ?? ""
        let personaDesc = powerUser["persona_description"].map { $0.isNull ? "" : $0.jsString } ?? ""
        self.init(
            localVariables: localVars,
            globalVariables: globalVars,
            character: character,
            chat: chat,
            chatMetadata: chatMetadata,
            chatID: chatID,
            userName: resolvedUser,
            characterName: resolvedChar,
            personaDescription: personaDesc,
            powerUser: powerUser,
            inputText: inputText,
            maxContext: maxCtx,
            maxResponse: maxTok,
            groupMembers: groupMembers,
            model: model,
            arguments: arguments
        )
    }

    /// Writes `localVariables` back into `chat_metadata["variables"]` and returns updated metadata.
    public func applyingLocalVariables(to metadata: JSONObject) -> JSONObject {
        var copy = metadata
        STScriptEngine.setLocalVariables(localVariables, in: &copy)
        return copy
    }

    /// Writes `globalVariables` back into `settings["extension_settings"]["variables"]["global"]`.
    public func applyingGlobalVariables(to settings: JSONObject) -> JSONObject {
        var copy = settings
        STScriptEngine.setGlobalVariables(globalVariables, in: &copy)
        return copy
    }
}

// MARK: - Engine Entry Point

/// STscript parser and execution engine (`public/scripts/slash-commands/*` & `variables.js`).
public enum STScriptEngine {
    public static let defaultLoopGuardLimit = 100
    public static let unguardedLoopSafetyLimit = 100_000

    /// Reads local chat variables from `chat_metadata["variables"]`.
    public static func localVariables(in chatMetadata: JSONObject) -> JSONObject {
        chatMetadata["variables"]?.objectValue ?? JSONObject()
    }

    /// Writes local chat variables into `chat_metadata["variables"]`.
    public static func setLocalVariables(_ variables: JSONObject, in chatMetadata: inout JSONObject) {
        chatMetadata["variables"] = .object(variables)
    }

    /// Reads global variables from `settings["extension_settings"]["variables"]["global"]`.
    public static func globalVariables(in settings: JSONObject) -> JSONObject {
        settings["extension_settings"]?["variables"]?["global"]?.objectValue ?? JSONObject()
    }

    /// Writes global variables into `settings["extension_settings"]["variables"]["global"]`.
    public static func setGlobalVariables(_ variables: JSONObject, in settings: inout JSONObject) {
        var ext = settings["extension_settings"]?.objectValue ?? JSONObject()
        var vars = ext["variables"]?.objectValue ?? JSONObject()
        vars["global"] = .object(variables)
        ext["variables"] = .object(vars)
        settings["extension_settings"] = .object(ext)
    }

    /// True if `text` should be interpreted as an STscript slash command.
    public static func isSlashCommand(_ text: String) -> Bool {
        let trimmed = jsTrimStart(text)
        return trimmed.hasPrefix("/")
    }

    /// Parses an STscript string into its root `STScriptClosure`.
    public static func parse(_ text: String, flags: STScriptParserFlags = STScriptParserFlags()) throws -> STScriptClosure {
        var parser = STScriptParser(text: text, flags: flags)
        return try parser.parseRoot()
    }

    /// Parses and executes an STscript string.
    @discardableResult
    public static func execute(
        _ script: String,
        context: inout STScriptContext,
        actions: STScriptActions = STScriptActions(),
        flags: STScriptParserFlags = STScriptParserFlags()
    ) async throws -> STScriptResult {
        let closure = try parse(script, flags: flags)
        return try await execute(closure, context: &context, actions: actions)
    }

    /// Executes a pre-parsed `STScriptClosure`.
    @discardableResult
    public static func execute(
        _ closure: STScriptClosure,
        context: inout STScriptContext,
        actions: STScriptActions = STScriptActions()
    ) async throws -> STScriptResult {
        var runtime = RuntimeEnvironment(context: context, actions: actions)
        var scopes = ScopeStack(initialPipe: context.initialPipe)
        let result = try await runtime.executeClosure(closure, scopeID: 0, scopes: &scopes, allowBreakConsumption: false)
        context = runtime.context
        if runtime.localVariablesDirty {
            await actions.onLocalVariablesChanged?(context.localVariables)
        }
        if runtime.globalVariablesDirty {
            await actions.onGlobalVariablesChanged?(context.globalVariables)
        }
        return result
    }
}

// MARK: - Parser

private struct STScriptParser {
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

// MARK: - Scoped Runtime

private struct ScopeFrame: Sendable {
    var parentID: Int?
    var declaredOrder: [String] = []
    var variables: [String: ScopeVariable?] = [:]
    var macros: [String: String] = [:]
    var pipe: String?
}

private enum ScopeVariable: Sendable {
    case string(String)
    case closure(STScriptClosure)
}

private struct ScopeStack: Sendable {
    var frames: [ScopeFrame]

    init(initialPipe: String = "") {
        frames = [ScopeFrame(parentID: nil, pipe: initialPipe)]
    }

    mutating func pushChild(parentID: Int) -> Int {
        let id = frames.count
        frames.append(ScopeFrame(parentID: parentID, pipe: nil))
        return id
    }

    func pipe(in scopeID: Int) -> String {
        var current: Int? = scopeID
        while let id = current {
            if let value = frames[id].pipe {
                return value
            }
            current = frames[id].parentID
        }
        return ""
    }

    mutating func setPipe(_ value: String, in scopeID: Int) {
        frames[scopeID].pipe = value
    }

    mutating func setMacro(_ key: String, value: String, in scopeID: Int) {
        frames[scopeID].macros[key] = value
    }

    func resolveMacro(_ key: String, in scopeID: Int) -> String? {
        var current: Int? = scopeID
        while let id = current {
            if let value = frames[id].macros[key] {
                return value
            }
            current = frames[id].parentID
        }
        return nil
    }

    func exists(named name: String, in scopeID: Int, currentOnly: Bool = false) -> Bool {
        var current: Int? = scopeID
        while let id = current {
            if frames[id].variables.keys.contains(name) {
                return true
            }
            if currentOnly { break }
            current = frames[id].parentID
        }
        return false
    }

    mutating func declare(_ name: String, value: ScopeVariable?, in scopeID: Int) throws {
        if exists(named: name, in: scopeID, currentOnly: true) {
            throw STScriptError.variableAlreadyExists(name)
        }
        frames[scopeID].variables[name] = value
        frames[scopeID].declaredOrder.append(name)
    }

    func getValue(_ name: String, index: String? = nil, in scopeID: Int) throws -> ScopeVariable {
        var current: Int? = scopeID
        while let id = current {
            if let entry = frames[id].variables[name] {
                guard let stored = entry else {
                    return .string("")
                }
                guard let index else { return stored }
                guard case .string(let rawText) = stored else {
                    return .string("")
                }
                return .string(indexLookup(rawText, index: index))
            }
            current = frames[id].parentID
        }
        throw STScriptError.variableNotFound(name)
    }

    mutating func setValue(_ name: String, value: ScopeVariable, index: String? = nil, as type: String? = nil, in scopeID: Int) throws {
        var current: Int? = scopeID
        while let id = current {
            if frames[id].variables.keys.contains(name) {
                if let index {
                    let existingText: String = {
                        if case .string(let s)? = frames[id].variables[name] ?? nil { return s }
                        return "null"
                    }()
                    guard case .string(let replacement) = value else {
                        throw STScriptError.invalidArgument("No se puede asignar un bloque a un índice.")
                    }
                    let updated = updateIndexedJSON(existingText, index: index, newValue: convertValueType(replacement, as: type))
                    frames[id].variables[name] = .string(updated)
                } else {
                    frames[id].variables[name] = value
                }
                return
            }
            current = frames[id].parentID
        }
        throw STScriptError.variableNotFound(name)
    }

    func lookupStringIfDeclared(_ name: String, index: String? = nil, in scopeID: Int) -> String? {
        guard let value = try? getValue(name, index: index, in: scopeID) else {
            return nil
        }
        switch value {
        case .string(let text): return text
        case .closure(let closure): return "[Closure]\(closure.executeNow ? "()" : "")"
        }
    }
}

private func convertValueType(_ raw: String, as type: String?) -> JSONValue {
    guard let type = type?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !type.isEmpty else {
        return .string(raw)
    }
    switch type {
    case "string", "str":
        return .string(raw)
    case "null":
        return .null
    case "number":
        let num = JSNumberFormat.parse(raw)
        return num.isFinite ? .number(num) : .null
    case "int":
        return Int(jsTrim(raw), radix: 10).map { .number(Double($0)) } ?? .null
    case "float":
        let num = JSNumberFormat.parse(raw)
        return num.isFinite ? .number(num) : .null
    case "boolean", "bool":
        return .bool(isTrueBoolean(raw))
    case "list", "array", "dictionary", "dict", "object":
        return JSON.tryParse(raw) ?? .string(raw)
    default:
        return .string(raw)
    }
}

private func indexLookup(_ rawText: String, index: String) -> String {
    guard let parsed = JSON.tryParse(rawText) else {
        // String UTF-16 indexing / length fallback matching VariableScope.get.
        let units = Array(rawText.utf16)
        let numIndex = JSNumberFormat.parse(index)
        if let at = numIndex.clampedInt, at >= 0, at < units.count {
            return String(decoding: [units[at]], as: UTF16.self)
        }
        if numIndex.isNaN, index == "length" {
            return String(units.count)
        }
        return ""
    }
    let numIndex = JSNumberFormat.parse(index)
    let element: JSONValue?
    switch parsed {
    case .array(let array):
        if numIndex.rounded(.towardZero) == numIndex, let at = numIndex.clampedInt, at >= 0, at < array.count {
            element = array[at]
        } else if numIndex.isNaN, index == "length" {
            element = .number(Double(array.count))
        } else {
            element = nil
        }
    case .object(let object):
        let key = numIndex.isNaN ? index : JSNumberFormat.string(from: numIndex)
        element = object[key]
    default:
        element = nil
    }
    guard let element else { return "" }
    switch element {
    case .object, .array:
        return JSON.stringify(element)
    case .null:
        return ""
    default:
        return MacroEngine.normalize(element)
    }
}

private func updateIndexedJSON(_ existingText: String, index: String, newValue: JSONValue) -> String {
    let parsed = JSON.tryParse(existingText) ?? .null
    let numIndex = JSNumberFormat.parse(index)
    switch (parsed, numIndex.isNaN) {
    case (.null, true), (.object, true):
        var object = parsed.objectValue ?? JSONObject()
        object[index] = newValue
        return JSON.stringify(.object(object))
    case (.null, false), (.array, false):
        var array = parsed.arrayValue ?? []
        // Past the end SillyTavern grows a sparse array; here the gap is
        // filled with nulls, so a far index is refused rather than freezing.
        let pos = numIndex.clampedInt ?? -1
        if pos >= 0, pos <= array.count + maxIndexGap {
            while array.count <= pos {
                array.append(.null)
            }
            array[pos] = newValue
        }
        return JSON.stringify(.array(array))
    case (.object(var object), false):
        object[JSNumberFormat.string(from: numIndex)] = newValue
        return JSON.stringify(.object(object))
    default:
        return existingText
    }
}

// MARK: - Runtime Executor

private enum EvaluatedArg: Sendable {
    case string(String)
    case closure(STScriptClosure)

    var asString: String {
        switch self {
        case .string(let s): s
        case .closure(let c): "[Closure]\(c.executeNow ? "()" : "")"
        }
    }
}

private struct RuntimeEnvironment {
    var context: STScriptContext
    let actions: STScriptActions
    let macroEngine = MacroEngine.standard()
    var localVariablesDirty = false
    var globalVariablesDirty = false
    var echoMessages: [STScriptEcho] = []
    var isAborted = false
    var isQuietlyAborted = false
    var abortReason = ""
    var isBreakSignaled = false

    mutating func executeClosure(
        _ closure: STScriptClosure,
        scopeID: Int,
        scopes: inout ScopeStack,
        allowBreakConsumption: Bool,
        initialMacros: [String: String] = [:]
    ) async throws -> STScriptResult {
        for (key, value) in initialMacros {
            scopes.setMacro(key, value: value, in: scopeID)
        }
        for (key, value) in context.arguments where key != "*" {
            scopes.setMacro("arg::\(key)", value: value, in: scopeID)
        }
        if !context.arguments.isEmpty {
            scopes.setMacro("arg::*", value: "", in: scopeID)
        }

        // Bind closure parameter defaults if declared before first command.
        for param in closure.parameterDefaults {
            let evaluated = try await resolveArgumentValue(param.value, scopeID: scopeID, scopes: &scopes, unescapeBraces: true)
            switch evaluated {
            case .string(let text):
                try scopes.declare(param.name, value: .string(text), in: scopeID)
            case .closure(let nested):
                try scopes.declare(param.name, value: .closure(nested), in: scopeID)
            }
        }

        var isFirst = true
        for command in closure.commands {
            if isAborted || isBreakSignaled {
                break
            }
            if command.isBreak {
                if let arg = command.unnamedArguments.first {
                    let resolved = try await resolveArgumentValue(arg, scopeID: scopeID, scopes: &scopes, unescapeBraces: true)
                    scopes.setPipe(resolved.asString, in: scopeID)
                }
                isBreakSignaled = true
                break
            }

            let pipe = try await executeCommand(command, isFirst: isFirst, scopeID: scopeID, scopes: &scopes)
            scopes.setPipe(pipe, in: scopeID)
            isFirst = false

            if isAborted || isBreakSignaled {
                break
            }
        }

        let didBreak = isBreakSignaled
        if allowBreakConsumption {
            isBreakSignaled = false
        }

        return STScriptResult(
            pipe: scopes.pipe(in: scopeID),
            isAborted: isAborted,
            isQuietlyAborted: isQuietlyAborted,
            abortReason: abortReason,
            isBreak: didBreak,
            echoMessages: echoMessages
        )
    }

    private mutating func executeCommand(
        _ command: STScriptCommand,
        isFirst: Bool,
        scopeID: Int,
        scopes: inout ScopeStack
    ) async throws -> String {
        var named: [String: EvaluatedArg] = [:]
        for assignment in command.namedArguments {
            let resolved = try await resolveArgumentValue(assignment.value, scopeID: scopeID, scopes: &scopes, unescapeBraces: true)
            named[assignment.name] = resolved
        }

        let hasExplicitUnnamed = !command.unnamedArguments.isEmpty
        var unnamed: [EvaluatedArg] = []
        var hasUnnamed = hasExplicitUnnamed

        if hasExplicitUnnamed {
            for item in command.unnamedArguments {
                unnamed.append(try await resolveArgumentValue(item, scopeID: scopeID, scopes: &scopes, unescapeBraces: true))
            }
        } else if !isFirst && command.injectPipe {
            unnamed = [.string(scopes.pipe(in: scopeID))]
            hasUnnamed = true
        }

        return try await dispatch(command: command, named: named, unnamed: unnamed, hasUnnamed: hasUnnamed, scopeID: scopeID, scopes: &scopes)
    }

    private mutating func resolveArgumentValue(
        _ value: STScriptArgumentValue,
        scopeID: Int,
        scopes: inout ScopeStack,
        unescapeBraces: Bool
    ) async throws -> EvaluatedArg {
        switch value {
        case .text(let raw):
            var substituted = substituteMacros(raw, scopeID: scopeID, scopes: scopes)
            if unescapeBraces {
                substituted = substituted
                    .replacingOccurrences(of: "\\{", with: "{")
                    .replacingOccurrences(of: "\\}", with: "}")
            }
            return .string(substituted)
        case .closure(let closure):
            if closure.executeNow {
                let childID = scopes.pushChild(parentID: scopeID)
                let res = try await executeClosure(closure, scopeID: childID, scopes: &scopes, allowBreakConsumption: true)
                return .string(res.pipe)
            }
            return .closure(closure)
        case .composite(let parts):
            var resolvedParts: [EvaluatedArg] = []
            for part in parts {
                resolvedParts.append(try await resolveArgumentValue(part, scopeID: scopeID, scopes: &scopes, unescapeBraces: unescapeBraces))
            }
            if resolvedParts.count == 1 {
                return resolvedParts[0]
            }
            return .string(resolvedParts.map(\.asString).joined())
        }
    }

    /// Runs `MacroEngine` synchronously with a temporary `MacroState` synced back into `context`.
    private mutating func substituteMacros(_ text: String, scopeID: Int, scopes: ScopeStack) -> String {
        guard !text.isEmpty else { return "" }
        let localScope = VariableScope(values: context.localVariables)
        let globalScope = VariableScope(values: context.globalVariables)
        let macroState = MacroState(localVariables: localScope, globalVariables: globalScope)
        macroState.chat = context.chat
        macroState.chatMetadata = context.chatMetadata
        macroState.chatID = context.chatID
        macroState.inputText = context.inputText
        macroState.maxContext = context.maxContext
        macroState.maxResponse = context.maxResponse
        macroState.powerUser = context.powerUser

        let cardSource = CharacterCardSource(
            character: context.character,
            chatMetadata: context.chatMetadata,
            personaDescription: context.personaDescription
        )
        let macroContext = MacroContext(
            engine: macroEngine,
            state: macroState,
            userName: context.userName,
            characterName: context.characterName,
            cardSource: cardSource
        )
        macroContext.model = context.model
        if let members = context.groupMembers {
            macroContext.groupMembers = members.map { ($0.name, $0.muted) }
        }

        let env = MacroEnvironment(content: text, state: macroState)
        env.character = macroContext.cardFields()
        env.user = context.userName
        env.char = context.characterName
        if let members = context.groupMembers {
            let char = context.characterName
            env.group = members.map(\.name).joined(separator: ", ")
            env.groupNotMuted = members.filter { !$0.muted }.map(\.name).joined(separator: ", ")
            env.notChar = members.filter { $0.name != char }.map(\.name).joined(separator: ", ")
        } else {
            env.group = context.characterName
            env.groupNotMuted = context.characterName
            env.notChar = context.userName
        }
        env.model = context.model

        let currentPipe = scopes.pipe(in: scopeID)
        env.dynamicMacros["pipe"] = .value(currentPipe)

        if let timesIndex = scopes.resolveMacro("timesIndex", in: scopeID) {
            env.dynamicMacros["timesindex"] = .value(timesIndex)
        }

        let scopeSnapshot = scopes
        env.dynamicMacros["var"] = .definition(MacroDefinition(name: "var", required: 1, optional: 1, strictArgs: false) { call in
            let name = call.argument(0) ?? ""
            let index = call.argument(1)
            return scopeSnapshot.lookupStringIfDeclared(name, index: index, in: scopeID) ?? ""
        })

        let contextArgs = context.arguments
        env.dynamicMacros["arg"] = .definition(MacroDefinition(name: "arg", required: 1, strictArgs: false) { call in
            let name = call.argument(0) ?? ""
            if let fromScope = scopeSnapshot.resolveMacro("arg::\(name)", in: scopeID) {
                return fromScope
            }
            return contextArgs[name] ?? ""
        })

        let evaluated = macroEngine.evaluate(text, env: env)

        if localScope.values != context.localVariables {
            context.localVariables = localScope.values
            localVariablesDirty = true
        }
        if globalScope.values != context.globalVariables {
            context.globalVariables = globalScope.values
            globalVariablesDirty = true
        }
        if macroState.chatMetadata != context.chatMetadata {
            context.chatMetadata = macroState.chatMetadata
        }
        return evaluated
    }

    // MARK: Command Dispatch

    private mutating func dispatch(
        command: STScriptCommand,
        named: [String: EvaluatedArg],
        unnamed: [EvaluatedArg],
        hasUnnamed: Bool,
        scopeID: Int,
        scopes: inout ScopeStack
    ) async throws -> String {
        let joinedText = unnamed.map(\.asString).joined(separator: " ")
        let singleText = unnamed.first?.asString ?? ""

        switch command.name {
        // MARK: Variables (Local & Global & Scoped)
        case "setvar", "setchatvar":
            let key = named["key"]?.asString ?? named["name"]?.asString ?? ""
            guard !key.isEmpty else {
                throw STScriptError.invalidArgument("Falta el argumento key= en /setvar.")
            }
            let val = unnamed.map(\.asString).joined()
            setStoreVar(name: key, value: val, index: named["index"]?.asString, as: named["as"]?.asString, isGlobal: false)
            return val

        case "getvar", "getchatvar":
            let key = named["key"]?.asString ?? singleText
            return getStoreVar(name: key, index: named["index"]?.asString, isGlobal: false)

        case "addvar", "addchatvar":
            let key = named["key"]?.asString ?? named["name"]?.asString ?? ""
            guard !key.isEmpty else {
                throw STScriptError.invalidArgument("Falta el argumento key= en /addvar.")
            }
            return addStoreVar(name: key, value: unnamed.map(\.asString).joined(), isGlobal: false)

        case "incvar", "incchatvar":
            return addStoreVar(name: singleText, value: "1", isGlobal: false)

        case "decvar", "decchatvar":
            return addStoreVar(name: singleText, value: "-1", isGlobal: false)

        case "flushvar", "flushchatvar", "deletevar":
            let target = try await resolveClosureIfNeeded(unnamed.first, scopeID: scopeID, scopes: &scopes)
            deleteStoreVar(name: target, isGlobal: false)
            return ""

        case "setglobalvar":
            let key = named["key"]?.asString ?? named["name"]?.asString ?? ""
            guard !key.isEmpty else {
                throw STScriptError.invalidArgument("Falta el argumento key= en /setglobalvar.")
            }
            let val = unnamed.map(\.asString).joined()
            setStoreVar(name: key, value: val, index: named["index"]?.asString, as: named["as"]?.asString, isGlobal: true)
            return val

        case "getglobalvar":
            let key = named["key"]?.asString ?? singleText
            return getStoreVar(name: key, index: named["index"]?.asString, isGlobal: true)

        case "addglobalvar":
            let key = named["key"]?.asString ?? named["name"]?.asString ?? ""
            guard !key.isEmpty else {
                throw STScriptError.invalidArgument("Falta el argumento key= en /addglobalvar.")
            }
            return addStoreVar(name: key, value: unnamed.map(\.asString).joined(), isGlobal: true)

        case "incglobalvar":
            return addStoreVar(name: singleText, value: "1", isGlobal: true)

        case "decglobalvar":
            return addStoreVar(name: singleText, value: "-1", isGlobal: true)

        case "flushglobalvar", "deleteglobalvar":
            let target = try await resolveClosureIfNeeded(unnamed.first, scopeID: scopeID, scopes: &scopes)
            deleteStoreVar(name: target, isGlobal: true)
            return ""

        case "let":
            return try handleLet(named: named, unnamed: unnamed, hasUnnamed: hasUnnamed, scopeID: scopeID, scopes: &scopes)

        case "var":
            return try handleVar(named: named, unnamed: unnamed, hasUnnamed: hasUnnamed, scopeID: scopeID, scopes: &scopes)

        // MARK: Control Flow
        case "if":
            return try await handleIf(named: named, unnamed: unnamed, scopeID: scopeID, scopes: &scopes)

        case "while":
            return try await handleWhile(named: named, unnamed: unnamed, scopeID: scopeID, scopes: &scopes)

        case "times":
            return try await handleTimes(named: named, unnamed: unnamed, scopeID: scopeID, scopes: &scopes)

        case "return", "pass":
            return unnamed.count > 1 ? joinedText : (unnamed.first?.asString ?? "")

        case "abort":
            let quiet = named["quiet"].map { !isFalseBoolean($0.asString) } ?? true
            let reason = unnamed.map(\.asString).joined()
            isAborted = true
            isQuietlyAborted = quiet
            abortReason = reason.isEmpty ? "/abort" : reason
            return ""

        case "delay", "wait", "sleep":
            let ms = JSNumberFormat.parse(singleText)
            if ms.isFinite, ms > 0 {
                let cappedMs = min(ms, 30_000)
                try? await Task.sleep(nanoseconds: UInt64(cappedMs * 1_000_000))
            }
            return ""

        case "run":
            return try await handleRun(named: named, unnamed: unnamed, scopeID: scopeID, scopes: &scopes)

        case "/", "#", "*", "breakpoint", "parser-flag":
            return ""

        // MARK: App Commands
        case "echo":
            let text = unnamed.map(\.asString).joined()
            guard !text.isEmpty else { return "" }
            let severity = named["severity"]?.asString.lowercased() ?? "info"
            let validSeverity = ["error", "warning", "success", "info"].contains(severity) ? severity : "info"
            let title = named["title"]?.asString
            echoMessages.append(STScriptEcho(text: text, severity: validSeverity, title: title))
            await actions.echo?(text, validSeverity, title)
            return text

        case "send":
            let text = jsTrim(unnamed.map(\.asString).joined())
            let compact = isTrueBoolean(named["compact"]?.asString)
            let name = named["name"]?.asString
            let at = parsedIndex(named["at"]?.asString)
            if let handler = actions.send {
                return await handler(text, name, at, compact)
            }
            return text

        case "sendas":
            let text = jsTrim(unnamed.map(\.asString).joined())
            let name = jsTrim(named["name"]?.asString ?? "").isEmpty ? context.characterName : jsTrim(named["name"]!.asString)
            let avatar = named["avatar"]?.asString
            let compact = isTrueBoolean(named["compact"]?.asString)
            let at = parsedIndex(named["at"]?.asString)
            if let handler = actions.sendAs {
                return await handler(text, name, avatar, at, compact)
            }
            return text

        case "sys", "nar":
            let text = jsTrim(unnamed.map(\.asString).joined())
            let compact = isTrueBoolean(named["compact"]?.asString)
            let name = named["name"]?.asString
            let at = parsedIndex(named["at"]?.asString)
            if let handler = actions.sendSystem {
                return await handler(text, name, at, compact)
            }
            return text

        case "input", "prompt":
            let promptText = unnamed.map(\.asString).joined()
            let defaultValue = named["default"]?.asString ?? ""
            if let handler = actions.input {
                return await handler(promptText, defaultValue)
            }
            return defaultValue

        case "trigger":
            let member = jsTrim(singleText).isEmpty ? nil : jsTrim(singleText)
            let shouldAwait = isTrueBoolean(named["await"]?.asString)
            await actions.trigger?(member, shouldAwait)
            return ""

        case "continue":
            let prompt = jsTrim(unnamed.map(\.asString).joined())
            let shouldAwait = isTrueBoolean(named["await"]?.asString)
            await actions.continueGeneration?(prompt.isEmpty ? nil : prompt, shouldAwait)
            return ""

        case "swipe":
            let dir = (named["direction"]?.asString ?? singleText).lowercased() == "left" ? "left" : "right"
            let shouldAwait = isTrueBoolean(named["await"]?.asString)
            await actions.swipe?(dir, shouldAwait)
            return ""

        case "regenerate":
            let shouldAwait = isTrueBoolean(named["await"]?.asString)
            await actions.regenerate?(shouldAwait)
            return ""

        case "impersonate", "imp":
            let prompt = jsTrim(unnamed.map(\.asString).joined())
            let shouldAwait = isTrueBoolean(named["await"]?.asString)
            await actions.impersonate?(prompt.isEmpty ? nil : prompt, shouldAwait)
            return ""

        case "cut":
            let range = jsTrim(unnamed.map(\.asString).joined())
            return await actions.cutMessages?(range) ?? ""

        case "del", "delete", "delmode":
            let trimmed = jsTrim(singleText)
            let count = trimmed.isEmpty ? nil : JSNumberFormat.parse(trimmed).clampedInt
            return await actions.deleteMessages?(count) ?? ""

        case "edit", "message-edit", "mes-edit":
            let at = parsedIndex(named["at"]?.asString)
            let newText = unnamed.map(\.asString).joined()
            if let handler = actions.editMessage {
                return await handler(at, newText)
            }
            return newText

        case "note":
            let newText = unnamed.map(\.asString).joined()
            let valueToSet: String? = (hasUnnamed && !newText.isEmpty) ? newText : (named["text"]?.asString)
            if let valueToSet {
                context.chatMetadata[AuthorsNote.Key.prompt] = .string(valueToSet)
            }
            if let handler = actions.getOrSetNote {
                return await handler(valueToSet)
            }
            return context.chatMetadata[AuthorsNote.Key.prompt]?.stringValue ?? ""

        case "depth", "note-depth":
            let trimmed = jsTrim(singleText)
            let parsedDepth: Int? = trimmed.isEmpty ? nil : abs(JSNumberFormat.parse(trimmed)).clampedInt
            if let parsedDepth {
                context.chatMetadata[AuthorsNote.Key.depth] = .number(Double(parsedDepth))
            }
            if let handler = actions.getOrSetNoteDepth {
                return await handler(parsedDepth)
            }
            let current = context.chatMetadata[AuthorsNote.Key.depth]?.intValue ?? Int(AuthorsNoteSettings().defaultDepth)
            return String(current)

        case "freq", "note-frequency", "note-freq":
            let trimmed = jsTrim(singleText)
            let parsedFreq: Int? = trimmed.isEmpty ? nil : abs(JSNumberFormat.parse(trimmed)).clampedInt
            if let parsedFreq {
                context.chatMetadata[AuthorsNote.Key.interval] = .number(Double(parsedFreq))
            }
            if let handler = actions.getOrSetNoteFrequency {
                return await handler(parsedFreq)
            }
            let current = context.chatMetadata[AuthorsNote.Key.interval]?.intValue ?? Int(AuthorsNoteSettings().defaultInterval)
            return String(current)

        case "role", "note-role":
            let trimmed = jsTrim(singleText).lowercased()
            let roleArg = trimmed.isEmpty ? nil : trimmed
            if let roleArg, let numeric = Self.noteRoleNumber(for: roleArg) {
                context.chatMetadata[AuthorsNote.Key.role] = .number(Double(numeric))
            }
            if let handler = actions.getOrSetNoteRole {
                return await handler(roleArg)
            }
            return Self.noteRoleString(for: context.chatMetadata[AuthorsNote.Key.role]?.intValue ?? 0)

        case "message-role":
            let at = parsedIndex(named["at"]?.asString)
            let trimmed = jsTrim(singleText).lowercased()
            return await actions.getOrSetMessageRole?(at, trimmed.isEmpty ? nil : trimmed) ?? ""

        case "persona", "persona-set", "name":
            let target = jsTrim(unnamed.map(\.asString).joined())
            let mode = named["mode"]?.asString.lowercased() ?? "all"
            if let handler = actions.selectPersona {
                return await handler(target, mode)
            }
            return target

        case "char", "go":
            let target = jsTrim(unnamed.map(\.asString).joined())
            if let handler = actions.selectCharacter {
                return await handler(target)
            }
            return target

        case "qr":
            let target = jsTrim(unnamed.map(\.asString).joined())
            var callArgs: [String: String] = [:]
            for (k, v) in named {
                callArgs[k] = v.asString
            }
            return await actions.runQuickReply?(nil, target, callArgs) ?? ""

        case "qr-set":
            let name = jsTrim(unnamed.map(\.asString).joined())
            let visible = named["visible"].map { isTrueBoolean($0.asString) }
            await actions.toggleQuickReplySet?(name, .global, visible, nil)
            return ""

        case "qr-set-on":
            let name = jsTrim(unnamed.map(\.asString).joined())
            let visible = named["visible"].map { isTrueBoolean($0.asString) } ?? true
            await actions.toggleQuickReplySet?(name, .global, visible, true)
            return ""

        case "qr-set-off":
            let name = jsTrim(unnamed.map(\.asString).joined())
            await actions.toggleQuickReplySet?(name, .global, nil, false)
            return ""

        case "qr-chat-set":
            let name = jsTrim(unnamed.map(\.asString).joined())
            let visible = named["visible"].map { isTrueBoolean($0.asString) }
            await actions.toggleQuickReplySet?(name, .chat, visible, nil)
            return ""

        case "qr-chat-set-on":
            let name = jsTrim(unnamed.map(\.asString).joined())
            let visible = named["visible"].map { isTrueBoolean($0.asString) } ?? true
            await actions.toggleQuickReplySet?(name, .chat, visible, true)
            return ""

        case "qr-chat-set-off":
            let name = jsTrim(unnamed.map(\.asString).joined())
            await actions.toggleQuickReplySet?(name, .chat, nil, false)
            return ""

        case "summarize":
            let text = jsTrim(unnamed.map(\.asString).joined())
            let quiet = isTrueBoolean(named["quiet"]?.asString)
            let source = named["source"]?.asString
            let prompt = named["prompt"]?.asString
            return await actions.summarize?(text.isEmpty ? nil : text, quiet, source, prompt) ?? ""

        default:
            // Out-of-scope commands (TTS, image gen, DOM, etc.) cleanly no-op without throwing.
            return ""
        }
    }

    // MARK: Variable Store Helpers

    private mutating func setStoreVar(name: String, value: String, index: String?, as type: String?, isGlobal: Bool) {
        let store = VariableScope(values: isGlobal ? context.globalVariables : context.localVariables)
        if let index {
            store.set(name, convertValueType(value, as: type), index: index)
        } else {
            store.set(name, .string(value))
        }
        if isGlobal {
            context.globalVariables = store.values
            globalVariablesDirty = true
        } else {
            context.localVariables = store.values
            localVariablesDirty = true
        }
    }

    private func getStoreVar(name: String, index: String?, isGlobal: Bool) -> String {
        let store = VariableScope(values: isGlobal ? context.globalVariables : context.localVariables)
        return MacroEngine.normalize(store.get(name, index: index))
    }

    private mutating func addStoreVar(name: String, value: String, isGlobal: Bool) -> String {
        let store = VariableScope(values: isGlobal ? context.globalVariables : context.localVariables)
        let result = store.add(name, .string(value))
        if isGlobal {
            context.globalVariables = store.values
            globalVariablesDirty = true
        } else {
            context.localVariables = store.values
            localVariablesDirty = true
        }
        return MacroEngine.normalize(result)
    }

    private mutating func deleteStoreVar(name: String, isGlobal: Bool) {
        var values = isGlobal ? context.globalVariables : context.localVariables
        values[name] = nil
        if isGlobal {
            context.globalVariables = values
            globalVariablesDirty = true
        } else {
            context.localVariables = values
            localVariablesDirty = true
        }
    }

    private mutating func resolveClosureIfNeeded(_ arg: EvaluatedArg?, scopeID: Int, scopes: inout ScopeStack) async throws -> String {
        guard let arg else { return "" }
        switch arg {
        case .string(let s):
            return s
        case .closure(let closure):
            let child = scopes.pushChild(parentID: scopeID)
            let res = try await executeClosure(closure, scopeID: child, scopes: &scopes, allowBreakConsumption: true)
            return res.pipe
        }
    }

    // MARK: /let & /var

    private func handleLet(
        named: [String: EvaluatedArg],
        unnamed: [EvaluatedArg],
        hasUnnamed: Bool,
        scopeID: Int,
        scopes: inout ScopeStack
    ) throws -> String {
        if let keyArg = named["key"] {
            let key = keyArg.asString
            if hasUnnamed, !unnamed.isEmpty {
                let assigned = assignValue(from: unnamed)
                try scopes.declare(key, value: assigned, in: scopeID)
                return assignedString(assigned)
            } else {
                try scopes.declare(key, value: nil, in: scopeID)
                return ""
            }
        }
        guard let first = unnamed.first, case .string(let key) = first, !key.isEmpty else {
            throw STScriptError.invalidArgument("Falta el nombre de variable en /let.")
        }
        let rest = Array(unnamed.dropFirst())
        if !rest.isEmpty {
            let assigned = assignValue(from: rest)
            try scopes.declare(key, value: assigned, in: scopeID)
            return assignedString(assigned)
        }
        try scopes.declare(key, value: nil, in: scopeID)
        return ""
    }

    private func handleVar(
        named: [String: EvaluatedArg],
        unnamed: [EvaluatedArg],
        hasUnnamed: Bool,
        scopeID: Int,
        scopes: inout ScopeStack
    ) throws -> String {
        let index = named["index"]?.asString
        let type = named["as"]?.asString

        if let keyArg = named["key"] {
            let key = keyArg.asString
            if hasUnnamed, !unnamed.isEmpty {
                let assigned = assignValue(from: unnamed)
                try scopes.setValue(key, value: assigned, index: index, as: type, in: scopeID)
                return assignedString(assigned)
            }
            let stored = try scopes.getValue(key, index: index, in: scopeID)
            return assignedString(stored)
        }

        guard let first = unnamed.first, case .string(let key) = first, !key.isEmpty else {
            throw STScriptError.invalidArgument("Falta el nombre de variable en /var.")
        }
        let rest = Array(unnamed.dropFirst())
        if !rest.isEmpty {
            let assigned = assignValue(from: rest)
            try scopes.setValue(key, value: assigned, index: index, as: type, in: scopeID)
            return assignedString(assigned)
        }
        let stored = try scopes.getValue(key, index: index, in: scopeID)
        return assignedString(stored)
    }

    private func assignValue(from args: [EvaluatedArg]) -> ScopeVariable {
        if let first = args.first, case .closure(let closure) = first {
            return .closure(closure)
        }
        return .string(args.map(\.asString).joined(separator: " "))
    }

    private func assignedString(_ variable: ScopeVariable) -> String {
        switch variable {
        case .string(let s): s
        case .closure(let c): "[Closure]\(c.executeNow ? "()" : "")"
        }
    }

    // MARK: /if, /while, /times, /run

    private enum ConditionOperand {
        case number(Double)
        case string(String)
    }

    private mutating func evaluateCondition(named: [String: EvaluatedArg], scopeID: Int, scopes: ScopeStack) throws -> Bool {
        let leftRaw = named["left"]?.asString ?? named["a"]?.asString ?? named["first"]?.asString ?? named["x"]?.asString
        let rightRaw = named["right"]?.asString ?? named["b"]?.asString ?? named["second"]?.asString ?? named["y"]?.asString
        let rule = named["rule"]?.asString

        guard let left = resolveOperand(leftRaw, scopeID: scopeID, scopes: scopes) else {
            throw STScriptError.invalidCondition("Falta el operando left.")
        }
        let right = resolveOperand(rightRaw, scopeID: scopeID, scopes: scopes)

        guard let right else {
            let isNotRule = rule == "not"
            guard rule == nil || isNotRule else {
                throw STScriptError.invalidCondition("La regla «\(rule ?? "")» requiere operando right.")
            }
            let text: String = {
                switch left {
                case .number(let n): n == 0 ? "0" : JSNumberFormat.string(from: n)
                case .string(let s): s
                }
            }()
            let isTruthy: Bool = {
                if isTrueBoolean(text) { return true }
                if isFalseBoolean(text) { return false }
                switch left {
                case .number(let n): return n != 0 && !n.isNaN
                case .string(let s): return !s.isEmpty
                }
            }()
            return isNotRule ? !isTruthy : isTruthy
        }

        let effectiveRule = rule ?? "eq"
        if case .number(let aNum) = left, case .number(let bNum) = right {
            switch effectiveRule {
            case "gt": return aNum > bNum
            case "gte": return aNum >= bNum
            case "lt": return aNum < bNum
            case "lte": return aNum <= bNum
            case "eq": return aNum == bNum
            case "neq": return aNum != bNum
            case "in", "nin": break
            default:
                throw STScriptError.invalidCondition("Regla numérica desconocida: «\(effectiveRule)».")
            }
        }

        // Numeric fallback if variables held numeric strings for gt/gte/lt/lte.
        if ["gt", "gte", "lt", "lte"].contains(effectiveRule) {
            let aNum = numericValue(left)
            let bNum = numericValue(right)
            if !aNum.isNaN, !bNum.isNaN {
                switch effectiveRule {
                case "gt": return aNum > bNum
                case "gte": return aNum >= bNum
                case "lt": return aNum < bNum
                case "lte": return aNum <= bNum
                default: break
                }
            }
        }

        let aStr = stringValue(left).lowercased()
        let bStr = stringValue(right).lowercased()
        switch effectiveRule {
        case "eq": return aStr == bStr
        case "neq": return aStr != bStr
        case "in": return aStr.contains(bStr)
        case "nin": return !aStr.contains(bStr)
        default:
            throw STScriptError.invalidCondition("Regla de comparación desconocida: «\(effectiveRule)».")
        }
    }

    private func resolveOperand(_ raw: String?, scopeID: Int, scopes: ScopeStack) -> ConditionOperand? {
        guard let raw else { return nil }
        if raw.isEmpty { return .string("") }

        let trimmed = jsTrim(raw)
        if !trimmed.isEmpty {
            let num = JSNumberFormat.parse(trimmed)
            if num.isFinite {
                return .number(num)
            }
        }

        if let scopedText = scopes.lookupStringIfDeclared(raw, in: scopeID) {
            let num = JSNumberFormat.parse(scopedText)
            if !jsTrim(scopedText).isEmpty, num.isFinite {
                return .number(num)
            }
            return .string(scopedText)
        }

        if context.localVariables[raw] != nil {
            let store = VariableScope(values: context.localVariables)
            return operandFromJSONValue(store.get(raw))
        }

        if context.globalVariables[raw] != nil {
            let store = VariableScope(values: context.globalVariables)
            return operandFromJSONValue(store.get(raw))
        }

        return .string(raw)
    }

    private func operandFromJSONValue(_ val: JSONValue) -> ConditionOperand {
        if case .number(let n) = val, n.isFinite {
            return .number(n)
        }
        return .string(MacroEngine.normalize(val))
    }

    private func numericValue(_ op: ConditionOperand) -> Double {
        switch op {
        case .number(let n): n
        case .string(let s): jsTrim(s).isEmpty ? .nan : JSNumberFormat.parse(s)
        }
    }

    private func stringValue(_ op: ConditionOperand) -> String {
        switch op {
        case .number(let n): JSNumberFormat.string(from: n)
        case .string(let s): s
        }
    }

    private mutating func executeBranch(_ branch: EvaluatedArg, scopeID: Int, scopes: inout ScopeStack, extraMacros: [String: String] = [:], allowBreakConsumption: Bool) async throws -> STScriptResult {
        let childID = scopes.pushChild(parentID: scopeID)
        switch branch {
        case .closure(let closure):
            return try await executeClosure(closure, scopeID: childID, scopes: &scopes, allowBreakConsumption: allowBreakConsumption, initialMacros: extraMacros)
        case .string(var text):
            if let idx = extraMacros["timesIndex"] {
                text = text.replacingOccurrences(of: "{{timesIndex}}", with: idx)
            }
            let parsed = try STScriptEngine.parse(text)
            return try await executeClosure(parsed, scopeID: childID, scopes: &scopes, allowBreakConsumption: allowBreakConsumption, initialMacros: extraMacros)
        }
    }

    private mutating func handleIf(
        named: [String: EvaluatedArg],
        unnamed: [EvaluatedArg],
        scopeID: Int,
        scopes: inout ScopeStack
    ) async throws -> String {
        let condition = try evaluateCondition(named: named, scopeID: scopeID, scopes: scopes)
        let thenBranch: EvaluatedArg? = {
            if let first = unnamed.first, case .closure = first { return first }
            let joined = unnamed.map(\.asString).joined(separator: " ")
            return joined.isEmpty ? nil : .string(joined)
        }()

        if condition, let thenBranch {
            let res = try await executeBranch(thenBranch, scopeID: scopeID, scopes: &scopes, allowBreakConsumption: false)
            if res.isBreak {
                return res.pipe
            }
            return res.pipe
        } else if !condition, let elseBranch = named["else"] {
            if case .string(let s) = elseBranch, s.isEmpty {
                return ""
            }
            let res = try await executeBranch(elseBranch, scopeID: scopeID, scopes: &scopes, allowBreakConsumption: false)
            return res.pipe
        }
        return ""
    }

    private mutating func handleWhile(
        named: [String: EvaluatedArg],
        unnamed: [EvaluatedArg],
        scopeID: Int,
        scopes: inout ScopeStack
    ) async throws -> String {
        let body: EvaluatedArg? = {
            if let first = unnamed.first, case .closure = first { return first }
            let joined = unnamed.map(\.asString).joined(separator: " ")
            return joined.isEmpty ? nil : .string(joined)
        }()
        let guardOff = named["guard"].map { isFalseBoolean($0.asString) } ?? false
        let limit = guardOff ? STScriptEngine.unguardedLoopSafetyLimit : STScriptEngine.defaultLoopGuardLimit

        var lastPipe = ""
        for _ in 0..<limit {
            guard try evaluateCondition(named: named, scopeID: scopeID, scopes: scopes), let body else {
                break
            }
            let res = try await executeBranch(body, scopeID: scopeID, scopes: &scopes, allowBreakConsumption: true)
            lastPipe = res.pipe
            if isAborted || res.isAborted || res.isBreak {
                break
            }
        }
        return lastPipe
    }

    private mutating func handleTimes(
        named: [String: EvaluatedArg],
        unnamed: [EvaluatedArg],
        scopeID: Int,
        scopes: inout ScopeStack
    ) async throws -> String {
        guard let first = unnamed.first else { return "" }
        let repeatsRaw = JSNumberFormat.parse(first.asString)
        guard repeatsRaw.isFinite, repeatsRaw > 0 else { return "" }

        let bodyArgs = Array(unnamed.dropFirst())
        let body: EvaluatedArg? = {
            if let firstBody = bodyArgs.first, case .closure = firstBody { return firstBody }
            let joined = bodyArgs.map(\.asString).joined(separator: " ")
            return joined.isEmpty ? nil : .string(joined)
        }()
        guard let body else { return "" }

        let guardOff = named["guard"].map { isFalseBoolean($0.asString) } ?? false
        let cap = guardOff ? STScriptEngine.unguardedLoopSafetyLimit : STScriptEngine.defaultLoopGuardLimit
        let iterations = min(repeatsRaw.clampedInt ?? 0, cap)

        var lastPipe = ""
        for i in 0..<iterations {
            let res = try await executeBranch(
                body,
                scopeID: scopeID,
                scopes: &scopes,
                extraMacros: ["timesIndex": String(i)],
                allowBreakConsumption: true
            )
            lastPipe = res.pipe
            if isAborted || res.isAborted || res.isBreak {
                break
            }
        }
        return lastPipe
    }

    private mutating func handleRun(
        named: [String: EvaluatedArg],
        unnamed: [EvaluatedArg],
        scopeID: Int,
        scopes: inout ScopeStack
    ) async throws -> String {
        guard let target = unnamed.first?.asString, !target.isEmpty else { return "" }
        if let closureVar = try? scopes.getValue(target, in: scopeID), case .closure(let closure) = closureVar {
            var extraMacros: [String: String] = [:]
            for (k, v) in named {
                extraMacros["arg::\(k)"] = v.asString
            }
            let child = scopes.pushChild(parentID: scopeID)
            let res = try await executeClosure(closure, scopeID: child, scopes: &scopes, allowBreakConsumption: true, initialMacros: extraMacros)
            return res.pipe
        }

        // Fall back to executing a Quick Reply by "SetName.QRLabel" or "QRLabel".
        var callArgs: [String: String] = [:]
        for (k, v) in named {
            callArgs[k] = v.asString
        }
        let parts = target.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        if parts.count == 2 {
            return await actions.runQuickReply?(String(parts[0]), String(parts[1]), callArgs) ?? ""
        }
        return await actions.runQuickReply?(nil, target, callArgs) ?? ""
    }

    // MARK: Helpers

    private func parsedIndex(_ raw: String?) -> Int? {
        guard let raw else { return nil }
        let trimmed = jsTrim(raw)
        guard !trimmed.isEmpty else { return nil }
        let num = JSNumberFormat.parse(trimmed)
        return num.isFinite ? num.clampedInt : nil
    }

    private static func noteRoleNumber(for role: String) -> Int? {
        switch role.lowercased() {
        case "system", "0": 0
        case "user", "1": 1
        case "assistant", "2": 2
        default: nil
        }
    }

    private static func noteRoleString(for role: Int) -> String {
        switch role {
        case 1: "user"
        case 2: "assistant"
        default: "system"
        }
    }
}
