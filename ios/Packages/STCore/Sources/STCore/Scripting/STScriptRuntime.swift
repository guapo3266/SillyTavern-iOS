import Foundation

// MARK: - Runtime Executor

enum EvaluatedArg: Sendable {
    case string(String)
    case closure(STScriptClosure)

    var asString: String {
        switch self {
        case .string(let s): s
        case .closure(let c): "[Closure]\(c.executeNow ? "()" : "")"
        }
    }
}

struct RuntimeEnvironment {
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
            // A cancelled task (the chat it ran in was closed) runs nothing more.
            if isAborted || isBreakSignaled || Task.isCancelled {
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

    mutating func executeCommand(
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

    mutating func resolveArgumentValue(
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
    mutating func substituteMacros(_ text: String, scopeID: Int, scopes: ScopeStack) -> String {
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

}
