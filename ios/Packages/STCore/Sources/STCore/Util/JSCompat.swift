import Foundation

// Small JavaScript behaviours SillyTavern's logic relies on.

/// Characters `String.prototype.trim()` removes.
private func isJSTrimmable(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    case 0x09...0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF:
        return true
    default:
        return false
    }
}

/// `String.prototype.trim()`.
public func jsTrim(_ text: String) -> String {
    let scalars = text.unicodeScalars
    guard let first = scalars.firstIndex(where: { !isJSTrimmable($0) }) else {
        return ""
    }
    let last = scalars.lastIndex(where: { !isJSTrimmable($0) })!
    return String(scalars[first...last])
}

/// `String.prototype.trimStart()`.
public func jsTrimStart(_ text: String) -> String {
    let scalars = text.unicodeScalars
    guard let first = scalars.firstIndex(where: { !isJSTrimmable($0) }) else {
        return ""
    }
    return String(scalars[first...])
}

/// `String.prototype.trimEnd()`.
public func jsTrimEnd(_ text: String) -> String {
    let scalars = text.unicodeScalars
    guard let last = scalars.lastIndex(where: { !isJSTrimmable($0) }) else {
        return ""
    }
    return String(scalars[...last])
}

/// `isTrueBoolean` in `public/scripts/utils.js`: on, true or 1.
public func isTrueBoolean(_ text: String?) -> Bool {
    guard let text else { return false }
    return ["on", "true", "1"].contains(jsTrim(text).lowercased())
}

/// `isFalseBoolean` in `public/scripts/utils.js`: off, false or 0.
public func isFalseBoolean(_ text: String?) -> Bool {
    guard let text else { return false }
    return ["off", "false", "0"].contains(jsTrim(text).lowercased())
}

/// Thin wrapper over `NSRegularExpression` for replacements written as JavaScript
/// regexes. Patterns here are fixed, so a pattern that fails to compile is a bug.
enum RegexHelper {
    private static let cache = RegexCache()

    static func regex(_ pattern: String, caseInsensitive: Bool = false, multiline: Bool = false, dotAll: Bool = false) -> NSRegularExpression? {
        var options: NSRegularExpression.Options = []
        if caseInsensitive { options.insert(.caseInsensitive) }
        if multiline { options.insert(.anchorsMatchLines) }
        if dotAll { options.insert(.dotMatchesLineSeparators) }
        return cache.regex(pattern, options: options)
    }

    /// Replaces every match; `transform` receives the whole match and the groups
    /// (`nil` for groups that did not participate).
    static func replace(
        _ pattern: String,
        in text: String,
        caseInsensitive: Bool = false,
        multiline: Bool = false,
        transform: ([String?]) -> String
    ) -> String {
        guard let regex = regex(pattern, caseInsensitive: caseInsensitive, multiline: multiline) else {
            return text
        }
        let source = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: source.length))
        guard !matches.isEmpty else {
            return text
        }
        var result = ""
        var cursor = 0
        for match in matches {
            result += source.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            var groups: [String?] = []
            for index in 0..<match.numberOfRanges {
                let range = match.range(at: index)
                groups.append(range.location == NSNotFound ? nil : source.substring(with: range))
            }
            result += transform(groups)
            cursor = match.range.location + match.range.length
        }
        result += source.substring(from: cursor)
        return result
    }

    static func firstMatch(_ pattern: String, in text: String, caseInsensitive: Bool = false) -> [String?]? {
        guard let regex = regex(pattern, caseInsensitive: caseInsensitive) else {
            return nil
        }
        let source = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: source.length)) else {
            return nil
        }
        return (0..<match.numberOfRanges).map { index in
            let range = match.range(at: index)
            return range.location == NSNotFound ? nil : source.substring(with: range)
        }
    }
}

/// Compiled regexes, shared across threads.
private final class RegexCache: @unchecked Sendable {
    private let lock = NSLock()
    private var regexes: [String: NSRegularExpression] = [:]

    func regex(_ pattern: String, options: NSRegularExpression.Options) -> NSRegularExpression? {
        let key = "\(options.rawValue)/\(pattern)"
        lock.lock()
        defer { lock.unlock() }
        if let cached = regexes[key] {
            return cached
        }
        guard let compiled = try? NSRegularExpression(pattern: pattern, options: options) else {
            return nil
        }
        regexes[key] = compiled
        return compiled
    }
}

/// Hashes and seeded randomness matching SillyTavern's.
public enum STHash {
    /// `getStringHash` (cyrb53) in `public/scripts/utils.js`, over UTF-16 code units.
    public static func stringHash(_ text: String, seed: UInt32 = 0) -> Int64 {
        var h1: UInt32 = 0xDEAD_BEEF ^ seed
        var h2: UInt32 = 0x41C6_CE57 ^ seed
        for unit in text.utf16 {
            h1 = (h1 ^ UInt32(unit)) &* 2_654_435_761
            h2 = (h2 ^ UInt32(unit)) &* 1_597_334_677
        }
        h1 = ((h1 ^ (h1 >> 16)) &* 2_246_822_507) ^ ((h2 ^ (h2 >> 13)) &* 3_266_489_909)
        h2 = ((h2 ^ (h2 >> 16)) &* 2_246_822_507) ^ ((h1 ^ (h1 >> 13)) &* 3_266_489_909)
        return Int64(h2 & 0x1F_FFFF) << 32 | Int64(h1)
    }
}

/// The `seedrandom` package (ARC4), so seeded picks match the web version.
public struct SeedRandom {
    private var state = [Int](0..<256)
    private var i = 0
    private var j = 0

    public init(seed: String) {
        // mixkey(seed, key)
        var key: [Int] = []
        var smear = 0
        for (offset, unit) in seed.utf16.enumerated() {
            let slot = 255 & offset
            let current = slot < key.count ? key[slot] : 0
            smear ^= current * 19
            let value = 255 & (smear + Int(unit))
            if slot < key.count {
                key[slot] = value
            } else {
                key.append(value)
            }
        }
        if key.isEmpty {
            key = [0]
        }
        // ARC4 key schedule.
        var swapIndex = 0
        for index in 0..<256 {
            let t = state[index]
            swapIndex = 255 & (swapIndex + key[index % key.count] + t)
            state[index] = state[swapIndex]
            state[swapIndex] = t
        }
        _ = next(count: 256) // discard, as seedrandom does
    }

    private mutating func next(count: Int) -> Double {
        var result = 0.0
        for _ in 0..<count {
            i = 255 & (i + 1)
            let t = state[i]
            j = 255 & (j + t)
            state[i] = state[j]
            state[j] = t
            result = result * 256 + Double(state[255 & (state[i] + state[j])])
        }
        return result
    }

    /// A number in [0, 1), like calling the seeded generator.
    public mutating func nextDouble() -> Double {
        var n = next(count: 6)
        var d = 281_474_976_710_656.0 // 2^48
        var x = 0.0
        while n < 4_503_599_627_370_496 { // 2^52
            n = (n + x) * 256
            d *= 256
            x = next(count: 1)
        }
        while n >= 9_007_199_254_740_992 { // 2^53
            n /= 2
            d /= 2
            x = Double(UInt32(x) >> 1)
        }
        return (n + x) / d
    }
}

/// The `droll` dice package.
public enum Dice {
    public struct Formula: Equatable, Sendable {
        public var count: Int
        public var sides: Int
        public var modifier: Int
    }

    /// `^([1-9]\d*)?d([1-9]\d*)([+-]\d+)?$`, case-insensitive.
    public static func parse(_ formula: String) -> Formula? {
        guard let groups = RegexHelper.firstMatch(#"^([1-9]\d*)?d([1-9]\d*)([+-]\d+)?$"#, in: formula, caseInsensitive: true),
              let sides = groups[2].flatMap({ Int($0) }) else {
            return nil
        }
        let count = groups[1].flatMap { Int($0) } ?? 1
        let modifier = groups[3].flatMap { Int($0) } ?? 0
        return Formula(count: count, sides: sides, modifier: modifier)
    }

    public static func roll(_ formula: Formula, random: () -> Double) -> Int {
        var total = 0
        for _ in 0..<formula.count {
            total += 1 + Int((random() * Double(formula.sides)).rounded(.down))
        }
        return total + formula.modifier
    }
}
