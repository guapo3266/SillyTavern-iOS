import STCore
import STPlatform
import SwiftUI

/// Summarize (Chat Memory) editor and settings screen (`extension_settings.memory` + `chat_metadata["memory"]`).
public struct SummarizeSheet: View {
    @Bindable var app: AppModel
    private let chat: ChatModel?

    @State private var summaryDraft = ""
    @State private var lastSavedDraft = ""
    @State private var isSummarizing = false
    @State private var errorMessage: String?
    @State private var saveTask: Task<Void, Never>?

    public init(app: AppModel, chat: ChatModel? = nil) {
        self.app = app
        self.chat = chat
    }

    public var body: some View {
        let settings = SummarizeSettings(settings: app.settings)

        Form {
            if let chat {
                Section {
                    TextEditor(text: $summaryDraft)
                        .editorPlaceholder(isShown: summaryDraft.isEmpty)
                        .frame(minHeight: 120)
                        .onChange(of: summaryDraft) { _, newValue in
                            scheduleDraftSave(newValue, for: chat)
                        }

                    SummaryChatButtons(
                        chat: chat,
                        summaryDraft: summaryDraft,
                        isSummarizing: isSummarizing,
                        onSummarize: { summarizeNow(chat: chat) },
                        onRestore: { restoreSummary($0, for: chat) }
                    )

                    if !summaryDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button(role: .destructive) {
                            clearSummary(for: chat)
                        } label: {
                            Label("Limpiar", systemImage: "trash")
                        }
                        .disabled(isSummarizing)
                    }
                } header: {
                    HelpLabel("Resumen del chat", help: .summary)
                }
            }

            Section("Estado") {
                Toggle("Activo", isOn: settingBinding(\.enabled) { $0.enabled = $1 })
                Toggle(isOn: settingBinding(\.frozen) { $0.frozen = $1 }) { HelpLabel("Congelar resumen", help: .summaryFreeze) }
            }

            Section {
                Picker("Posición", selection: settingBinding(\.position) { $0.position = $1 }) {
                    Text("En el prompt").tag(ExtensionPromptPosition.inPrompt)
                    Text("En el chat").tag(ExtensionPromptPosition.inChat)
                    Text("Antes del prompt").tag(ExtensionPromptPosition.beforePrompt)
                    Text("Desactivado").tag(ExtensionPromptPosition.none)
                }

                Picker("Rol", selection: settingBinding(\.role) { $0.role = $1 }) {
                    Text("Sistema").tag(ExtensionPromptRole.system)
                    Text("Usuario").tag(ExtensionPromptRole.user)
                    Text("Asistente").tag(ExtensionPromptRole.assistant)
                }

                if settings.position == .inChat {
                    Stepper("Profundidad: \(settings.depth)", value: settingBinding(\.depth) { $0.depth = max(0, $1) }, in: 0...100)
                }

                Toggle(isOn: settingBinding(\.scan) { $0.scan = $1 }) { HelpLabel("Incluir en World Info", help: .summaryInWorldInfo) }
                HStack {
                    TextField("Plantilla", text: settingBinding(\.template) { $0.template = $1 })
                    HelpMark(.summaryTemplate)
                }
            } header: {
                HelpLabel("Inyección", help: .summaryInjection)
            }

            Section {
                Stepper("Cada: \(settings.autoInterval) msg", value: settingBinding(\.autoInterval) { $0.autoInterval = max(0, $1) }, in: 0...250)
                Stepper(value: settingBinding(\.maxMessages) { $0.maxMessages = max(0, $1) }, in: 0...250, step: 5) { HelpLabel("Máx. mensajes: \(settings.maxMessages)", help: .summaryLimits) }
                Stepper("Máx. palabras: \(settings.maxWords)", value: settingBinding(\.maxWords) { $0.maxWords = max(1, $1) }, in: 25...1000, step: 25)
            } header: {
                HelpLabel("Automático", help: .summaryAuto)
            }

            Section {
                TextEditor(text: settingBinding(\.prompt) { $0.prompt = $1 })
                    .editorPlaceholder(isShown: settings.prompt.isEmpty)
                    .frame(minHeight: 110)

                Button {
                    updateSettings { $0.prompt = SummarizeSettings.defaultPrompt }
                } label: {
                    Label("Restaurar prompt", systemImage: "arrow.counterclockwise")
                }
            } header: {
                HelpLabel("Prompt de resumen", help: .summaryPrompt)
            }
        }
        .obsidianFormStyle()
        .navigationTitle("Resumen")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Error", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .onAppear {
            if let chat {
                let loaded = SummarizeLibrary.currentSummary(in: chat.chatMetadata, chat: chat.messages)
                summaryDraft = loaded
                lastSavedDraft = loaded
            }
        }
        .onDisappear {
            flushDraftSave()
        }
    }

    private func settingBinding<Value: Sendable>(
        _ read: @escaping @Sendable (SummarizeSettings) -> Value,
        _ write: @escaping @Sendable (inout SummarizeSettings, Value) -> Void
    ) -> Binding<Value> {
        Binding(
            get: { read(SummarizeSettings(settings: app.settings)) },
            set: { newValue in
                updateSettings { write(&$0, newValue) }
            }
        )
    }

    private func updateSettings(_ change: (inout SummarizeSettings) -> Void) {
        var current = SummarizeSettings(settings: app.settings)
        change(&current)
        app.updateSettings { root in
            current.apply(to: &root)
        }
    }

    private func scheduleDraftSave(_ value: String, for chat: ChatModel) {
        let trimmed = jsTrim(value)
        guard trimmed != jsTrim(lastSavedDraft) else { return }
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            lastSavedDraft = trimmed
            chat.setMetadata(SummarizeLibrary.metadataKey, .string(trimmed))
        }
    }

    private func flushDraftSave() {
        saveTask?.cancel()
        saveTask = nil
        guard let chat else { return }
        let trimmed = jsTrim(summaryDraft)
        guard trimmed != jsTrim(lastSavedDraft) else { return }
        lastSavedDraft = trimmed
        chat.setMetadata(SummarizeLibrary.metadataKey, .string(trimmed))
    }

    private func clearSummary(for chat: ChatModel) {
        saveTask?.cancel()
        summaryDraft = ""
        lastSavedDraft = ""
        chat.setMetadata(SummarizeLibrary.metadataKey, .string(""))
    }

    private func restoreSummary(_ previous: String, for chat: ChatModel) {
        saveTask?.cancel()
        summaryDraft = previous
        lastSavedDraft = previous
        chat.setMetadata(SummarizeLibrary.metadataKey, .string(previous))
    }

    static let emptyMessage = "El modelo devolvió un resumen vacío. Prueba con más tokens de respuesta o con otro modelo."

    private func summarizeNow(chat: ChatModel) {
        flushDraftSave()

        let chatSettings = app.chatSettings
        let provider = app.provider
        let apiKey = app.apiKey(for: provider)
        if let validation = provider.validationError(settings: chatSettings, apiKey: apiKey) {
            errorMessage = validation
            return
        }
        guard let wire = provider.wire(settings: chatSettings, sessionID: chat.chatName) else {
            errorMessage = "Proveedor no configurado"
            return
        }

        let memSettings = SummarizeSettings(settings: app.settings)
        let userName = app.userName
        let charName = chat.group?.name ?? chat.character.name
        let turns = SummarizeLibrary.buildSummarizationMessages(
            chat: chat.messages,
            existingSummary: summaryDraft,
            settings: memSettings,
            substitute: { text in
                text
                    .replacingOccurrences(of: "{{user}}", with: userName, options: .caseInsensitive)
                    .replacingOccurrences(of: "{{char}}", with: charName, options: .caseInsensitive)
            }
        )
        guard !turns.isEmpty else { return }

        let request = ChatGenerationRequest(
            messages: turns,
            model: provider.model(in: chatSettings),
            temperature: chatSettings.temperature,
            maxTokens: memSettings.overrideResponseLength > 0 ? memSettings.overrideResponseLength : nil,
            stream: false
        )

        let spec: HTTPRequestSpec
        do {
            spec = try wire.makeRequest(request, apiKey: apiKey)
        } catch {
            errorMessage = error.localizedDescription
            return
        }

        let client = app.client
        let source = chatSettings.source
        isSummarizing = true
        let time = BackgroundTime("Summary")

        Task {
            defer {
                isSummarizing = false
                time.end()
            }
            do {
                let result = try await client.complete(spec, source: source)
                let cleaned = SummarizeLibrary.cleanSummarizedResponse(result.text)
                guard !cleaned.isEmpty else {
                    errorMessage = Self.emptyMessage
                    return
                }
                summaryDraft = cleaned
                lastSavedDraft = cleaned
                chat.setMetadata(SummarizeLibrary.metadataKey, .string(cleaned))
                if !SummarizeSettings(settings: app.settings).enabled {
                    updateSettings { $0.enabled = true }
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

/// "Resumir ahora" and "Restaurar anterior", which depend on the chat's
/// messages. Apart from the form: the messages change with every streamed
/// frame, and redrawing the whole form that often closed its open pickers.
private struct SummaryChatButtons: View {
    let chat: ChatModel
    let summaryDraft: String
    let isSummarizing: Bool
    let onSummarize: () -> Void
    let onRestore: (String) -> Void

    var body: some View {
        Button(action: onSummarize) {
            HStack {
                Label("Resumir ahora", systemImage: "sparkles")
                Spacer()
                if isSummarizing {
                    ProgressView()
                }
            }
        }
        .disabled(isSummarizing || !hasSummarizableMessages)

        if let previous = previousHistoryCandidate {
            Button {
                onRestore(previous)
            } label: {
                Label("Restaurar anterior", systemImage: "arrow.uturn.backward")
            }
            .disabled(isSummarizing)
        }
    }

    private var previousHistoryCandidate: String? {
        let currentTrimmed = jsTrim(summaryDraft)
        let history = chat.messages.compactMap { msg -> String? in
            guard let text = msg.extra[SummarizeLibrary.metadataKey]?.stringValue else { return nil }
            let trimmed = jsTrim(text)
            return trimmed.isEmpty ? nil : trimmed
        }
        return history.last { $0 != currentTrimmed }
    }

    private var hasSummarizableMessages: Bool {
        chat.messages.contains { !$0.isSystem && !jsTrim($0.text).isEmpty }
    }
}
