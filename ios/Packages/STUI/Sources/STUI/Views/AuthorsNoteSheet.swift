import STCore
import SwiftUI

/// The chat's Author's Note: text, where it goes and how often.
struct AuthorsNoteSheet: View {
    let model: ChatModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Vacío", text: text(AuthorsNote.Key.prompt), axis: .vertical)
                        .lineLimit(4...14)
                        .accessibilityLabel(Text("Nota del autor"))
                }
                Section {
                    HStack {
                        Picker(selection: number(AuthorsNote.Key.position, default: 1)) {
                            Image(systemName: "arrow.up.to.line").tag(2)
                            Image(systemName: "arrow.down.to.line").tag(0)
                            Image(systemName: "text.bubble").tag(1)
                        } label: {
                            EmptyView()
                        }
                        .pickerStyle(.segmented)
                        .accessibilityLabel(Text("Posición"))
                        HelpMark(.notePosition)
                    }

                    if number(AuthorsNote.Key.position, default: 1).wrappedValue == 1 {
                        Stepper(value: number(AuthorsNote.Key.depth, default: 4), in: 0...10_000) {
                            Value(symbol: "arrow.down.to.line.compact", value: number(AuthorsNote.Key.depth, default: 4).wrappedValue, help: .noteDepth)
                        }
                        HStack {
                            Picker(selection: number(AuthorsNote.Key.role, default: 0)) {
                                Image(systemName: "gearshape").tag(0)
                                Image(systemName: "person").tag(1)
                                Image(systemName: "sparkles").tag(2)
                            } label: {
                                EmptyView()
                            }
                            .pickerStyle(.segmented)
                            .accessibilityLabel(Text("Rol"))
                            HelpMark(.noteRole)
                        }
                    }

                    Stepper(value: number(AuthorsNote.Key.interval, default: 1), in: 0...100) {
                        Value(symbol: "repeat", value: number(AuthorsNote.Key.interval, default: 1).wrappedValue, help: .noteInterval)
                    }
                }
            }
            .obsidianFormStyle()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HelpMark(.authorsNote)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: { Image(systemName: "checkmark") }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func text(_ key: String) -> Binding<String> {
        Binding(
            get: { model.metadataValue(key)?.stringValue ?? "" },
            set: { model.setMetadata(key, .string($0)) }
        )
    }

    private func number(_ key: String, default fallback: Int) -> Binding<Int> {
        Binding(
            get: {
                guard let value = model.metadataValue(key), !value.isNull else { return fallback }
                let number = value.jsNumber
                return number.isFinite ? (number.clampedInt ?? fallback) : fallback
            },
            set: { model.setMetadata(key, .number(Double($0))) }
        )
    }

    private struct Value: View {
        let symbol: String
        let value: Int
        let help: GlossaryKey

        var body: some View {
            HStack {
                Image(systemName: symbol)
                HelpMark(help)
                Spacer()
                Text("\(value)").monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }
}
