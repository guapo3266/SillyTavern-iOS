import STCore
import SwiftUI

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
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }

                Section {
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
                                    ForEach(app.models, id: \.self) { Text($0).tag($0) }
                                } label: {
                                    EmptyView()
                                }
                                .labelsHidden()
                            }
                            Spacer(minLength: 0)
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
                    NumberRow(symbol: "thermometer.medium", value: oaiNumber("temp_openai"), range: 0...2, step: 0.05, help: .temperature)
                    NumberRow(symbol: "text.word.spacing", value: oaiNumber("openai_max_context"), range: 1024...1_000_000, step: 1024, integer: true, help: .maxContext)
                    NumberRow(symbol: "text.append", value: oaiNumber("openai_max_tokens"), range: 16...65_536, step: 16, integer: true, help: .maxTokens)
                }

                Section {
                    NavigationLink {
                        ConnectionProfilesScreen(app: app, chat: chat)
                    } label: { Label("Perfiles de conexión", systemImage: "point.3.connected.trianglepath.dotted") }
                    NavigationLink {
                        PresetsScreen(app: app)
                    } label: { Label("Presets y prompts", systemImage: "slider.horizontal.3") }
                    NavigationLink {
                        WorldInfoScreen(app: app, chat: chat)
                    } label: { Label("World Info", systemImage: "book.closed") }
                    NavigationLink {
                        RegexScriptsScreen(app: app, chat: chat)
                    } label: { Label("Regex", systemImage: "text.magnifyingglass") }
                    NavigationLink {
                        QuickRepliesScreen(app: app, chat: chat)
                    } label: { Label("Respuestas rápidas", systemImage: "bolt") }
                    NavigationLink {
                        SummarizeSheet(app: app, chat: chat)
                    } label: { Label("Resumen", systemImage: "text.quote") }
                    NavigationLink {
                        DataBankScreen(app: app, chat: chat)
                    } label: { Label("Data Bank y vectores", systemImage: "books.vertical") }
                    NavigationLink {
                        ThemesAndBackgroundsSheet(app: app, chat: chat)
                    } label: { Label("Apariencia", systemImage: "paintbrush") }
                }

                Section {
                    NavigationLink {
                        PersonasScreen(app: app, chat: chat)
                    } label: { Label("Personas", systemImage: "person.crop.circle") }
                    NavigationLink {
                        BackupSheet(app: app, chat: chat)
                    } label: { Label("Copias de seguridad", systemImage: "archivebox") }
                    Button {
                        showsSillyTavernImport = true
                    } label: {
                        Label("Importar desde SillyTavern", systemImage: "square.and.arrow.down.on.square")
                    }
                }

                Section {
                    NavigationLink {
                        GlossaryList()
                    } label: { Label("Glosario", systemImage: "character.book.closed") }
                }
            }
            .toolbar {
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

/// A numeric setting: symbol, value, stepper.
struct NumberRow: View {
    let symbol: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    var integer = false
    var help: GlossaryKey? = nil

    var body: some View {
        Stepper(value: $value, in: range, step: step) {
            HStack {
                Image(systemName: symbol)
                if let help {
                    HelpMark(help)
                }
                Spacer()
                Text(integer ? String(Int(value)) : String(format: "%.2f", value))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }
}
