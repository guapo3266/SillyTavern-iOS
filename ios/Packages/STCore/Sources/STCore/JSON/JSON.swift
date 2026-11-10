import Foundation

public enum JSONParseError: Error, Equatable, Sendable {
    case unexpectedEnd
    case unexpectedByte(offset: Int)
    case invalidNumber(offset: Int)
    case invalidEscape(offset: Int)
    case controlCharacterInString(offset: Int)
    case tooDeep
}

/// Reads and writes JSON exactly like JavaScript's `JSON.parse` and `JSON.stringify`.
public enum JSON {
    /// Deepest nesting accepted. Far beyond anything SillyTavern writes, and low
    /// enough that the recursive parser cannot exhaust a background thread's stack.
    static let maximumDepth = 512

    // MARK: Parsing

    /// `JSON.parse`. A leading UTF-8 byte order mark is skipped, which `JSON.parse`
    /// would reject; files edited on Windows sometimes carry one.
    public static func parse(_ data: Data) throws -> JSONValue {
        try data.withUnsafeBytes { raw in
            try parse(raw.bindMemory(to: UInt8.self))
        }
    }

    public static func parse(_ text: String) throws -> JSONValue {
        var text = text
        return try text.withUTF8 { buffer in
            try parse(buffer)
        }
    }

    /// Like SillyTavern's `tryParse`: `nil` instead of an error.
    public static func tryParse(_ data: Data) -> JSONValue? {
        try? parse(data)
    }

    public static func tryParse(_ text: String) -> JSONValue? {
        try? parse(text)
    }

    static func parse(_ buffer: UnsafeBufferPointer<UInt8>) throws -> JSONValue {
        var start = 0
        if buffer.count >= 3, buffer[0] == 0xEF, buffer[1] == 0xBB, buffer[2] == 0xBF {
            start = 3
        }
        var reader = JSONReader(bytes: buffer, position: start)
        let value = try reader.parseValue()
        reader.skipWhitespace()
        guard reader.position == buffer.count else {
            throw JSONParseError.unexpectedByte(offset: reader.position)
        }
        return value
    }

    /// Parses every line of a JSON Lines file. A line that is not valid JSON gives
    /// `nil` in its place, so callers can decide how to treat it.
    public static func parseLines(_ data: Data) -> [JSONValue?] {
        data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            var results: [JSONValue?] = []
            var lineStart = 0
            var index = 0
            while index <= bytes.count {
                if index == bytes.count || bytes[index] == 0x0A {
                    let line = UnsafeBufferPointer(rebasing: bytes[lineStart..<index])
                    results.append(try? parse(line))
                    lineStart = index + 1
                }
                index += 1
            }
            return results
        }
    }

    // MARK: Writing

    /// `JSON.stringify(value)` or, with an indent, `JSON.stringify(value, null, indent)`.
    public static func stringify(_ value: JSONValue, indent: Int? = nil) -> String {
        String(decoding: stringifyBytes(value, indent: indent), as: UTF8.self)
    }

    public static func stringifyData(_ value: JSONValue, indent: Int? = nil) -> Data {
        Data(stringifyBytes(value, indent: indent))
    }

    static func stringifyBytes(_ value: JSONValue, indent: Int?) -> [UInt8] {
        var writer = JSONWriter(indentUnit: indent.map { [UInt8](repeating: 0x20, count: min(max($0, 0), 10)) })
        writer.write(value, level: 0)
        return writer.output
    }
}

// MARK: - Reader

private struct JSONReader {
    let bytes: UnsafeBufferPointer<UInt8>
    var position: Int
    var depth = 0

    init(bytes: UnsafeBufferPointer<UInt8>, position: Int) {
        self.bytes = bytes
        self.position = position
    }

    mutating func skipWhitespace() {
        while position < bytes.count {
            switch bytes[position] {
            case 0x20, 0x09, 0x0A, 0x0D:
                position += 1
            default:
                return
            }
        }
    }

    mutating func parseValue() throws -> JSONValue {
        skipWhitespace()
        guard position < bytes.count else {
            throw JSONParseError.unexpectedEnd
        }
        switch bytes[position] {
        case 0x7B: // {
            return try parseObject()
        case 0x5B: // [
            return try parseArray()
        case 0x22: // "
            return .string(try parseString())
        case 0x74: // t
            try expectLiteral("true")
            return .bool(true)
        case 0x66: // f
            try expectLiteral("false")
            return .bool(false)
        case 0x6E: // n
            try expectLiteral("null")
            return .null
        case 0x2D, 0x30...0x39: // - 0-9
            return .number(try parseNumber())
        default:
            throw JSONParseError.unexpectedByte(offset: position)
        }
    }

    private mutating func expectLiteral(_ literal: StaticString) throws {
        let count = literal.utf8CodeUnitCount
        guard position + count <= bytes.count else {
            throw JSONParseError.unexpectedEnd
        }
        let expected = UnsafeBufferPointer(start: literal.utf8Start, count: count)
        for offset in 0..<count where bytes[position + offset] != expected[offset] {
            throw JSONParseError.unexpectedByte(offset: position + offset)
        }
        position += count
    }

    private mutating func enter() throws {
        depth += 1
        if depth > JSON.maximumDepth {
            throw JSONParseError.tooDeep
        }
    }

    private mutating func parseObject() throws -> JSONValue {
        try enter()
        defer { depth -= 1 }
        position += 1 // {
        var object = JSONObject()
        skipWhitespace()
        guard position < bytes.count else {
            throw JSONParseError.unexpectedEnd
        }
        if bytes[position] == 0x7D { // }
            position += 1
            return .object(object)
        }
        while true {
            skipWhitespace()
            guard position < bytes.count else {
                throw JSONParseError.unexpectedEnd
            }
            guard bytes[position] == 0x22 else {
                throw JSONParseError.unexpectedByte(offset: position)
            }
            let key = try parseString()
            skipWhitespace()
            guard position < bytes.count else {
                throw JSONParseError.unexpectedEnd
            }
            guard bytes[position] == 0x3A else { // :
                throw JSONParseError.unexpectedByte(offset: position)
            }
            position += 1
            object[key] = try parseValue()
            skipWhitespace()
            guard position < bytes.count else {
                throw JSONParseError.unexpectedEnd
            }
            switch bytes[position] {
            case 0x2C: // ,
                position += 1
            case 0x7D: // }
                position += 1
                return .object(object)
            default:
                throw JSONParseError.unexpectedByte(offset: position)
            }
        }
    }

    private mutating func parseArray() throws -> JSONValue {
        try enter()
        defer { depth -= 1 }
        position += 1 // [
        var array: [JSONValue] = []
        skipWhitespace()
        guard position < bytes.count else {
            throw JSONParseError.unexpectedEnd
        }
        if bytes[position] == 0x5D { // ]
            position += 1
            return .array(array)
        }
        while true {
            array.append(try parseValue())
            skipWhitespace()
            guard position < bytes.count else {
                throw JSONParseError.unexpectedEnd
            }
            switch bytes[position] {
            case 0x2C:
                position += 1
            case 0x5D:
                position += 1
                return .array(array)
            default:
                throw JSONParseError.unexpectedByte(offset: position)
            }
        }
    }

    private mutating func parseString() throws -> String {
        position += 1 // opening quote
        let start = position

        // Fast path: no escapes.
        while position < bytes.count {
            let byte = bytes[position]
            if byte == 0x22 {
                let text = String(decoding: UnsafeBufferPointer(rebasing: bytes[start..<position]), as: UTF8.self)
                position += 1
                return text
            }
            if byte == 0x5C {
                break
            }
            if byte < 0x20 {
                throw JSONParseError.controlCharacterInString(offset: position)
            }
            position += 1
        }

        var buffer: [UInt8] = Array(bytes[start..<position])
        while position < bytes.count {
            let byte = bytes[position]
            switch byte {
            case 0x22:
                position += 1
                return String(decoding: buffer, as: UTF8.self)
            case 0x5C:
                try parseEscape(into: &buffer)
            case 0x00..<0x20:
                throw JSONParseError.controlCharacterInString(offset: position)
            default:
                buffer.append(byte)
                position += 1
            }
        }
        throw JSONParseError.unexpectedEnd
    }

    private mutating func parseEscape(into buffer: inout [UInt8]) throws {
        let escapeOffset = position
        position += 1 // backslash
        guard position < bytes.count else {
            throw JSONParseError.unexpectedEnd
        }
        let marker = bytes[position]
        position += 1
        switch marker {
        case 0x22: buffer.append(0x22)
        case 0x5C: buffer.append(0x5C)
        case 0x2F: buffer.append(0x2F)
        case 0x62: buffer.append(0x08) // b
        case 0x66: buffer.append(0x0C) // f
        case 0x6E: buffer.append(0x0A) // n
        case 0x72: buffer.append(0x0D) // r
        case 0x74: buffer.append(0x09) // t
        case 0x75: // u
            let unit = try readHex4(at: position)
            position += 4
            var scalar: UInt32
            switch unit {
            case 0xD800...0xDBFF:
                // A high surrogate only counts when a low surrogate escape follows.
                if position + 6 <= bytes.count, bytes[position] == 0x5C, bytes[position + 1] == 0x75,
                   let low = try? readHex4(at: position + 2), (0xDC00...0xDFFF).contains(low) {
                    scalar = 0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00)
                    position += 6
                } else {
                    scalar = 0xFFFD // a lone surrogate cannot live in a Swift String
                }
            case 0xDC00...0xDFFF:
                scalar = 0xFFFD
            default:
                scalar = unit
            }
            appendUTF8(scalar, to: &buffer)
        default:
            throw JSONParseError.invalidEscape(offset: escapeOffset)
        }
    }

    private func readHex4(at offset: Int) throws -> UInt32 {
        guard offset + 4 <= bytes.count else {
            throw JSONParseError.unexpectedEnd
        }
        var value: UInt32 = 0
        for index in offset..<(offset + 4) {
            let byte = bytes[index]
            let digit: UInt32
            switch byte {
            case 0x30...0x39: digit = UInt32(byte - 0x30)
            case 0x41...0x46: digit = UInt32(byte - 0x41 + 10)
            case 0x61...0x66: digit = UInt32(byte - 0x61 + 10)
            default: throw JSONParseError.invalidEscape(offset: index)
            }
            value = value << 4 | digit
        }
        return value
    }

    private func appendUTF8(_ scalar: UInt32, to buffer: inout [UInt8]) {
        switch scalar {
        case 0..<0x80:
            buffer.append(UInt8(scalar))
        case 0x80..<0x800:
            buffer.append(UInt8(0xC0 | (scalar >> 6)))
            buffer.append(UInt8(0x80 | (scalar & 0x3F)))
        case 0x800..<0x10000:
            buffer.append(UInt8(0xE0 | (scalar >> 12)))
            buffer.append(UInt8(0x80 | ((scalar >> 6) & 0x3F)))
            buffer.append(UInt8(0x80 | (scalar & 0x3F)))
        default:
            buffer.append(UInt8(0xF0 | (scalar >> 18)))
            buffer.append(UInt8(0x80 | ((scalar >> 12) & 0x3F)))
            buffer.append(UInt8(0x80 | ((scalar >> 6) & 0x3F)))
            buffer.append(UInt8(0x80 | (scalar & 0x3F)))
        }
    }

    private mutating func parseNumber() throws -> Double {
        let start = position
        func isDigit(_ index: Int) -> Bool {
            index < bytes.count && bytes[index] >= 0x30 && bytes[index] <= 0x39
        }

        var negative = false
        if bytes[position] == 0x2D {
            negative = true
            position += 1
        }
        guard position < bytes.count else {
            throw JSONParseError.unexpectedEnd
        }
        if bytes[position] == 0x30 {
            position += 1
        } else if isDigit(position) {
            while isDigit(position) {
                position += 1
            }
        } else {
            throw JSONParseError.invalidNumber(offset: start)
        }

        var isInteger = true
        if position < bytes.count, bytes[position] == 0x2E { // .
            isInteger = false
            position += 1
            guard isDigit(position) else {
                throw JSONParseError.invalidNumber(offset: start)
            }
            while isDigit(position) {
                position += 1
            }
        }
        if position < bytes.count, bytes[position] == 0x65 || bytes[position] == 0x45 { // e E
            isInteger = false
            position += 1
            if position < bytes.count, bytes[position] == 0x2B || bytes[position] == 0x2D {
                position += 1
            }
            guard isDigit(position) else {
                throw JSONParseError.invalidNumber(offset: start)
            }
            while isDigit(position) {
                position += 1
            }
        }

        let digitStart = negative ? start + 1 : start
        if isInteger, position - digitStart <= 15 {
            var value: Int64 = 0
            for index in digitStart..<position {
                value = value * 10 + Int64(bytes[index] - 0x30)
            }
            let magnitude = Double(value)
            return negative ? -magnitude : magnitude
        }

        let text = String(decoding: UnsafeBufferPointer(rebasing: bytes[start..<position]), as: UTF8.self)
        guard let value = Double(text) else {
            throw JSONParseError.invalidNumber(offset: start)
        }
        return value
    }
}

// MARK: - Writer

private struct JSONWriter {
    var output: [UInt8] = []
    let indentUnit: [UInt8]?

    init(indentUnit: [UInt8]?) {
        self.indentUnit = (indentUnit?.isEmpty ?? true) ? nil : indentUnit
        output.reserveCapacity(256)
    }

    mutating func write(_ value: JSONValue, level: Int) {
        switch value {
        case .null:
            append("null")
        case .bool(let flag):
            append(flag ? "true" : "false")
        case .number(let number):
            append(number.isFinite ? JSNumberFormat.string(from: number) : "null")
        case .string(let text):
            writeString(text)
        case .array(let elements):
            guard !elements.isEmpty else {
                append("[]")
                return
            }
            output.append(0x5B)
            for (index, element) in elements.enumerated() {
                if index > 0 {
                    output.append(0x2C)
                }
                newline(level: level + 1)
                write(element, level: level + 1)
            }
            newline(level: level)
            output.append(0x5D)
        case .object(let object):
            guard !object.isEmpty else {
                append("{}")
                return
            }
            output.append(0x7B)
            for (index, entry) in object.entries.enumerated() {
                if index > 0 {
                    output.append(0x2C)
                }
                newline(level: level + 1)
                writeString(entry.key)
                output.append(0x3A)
                if indentUnit != nil {
                    output.append(0x20)
                }
                write(entry.value, level: level + 1)
            }
            newline(level: level)
            output.append(0x7D)
        }
    }

    private mutating func newline(level: Int) {
        guard let indentUnit else {
            return
        }
        output.append(0x0A)
        for _ in 0..<level {
            output.append(contentsOf: indentUnit)
        }
    }

    private mutating func append(_ text: String) {
        output.append(contentsOf: text.utf8)
    }

    private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)

    private mutating func writeString(_ text: String) {
        output.append(0x22)
        for byte in text.utf8 {
            switch byte {
            case 0x22:
                output.append(0x5C)
                output.append(0x22)
            case 0x5C:
                output.append(0x5C)
                output.append(0x5C)
            case 0x08:
                output.append(0x5C)
                output.append(0x62)
            case 0x0C:
                output.append(0x5C)
                output.append(0x66)
            case 0x0A:
                output.append(0x5C)
                output.append(0x6E)
            case 0x0D:
                output.append(0x5C)
                output.append(0x72)
            case 0x09:
                output.append(0x5C)
                output.append(0x74)
            case 0x00..<0x20:
                output.append(contentsOf: [0x5C, 0x75, 0x30, 0x30])
                output.append(Self.hexDigits[Int(byte >> 4)])
                output.append(Self.hexDigits[Int(byte & 0x0F)])
            default:
                output.append(byte)
            }
        }
        output.append(0x22)
    }
}
