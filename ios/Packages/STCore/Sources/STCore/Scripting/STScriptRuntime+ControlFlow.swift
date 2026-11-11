import Foundation

// The STscript executor: /if, /while, /times, /run and helpers.

extension RuntimeEnvironment {
    // MARK: /if, /while, /times, /run

    enum ConditionOperand {
        case number(Double)
        case string(String)
    }

    mutating func evaluateCondition(named: [String: EvaluatedArg], scopeID: Int, scopes: ScopeStack) throws -> Bool {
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

    func resolveOperand(_ raw: String?, scopeID: Int, scopes: ScopeStack) -> ConditionOperand? {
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

    func operandFromJSONValue(_ val: JSONValue) -> ConditionOperand {
        if case .number(let n) = val, n.isFinite {
            return .number(n)
        }
        return .string(MacroEngine.normalize(val))
    }

    func numericValue(_ op: ConditionOperand) -> Double {
        switch op {
        case .number(let n): n
        case .string(let s): jsTrim(s).isEmpty ? .nan : JSNumberFormat.parse(s)
        }
    }

    func stringValue(_ op: ConditionOperand) -> String {
        switch op {
        case .number(let n): JSNumberFormat.string(from: n)
        case .string(let s): s
        }
    }

    mutating func executeBranch(_ branch: EvaluatedArg, scopeID: Int, scopes: inout ScopeStack, extraMacros: [String: String] = [:], allowBreakConsumption: Bool) async throws -> STScriptResult {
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

    mutating func handleIf(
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

    mutating func handleWhile(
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

    mutating func handleTimes(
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

    mutating func handleRun(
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

    func parsedIndex(_ raw: String?) -> Int? {
        guard let raw else { return nil }
        let trimmed = jsTrim(raw)
        guard !trimmed.isEmpty else { return nil }
        let num = JSNumberFormat.parse(trimmed)
        return num.isFinite ? num.clampedInt : nil
    }

    static func noteRoleNumber(for role: String) -> Int? {
        switch role.lowercased() {
        case "system", "0": 0
        case "user", "1": 1
        case "assistant", "2": 2
        default: nil
        }
    }

    static func noteRoleString(for role: Int) -> String {
        switch role {
        case 1: "user"
        case 2: "assistant"
        default: "system"
        }
    }
}
