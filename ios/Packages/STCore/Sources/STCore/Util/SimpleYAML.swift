import Foundation

/// The YAML SillyTavern accepts in the custom endpoint fields ("Include body
/// parameters", "Include request headers", "Exclude body parameters").
///
/// Covers what people type there: JSON documents, block mappings and sequences
/// (nested by indentation), `#` comments and plain, quoted, numeric, boolean and
/// null scalars. Anchors, tags and multi-line scalars are not supported; text
/// that uses them parses as `nil`, which SillyTavern also treats as "ignore".
public enum SimpleYAML {
    public static func parse(_ text: String) -> JSONValue? {
        let trimmed = jsTrim(text)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            return try? JSON.parse(trimmed)
        }
        var lines: [(indent: Int, text: String)] = []
        for raw in text.components(separatedBy: "\n") {
            let line = stripComment(raw.replacingOccurrences(of: "\r", with: ""))
            let content = line.drop { $0 == " " }
            guard !content.isEmpty, content != "---" else { continue }
            lines.append((line.count - content.count, String(content)))
        }
        guard !lines.isEmpty else { return nil }
        var index = 0
        guard let value = parseBlock(&lines, &index, indent: lines[0].indent), index == lines.count else {
            return lines.count == 1 ? scalar(lines[0].text) : nil
        }
        return value
    }

    private static func parseBlock(_ lines: inout [(indent: Int, text: String)], _ index: inout Int, indent: Int) -> JSONValue? {
        guard index < lines.count else { return nil }
        if lines[index].text.hasPrefix("- ") || lines[index].text == "-" {
            var items: [JSONValue] = []
            while index < lines.count, lines[index].indent == indent,
                  lines[index].text.hasPrefix("- ") || lines[index].text == "-" {
                let rest = jsTrim(String(lines[index].text.dropFirst()))
                if rest.isEmpty {
                    index += 1
                    guard index < lines.count, lines[index].indent > indent,
                          let nested = parseBlock(&lines, &index, indent: lines[index].indent) else { return nil }
                    items.append(nested)
                } else if splitKey(rest) != nil {
                    // "- key: value" starts a mapping indented past the dash.
                    lines[index] = (indent + 2, rest)
                    guard let nested = parseBlock(&lines, &index, indent: indent + 2) else { return nil }
                    items.append(nested)
                } else {
                    items.append(scalar(rest))
                    index += 1
                }
            }
            return .array(items)
        }

        var object = JSONObject()
        while index < lines.count, lines[index].indent == indent {
            guard let pair = splitKey(lines[index].text) else { return nil }
            let (key, rest) = pair
            index += 1
            if rest.isEmpty {
                if index < lines.count, lines[index].indent > indent {
                    guard let nested = parseBlock(&lines, &index, indent: lines[index].indent) else { return nil }
                    object[key] = nested
                } else if index < lines.count, lines[index].indent == indent, lines[index].text.hasPrefix("- ") {
                    guard let nested = parseBlock(&lines, &index, indent: indent) else { return nil }
                    object[key] = nested
                } else {
                    object[key] = .null
                }
            } else {
                object[key] = scalar(rest)
            }
        }
        if index < lines.count, lines[index].indent > indent {
            return nil
        }
        return .object(object)
    }

    /// `key: value` (the value may be empty). Keys may be quoted.
    private static func splitKey(_ text: String) -> (String, String)? {
        if let quote = text.first, quote == "\"" || quote == "'" {
            guard let close = text.dropFirst().firstIndex(of: quote) else { return nil }
            let key = String(text[text.index(after: text.startIndex)..<close])
            let after = text[text.index(after: close)...]
            guard after.hasPrefix(":") else { return nil }
            return (key, jsTrim(String(after.dropFirst())))
        }
        guard let colon = text.range(of: ": ") ?? (text.hasSuffix(":") ? text.range(of: ":", options: .backwards) : nil) else {
            return nil
        }
        let key = jsTrim(String(text[..<colon.lowerBound]))
        guard !key.isEmpty, !key.contains(" #") else { return nil }
        return (key, jsTrim(String(text[colon.upperBound...])))
    }

    static func scalar(_ text: String) -> JSONValue {
        let value = jsTrim(text)
        if value.hasPrefix("{") || value.hasPrefix("["), let parsed = try? JSON.parse(value) {
            return parsed
        }
        if value.count >= 2, let first = value.first, first == "\"" || first == "'", value.last == first {
            let inner = String(value.dropFirst().dropLast())
            if first == "\"", let parsed = try? JSON.parse(value), case .string = parsed {
                return parsed
            }
            return .string(first == "'" ? inner.replacingOccurrences(of: "''", with: "'") : inner)
        }
        switch value {
        case "", "~", "null", "Null", "NULL": return .null
        case "true", "True", "TRUE": return .bool(true)
        case "false", "False", "FALSE": return .bool(false)
        default: break
        }
        if value.range(of: #"^[-+]?(\d+\.?\d*|\.\d+)([eE][-+]?\d+)?$"#, options: .regularExpression) != nil,
           let number = Double(value) {
            return .number(number)
        }
        if value.range(of: #"^0x[0-9a-fA-F]+$"#, options: .regularExpression) != nil,
           let number = Int(value.dropFirst(2), radix: 16) {
            return .number(Double(number))
        }
        return .string(value)
    }

    /// Removes a `#` comment that starts a line or follows whitespace, outside quotes.
    private static func stripComment(_ line: String) -> String {
        var quote: Character?
        var previous: Character = " "
        var output = ""
        for character in line {
            if let open = quote {
                if character == open { quote = nil }
            } else if character == "\"" || character == "'" {
                quote = character
            } else if character == "#", previous == " " || previous == "\t" {
                break
            }
            output.append(character)
            previous = character
        }
        return output.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
    }
}
