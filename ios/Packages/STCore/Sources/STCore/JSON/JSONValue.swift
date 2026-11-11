import Foundation

/// A JSON value with JavaScript semantics.
///
/// SillyTavern's files are written by `JSON.stringify`, and the app has to read and
/// write them without losing anything: unknown keys, key order and number formatting
/// all survive a round trip. Typed models are views over these values rather than
/// replacements for them.
public enum JSONValue: Sendable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object(JSONObject)
}

// MARK: - Accessors

extension JSONValue {
    public var isNull: Bool {
        if case .null = self { true } else { false }
    }

    public var stringValue: String? {
        if case .string(let value) = self { value } else { nil }
    }

    public var doubleValue: Double? {
        if case .number(let value) = self { value } else { nil }
    }

    /// The number as an integer, when it is one and fits.
    public var intValue: Int? {
        guard case .number(let value) = self, value.isFinite, value.rounded(.towardZero) == value,
              let integer = Int(exactly: value) else {
            return nil
        }
        return integer
    }

    public var boolValue: Bool? {
        if case .bool(let value) = self { value } else { nil }
    }

    public var arrayValue: [JSONValue]? {
        if case .array(let value) = self { value } else { nil }
    }

    public var objectValue: JSONObject? {
        if case .object(let value) = self { value } else { nil }
    }

    /// Member of an object; `nil` when this is not an object or the key is missing.
    public subscript(key: String) -> JSONValue? {
        get {
            objectValue?[key]
        }
        set {
            guard case .object(var object) = self else {
                return
            }
            object[key] = newValue
            self = .object(object)
        }
    }

    /// Element of an array; `nil` when this is not an array or the index is out of range.
    public subscript(index: Int) -> JSONValue? {
        guard case .array(let array) = self, array.indices.contains(index) else {
            return nil
        }
        return array[index]
    }
}

// MARK: - JavaScript conversions

extension JSONValue {
    /// JavaScript truthiness: `false`, `0`, `NaN`, `""` and `null` are falsy.
    public var isTruthy: Bool {
        switch self {
        case .null: false
        case .bool(let value): value
        case .number(let value): !(value == 0 || value.isNaN)
        case .string(let value): !value.isEmpty
        case .array, .object: true
        }
    }

    /// JavaScript `String(value)`.
    public var jsString: String {
        switch self {
        case .null: "null"
        case .bool(let value): value ? "true" : "false"
        case .number(let value): JSNumberFormat.string(from: value)
        case .string(let value): value
        case .array(let elements):
            elements.map { element in
                element.isNull ? "" : element.jsString
            }.joined(separator: ",")
        case .object: "[object Object]"
        }
    }

    /// JavaScript `Number(value)`.
    public var jsNumber: Double {
        switch self {
        case .null: 0
        case .bool(let value): value ? 1 : 0
        case .number(let value): value
        case .string(let value): JSNumberFormat.parse(value)
        case .array: JSNumberFormat.parse(jsString)
        case .object: .nan
        }
    }

    /// JavaScript `value == "text"` (loose equality with a string).
    public func looselyEquals(_ text: String) -> Bool {
        switch self {
        case .string(let value): value == text
        case .number(let value): value == JSNumberFormat.parse(text)
        case .bool(let value): (value ? 1 : 0) == JSNumberFormat.parse(text)
        case .null: false
        case .array, .object: jsString == text
        }
    }
}

extension Optional where Wrapped == JSONValue {
    /// JavaScript truthiness, treating a missing value as `undefined`.
    public var isTruthy: Bool {
        self?.isTruthy ?? false
    }

    /// JavaScript `String(value)`, treating a missing value as `undefined`.
    public var jsString: String {
        self?.jsString ?? "undefined"
    }

    /// JavaScript `Number(value)`, treating a missing value as `undefined`.
    public var jsNumber: Double {
        self?.jsNumber ?? .nan
    }

    /// JavaScript `value || fallback`.
    public func or(_ fallback: JSONValue) -> JSONValue {
        if let value = self, value.isTruthy {
            return value
        }
        return fallback
    }

    /// JavaScript `value ?? fallback`.
    public func coalesce(_ fallback: JSONValue) -> JSONValue {
        if let value = self, !value.isNull {
            return value
        }
        return fallback
    }
}

// MARK: - Literals

extension JSONValue: ExpressibleByNilLiteral {
    public init(nilLiteral: ()) {
        self = .null
    }
}

extension JSONValue: ExpressibleByBooleanLiteral {
    public init(booleanLiteral value: Bool) {
        self = .bool(value)
    }
}

extension JSONValue: ExpressibleByIntegerLiteral {
    public init(integerLiteral value: Int) {
        self = .number(Double(value))
    }
}

extension JSONValue: ExpressibleByFloatLiteral {
    public init(floatLiteral value: Double) {
        self = .number(value)
    }
}

extension JSONValue: ExpressibleByStringLiteral {
    public init(stringLiteral value: String) {
        self = .string(value)
    }
}

extension JSONValue: ExpressibleByArrayLiteral {
    public init(arrayLiteral elements: JSONValue...) {
        self = .array(elements)
    }
}

extension JSONValue: ExpressibleByDictionaryLiteral {
    public init(dictionaryLiteral elements: (String, JSONValue)...) {
        self = .object(JSONObject(elements))
    }
}

extension JSONValue: CustomStringConvertible {
    public var description: String {
        JSON.stringify(self)
    }
}

// MARK: - JSONObject

/// A JSON object that keeps JavaScript's property order.
///
/// JavaScript orders array-index keys (`"0"`, `"1"`, ...) first in ascending numeric
/// order, then every other key in insertion order. Assigning to an existing key keeps
/// its position. `JSON.stringify` and `for...in` follow this order, and World Info
/// files rely on it (their `entries` object is keyed by uid).
public struct JSONObject: Sendable {
    private var storage: [String: JSONValue] = [:]
    private var insertionOrder: [String] = []
    private var indexKeyCount = 0

    public init() {}

    /// Builds an object from key/value pairs. A repeated key keeps its first position
    /// and its last value, like `JSON.parse`.
    public init<S: Sequence>(_ pairs: S) where S.Element == (String, JSONValue) {
        for (key, value) in pairs {
            self[key] = value
        }
    }

    public var count: Int {
        insertionOrder.count
    }

    public var isEmpty: Bool {
        insertionOrder.isEmpty
    }

    /// Keys in JavaScript property order.
    public var keys: [String] {
        guard indexKeyCount > 0 else {
            return insertionOrder
        }
        var indexKeys: [(index: UInt32, key: String)] = []
        var otherKeys: [String] = []
        indexKeys.reserveCapacity(indexKeyCount)
        otherKeys.reserveCapacity(insertionOrder.count - indexKeyCount)
        for key in insertionOrder {
            if let index = Self.arrayIndex(key) {
                indexKeys.append((index, key))
            } else {
                otherKeys.append(key)
            }
        }
        indexKeys.sort { $0.index < $1.index }
        return indexKeys.map(\.key) + otherKeys
    }

    /// Key/value pairs in JavaScript property order.
    public var entries: [(key: String, value: JSONValue)] {
        keys.map { key in
            (key, storage[key]!)
        }
    }

    /// Values in JavaScript property order.
    public var values: [JSONValue] {
        keys.map { storage[$0]! }
    }

    public func contains(_ key: String) -> Bool {
        storage[key] != nil
    }

    /// Reading a missing key gives `nil`. Assigning `nil` removes the key, which is how
    /// assigning `undefined` behaves once the object goes through `JSON.stringify`.
    public subscript(key: String) -> JSONValue? {
        get {
            storage[key]
        }
        set {
            guard let newValue else {
                removeValue(forKey: key)
                return
            }
            if storage.updateValue(newValue, forKey: key) == nil {
                insertionOrder.append(key)
                if Self.arrayIndex(key) != nil {
                    indexKeyCount += 1
                }
            }
        }
    }

    @discardableResult
    public mutating func removeValue(forKey key: String) -> JSONValue? {
        guard let old = storage.removeValue(forKey: key) else {
            return nil
        }
        if let position = insertionOrder.firstIndex(of: key) {
            insertionOrder.remove(at: position)
        }
        if Self.arrayIndex(key) != nil {
            indexKeyCount -= 1
        }
        return old
    }

    /// The integer a key stands for when JavaScript treats it as an array index:
    /// a canonical decimal (no sign, no leading zero) below 2³² − 1.
    static func arrayIndex(_ key: String) -> UInt32? {
        let utf8 = key.utf8
        guard let first = utf8.first, utf8.count <= 10 else {
            return nil
        }
        if first == 0x30 {
            return utf8.count == 1 ? 0 : nil
        }
        var value: UInt64 = 0
        for byte in utf8 {
            guard byte >= 0x30, byte <= 0x39 else {
                return nil
            }
            value = value * 10 + UInt64(byte - 0x30)
        }
        return value < 4_294_967_295 ? UInt32(value) : nil
    }
}

extension JSONObject: Equatable {
    /// Equal when the keys are in the same order and every value is equal.
    public static func == (lhs: JSONObject, rhs: JSONObject) -> Bool {
        lhs.storage == rhs.storage && lhs.keys == rhs.keys
    }
}

extension JSONObject: ExpressibleByDictionaryLiteral {
    public init(dictionaryLiteral elements: (String, JSONValue)...) {
        self.init(elements)
    }
}

// MARK: - Dotted paths

extension JSONObject {
    /// lodash `_.get(object, "a.b.c")`.
    public func value(atPath path: String) -> JSONValue? {
        var components = path.split(separator: ".", omittingEmptySubsequences: false)
        let last = String(components.removeLast())
        var current = self
        for component in components {
            guard let next = current[String(component)]?.objectValue else {
                return nil
            }
            current = next
        }
        return current[last]
    }

    /// lodash `_.set(object, "a.b.c", value)`: missing or non-object intermediate
    /// values become empty objects. Passing `nil` removes the final key.
    public mutating func setValue(_ value: JSONValue?, atPath path: String) {
        let components = path.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        setValue(value, at: components[...])
    }

    private mutating func setValue(_ value: JSONValue?, at components: ArraySlice<String>) {
        guard let first = components.first else {
            return
        }
        if components.count == 1 {
            self[first] = value
            return
        }
        var child = self[first]?.objectValue ?? JSONObject()
        child.setValue(value, at: components.dropFirst())
        self[first] = .object(child)
    }

    /// lodash `_.unset(object, "a.b.c")`.
    @discardableResult
    public mutating func removeValue(atPath path: String) -> JSONValue? {
        let components = path.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        return removeValue(at: components[...])
    }

    private mutating func removeValue(at components: ArraySlice<String>) -> JSONValue? {
        guard let first = components.first else {
            return nil
        }
        if components.count == 1 {
            return removeValue(forKey: first)
        }
        guard var child = self[first]?.objectValue else {
            return nil
        }
        let removed = child.removeValue(at: components.dropFirst())
        if removed != nil {
            self[first] = .object(child)
        }
        return removed
    }
}

extension Double {
    /// `Int(self)` without trapping. Imported files can hold NaN (a text read as
    /// a number) or numbers past `Int`'s range, where `Int(_:)` stops the app.
    /// NaN gives nil; anything beyond the range clamps to its end.
    public var clampedInt: Int? {
        guard !isNaN else { return nil }
        if self >= 9.2e18 { return Int.max }
        if self <= -9.2e18 { return Int.min }
        return Int(self)
    }

    /// For counts, limits and depths read from settings: the value as an
    /// `Int` within ±1 000 000 000, so the arithmetic done with it (a context
    /// minus the reply, a chat length minus a depth) cannot overflow either.
    public var boundedInt: Int? {
        guard !isNaN else { return nil }
        return Int(Swift.min(Swift.max(self, -1e9), 1e9))
    }
}

/// How far past an array's end a script or macro may write (`/setvar index=`,
/// `{{setvar}}`). The gap is filled with nulls, so a huge index would freeze.
let maxIndexGap = 100_000

/// `{{space::N}}` and `{{newline::N}}`: N as SillyTavern reads it, but capped so
/// a typo like 100000000 does not build a 100 MB string.
func repeatCount(_ argument: String?) -> Int {
    min(max(0, JSNumberFormat.parse(argument ?? "1").clampedInt ?? 0), 10_000)
}
