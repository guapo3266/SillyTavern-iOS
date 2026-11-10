import Foundation

/// Small formatting helpers that SillyTavern's file names and listings depend on.
public enum STFormat {
    // MARK: File names

    /// The npm package `sanitize-filename`, as SillyTavern calls it (empty replacement).
    public static func sanitizeFileName(_ input: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in input.unicodeScalars {
            switch scalar.value {
            case 0x2F, 0x3F, 0x3C, 0x3E, 0x5C, 0x3A, 0x2A, 0x7C, 0x22: // / ? < > \ : * | "
                continue
            case 0x00...0x1F, 0x80...0x9F:
                continue
            default:
                scalars.append(scalar)
            }
        }
        var sanitized = String(scalars)

        if !sanitized.isEmpty, sanitized.allSatisfy({ $0 == "." }) {
            sanitized = ""
        }
        if isWindowsReservedName(sanitized) {
            sanitized = ""
        }
        while let last = sanitized.unicodeScalars.last, last == "." || last == " " {
            sanitized.unicodeScalars.removeLast()
        }
        return truncateUTF8(sanitized, maxBytes: 255)
    }

    /// `/^(con|prn|aux|nul|com[0-9]|lpt[0-9])(\..*)?$/i`
    private static func isWindowsReservedName(_ name: String) -> Bool {
        let lower = name.lowercased()
        let base: Substring
        if let dot = lower.firstIndex(of: ".") {
            base = lower[..<dot]
            // `.*` does not cross line breaks; control characters were already removed.
        } else {
            base = lower[...]
        }
        switch base {
        case "con", "prn", "aux", "nul":
            return true
        default:
            guard base.count == 4, base.hasPrefix("com") || base.hasPrefix("lpt"),
                  let last = base.last, last.isASCII, last.isNumber else {
                return false
            }
            return true
        }
    }

    /// Cuts a string to at most `maxBytes` UTF-8 bytes without splitting a code point.
    static func truncateUTF8(_ text: String, maxBytes: Int) -> String {
        guard text.utf8.count > maxBytes else {
            return text
        }
        var total = 0
        var result = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            let length = String(scalar).utf8.count
            if total + length > maxBytes {
                break
            }
            total += length
            result.append(scalar)
        }
        return String(result)
    }

    /// `getBackupKey` in `src/endpoints/chats.js`: a stable, ASCII-only key for a chat's
    /// backups. Names with characters outside printable ASCII get a short hash so they
    /// do not all collapse into the same key.
    public static func backupKey(for name: String) -> String {
        let sanitized = sanitizeFileName(name)
        // JavaScript replaces per UTF-16 code unit, so a character outside the BMP
        // becomes two underscores.
        var key = ""
        for unit in sanitized.utf16 {
            switch unit {
            case 0x30...0x39, 0x61...0x7A:
                key.unicodeScalars.append(Unicode.Scalar(UInt8(unit)))
            case 0x41...0x5A:
                key.unicodeScalars.append(Unicode.Scalar(UInt8(unit + 0x20)))
            default:
                key += "_"
            }
        }
        let hasNonPrintableASCII = name.unicodeScalars.contains { $0.value < 0x20 || $0.value > 0x7E }
        if hasNonPrintableASCII {
            key += "_" + String(SHA256.hexDigest(name).prefix(8))
        }
        return key
    }

    // MARK: Sizes

    /// The npm package `bytes`, `bytes.format(value)` with its defaults.
    public static func formatBytes(_ value: Double) -> String {
        guard value.isFinite else {
            return ""
        }
        let units: [(name: String, size: Double)] = [
            ("PB", pow(1024, 5)), ("TB", pow(1024, 4)), ("GB", 1_073_741_824), ("MB", 1_048_576), ("KB", 1024),
        ]
        let magnitude = abs(value)
        var unit = (name: "B", size: 1.0)
        for candidate in units where magnitude >= candidate.size {
            unit = candidate
            break
        }

        var text = JSNumberFormat.toFixed(value / unit.size, fractionDigits: 2)
        // /(?:\.0*|(\.[^0]+)0+)$/ → '$1'
        if let dot = text.firstIndex(of: ".") {
            let fraction = text[text.index(after: dot)...]
            if fraction.allSatisfy({ $0 == "0" }) {
                text = String(text[..<dot])
            } else if let first = fraction.first, first != "0", fraction.last == "0" {
                let significant = fraction.prefix { $0 != "0" }
                if fraction.dropFirst(significant.count).allSatisfy({ $0 == "0" }) {
                    text = String(text[..<dot]) + "." + significant
                }
            }
        }
        return text + unit.name
    }

    public static func formatBytes(_ value: Int) -> String {
        formatBytes(Double(value))
    }

    // MARK: Dates

    /// `humanizedDateTime`: `YYYY-MM-DD@HHhMMmSSsMSms` in local time. SillyTavern
    /// uses it to name new chats.
    public static func humanizedDateTime(millisecondsSince1970 milliseconds: Int64, timeZone: TimeZone = .current) -> String {
        let parts = dateParts(milliseconds, timeZone: timeZone)
        return "\(pad(parts.year, 4))-\(pad(parts.month))-\(pad(parts.day))@\(pad(parts.hour))h\(pad(parts.minute))m"
            + "\(pad(parts.second))s\(pad(parts.millisecond, 3))ms"
    }

    public static func humanizedDateTime(_ date: Date = Date(), timeZone: TimeZone = .current) -> String {
        humanizedDateTime(millisecondsSince1970: milliseconds(of: date), timeZone: timeZone)
    }

    /// `generateTimestamp`: `YYYYMMDD-HHMMSS` in local time, used in backup file names.
    public static func timestamp(_ date: Date = Date(), timeZone: TimeZone = .current) -> String {
        let parts = dateParts(milliseconds(of: date), timeZone: timeZone)
        return "\(pad(parts.year, 4))\(pad(parts.month))\(pad(parts.day))-\(pad(parts.hour))\(pad(parts.minute))\(pad(parts.second))"
    }

    /// `Date.prototype.toISOString()`: `2026-11-09T10:00:00.000Z`. Message dates use it.
    public static func isoString(_ date: Date) -> String {
        isoString(millisecondsSince1970: milliseconds(of: date))
    }

    public static func isoString(millisecondsSince1970 milliseconds: Int64) -> String {
        let parts = dateParts(milliseconds, timeZone: TimeZone(identifier: "UTC")!)
        return "\(pad(parts.year, 4))-\(pad(parts.month))-\(pad(parts.day))T\(pad(parts.hour)):\(pad(parts.minute)):"
            + "\(pad(parts.second)).\(pad(parts.millisecond, 3))Z"
    }

    /// Milliseconds since 1970, rounded like JavaScript's `Date.now()` would report.
    public static func milliseconds(of date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded(.down))
    }

    /// Parses the date forms found in chat files: ISO strings, JavaScript epoch
    /// milliseconds, and SillyTavern's old "Month Day, Year Hour:Minute" strings.
    public static func date(from value: JSONValue?) -> Date? {
        switch value {
        case .number(let milliseconds):
            return Date(timeIntervalSince1970: milliseconds / 1000)
        case .string(let text):
            if let date = isoDate(text) {
                return date
            }
            if let milliseconds = Double(text), milliseconds > 0 {
                return Date(timeIntervalSince1970: milliseconds / 1000)
            }
            return nil
        default:
            return nil
        }
    }

    private static func isoDate(_ text: String) -> Date? {
        // YYYY-MM-DDTHH:MM:SS(.sss)Z
        let utf8 = Array(text.utf8)
        guard utf8.count >= 20, utf8[4] == 0x2D, utf8[7] == 0x2D, utf8[10] == 0x54, utf8[13] == 0x3A, utf8[16] == 0x3A else {
            return nil
        }
        func number(_ range: Range<Int>) -> Int? {
            var value = 0
            for index in range {
                guard utf8[index] >= 0x30, utf8[index] <= 0x39 else {
                    return nil
                }
                value = value * 10 + Int(utf8[index] - 0x30)
            }
            return value
        }
        guard let year = number(0..<4), let month = number(5..<7), let day = number(8..<10),
              let hour = number(11..<13), let minute = number(14..<16), let second = number(17..<19) else {
            return nil
        }
        var millisecond = 0
        var index = 19
        if utf8[index] == 0x2E {
            index += 1
            var digits = 0
            while index < utf8.count, utf8[index] >= 0x30, utf8[index] <= 0x39 {
                if digits < 3 {
                    millisecond = millisecond * 10 + Int(utf8[index] - 0x30)
                    digits += 1
                }
                index += 1
            }
            while digits < 3 {
                millisecond *= 10
                digits += 1
            }
        }
        guard index == utf8.count - 1, utf8[index] == 0x5A else {
            return nil
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        guard let base = calendar.date(from: components) else {
            return nil
        }
        return base.addingTimeInterval(Double(millisecond) / 1000)
    }

    private struct DateParts {
        var year, month, day, hour, minute, second, millisecond: Int
    }

    private static func dateParts(_ milliseconds: Int64, timeZone: TimeZone) -> DateParts {
        let (seconds, remainder) = milliseconds.quotientAndRemainder(dividingBy: 1000)
        let wholeSeconds = remainder < 0 ? seconds - 1 : seconds
        let millisecond = remainder < 0 ? remainder + 1000 : remainder
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let date = Date(timeIntervalSince1970: TimeInterval(wholeSeconds))
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return DateParts(
            year: components.year ?? 1970,
            month: components.month ?? 1,
            day: components.day ?? 1,
            hour: components.hour ?? 0,
            minute: components.minute ?? 0,
            second: components.second ?? 0,
            millisecond: Int(millisecond)
        )
    }

    private static func pad(_ value: Int, _ width: Int = 2) -> String {
        let text = String(value)
        return text.count >= width ? text : String(repeating: "0", count: width - text.count) + text
    }
}
