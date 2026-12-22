import STCore
import SwiftUI
import UIKit

public extension Color {
    init(_ themeColor: ThemeColor) {
        self.init(
            .sRGB,
            red: themeColor.red,
            green: themeColor.green,
            blue: themeColor.blue,
            opacity: themeColor.alpha
        )
    }
}

public extension ThemeColor {
    init(_ color: Color) {
        let uiColor = UIColor(color)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 1
        if let srgb = CGColorSpace(name: CGColorSpace.sRGB),
           let converted = uiColor.cgColor.converted(to: srgb, intent: .defaultIntent, options: nil),
           let components = converted.components {
            if components.count >= 4 {
                r = components[0]
                g = components[1]
                b = components[2]
                a = components[3]
            } else if components.count >= 2 {
                r = components[0]
                g = components[0]
                b = components[0]
                a = components[1]
            }
        } else {
            _ = uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        }
        self.init(red: Double(r), green: Double(g), blue: Double(b), alpha: Double(a))
    }
}

/// Message text as styled text: inline Markdown, muted *narration* and
/// highlighted "dialogue", like SillyTavern's default theme.
public enum MessageStyle {
    private final class Entry {
        let value: AttributedString
        init(_ value: AttributedString) { self.value = value }
    }

    private final class BlocksEntry {
        let blocks: [MarkdownBlock]
        init(_ blocks: [MarkdownBlock]) { self.blocks = blocks }
    }

    nonisolated(unsafe) private static let cache: NSCache<NSString, Entry> = {
        let cache = NSCache<NSString, Entry>()
        cache.countLimit = 600
        return cache
    }()

    nonisolated(unsafe) private static let blockCache: NSCache<NSString, BlocksEntry> = {
        let cache = NSCache<NSString, BlocksEntry>()
        cache.countLimit = 400
        return cache
    }()

    public static let quoteColor = Color(red: 0.88, green: 0.54, blue: 0.14)

    public static func attributed(
        _ text: String,
        quoteColor: Color = Self.quoteColor,
        italicColor: Color = .secondary,
        codeSize: CGFloat? = nil,
        narrationSize: CGFloat? = nil,
        cache shouldCache: Bool = true
    ) -> AttributedString {
        let sizeTag = codeSize.map { Int($0.rounded()) } ?? 0
        let narrationTag = narrationSize.map { Int($0.rounded()) } ?? 0
        let key = "\(quoteColor.description)|\(italicColor.description)|\(sizeTag)|\(narrationTag)|\(text)" as NSString
        if let entry = cache.object(forKey: key) {
            return entry.value
        }
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false,
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        var result = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
        let inlineCodeFont: Font = codeSize.map { .system(size: $0, design: .monospaced) } ?? .body.monospaced()

        for run in result.runs {
            if let intent = run.inlinePresentationIntent, intent.contains(.emphasized), !intent.contains(.stronglyEmphasized) {
                result[run.range].foregroundColor = italicColor
                // Actions read like a novel's narration, in its own typeface.
                if let narrationSize {
                    result[run.range].font = .system(size: narrationSize, design: .serif).italic()
                }
            }
            if let intent = run.inlinePresentationIntent, intent.contains(.code) {
                result[run.range].font = inlineCodeFont
            }
        }

        var start: AttributedString.Index?
        var index = result.startIndex
        while index < result.endIndex {
            let character = result.characters[index]
            let next = result.characters.index(after: index)
            let isInlineCode = result[index..<next].inlinePresentationIntent?.contains(.code) == true
            if !isInlineCode, character == "\"" || character == "“" || character == "”" {
                if let open = start {
                    result[open..<next].foregroundColor = quoteColor
                    start = nil
                } else if character != "”" {
                    start = index
                }
            }
            index = next
        }

        if shouldCache {
            cache.setObject(Entry(result), forKey: key)
        }
        return result
    }

    static func blocks(for text: String, cache shouldCache: Bool = true) -> [MarkdownBlock] {
        let key = text as NSString
        if let entry = blockCache.object(forKey: key) {
            return entry.blocks
        }
        let parsed = MarkdownBlockParser.parse(text)
        if shouldCache {
            blockCache.setObject(BlocksEntry(parsed), forKey: key)
        }
        return parsed
    }
}

/// Renders a chat message with full Markdown block support (fenced code blocks,
/// blockquotes, headings, lists, horizontal dividers) and SillyTavern theme colors.
public struct RichMessageView: View {
    public let text: String
    public var quoteColor: Color
    public var italicColor: Color
    public var mainColor: Color?
    public var fontScale: Double
    public var fontDesign: Font.Design

    private let themeMainColor: ThemeColor?
    private let usesDefaultMain: Bool
    private let usesDefaultItalics: Bool
    private let usesDefaultQuote: Bool
    private let hasBackground: Bool
    /// Over a colored bubble, where only white reads well.
    private let isOnColor: Bool
    /// A reply still streaming changes on every frame: its text is rendered
    /// without filling the caches, which would push out finished messages.
    private let isStreaming: Bool

    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .body) private var baseBodySize: CGFloat = 17

    public init(
        _ text: String,
        quoteColor: Color = MessageStyle.quoteColor,
        italicColor: Color = .secondary,
        mainColor: Color? = nil,
        fontScale: Double = 1.0,
        fontDesign: Font.Design = .default
    ) {
        self.text = text
        self.quoteColor = quoteColor
        self.italicColor = italicColor
        self.mainColor = mainColor
        self.fontScale = fontScale
        self.fontDesign = fontDesign
        self.themeMainColor = nil
        self.usesDefaultMain = false
        self.usesDefaultItalics = false
        self.usesDefaultQuote = false
        self.hasBackground = false
        self.isOnColor = false
        self.isStreaming = false
    }

    public init(
        _ text: String,
        theme: ThemeSettings,
        hasBackground: Bool = false,
        isOnColor: Bool = false,
        isStreaming: Bool = false,
        fontDesign: Font.Design = .default
    ) {
        self.text = text
        let isDefaultMain = theme.mainTextColor == ThemeSettings.defaultMainTextColor
        let isDefaultItalics = theme.italicsTextColor == ThemeSettings.defaultItalicsTextColor
        let isDefaultQuote = theme.quoteTextColor == ThemeSettings.defaultQuoteTextColor

        self.quoteColor = Color(theme.quoteTextColor)
        self.italicColor = Color(theme.italicsTextColor)
        self.mainColor = nil
        self.fontScale = theme.fontScale
        self.fontDesign = fontDesign
        self.themeMainColor = isDefaultMain ? nil : theme.mainTextColor
        self.usesDefaultMain = isDefaultMain
        self.usesDefaultItalics = isDefaultItalics
        self.usesDefaultQuote = isDefaultQuote
        self.hasBackground = hasBackground
        self.isOnColor = isOnColor
        self.isStreaming = isStreaming
    }

    private var clampedScale: CGFloat {
        let value = fontScale.isFinite && fontScale > 0 ? fontScale : 1.0
        return CGFloat(min(max(value, 0.6), 2.0))
    }

    private var resolvedMainColor: Color? {
        if isOnColor { return .white }
        if let mainColor { return mainColor }
        if usesDefaultMain {
            if hasBackground { return Color.primary }
            return colorScheme == .dark
                ? Color(red: 0.941, green: 0.941, blue: 0.957)
                : Color(red: 0.094, green: 0.094, blue: 0.110)
        }
        guard let themeMainColor else { return nil }
        // SillyTavern's built-in themes assume a dark chat backdrop; keep text legible in Light Mode without a background.
        if colorScheme == .light, !hasBackground, themeMainColor.relativeLuminance > 0.55 {
            return nil
        }
        return Color(themeMainColor)
    }

    private var resolvedItalicColor: Color {
        if isOnColor { return .white.opacity(0.82) }
        guard usesDefaultItalics else { return italicColor }
        if hasBackground {
            return ObsidianTheme.narrationBackdropText(for: colorScheme)
        }
        return colorScheme == .dark
            ? Color(red: 0.604, green: 0.604, blue: 0.659)
            : Color(red: 0.388, green: 0.388, blue: 0.435)
    }

    private var resolvedQuoteColor: Color {
        if isOnColor { return .white }
        guard usesDefaultQuote else { return quoteColor }
        return colorScheme == .dark
            ? Color(red: 0.902, green: 0.780, blue: 0.596)
            : Color(red: 0.541, green: 0.345, blue: 0.110)
    }

    private var inlineCodeSize: CGFloat {
        max(11, baseBodySize * clampedScale * 0.9)
    }

    private var bodyFont: Font {
        if abs(clampedScale - 1.0) < 0.01, fontDesign == .default {
            return .body
        }
        return .system(size: baseBodySize * clampedScale, design: fontDesign)
    }

    private var codeFont: Font {
        .system(size: max(11, baseBodySize * clampedScale * 0.86), design: .monospaced)
    }

    private func headingFont(level: Int) -> Font {
        let multiplier: CGFloat = switch level {
        case 1: 1.45
        case 2: 1.28
        case 3: 1.15
        default: 1.05
        }
        return .system(
            size: baseBodySize * clampedScale * multiplier,
            weight: level <= 2 ? .bold : .semibold,
            design: fontDesign
        )
    }

    public var body: some View {
        let blocks = MessageStyle.blocks(for: text, cache: !isStreaming)
        if blocks.isEmpty {
            Text("")
                .font(bodyFont)
        } else {
            let lastIndex = blocks.count - 1
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { offset, block in
                    // While streaming only the last block keeps changing.
                    blockView(block, cache: !isStreaming || offset < lastIndex)
                }
            }
        }
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock, cache: Bool = true) -> some View {
        switch block {
        case .paragraph(let content):
            styledText(content, cache: cache)
                .font(bodyFont)
                .lineSpacing(4)
                .foregroundStyle(resolvedMainColor ?? Color.primary)
                .textSelection(.enabled)

        case .heading(let level, let content):
            styledText(content, cache: cache)
                .font(headingFont(level: level))
                .foregroundStyle(resolvedMainColor ?? Color.primary)
                .textSelection(.enabled)
                .padding(.top, level == 1 ? 4 : 2)

        case .codeBlock(let language, let code):
            CodeBlockView(language: language, code: code, font: codeFont)

        case .blockquote(let inner):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(Color.secondary.opacity(0.45))
                    .frame(width: 3)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(inner.enumerated()), id: \.offset) { _, child in
                        blockquoteChildView(child, cache: cache)
                    }
                }
            }
            .padding(.vertical, 2)

        case .bulletList(let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if let checked = item.isChecked {
                            Image(systemName: checked ? "checkmark.square.fill" : "square")
                                .font(.footnote)
                                .foregroundStyle(checked ? Color.primary : Color.secondary)
                        } else {
                            Text("•")
                                .font(bodyFont)
                                .foregroundStyle(.secondary)
                        }
                        styledText(item.text, cache: cache)
                            .font(bodyFont)
                            .lineSpacing(4)
                            .foregroundStyle(resolvedMainColor ?? Color.primary)
                            .textSelection(.enabled)
                    }
                    .padding(.leading, CGFloat(min(item.indent, 4)) * 14)
                }
            }

        case .orderedList(let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(item.marker)
                            .font(bodyFont)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        styledText(item.text, cache: cache)
                            .font(bodyFont)
                            .lineSpacing(4)
                            .foregroundStyle(resolvedMainColor ?? Color.primary)
                            .textSelection(.enabled)
                    }
                    .padding(.leading, CGFloat(min(item.indent, 4)) * 14)
                }
            }

        case .divider:
            Divider()
                .padding(.vertical, 2)
        }
    }

    @ViewBuilder
    private func blockquoteChildView(_ child: MarkdownBlock, cache: Bool) -> some View {
        switch child {
        case .paragraph(let content):
            styledText(content, cache: cache)
                .font(bodyFont)
                .lineSpacing(4)
                .foregroundStyle(resolvedMainColor?.opacity(0.85) ?? Color.secondary)
                .textSelection(.enabled)
        default:
            // Type-erased: blockView renders blockquotes through this function,
            // and an opaque type cannot be defined in terms of itself.
            AnyView(blockView(child, cache: cache))
        }
    }

    private func styledText(_ content: String, cache: Bool = true) -> Text {
        Text(MessageStyle.attributed(
            content,
            quoteColor: resolvedQuoteColor,
            italicColor: resolvedItalicColor,
            codeSize: inlineCodeSize,
            narrationSize: baseBodySize * clampedScale,
            cache: cache
        ))
    }
}

private struct CodeBlockView: View {
    let language: String?
    let code: String
    let font: Font

    @Environment(\.colorScheme) private var colorScheme
    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        let muted = ObsidianTheme.resolvedMutedText(for: colorScheme)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if let language, !language.isEmpty {
                    Text(language)
                        .font(.caption.monospaced())
                        .foregroundStyle(muted)
                }
                Spacer(minLength: 8)
                Button {
                    UIPasteboard.general.string = code
                    copied = true
                    resetTask?.cancel()
                    resetTask = Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        guard !Task.isCancelled else { return }
                        copied = false
                    }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption)
                        .foregroundStyle(copied ? Color.primary : muted)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Copiar código"))
            }

            ScrollView(.horizontal, showsIndicators: true) {
                Text(code)
                    .font(font)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .background(ObsidianTheme.resolvedSurfaceMuted(for: colorScheme), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onDisappear { resetTask?.cancel() }
    }
}

// MARK: - Block Markdown Parser

enum MarkdownBlock: Equatable {
    case paragraph(String)
    case heading(level: Int, text: String)
    case codeBlock(language: String?, code: String)
    case blockquote([MarkdownBlock])
    case bulletList([ListItem])
    case orderedList([ListItem])
    case divider

    struct ListItem: Equatable {
        var indent: Int
        var marker: String
        var text: String
        var isChecked: Bool?
    }
}

enum MarkdownBlockParser {
    static func parse(_ rawText: String, depth: Int = 0) -> [MarkdownBlock] {
        let normalized = rawText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var blocks: [MarkdownBlock] = []
        var paragraphLines: [String] = []
        var index = 0

        func flushParagraph() {
            guard !paragraphLines.isEmpty else { return }
            blocks.append(.paragraph(paragraphLines.joined(separator: "\n")))
            paragraphLines.removeAll(keepingCapacity: true)
        }

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                flushParagraph()
                index += 1
                continue
            }

            if let fence = parseFenceOpen(line) {
                flushParagraph()
                var codeLines: [String] = []
                index += 1
                while index < lines.count {
                    if isFenceClose(lines[index], character: fence.character, minCount: fence.count) {
                        index += 1
                        break
                    }
                    codeLines.append(lines[index])
                    index += 1
                }
                blocks.append(.codeBlock(language: fence.language, code: codeLines.joined(separator: "\n")))
                continue
            }

            if isDivider(trimmed) {
                flushParagraph()
                blocks.append(.divider)
                index += 1
                continue
            }

            if let heading = parseHeading(line) {
                flushParagraph()
                blocks.append(.heading(level: heading.level, text: heading.text))
                index += 1
                continue
            }

            if isBlockquoteLine(line) {
                flushParagraph()
                var quoteLines: [String] = []
                while index < lines.count, isBlockquoteLine(lines[index]) {
                    quoteLines.append(stripBlockquotePrefix(lines[index]))
                    index += 1
                }
                let innerText = quoteLines.joined(separator: "\n")
                let innerBlocks = depth < 4 ? parse(innerText, depth: depth + 1) : [.paragraph(innerText)]
                blocks.append(.blockquote(innerBlocks))
                continue
            }

            if let firstBullet = parseBulletItem(line) {
                flushParagraph()
                var items = [firstBullet]
                index += 1
                while index < lines.count, let nextBullet = parseBulletItem(lines[index]) {
                    items.append(nextBullet)
                    index += 1
                }
                blocks.append(.bulletList(items))
                continue
            }

            if let firstOrdered = parseOrderedItem(line) {
                flushParagraph()
                var items = [firstOrdered]
                index += 1
                while index < lines.count, let nextOrdered = parseOrderedItem(lines[index]) {
                    items.append(nextOrdered)
                    index += 1
                }
                blocks.append(.orderedList(items))
                continue
            }

            paragraphLines.append(line)
            index += 1
        }

        flushParagraph()
        return blocks
    }

    private static func leadingSpaceCount(_ line: String) -> (spaces: Int, rest: Substring) {
        var idx = line.startIndex
        var count = 0
        while idx < line.endIndex, line[idx] == " " {
            count += 1
            idx = line.index(after: idx)
        }
        return (count, line[idx...])
    }

    private static func parseFenceOpen(_ line: String) -> (character: Character, count: Int, language: String?)? {
        let (spaces, rest) = leadingSpaceCount(line)
        guard spaces <= 3, let first = rest.first, first == "`" || first == "~" else { return nil }
        let fencePrefix = rest.prefix(while: { $0 == first })
        guard fencePrefix.count >= 3 else { return nil }
        let info = rest.dropFirst(fencePrefix.count).trimmingCharacters(in: .whitespaces)
        if first == "`", info.contains("`") {
            return nil
        }
        let lang = info.split(whereSeparator: \.isWhitespace).first.map(String.init)
        return (first, fencePrefix.count, lang)
    }

    private static func isFenceClose(_ line: String, character: Character, minCount: Int) -> Bool {
        let (spaces, rest) = leadingSpaceCount(line)
        guard spaces <= 3 else { return false }
        let fencePrefix = rest.prefix(while: { $0 == character })
        guard fencePrefix.count >= minCount else { return false }
        return rest.dropFirst(fencePrefix.count).trimmingCharacters(in: .whitespaces).isEmpty
    }

    private static func isDivider(_ trimmed: String) -> Bool {
        let compact = trimmed.filter { $0 != " " && $0 != "\t" }
        guard compact.count >= 3, let first = compact.first, first == "-" || first == "*" || first == "_" else {
            return false
        }
        return compact.allSatisfy { $0 == first }
    }

    private static func parseHeading(_ line: String) -> (level: Int, text: String)? {
        let (spaces, rest) = leadingSpaceCount(line)
        guard spaces <= 3 else { return nil }
        let hashes = rest.prefix(while: { $0 == "#" })
        guard (1...6).contains(hashes.count) else { return nil }
        let afterHashes = rest.dropFirst(hashes.count)
        guard let separator = afterHashes.first, separator == " " || separator == "\t" else { return nil }
        var title = afterHashes.dropFirst().trimmingCharacters(in: .whitespaces)
        // Strip optional closing `###` sequence if preceded by whitespace.
        if title.hasSuffix("#") {
            let trimmedEnd = title.reversed().drop(while: { $0 == "#" })
            if let lastBeforeHashes = trimmedEnd.first, lastBeforeHashes == " " || lastBeforeHashes == "\t" {
                title = String(trimmedEnd.reversed()).trimmingCharacters(in: .whitespaces)
            }
        }
        return (hashes.count, title)
    }

    private static func isBlockquoteLine(_ line: String) -> Bool {
        let (spaces, rest) = leadingSpaceCount(line)
        return spaces <= 3 && rest.first == ">"
    }

    private static func stripBlockquotePrefix(_ line: String) -> String {
        let (_, rest) = leadingSpaceCount(line)
        guard rest.first == ">" else { return line }
        let after = rest.dropFirst()
        if after.first == " " {
            return String(after.dropFirst())
        }
        return String(after)
    }

    private static func parseBulletItem(_ line: String) -> MarkdownBlock.ListItem? {
        let (spaces, rest) = leadingSpaceCount(line)
        guard let marker = rest.first, marker == "-" || marker == "*" || marker == "+" else { return nil }
        let afterMarker = rest.dropFirst()
        guard let space = afterMarker.first, space == " " || space == "\t" else { return nil }
        var body = String(afterMarker.dropFirst()).trimmingCharacters(in: .whitespaces)
        var isChecked: Bool?
        if body.hasPrefix("[ ] ") {
            isChecked = false
            body = String(body.dropFirst(4))
        } else if body.hasPrefix("[x] ") || body.hasPrefix("[X] ") {
            isChecked = true
            body = String(body.dropFirst(4))
        }
        return MarkdownBlock.ListItem(indent: spaces / 2, marker: String(marker), text: body, isChecked: isChecked)
    }

    private static func parseOrderedItem(_ line: String) -> MarkdownBlock.ListItem? {
        let (spaces, rest) = leadingSpaceCount(line)
        let digits = rest.prefix(while: { $0 >= "0" && $0 <= "9" })
        guard !digits.isEmpty, digits.count <= 9 else { return nil }
        let afterDigits = rest.dropFirst(digits.count)
        guard let punct = afterDigits.first, punct == "." || punct == ")" else { return nil }
        let afterPunct = afterDigits.dropFirst()
        guard let space = afterPunct.first, space == " " || space == "\t" else { return nil }
        let body = String(afterPunct.dropFirst()).trimmingCharacters(in: .whitespaces)
        return MarkdownBlock.ListItem(indent: spaces / 2, marker: "\(digits)\(punct)", text: body, isChecked: nil)
    }
}
