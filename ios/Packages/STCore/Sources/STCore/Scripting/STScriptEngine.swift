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
