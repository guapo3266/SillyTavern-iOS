import STCore
import STPlatform
import SwiftUI
import UniformTypeIdentifiers

public struct DataBankScreen: View {
    @Bindable private var app: AppModel
    private var chat: ChatModel?

    @State private var importerScope: DataBankScope?
    @State private var liveThreshold: Double?
    @State private var isImportingFile = false
    @State private var editorDraft: DataBankEditorDraft?
    @State private var isIndexing = false
    @State private var indexedChunkCount: Int?
    @State private var testQuery = ""
    @State private var testResults: [VectorSearchResult] = []
    @State private var isSearching = false
    @State private var errorMessage: String?

    private let embeddingClient = EmbeddingClient()

    public init(app: AppModel, chat: ChatModel? = nil) {
        self.app = app
        self.chat = chat
    }

    private var globalDocs: [DataBankAttachment] {
        DataBankLibrary.globalAttachments(in: app.settings, includeDisabled: true)
    }

    private var characterDocs: [DataBankAttachment] {
        guard let chat else { return [] }
        return DataBankLibrary.characterAttachments(from: chat.character, settings: app.settings, includeDisabled: true)
    }

    private var chatDocs: [DataBankAttachment] {
        guard let chat else { return [] }
        return DataBankLibrary.chatAttachments(in: chat.file.metadata, settings: app.settings, includeDisabled: true)
    }

    private var vectorSettings: VectorSettings {
        VectorSettings.load(from: app.settings)
    }

    public var body: some View {
        List {
            documentSection(title: "Global", scope: .global, items: globalDocs)

            if let chat {
                documentSection(title: chat.character.name.isEmpty ? "Personaje" : chat.character.name, scope: .character, items: characterDocs)
                documentSection(title: "Chat actual", scope: .chat, items: chatDocs)
            }

            vectorsSection
            ragSettingsSection
            searchTestSection
        }
        .navigationTitle("Data Bank")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Menu("Nuevo documento") {
                        Button("Global") { openNewDraft(scope: .global) }
                        if chat != nil {
                            Button("Personaje") { openNewDraft(scope: .character) }
                            Button("Chat") { openNewDraft(scope: .chat) }
                        }
                    }
                    Menu("Importar archivo") {
                        Button("Global") { beginImport(scope: .global) }
                        if chat != nil {
                            Button("Personaje") { beginImport(scope: .character) }
                            Button("Chat") { beginImport(scope: .chat) }
                        }
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Añadir documento")
            }
        }
        .task {
            await refreshIndexedCount()
        }
        .fileImporter(
            isPresented: $isImportingFile,
            allowedContentTypes: [.plainText, .text, .utf8PlainText, .json, .data],
            allowsMultipleSelection: true
        ) { result in
            let targetScope = importerScope ?? .global
            Task { await handleImportResult(result, scope: targetScope) }
        }
        .sheet(item: $editorDraft) { draft in
            DataBankDocumentSheet(
                draft: draft,
                onSave: { title, content in
                    try await saveDraft(draft, title: title, content: content)
                }
            )
        }
        .alert("Error", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private func documentSection(title: String, scope: DataBankScope, items: [DataBankAttachment]) -> some View {
        Section {
            if items.isEmpty {
                LabeledContent("Vacío", value: "0")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(items) { item in
                    HStack(spacing: 12) {
                        Button {
                            Task { await openExistingDraft(item, scope: scope) }
                        } label: {
                            HStack {
                                Text(item.name)
                                    .foregroundStyle(item.isDisabled ? .secondary : .primary)
                                Spacer()
                                Text(STFormat.formatBytes(item.size))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Toggle("", isOn: Binding(
                            get: { !item.isDisabled },
                            set: { enabled in
                                app.updateSettings { settings in
                                    DataBankLibrary.setAttachmentDisabled(!enabled, url: item.url, in: &settings)
                                }
                            }
                        ))
                        .labelsHidden()
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            Task { await deleteAttachment(item, scope: scope) }
                        } label: {
                            Label("Eliminar", systemImage: "trash")
                        }
                    }
                    .contextMenu {
                        Button {
                            Task { await openExistingDraft(item, scope: scope) }
                        } label: {
                            Label("Editar", systemImage: "pencil")
                        }
                        Button {
                            app.updateSettings { settings in
                                _ = DataBankLibrary.toggleAttachmentDisabled(url: item.url, in: &settings)
                            }
                        } label: {
                            Label(item.isDisabled ? "Activar" : "Desactivar", systemImage: item.isDisabled ? "checkmark.circle" : "slash.circle")
                        }
                        Button(role: .destructive) {
                            Task { await deleteAttachment(item, scope: scope) }
                        } label: {
                            Label("Eliminar", systemImage: "trash")
                        }
                    }
                }
            }
        } header: {
            HStack {
                // One "!" for the whole Data Bank, on the first section.
                if scope == .global {
                    HelpLabel(title, help: .dataBank)
                } else {
                    Text(title)
                }
                Spacer()
                Menu {
                    Button {
                        openNewDraft(scope: scope)
                    } label: {
                        Label("Nuevo documento", systemImage: "doc.badge.plus")
                    }
                    Button {
                        beginImport(scope: scope)
                    } label: {
                        Label("Importar archivo", systemImage: "square.and.arrow.down")
                    }
                } label: {
                    Image(systemName: "plus.circle")
                }
            }
        }
    }

    private var vectorsSection: some View {
        Section {
            Toggle("Activar", isOn: vectorBinding(\.enabled))

            Picker(selection: vectorBinding(\.source)) {
                Text("Local").tag("local")
                Text("OpenAI").tag("openai")
            } label: { HelpLabel("Fuente", help: .vectorSource) }

            if vectorSettings.isOpenAISource {
                TextField("Modelo", text: vectorBinding(\.model))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("URL", text: vectorBinding(\.endpointURL), prompt: Text("https://api.openai.com/v1"))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
            }

            LabeledContent("Fragmentos indexados") {
                if isIndexing {
                    ProgressView()
                } else {
                    Text("\(indexedChunkCount ?? 0)")
                        .monospacedDigit()
                }
            }

            Button {
                Task { await reindexVectors() }
            } label: {
                Label("Reindexar", systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(isIndexing)

            Button(role: .destructive) {
                Task { await purgeVectors() }
            } label: {
                Label("Purgar", systemImage: "trash")
            }
            .disabled(isIndexing)
        } header: {
            HelpLabel("Vectores", help: .vectors)
        }
    }

    private var ragSettingsSection: some View {
        Section {
            Toggle("Data Bank", isOn: vectorBinding(\.includeDataBank))
            Toggle(isOn: vectorBinding(\.includeChat)) { HelpLabel("Chat", help: .vectorChat) }
            Toggle("World Info", isOn: vectorBinding(\.includeWorldInfo))

            Stepper(value: vectorBinding(\.chunkSize), in: 100...4000, step: 100) { HelpLabel("Tamaño: \(vectorSettings.chunkSize)", help: .vectorChunk) }
            Stepper(
                "Solapamiento: \(vectorSettings.chunkOverlap)",
                value: vectorBinding(\.chunkOverlap),
                in: 0...max(0, min(1000, vectorSettings.chunkSize - 50)),
                step: 50
            )
            Stepper(value: vectorBinding(\.topK), in: 1...20) { HelpLabel("Resultados: \(vectorSettings.topK)", help: .vectorResults) }
            Stepper(value: vectorBinding(\.scan), in: 1...20) { HelpLabel("Mensajes: \(vectorSettings.scan)", help: .vectorQuery) }

            LabeledContent("Umbral") {
                HStack(spacing: 8) {
                    DeferredSlider(value: vectorBinding(\.scoreThreshold), range: 0...1, step: 0.05) { liveThreshold = $0 }
                    Text((liveThreshold ?? vectorSettings.scoreThreshold).formatted(.number.precision(.fractionLength(2))))
                        .monospacedDigit()
                        .frame(width: 44, alignment: .trailing)
                }
            }

            Picker(selection: vectorBinding(\.position)) {
                Text("En prompt").tag(ExtensionPromptPosition.inPrompt)
                Text("En chat").tag(ExtensionPromptPosition.inChat)
                Text("Antes").tag(ExtensionPromptPosition.beforePrompt)
                Text("Ninguna").tag(ExtensionPromptPosition.none)
            } label: { HelpLabel("Posición", help: .vectorInsertion) }

            if vectorSettings.position == .inChat {
                Stepper("Profundidad: \(vectorSettings.depth)", value: vectorBinding(\.depth), in: 0...100)
                Picker("Rol", selection: vectorBinding(\.role)) {
                    Text("Sistema").tag(ExtensionPromptRole.system)
                    Text("Usuario").tag(ExtensionPromptRole.user)
                    Text("Asistente").tag(ExtensionPromptRole.assistant)
                }
            }

            TextField("Plantilla", text: vectorBinding(\.template), axis: .vertical)
                .lineLimit(2...5)
        } header: {
            HelpLabel("RAG", help: .rag)
        }
    }

    private var searchTestSection: some View {
        Section {
            HStack {
                TextField("Consulta", text: $testQuery)
                Button("Buscar") {
                    Task { await runSearchTest() }
                }
                .disabled(isSearching || testQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            ForEach(testResults, id: \.chunk.id) { hit in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(hit.chunk.sourceName.isEmpty ? hit.chunk.sourceID : hit.chunk.sourceName)
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Text(hit.score.formatted(.number.precision(.fractionLength(2))))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Text(hit.chunk.text)
                        .font(.footnote)
                        .lineLimit(4)
                }
            }
        } header: {
            HelpLabel("Prueba", help: .vectorTest)
        }
    }

    // MARK: - Bindings

    private func vectorBinding<Value: Sendable>(
        _ keyPath: WritableKeyPath<VectorSettings, Value> & Sendable
    ) -> Binding<Value> {
        Binding(
            get: { VectorSettings.load(from: app.settings)[keyPath: keyPath] },
            set: { newValue in
                app.updateSettings { settings in
                    var current = VectorSettings.load(from: settings)
                    current[keyPath: keyPath] = newValue
                    VectorSettings.save(current, to: &settings)
                }
            }
        )
    }

    // MARK: - Document Actions

    private func beginImport(scope: DataBankScope) {
        importerScope = scope
        isImportingFile = true
    }

    private func openNewDraft(scope: DataBankScope) {
        editorDraft = DataBankEditorDraft(scope: scope, existing: nil, title: "", content: "")
    }

    private func openExistingDraft(_ attachment: DataBankAttachment, scope: DataBankScope) async {
        guard let store = app.store else { return }
        do {
            let text = try await Task.detached(priority: .userInitiated) {
                try store.readDataBankText(for: attachment)
            }.value
            editorDraft = DataBankEditorDraft(
                scope: scope,
                existing: attachment,
                title: attachment.name,
                content: text
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func handleImportResult(_ result: Result<[URL], Error>, scope: DataBankScope) async {
        guard let store = app.store else { return }
        do {
            let urls = try result.get()
            var imported: [DataBankAttachment] = []
            for url in urls {
                let text = try await Task.detached(priority: .userInitiated) { () -> String in
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let data = try Data(contentsOf: url)
                    guard let utf8 = String(data: data, encoding: .utf8) else {
                        throw DataStoreError.invalidFile(url.lastPathComponent)
                    }
                    return utf8
                }.value

                let fileName = url.lastPathComponent
                let attachment = try await Task.detached(priority: .userInitiated) {
                    try store.saveDataBankText(text, fileName: fileName)
                }.value
                imported.append(attachment)
            }
            if !imported.isEmpty {
                try await attach(imported, to: scope)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveDraft(_ draft: DataBankEditorDraft, title: String, content: String) async throws {
        guard let store = app.store else { throw DataStoreError.unavailablePlaceholder }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmedTitle.isEmpty ? "documento.txt" : trimmedTitle

        if let existing = draft.existing {
            var updated = try await Task.detached(priority: .userInitiated) { () -> DataBankAttachment in
                var copy = existing
                try store.updateDataBankText(content, for: &copy)
                return copy
            }.value
            updated.name = resolvedTitle
            try await attach([updated], to: draft.scope)
        } else {
            let fileName = resolvedTitle.contains(".") ? resolvedTitle : "\(resolvedTitle).txt"
            var created = try await Task.detached(priority: .userInitiated) {
                try store.saveDataBankText(content, fileName: fileName)
            }.value
            created.name = resolvedTitle
            try await attach([created], to: draft.scope)
        }
    }

    private func attach(_ attachments: [DataBankAttachment], to scope: DataBankScope) async throws {
        guard !attachments.isEmpty else { return }
        switch scope {
        case .global:
            app.updateSettings { settings in
                for attachment in attachments {
                    DataBankLibrary.addGlobalAttachment(attachment, in: &settings)
                }
            }
        case .character:
            guard let chat else { return }
            var list = DataBankLibrary.characterAttachments(from: chat.character, settings: app.settings, includeDisabled: true)
            for attachment in attachments {
                if let idx = list.firstIndex(where: { $0.url == attachment.url }) {
                    list[idx] = attachment
                } else {
                    list.append(attachment)
                }
            }
            let form = DataBankLibrary.characterForm(for: chat.character, attachments: list)
            let saved = try await app.saveCharacter(chat.character, form: form, image: nil)
            chat.updateCharacter(saved)
            app.updateSettings { settings in
                DataBankLibrary.syncCharacterAttachmentsSetting(list, forAvatar: saved.avatar, in: &settings)
            }
        case .chat:
            guard let chat else { return }
            var metadata = chat.file.metadata
            for attachment in attachments {
                DataBankLibrary.addChatAttachment(attachment, in: &metadata)
            }
            let array = metadata["attachments"] ?? .array([])
            chat.setMetadata("attachments", array)
        }
    }

    private func deleteAttachment(_ attachment: DataBankAttachment, scope: DataBankScope) async {
        do {
            switch scope {
            case .global:
                app.updateSettings { settings in
                    DataBankLibrary.removeGlobalAttachment(url: attachment.url, in: &settings)
                }
            case .character:
                guard let chat else { return }
                var list = DataBankLibrary.characterAttachments(from: chat.character, settings: app.settings, includeDisabled: true)
                list.removeAll { $0.url == attachment.url }
                let form = DataBankLibrary.characterForm(for: chat.character, attachments: list)
                let saved = try await app.saveCharacter(chat.character, form: form, image: nil)
                chat.updateCharacter(saved)
                app.updateSettings { settings in
                    DataBankLibrary.syncCharacterAttachmentsSetting(list, forAvatar: saved.avatar, in: &settings)
                    DataBankLibrary.setAttachmentDisabled(false, url: attachment.url, in: &settings)
                }
            case .chat:
                guard let chat else { return }
                var metadata = chat.file.metadata
                app.updateSettings { settings in
                    DataBankLibrary.removeChatAttachment(url: attachment.url, in: &metadata, settings: &settings)
                }
                chat.setMetadata("attachments", metadata["attachments"] ?? .array([]))
            }

            if let store = app.store, !isURLReferencedElsewhere(attachment.url) {
                let path = attachment.url
                try await Task.detached(priority: .userInitiated) {
                    try store.deleteDataBankFile(forPath: path)
                }.value
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func isURLReferencedElsewhere(_ url: String) -> Bool {
        if DataBankLibrary.globalAttachments(in: app.settings, includeDisabled: true).contains(where: { $0.url == url }) {
            return true
        }
        if let chat,
           DataBankLibrary.chatAttachments(in: chat.file.metadata, settings: app.settings, includeDisabled: true)
            .contains(where: { $0.url == url }) {
            return true
        }
        return app.characters.contains { character in
            DataBankLibrary.characterAttachments(from: character, settings: app.settings, includeDisabled: true)
                .contains { $0.url == url }
        }
    }

    // MARK: - Vector Actions

    private func resolvedEmbeddingCredentials(for settings: VectorSettings) -> (baseURL: URL?, apiKey: String?) {
        guard settings.isOpenAISource else { return (nil, nil) }
        let trimmedOverride = settings.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let customBase = URL(string: app.chatSettings.customURL.trimmingCharacters(in: .whitespacesAndNewlines))
        let baseURL = URL(string: trimmedOverride)
            ?? (app.provider == .custom ? app.provider.wire(settings: app.chatSettings, sessionID: "")?.baseURL : nil)
            ?? customBase
            ?? URL(string: "https://api.openai.com/v1")

        let customKey = app.apiKey(for: .custom)
        let key = customKey.isEmpty ? app.apiKey(for: app.provider) : customKey
        return (baseURL, key)
    }

    private func reindexVectors() async {
        guard let store = app.store else { return }
        isIndexing = true
        defer { isIndexing = false }

        do {
            let currentSettings = vectorSettings
            var sources: [(id: String, name: String, text: String)] = []

            if currentSettings.includeDataBank {
                let active = DataBankLibrary.activeAttachments(
                    settings: app.settings,
                    character: chat?.character,
                    chatMetadata: chat?.file.metadata ?? [:]
                )
                for (_, item) in active {
                    let text = try await Task.detached(priority: .userInitiated) {
                        try store.readDataBankText(for: item)
                    }.value
                    if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        sources.append((item.url, item.name, text))
                    }
                }
            }

            if currentSettings.includeChat, let chat {
                for (index, msg) in chat.file.messages.enumerated() where !msg.isSystem {
                    let trimmed = msg.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        let speaker = msg.name.isEmpty ? (msg.isUser ? "Usuario" : "Asistente") : msg.name
                        sources.append(("chat#\(index)", speaker, trimmed))
                    }
                }
            }

            let credentials = resolvedEmbeddingCredentials(for: currentSettings)
            let collection = try await embeddingClient.buildCollection(
                id: VectorIndex.dataBankCollectionID,
                sources: sources,
                settings: currentSettings,
                baseURL: credentials.baseURL,
                apiKey: credentials.apiKey
            )

            try await Task.detached(priority: .userInitiated) {
                try store.saveVectorCollection(collection)
            }.value
            indexedChunkCount = collection.chunks.count
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func purgeVectors() async {
        guard let store = app.store else { return }
        do {
            try await Task.detached(priority: .userInitiated) {
                try store.purgeAllVectorCollections()
            }.value
            indexedChunkCount = 0
            testResults = []
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func refreshIndexedCount() async {
        guard let store = app.store else { return }
        let count = await Task.detached(priority: .utility) {
            store.loadVectorCollection(id: VectorIndex.dataBankCollectionID)?.chunks.count ?? 0
        }.value
        indexedChunkCount = count
    }

    private func runSearchTest() async {
        guard let store = app.store else { return }
        isSearching = true
        defer { isSearching = false }

        do {
            let collection = await Task.detached(priority: .userInitiated) {
                store.loadVectorCollection(id: VectorIndex.dataBankCollectionID)
            }.value
            guard let collection else {
                testResults = []
                return
            }
            let currentSettings = vectorSettings
            let credentials = resolvedEmbeddingCredentials(for: currentSettings)
            testResults = try await embeddingClient.searchCollection(
                collection,
                queryText: testQuery,
                settings: currentSettings,
                baseURL: credentials.baseURL,
                apiKey: credentials.apiKey
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Supporting Types & Document Editor Sheet

private struct DataBankEditorDraft: Identifiable, Sendable {
    let id = UUID()
    let scope: DataBankScope
    let existing: DataBankAttachment?
    let title: String
    let content: String
}

private extension DataStoreError {
    static var unavailablePlaceholder: DataStoreError {
        .notFound("store")
    }
}

private struct DataBankDocumentSheet: View {
    @Environment(\.dismiss) private var dismiss

    let draft: DataBankEditorDraft
    let onSave: @MainActor (String, String) async throws -> Void

    @State private var title: String
    @State private var content: String
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(draft: DataBankEditorDraft, onSave: @escaping @MainActor (String, String) async throws -> Void) {
        self.draft = draft
        self.onSave = onSave
        _title = State(initialValue: draft.title)
        _content = State(initialValue: draft.content)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Documento") {
                    TextField("Título", text: $title)
                    TextEditor(text: $content)
                        .editorPlaceholder(isShown: content.isEmpty)
                        .frame(minHeight: 260)
                }
            }
            .navigationTitle(draft.existing == nil ? "Nuevo documento" : draft.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar") {
                        Task {
                            isSaving = true
                            defer { isSaving = false }
                            do {
                                try await onSave(title, content)
                                dismiss()
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                        }
                    }
                    .disabled(isSaving || content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .alert("Error", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("Aceptar", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }
}
