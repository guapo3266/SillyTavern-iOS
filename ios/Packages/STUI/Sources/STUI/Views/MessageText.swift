import SwiftUI

/// Message text as styled text: inline Markdown, muted *narration* and
/// highlighted "dialogue", like SillyTavern's default theme.
enum MessageStyle {
    private final class Entry {
        let value: AttributedString
        init(_ value: AttributedString) { self.value = value }
    }

    nonisolated(unsafe) private static let cache: NSCache<NSString, Entry> = {
        let cache = NSCache<NSString, Entry>()
        cache.countLimit = 600
        return cache
    }()

    static let quoteColor = Color(red: 0.88, green: 0.54, blue: 0.14)

    static func attributed(_ text: String) -> AttributedString {
        let key = text as NSString
        if let entry = cache.object(forKey: key) {
            return entry.value
        }
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false,
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        var result = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)

        for run in result.runs {
            if let intent = run.inlinePresentationIntent, intent.contains(.emphasized), !intent.contains(.stronglyEmphasized) {
                result[run.range].foregroundColor = .secondary
            }
            if let intent = run.inlinePresentationIntent, intent.contains(.code) {
                result[run.range].font = .body.monospaced()
            }
        }

        var start: AttributedString.Index?
        var index = result.startIndex
        while index < result.endIndex {
            let character = result.characters[index]
            let next = result.characters.index(after: index)
            if character == "\"" || character == "“" || character == "”" {
                if let open = start {
                    result[open..<next].foregroundColor = quoteColor
                    start = nil
                } else if character != "”" {
                    start = index
                }
            }
            index = next
        }

        cache.setObject(Entry(result), forKey: key)
        return result
    }
}
