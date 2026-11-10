import Foundation

/// The parts of moment.js that SillyTavern's time macros use, with the English
/// locale: `format()` tokens and `duration.humanize()`.
public enum MomentFormat {
    private static let months = [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December",
    ]
    private static let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    /// `moment(date).format(pattern)`.
    public static func format(_ date: Date, _ pattern: String, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .nanosecond, .weekday], from: date)
        let year = parts.year ?? 1970
        let month = parts.month ?? 1
        let day = parts.day ?? 1
        let hour = parts.hour ?? 0
        let minute = parts.minute ?? 0
        let second = parts.second ?? 0
        let millisecond = (parts.nanosecond ?? 0) / 1_000_000
        let weekday = (parts.weekday ?? 1) - 1
        let hour12 = hour % 12 == 0 ? 12 : hour % 12
        let offsetMinutes = timeZone.secondsFromGMT(for: date) / 60

        func pad(_ value: Int, _ width: Int) -> String {
            let text = String(abs(value))
            let padded = text.count >= width ? text : String(repeating: "0", count: width - text.count) + text
            return value < 0 ? "-" + padded : padded
        }
        func ordinal(_ value: Int) -> String {
            let tens = value % 100
            if (11...13).contains(tens) { return "\(value)th" }
            switch value % 10 {
            case 1: return "\(value)st"
            case 2: return "\(value)nd"
            case 3: return "\(value)rd"
            default: return "\(value)th"
            }
        }
        func offset(_ separator: String) -> String {
            let sign = offsetMinutes < 0 ? "-" : "+"
            return sign + pad(abs(offsetMinutes) / 60, 2) + separator + pad(abs(offsetMinutes) % 60, 2)
        }

        // Long date formats of the English locale.
        let localized: [String: String] = [
            "LTS": "h:mm:ss A", "LT": "h:mm A", "LLLL": "dddd, MMMM D, YYYY h:mm A", "LLL": "MMMM D, YYYY h:mm A",
            "LL": "MMMM D, YYYY", "L": "MM/DD/YYYY", "llll": "ddd, MMM D, YYYY h:mm A", "lll": "MMM D, YYYY h:mm A",
            "ll": "MMM D, YYYY", "l": "M/D/YYYY",
        ]
        let tokens: [(String, () -> String)] = [
            ("YYYY", { pad(year, 4) }), ("YY", { pad(year % 100, 2) }),
            ("MMMM", { months[month - 1] }), ("MMM", { String(months[month - 1].prefix(3)) }),
            ("MM", { pad(month, 2) }), ("Mo", { ordinal(month) }), ("M", { String(month) }),
            ("DDDD", { pad(calendar.ordinality(of: .day, in: .year, for: date) ?? 1, 3) }),
            ("DD", { pad(day, 2) }), ("Do", { ordinal(day) }), ("D", { String(day) }),
            ("dddd", { weekdays[weekday] }), ("ddd", { String(weekdays[weekday].prefix(3)) }),
            ("dd", { String(weekdays[weekday].prefix(2)) }), ("d", { String(weekday) }),
            ("HH", { pad(hour, 2) }), ("H", { String(hour) }),
            ("hh", { pad(hour12, 2) }), ("h", { String(hour12) }),
            ("mm", { pad(minute, 2) }), ("m", { String(minute) }),
            ("ss", { pad(second, 2) }), ("s", { String(second) }),
            ("SSS", { pad(millisecond, 3) }), ("SS", { pad(millisecond / 10, 2) }), ("S", { String(millisecond / 100) }),
            ("A", { hour < 12 ? "AM" : "PM" }), ("a", { hour < 12 ? "am" : "pm" }),
            ("ZZ", { offset("") }), ("Z", { offset(":") }),
            ("X", { String(Int(date.timeIntervalSince1970)) }), ("x", { String(STFormat.milliseconds(of: date)) }),
        ]

        var expanded = pattern
        for _ in 0..<2 {
            for key in ["LLLL", "llll", "LTS", "LLL", "lll", "LT", "LL", "ll", "L", "l"] {
                expanded = replacingOutsideBrackets(expanded, key, localized[key]!)
            }
        }

        var result = ""
        var index = expanded.startIndex
        outer: while index < expanded.endIndex {
            if expanded[index] == "[" {
                if let close = expanded[index...].firstIndex(of: "]") {
                    result += expanded[expanded.index(after: index)..<close]
                    index = expanded.index(after: close)
                    continue
                }
            }
            for (token, value) in tokens where expanded[index...].hasPrefix(token) {
                result += value()
                index = expanded.index(index, offsetBy: token.count)
                continue outer
            }
            result.append(expanded[index])
            index = expanded.index(after: index)
        }
        return result
    }

    private static func replacingOutsideBrackets(_ text: String, _ token: String, _ replacement: String) -> String {
        var result = ""
        var index = text.startIndex
        var inBrackets = false
        while index < text.endIndex {
            let character = text[index]
            if character == "[" { inBrackets = true }
            if character == "]" { inBrackets = false }
            if !inBrackets, text[index...].hasPrefix(token) {
                result += replacement
                index = text.index(index, offsetBy: token.count)
                continue
            }
            result.append(character)
            index = text.index(after: index)
        }
        return result
    }

    /// `moment.duration(ms).humanize(withSuffix)` with moment's default thresholds.
    public static func humanize(milliseconds: Double, withSuffix: Bool = false) -> String {
        let seconds = (abs(milliseconds) / 1000).rounded()
        let minutes = (seconds / 60).rounded()
        let hours = (minutes / 60).rounded()
        let days = (hours / 24).rounded()
        let months = (abs(milliseconds) / 2_629_746_000).rounded()
        let years = (abs(milliseconds) / 31_556_952_000).rounded()

        let text: String
        if seconds < 45 {
            text = "a few seconds"
        } else if minutes <= 1 {
            text = "a minute"
        } else if minutes < 45 {
            text = "\(Int(minutes)) minutes"
        } else if hours <= 1 {
            text = "an hour"
        } else if hours < 22 {
            text = "\(Int(hours)) hours"
        } else if days <= 1 {
            text = "a day"
        } else if days < 26 {
            text = "\(Int(days)) days"
        } else if months <= 1 {
            text = "a month"
        } else if months < 11 {
            text = "\(Int(months)) months"
        } else if years <= 1 {
            text = "a year"
        } else {
            text = "\(Int(years)) years"
        }
        guard withSuffix else {
            return text
        }
        return milliseconds > 0 ? "in \(text)" : "\(text) ago"
    }
}
