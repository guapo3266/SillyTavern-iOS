import Foundation
import STCore
import SwiftUI
import UniformTypeIdentifiers

/// Global World Info scan parameters (`world_info_settings`).
public struct WorldInfoScanSettingsSheet: View {
    @Bindable var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var budgetCapText = ""
    @State private var liveBudget: Double?

    public init(app: AppModel) {
        self._app = Bindable(wrappedValue: app)
    }

    private var current: WorldInfoSettings {
        WorldInfoSettings(settings: app.settings)
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper(value: intBinding(\.depth), in: 0...1000) {
                        LabeledContent { Text(verbatim: "\(current.depth)") } label: { HelpLabel("Profundidad de escaneo", help: .wiScanDepth) }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent { Text(verbatim: "\((liveBudget ?? current.budget).rounded().clampedInt ?? 0)%") } label: { HelpLabel("Presupuesto", help: .wiBudget) }
                        DeferredSlider(value: budgetBinding, range: 1...100, step: 1) { liveBudget = $0 }
                    }
                    LabeledContent("Tope de tokens") {
                        TextField("0", text: $budgetCapText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                    }
                    Stepper(value: minActivationsBinding, in: 0...100) {
                        LabeledContent { Text(verbatim: "\(current.minActivations)") } label: { HelpLabel("Activaciones mínimas", help: .wiMinActivations) }
                    }
                    Stepper(value: intBinding(\.minActivationsDepthMax), in: 0...100) {
                        LabeledContent("Profundidad máxima", value: "\(current.minActivationsDepthMax)")
                    }
                    Stepper(value: maxRecursionStepsBinding, in: 0...10) {
                        LabeledContent { Text(verbatim: "\(current.maxRecursionSteps)") } label: { HelpLabel("Pasos de recursión", help: .wiRecursionSteps) }
                    }
                    Picker(selection: intBinding(\.characterStrategy)) {
                        Text("Uniforme").tag(0)
                        Text("Personaje primero").tag(1)
                        Text("Global primero").tag(2)
                    } label: { HelpLabel("Estrategia", help: .wiStrategy) }
                }

                Section {
                    Toggle(isOn: boolBinding(\.includeNames)) { HelpLabel("Incluir nombres", help: .wiIncludeNames) }
                    Toggle(isOn: boolBinding(\.recursive)) { HelpLabel("Escaneo recursivo", help: .wiRecursiveScan) }
                    Toggle(isOn: boolBinding(\.caseSensitive)) { HelpLabel("Sensible a mayúsculas", help: .wiCaseSensitive) }
                    Toggle(isOn: boolBinding(\.matchWholeWords)) { HelpLabel("Palabras completas", help: .wiWholeWords) }
                    Toggle(isOn: boolBinding(\.useGroupScoring)) { HelpLabel("Puntuación de grupo", help: .wiGroupScoring) }
                }
            }
            .obsidianFormStyle()
            .navigationTitle("Escaneo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "checkmark")
                    }
                    .accessibilityLabel(Text("Listo"))
                }
            }
            .onAppear {
                budgetCapText = String(current.budgetCap)
            }
            .onChange(of: budgetCapText) { _, newValue in
                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, let parsed = Int(trimmed) else {
                    if trimmed.isEmpty, current.budgetCap != 0 {
                        var updated = current
                        updated.budgetCap = 0
                        app.updateSettings { WorldInfoSettingsEditor.applyScanSettings(updated, to: &$0) }
                    }
                    return
                }
                let clamped = min(max(parsed, 0), 65536)
                if clamped != current.budgetCap {
                    var updated = current
                    updated.budgetCap = clamped
                    app.updateSettings { WorldInfoSettingsEditor.applyScanSettings(updated, to: &$0) }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func intBinding(_ keyPath: WritableKeyPath<WorldInfoSettings, Int> & Sendable) -> Binding<Int> {
        Binding(
            get: { current[keyPath: keyPath] },
            set: { newValue in
                var updated = current
                updated[keyPath: keyPath] = newValue
                app.updateSettings { WorldInfoSettingsEditor.applyScanSettings(updated, to: &$0) }
            }
        )
    }

    private func boolBinding(_ keyPath: WritableKeyPath<WorldInfoSettings, Bool> & Sendable) -> Binding<Bool> {
        Binding(
            get: { current[keyPath: keyPath] },
            set: { newValue in
                var updated = current
                updated[keyPath: keyPath] = newValue
                app.updateSettings { WorldInfoSettingsEditor.applyScanSettings(updated, to: &$0) }
            }
        )
    }

    private var budgetBinding: Binding<Double> {
        Binding(
            get: { min(max(current.budget, 1), 100) },
            set: { newValue in
                var updated = current
                updated.budget = newValue
                app.updateSettings { WorldInfoSettingsEditor.applyScanSettings(updated, to: &$0) }
            }
        )
    }

    private var minActivationsBinding: Binding<Int> {
        Binding(
            get: { current.minActivations },
            set: { newValue in
                var updated = current
                updated.minActivations = newValue
                if newValue != 0 {
                    updated.maxRecursionSteps = 0
                }
                app.updateSettings { WorldInfoSettingsEditor.applyScanSettings(updated, to: &$0) }
            }
        )
    }

    private var maxRecursionStepsBinding: Binding<Int> {
        Binding(
            get: { current.maxRecursionSteps },
            set: { newValue in
                var updated = current
                updated.maxRecursionSteps = newValue
                if newValue != 0 {
                    updated.minActivations = 0
                }
                app.updateSettings { WorldInfoSettingsEditor.applyScanSettings(updated, to: &$0) }
            }
        )
    }
}
