import Foundation

/// JavaScript's number ↔ string conversions.
enum JSNumberFormat {
    /// JavaScript `Number.prototype.toString()` (ECMA-262 Number::toString, radix 10).
    static func string(from value: Double) -> String {
        if value.isNaN {
            return "NaN"
        }
        if value.isInfinite {
            return value < 0 ? "-Infinity" : "Infinity"
        }
        if value == 0 {
            return "0" // also covers -0
        }
        // Below 2^53 every integer is exact and its shortest representation is itself.
        if abs(value) < 9_007_199_254_740_992, value.rounded(.towardZero) == value {
            return String(Int64(value))
        }

        // Swift's `description` gives the shortest digits that round-trip, the same
        // digits JavaScript uses; only the layout differs.
        let (digits, pointPosition) = shortestDigits(of: abs(value))
        let k = digits.count
        let n = pointPosition
        var result: String
        if k <= n, n <= 21 {
            result = String(digits) + String(repeating: "0", count: n - k)
        } else if n > 0, n <= 21 {
            result = String(digits[..<n]) + "." + String(digits[n...])
        } else if n > -6, n <= 0 {
            result = "0." + String(repeating: "0", count: -n) + String(digits)
        } else {
            let exponent = n - 1
            result = String(digits[0])
            if k > 1 {
                result += "." + String(digits[1...])
            }
            result += "e" + (exponent >= 0 ? "+" : "-") + String(abs(exponent))
        }
        return value < 0 ? "-" + result : result
    }

    /// The significant digits of a positive finite value and the position of the
    /// decimal point relative to the first digit (`0.d1d2... × 10^pointPosition`).
    private static func shortestDigits(of value: Double) -> (digits: [Character], pointPosition: Int) {
        let text = value.description
        var mantissa = Substring(text)
        var exponent = 0
        if let marker = text.firstIndex(where: { $0 == "e" || $0 == "E" }) {
            mantissa = text[..<marker]
            exponent = Int(text[text.index(after: marker)...]) ?? 0
        }

        var digits: [Character]
        var pointPosition: Int
        if let dot = mantissa.firstIndex(of: ".") {
            let integerPart = mantissa[..<dot]
            let fractionPart = mantissa[mantissa.index(after: dot)...]
            digits = Array(integerPart) + Array(fractionPart)
            pointPosition = integerPart.count
        } else {
            digits = Array(mantissa)
            pointPosition = digits.count
        }
        pointPosition += exponent

        while digits.first == "0" {
            digits.removeFirst()
            pointPosition -= 1
        }
        while digits.last == "0" {
            digits.removeLast()
        }
        return (digits, pointPosition)
    }

    /// JavaScript `Number(string)`: surrounding whitespace is ignored, an empty string
    /// is 0, `0x`/`0o`/`0b` prefixes and `Infinity` are accepted, anything else is NaN.
    static func parse(_ text: String) -> Double {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return 0
        }
        switch trimmed {
        case "Infinity", "+Infinity": return .infinity
        case "-Infinity": return -.infinity
        default: break
        }

        let lower = trimmed.lowercased()
        for (prefix, radix) in [("0x", 16), ("0o", 8), ("0b", 2)] where lower.hasPrefix(prefix) {
            let body = lower.dropFirst(2)
            guard !body.isEmpty, let value = UInt64(body, radix: radix) else {
                return .nan
            }
            return Double(value)
        }

        // StrDecimalLiteral: optional sign, digits with an optional fraction, optional exponent.
        var sawDigit = false
        var index = trimmed.startIndex
        func advance(while predicate: (Character) -> Bool) {
            while index < trimmed.endIndex, predicate(trimmed[index]) {
                index = trimmed.index(after: index)
            }
        }
        if index < trimmed.endIndex, trimmed[index] == "+" || trimmed[index] == "-" {
            index = trimmed.index(after: index)
        }
        let integerStart = index
        advance { $0.isASCII && $0.isNumber }
        sawDigit = index > integerStart
        if index < trimmed.endIndex, trimmed[index] == "." {
            index = trimmed.index(after: index)
            let fractionStart = index
            advance { $0.isASCII && $0.isNumber }
            sawDigit = sawDigit || index > fractionStart
        }
        guard sawDigit else {
            return .nan
        }
        if index < trimmed.endIndex, trimmed[index] == "e" || trimmed[index] == "E" {
            index = trimmed.index(after: index)
            if index < trimmed.endIndex, trimmed[index] == "+" || trimmed[index] == "-" {
                index = trimmed.index(after: index)
            }
            let exponentStart = index
            advance { $0.isASCII && $0.isNumber }
            guard index > exponentStart else {
                return .nan
            }
        }
        guard index == trimmed.endIndex else {
            return .nan
        }

        var literal = trimmed
        if literal.hasPrefix("+") {
            literal.removeFirst()
        }
        if literal.hasPrefix(".") {
            literal = "0" + literal
        } else if literal.hasPrefix("-.") {
            literal = "-0" + literal.dropFirst()
        }
        if let dot = literal.firstIndex(of: "."), literal.index(after: dot) == literal.endIndex
            || "eE".contains(literal[literal.index(after: dot)]) {
            literal.insert("0", at: literal.index(after: dot))
        }
        return Double(literal) ?? .nan
    }

    /// JavaScript `value.toFixed(fractionDigits)` for finite values below 1e21.
    ///
    /// Unlike printf, an exact tie rounds away from zero (`(1.125).toFixed(2)` is
    /// `"1.13"`), and the decision uses the exact binary value (`(1.005).toFixed(2)`
    /// is `"1.00"`).
    static func toFixed(_ value: Double, fractionDigits: Int) -> String {
        guard value.isFinite, abs(value) < 1e21 else {
            return string(from: value)
        }
        let negative = value < 0
        let magnitude = abs(value)
        var scale = 1.0
        for _ in 0..<fractionDigits {
            scale *= 10
        }

        // Pick n so that n / scale is closest to the value; ties go to the larger n.
        // 2·scale·x is compared with 2n + 1 using the exact product (via FMA).
        let lower = (magnitude * scale).rounded(.down)
        let doubled = magnitude * (2 * scale)
        let exactError = fmaError(magnitude, 2 * scale, doubled)
        let difference = (doubled - (2 * lower + 1)) + exactError
        let n = difference >= 0 ? lower + 1 : lower

        var digits = String(format: "%.0f", n)
        if fractionDigits > 0 {
            if digits.count <= fractionDigits {
                digits = String(repeating: "0", count: fractionDigits - digits.count + 1) + digits
            }
            digits.insert(".", at: digits.index(digits.endIndex, offsetBy: -fractionDigits))
        }
        let isZero = n == 0
        return negative && !isZero ? "-" + digits : digits
    }

    /// The exact rounding error of `a * b`, given its rounded result.
    private static func fmaError(_ a: Double, _ b: Double, _ product: Double) -> Double {
        // fma(a, b, -product) is computed exactly and then rounded once; for a product
        // the error term is always representable, so this is exact.
        (-product).addingProduct(a, b)
    }
}
