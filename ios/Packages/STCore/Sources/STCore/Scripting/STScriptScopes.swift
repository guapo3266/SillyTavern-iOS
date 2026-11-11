import Foundation

// MARK: - Scoped Runtime

struct ScopeFrame: Sendable {
    var parentID: Int?
    var declaredOrder: [String] = []
    var variables: [String: ScopeVariable?] = [:]
    var macros: [String: String] = [:]
    var pipe: String?
}

enum ScopeVariable: Sendable {
    case string(String)
    case closure(STScriptClosure)
}

struct ScopeStack: Sendable {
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

func convertValueType(_ raw: String, as type: String?) -> JSONValue {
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

func indexLookup(_ rawText: String, index: String) -> String {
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

func updateIndexedJSON(_ existingText: String, index: String, newValue: JSONValue) -> String {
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
