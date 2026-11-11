import Foundation

// The STscript executor: variables, /let and /var.

extension RuntimeEnvironment {
    // MARK: Variable Store Helpers

    mutating func setStoreVar(name: String, value: String, index: String?, as type: String?, isGlobal: Bool) {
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

    func getStoreVar(name: String, index: String?, isGlobal: Bool) -> String {
        let store = VariableScope(values: isGlobal ? context.globalVariables : context.localVariables)
        return MacroEngine.normalize(store.get(name, index: index))
    }

    mutating func addStoreVar(name: String, value: String, isGlobal: Bool) -> String {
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

    mutating func deleteStoreVar(name: String, isGlobal: Bool) {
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

    mutating func resolveClosureIfNeeded(_ arg: EvaluatedArg?, scopeID: Int, scopes: inout ScopeStack) async throws -> String {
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

    func handleLet(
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

    func handleVar(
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

    func assignValue(from args: [EvaluatedArg]) -> ScopeVariable {
        if let first = args.first, case .closure(let closure) = first {
            return .closure(closure)
        }
        return .string(args.map(\.asString).joined(separator: " "))
    }

    func assignedString(_ variable: ScopeVariable) -> String {
        switch variable {
        case .string(let s): s
        case .closure(let c): "[Closure]\(c.executeNow ? "()" : "")"
        }
    }

}
