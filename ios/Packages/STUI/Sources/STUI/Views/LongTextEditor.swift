import SwiftUI

/// A full-screen editor for a long card, prompt or message field. An empty
/// field says so and opens the keyboard: a bare `TextEditor` shows a blank
/// page that looks as if it failed to load.
struct LongTextEditor: View {
    let title: String
    @Binding var text: String
    /// Templates and scripts: monospaced, no autocorrection.
    var isCode = false

    @FocusState private var isFocused: Bool

    var body: some View {
        TextEditor(text: $text)
            .font(isCode ? .body.monospaced() : .body)
            .textInputAutocapitalization(isCode ? .never : .sentences)
            .autocorrectionDisabled(isCode)
            .focused($isFocused)
            .editorPlaceholder(isShown: text.isEmpty)
            .scrollContentBackground(.hidden)
            .padding(.horizontal)
            .obsidianCanvas()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .accessibilityLabel(Text(title))
            .onAppear {
                if text.isEmpty { isFocused = true }
            }
    }
}

/// The first line of a long field, for the row that opens it: filled fields
/// show their start, empty ones nothing.
struct FieldPreview: View {
    let text: String

    var body: some View {
        let preview = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true)
            .first.map(String.init) ?? ""
        if !preview.isEmpty {
            Text(verbatim: preview)
                .lineLimit(1)
                .foregroundStyle(.secondary)
        }
    }
}

extension View {
    /// "Vacío" where a `TextEditor`'s text starts, while it has none.
    func editorPlaceholder(isShown: Bool) -> some View {
        overlay(alignment: .topLeading) {
            if isShown {
                Text("Vacío")
                    .foregroundStyle(.tertiary)
                    // TextEditor's own text inset.
                    .padding(.top, 8)
                    .padding(.leading, 5)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}
