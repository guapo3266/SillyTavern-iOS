import STCore
import SwiftUI
import UIKit

/// Connection, generation and persona, without explanations: icons and values speak.
struct SettingsSheet: View {
    @Bindable var app: AppModel
    var chat: ChatModel? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var showsSillyTavernImport = false

    private var settings: ChatCompletionSettings { app.chatSettings }

    var body: some View {
        NavigationStack {
            Form {
                connectionSection
                generationSection

                Section {
                    NavigationLink {
                        ConnectionProfilesScreen(app: app, chat: chat)
                    } label: { SettingsTileLabel("Perfiles de conexión", systemImage: "point.3.connected.trianglepath.dotted", color: .gray) }
                    NavigationLink {
                        PresetsScreen(app: app)
                    } label: { SettingsTileLabel("Presets y prompts", systemImage: "slider.horizontal.3", color: .red) }
                }

                Section {
                    NavigationLink {
                        WorldInfoScreen(app: app, chat: chat)
                    } label: { SettingsTileLabel("World Info", systemImage: "book.closed.fill", color: .orange) }
                    NavigationLink {
                        DataBankScreen(app: app, chat: chat)
                    } label: { SettingsTileLabel("Data Bank y vectores", systemImage: "books.vertical.fill", color: .brown) }
                    NavigationLink {
                        SummarizeSheet(app: app, chat: chat)
                    } label: { SettingsTileLabel("Resumen", systemImage: "text.quote", color: .teal) }
                    NavigationLink {
                        RegexScriptsScreen(app: app, chat: chat)
                    } label: { SettingsTileLabel("Regex", systemImage: "text.magnifyingglass", color: .purple) }
                    NavigationLink {
                        QuickRepliesScreen(app: app, chat: chat)
                    } label: { SettingsTileLabel("Respuestas rápidas", systemImage: "bolt.fill", color: .yellow) }
                }

                Section {
                    NavigationLink {
                        PersonasScreen(app: app, chat: chat)
                    } label: { SettingsTileLabel("Personas", systemImage: "person.crop.circle.fill", color: .blue) }
                    NavigationLink {
                        ThemesAndBackgroundsSheet(app: app, chat: chat)
                    } label: { SettingsTileLabel("Apariencia", systemImage: "paintbrush.fill", color: .pink) }
                }

                Section {
                    NavigationLink {
                        BackupSheet(app: app, chat: chat)
                    } label: { SettingsTileLabel("Copias de seguridad", systemImage: "archivebox.fill", color: .indigo) }
                    Button {
                        showsSillyTavernImport = true
                    } label: {
                        SettingsTileLabel("Importar desde SillyTavern", systemImage: "square.and.arrow.down.on.square.fill", color: .accentColor)
                    }
                    NavigationLink {
                        GlossaryList()
                    } label: { SettingsTileLabel("Glosario", systemImage: "character.book.closed.fill", color: .green) }
                }
            }
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // The number pad has no return key.
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                    }
                    .accessibilityLabel(Text("Ocultar teclado"))
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        app.setAPIKey(key, for: app.provider)
                        dismiss()
                    } label: { Image(systemName: "checkmark") }
                }
            }
            .sheet(isPresented: $showsSillyTavernImport) {
                SillyTavernImportSheet(app: app)
            }
            .onAppear { key = app.apiKey(for: app.provider) }
            .onChange(of: app.provider) { _, provider in key = app.apiKey(for: provider) }
            .onDisappear { app.setAPIKey(key, for: app.provider) }
        }
    }

    // MARK: Sections

    /// Provider, key and model on one card, with the connection's state.
    private var connectionSection: some View {
        Section {
            Picker(selection: Binding(get: { app.provider }, set: { provider in
                app.setAPIKey(key, for: app.provider)
                app.setProvider(provider)
                key = app.apiKey(for: provider)
            })) {
                ForEach(Provider.allCases) { Text($0.title).tag($0) }
            } label: {
                EmptyView()
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("connection.provider")

            if app.provider == .custom {
                LabeledContent {
                    TextField("https://…/v1", text: oaiText("custom_url"))
                        .accessibilityLabel(Text("URL"))
                        .accessibilityIdentifier("connection.url")
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } label: {
                    HelpIcon("link", help: .customURL)
                }
            }
            LabeledContent {
                SecureField("API key", text: $key)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { app.setAPIKey(key, for: app.provider) }
            } label: {
                HelpIcon("key", help: .apiKey)
            }
            LabeledContent {
                HStack {
                    if app.models.isEmpty {
                        TextField("model", text: oaiText(app.provider.modelKey))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } else {
                        Picker(selection: oaiText(app.provider.modelKey)) {
                            ForEach(app.modelChoices, id: \.self) { Text($0).tag($0) }
                        } label: {
                            EmptyView()
                        }
                        .labelsHidden()
                    }
                    Spacer(minLength: 0)
                    ConnectionDot(check: app.connectionCheck)
                    Button {
                        app.setAPIKey(key, for: app.provider)
                        Task { await app.loadModels() }
                    } label: {
                        if app.isLoadingModels {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .buttonStyle(.borderless)
                }
            } label: {
                HelpIcon("cpu", help: .model)
            }
        }
    }

    private var generationSection: some View {
        Section {
            Toggle(isOn: oaiFlag("stream_openai")) { HelpIcon("dot.radiowaves.left.and.right", help: .streaming) }
            Toggle(isOn: oaiFlag("show_thoughts")) { HelpIcon("brain", help: .showThoughts) }
            if app.provider == .deepSeek, settings.showThoughts {
                Picker(selection: oaiText("reasoning_effort")) {
                    ForEach(["auto", "low", "medium", "high", "max"], id: \.self) { Text($0).tag($0) }
                } label: {
                    HelpIcon("gauge.with.dots.needle.67percent", help: .reasoningEffort)
                }
            }
            SliderRow(symbol: "thermometer.medium", value: oaiNumber("temp_openai"), range: 0...2, step: 0.05, help: .temperature)
            IntegerRow(symbol: "text.word.spacing", value: oaiNumber("openai_max_context"), range: 1024...1_000_000, help: .maxContext)
            IntegerRow(symbol: "text.append", value: oaiNumber("openai_max_tokens"), range: 16...65_536, help: .maxTokens)
        }
    }

    // MARK: Bindings into settings.json

    private func oaiText(_ key: String) -> Binding<String> {
        Binding(
            get: {
                let value = app.chatSettings.value(key)
                return value.isNull ? "" : value.jsString
            },
            set: { newValue in
                let previous = app.provider
                app.updateChatCompletion { $0[key] = .string(newValue) }
                if previous != app.provider {
                    app.setAPIKey(self.key, for: previous)
                    self.key = app.apiKey(for: app.provider)
                }
            }
        )
    }

    private func oaiFlag(_ key: String) -> Binding<Bool> {
        Binding(
            get: { app.chatSettings.value(key).isTruthy },
            set: { newValue in app.updateChatCompletion { $0[key] = .bool(newValue) } }
        )
    }

    private func oaiNumber(_ key: String) -> Binding<Double> {
        Binding(
            get: {
                let number = app.chatSettings.value(key).jsNumber
                return number.isFinite ? number : 0
            },
            set: { newValue in app.updateChatCompletion { $0[key] = .number(newValue) } }
        )
    }

}

/// A settings row: a white symbol on a coloured tile, then the title, like
/// iOS Settings.
struct SettingsTileLabel: View {
    let title: String
    let systemImage: String
    let color: Color

    init(_ title: String, systemImage: String, color: Color) {
        self.title = title
        self.systemImage = systemImage
        self.color = color
    }

    var body: some View {
        Label {
            Text(title)
                .foregroundStyle(.primary)
        } icon: {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 29, height: 29)
                .background(color.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
    }
}

/// Green when the provider answered, red when it failed, grey before asking.
struct ConnectionDot: View {
    let check: ConnectionCheck

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .accessibilityLabel(Text(label))
    }

    private var color: Color {
        switch check {
        case .ok: .green
        case .failed: .red
        case .unknown: Color.secondary.opacity(0.4)
        }
    }

    private var label: String {
        switch check {
        case .ok: "Conectado"
        case .failed: "Sin conexión"
        case .unknown: "Sin comprobar"
        }
    }
}

/// A continuous setting: symbol, slider, value.
struct SliderRow: View {
    let symbol: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    var help: GlossaryKey? = nil
    @State private var live: Double?

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                if let help {
                    HelpMark(help)
                }
            }
            DeferredSlider(value: $value, range: range, step: step) { live = $0 }
            Text(verbatim: String(format: "%.2f", live ?? value))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(minWidth: 36, alignment: .trailing)
        }
    }
}

/// A whole-number setting typed in directly (context sizes are too far apart for a stepper).
struct IntegerRow: View {
    let symbol: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var help: GlossaryKey? = nil

    var body: some View {
        LabeledContent {
            TextField("", value: Binding(
                get: { value.isFinite ? Int(min(max(value, range.lowerBound), range.upperBound)) : Int(range.lowerBound) },
                set: { value = min(max(Double($0), range.lowerBound), range.upperBound) }
            ), format: .number.grouping(.never))
            .keyboardType(.numberPad)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                if let help {
                    HelpMark(help)
                }
            }
        }
    }
}

/// A slider that saves when released, not on every step: each write to the
/// settings re-renders every view that reads them, the open chat included.
/// `onDrag` gets the value while it moves (nil on release), for a live label.
struct DeferredSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    var onDrag: ((Double?) -> Void)? = nil

    @State private var draft: Double?
    @State private var isEditing = false

    var body: some View {
        Slider(
            value: Binding(
                get: { draft ?? min(max(value, range.lowerBound), range.upperBound) },
                set: { newValue in
                    if isEditing {
                        draft = newValue
                        onDrag?(newValue)
                    } else {
                        // VoiceOver adjusts without a drag: save at once.
                        value = newValue
                    }
                }
            ),
            in: range,
            step: step,
            onEditingChanged: { editing in
                isEditing = editing
                if !editing, let pending = draft {
                    value = pending
                    draft = nil
                    onDrag?(nil)
                }
            }
        )
    }
}
