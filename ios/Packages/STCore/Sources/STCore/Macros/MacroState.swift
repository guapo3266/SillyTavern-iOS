import Foundation

/// Chat or global variables (`public/scripts/variables.js`).
///
/// Values are strings or numbers, stored as JSON: local variables live in the chat's
/// metadata (`chat_metadata.variables`), global ones in the settings
/// (`extension_settings.variables.global`). The semantics, including the quirky
/// number conversions, follow SillyTavern exactly because scripts depend on them.
public final class VariableScope {
    public private(set) var values: JSONObject
    /// Called after every change, to persist the values.
    public var onChange: ((JSONObject) -> Void)?

    public init(values: JSONObject = JSONObject()) {
        self.values = values
    }

    public func replaceAll(_ values: JSONObject) {
        self.values = values
    }

    /// `getLocalVariable`: numeric-looking values come back as numbers, missing ones as "".
    public func get(_ name: String, index: String? = nil) -> JSONValue {
        var value: JSONValue? = values[name]
        if let index {
            if let parsed = parseStored(value) {
                let numericIndex = JSNumberFormat.parse(index)
                var element: JSONValue?
                switch parsed {
                case .array(let array):
                    if numericIndex.rounded(.towardZero) == numericIndex, let at = numericIndex.clampedInt,
                       at >= 0, at < array.count {
                        element = array[at]
                    } else if numericIndex.isNaN, index == "length" {
                        element = .number(Double(array.count))
                    }
                case .object(let object):
                    element = object[numericIndex.isNaN ? index : JSNumberFormat.string(from: numericIndex)]
                case .string(let text):
                    let units = Array(text.utf16)
                    if let at = numericIndex.clampedInt, at >= 0, at < units.count {
                        element = .string(String(decoding: [units[at]], as: UTF16.self))
                    } else if numericIndex.isNaN, index == "length" {
                        element = .number(Double(units.count))
                    }
                default:
                    element = nil
                }
                switch element {
                case .object?, .array?, .null?:
                    value = .string(JSON.stringify(element!))
                default:
                    value = element
                }
            }
        }
        return Self.coerce(value)
    }

    /// The final conversion in `getLocalVariable`.
    static func coerce(_ value: JSONValue?) -> JSONValue {
        guard let value else {
            return ""
        }
        if case .string(let text) = value, jsTrim(text).isEmpty {
            return text.isEmpty ? "" : value
        }
        let number = value.jsNumber
        if number.isNaN {
            return value.isTruthy ? value : ""
        }
        return .number(number)
    }

    private func parseStored(_ value: JSONValue?) -> JSONValue? {
        switch value {
        case .string(let text)?: return JSON.tryParse(text)
        case .number?, .bool?, .null?: return value
        default: return nil
        }
    }

    /// `setLocalVariable`. With an index, the stored JSON array/object is updated.
    @discardableResult
    public func set(_ name: String, _ value: JSONValue, index: String? = nil) -> JSONValue {
        guard !name.isEmpty else {
            return value
        }
        if let index {
            let stored = values[name].map { value -> JSONValue? in
                if case .string(let text) = value { return JSON.tryParse(text) }
                return value
            } ?? .null
            let numericIndex = JSNumberFormat.parse(index)
            switch (stored, numericIndex.isNaN) {
            case (.null?, true), (.object?, true):
                var object = stored?.objectValue ?? JSONObject()
                object[index] = value
                values[name] = .string(JSON.stringify(.object(object)))
            case (.null?, false), (.array?, false):
                var array = stored?.arrayValue ?? []
                // A far index would fill millions of nulls (SillyTavern makes a sparse array).
                let position = numericIndex.clampedInt ?? -1
                if position >= 0, position <= array.count + maxIndexGap {
                    while array.count <= position {
                        array.append(.null)
                    }
                    array[position] = value
                    values[name] = .string(JSON.stringify(.array(array)))
                }
            case (.object(var object)?, false):
                object[JSNumberFormat.string(from: numericIndex)] = value
                values[name] = .string(JSON.stringify(.object(object)))
            default:
                return value // a primitive cannot take properties
            }
        } else {
            values[name] = value
        }
        onChange?(values)
        return value
    }

    /// `addLocalVariable`: appends to a JSON array, adds numbers, concatenates text.
    @discardableResult
    public func add(_ name: String, _ value: JSONValue) -> JSONValue {
        var current = get(name)
        if !current.isTruthy {
            current = .number(0)
        }
        if case .string(let text) = current, case .array(var array)? = JSON.tryParse(text) {
            array.append(value)
            set(name, .string(JSON.stringify(.array(array))))
            return .array(array)
        }
        let increment = value.jsNumber
        let currentNumber = current.jsNumber
        if increment.isNaN || currentNumber.isNaN {
            let prefix = current.isTruthy ? current.jsString : ""
            let text = JSONValue.string(prefix + value.jsString)
            set(name, text)
            return text
        }
        let sum = currentNumber + increment
        guard !sum.isNaN else {
            return ""
        }
        set(name, .number(sum))
        return .number(sum)
    }

    public func has(_ name: String) -> Bool {
        values[name] != nil
    }

    public func delete(_ name: String) {
        values[name] = nil
        onChange?(values)
    }
}

/// Application state macros read: chat, variables, limits, clock.
///
/// One instance is shared by every evaluation of a generation, so `{{setvar}}` in
/// one prompt is seen by the next.
public final class MacroState {
    public let localVariables: VariableScope
    public let globalVariables: VariableScope

    /// Messages of the current chat, oldest first.
    public var chat: [ChatMessage] = []
    /// Metadata of the current chat (pick seeds, last message in context, ...).
    public var chatMetadata: JSONObject = JSONObject()
    /// The current chat's id (its file name), for {{pick}} seeding.
    public var chatID: String = ""

    public var maxContext = 0
    public var maxResponse = 0
    public var maxPrompt: Int { max(0, maxContext - maxResponse) }

    /// World Info outlet contents by outlet name ({{outlet::name}}).
    public var outlets: [String: String] = [:]
    /// Text currently in the message composer ({{input}}).
    public var inputText = ""
    public var lastGenerationType = ""
    /// Enabled built-in extensions, for {{hasExtension}}.
    public var enabledExtensions: Set<String> = []
    public var isMobile = true
    /// `power_user` settings, for the instruct and system prompt macros.
    public var powerUser: JSONObject = JSONObject()

    public var now: () -> Date = { Date() }
    public var timeZone: TimeZone = .current
    public var random: () -> Double = { Double.random(in: 0..<1) }

    public init(localVariables: VariableScope = VariableScope(), globalVariables: VariableScope = VariableScope()) {
        self.localVariables = localVariables
        self.globalVariables = globalVariables
    }

    /// `getChatIdHash`: cached in the chat metadata like SillyTavern does.
    func chatIDHash() -> JSONValue {
        if case .number(let cached)? = chatMetadata["chat_id_hash"] {
            return .number(cached)
        }
        let id = chatMetadata["main_chat"]?.stringValue ?? chatID
        let hash = JSONValue.number(Double(STHash.stringHash(id)))
        chatMetadata["chat_id_hash"] = hash
        return hash
    }
}
