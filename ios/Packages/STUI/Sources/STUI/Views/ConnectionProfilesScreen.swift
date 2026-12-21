import Foundation
import STCore
import SwiftUI
import UniformTypeIdentifiers

/// Manage Connection Manager profiles, preset links, and character/chat bindings.
public struct ConnectionProfilesScreen: View {
    public let app: AppModel
    public var chat: ChatModel? = nil

    @State private var editorTarget: ProfileEditorTarget?
    @State private var deleting: ConnectionProfile?
    @State private var showsImporter = false
    @State private var showsExporter = false
    @State private var exportDocument = ProfileJSONDocument()
    @State private var exportFileName = "connection-profiles.json"
    @State private var isApplying = false
    @State private var errorMessage: String?

    public init(app: AppModel, chat: ChatModel? = nil) {
        self.app = app
        self.chat = chat
    }

    private var library: ConnectionProfileLibrary {
        ConnectionProfileLibrary(settings: app.settings)
    }

    private var profiles: [ConnectionProfile] {
        library.profiles.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var chatBoundProfileID: String? {
        guard let chat else { return nil }
        return chat.metadataValue(ConnectionProfileLibrary.chatMetadataKey)?.stringValue
    }

    public var body: some View {
        List {
            if let chat {
                Section {
                    Toggle(isOn: Binding(
                        get: {
                            guard let selectedID = library.selectedProfileID else { return false }
                            return chatBoundProfileID == selectedID
                        },
                        set: { locked in
                            guard let selectedID = library.selectedProfileID else { return }
                            chat.setMetadata(
                                ConnectionProfileLibrary.chatMetadataKey,
                                locked ? .string(selectedID) : .null
                            )
                        }
                    )) { HelpLabel("Fijar en este chat", help: .profilePinChat) }
                    .disabled(chat.isGenerating || library.selectedProfile == nil || isApplying)
                }
            }

            Section {
                ForEach(profiles) { profile in
                    Button {
                        activate(profile)
                    } label: {
                        row(profile)
                    }
                    .disabled(isApplying)
                    .contextMenu { actions(profile) }
                    .swipeActions(edge: .leading) {
                        Button("Editar", systemImage: "pencil") {
                            editorTarget = ProfileEditorTarget(profile: profile, isNew: false)
                        }
                        .tint(.blue)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("Borrar", systemImage: "trash", role: .destructive) {
                            deleting = profile
                        }
                    }
                }
            } header: {
                HelpLabel("Perfiles", help: .connectionProfile)
            }
        }
        .obsidianFormStyle()
        .navigationTitle("Perfiles de conexión")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Importar", systemImage: "tray.and.arrow.down") { showsImporter = true }
                    Button("Exportar todos", systemImage: "tray.and.arrow.up") { exportAllProfiles() }
                        .disabled(profiles.isEmpty)
                    if library.selectedProfileID != nil {
                        Divider()
                        Button("Desactivar perfil", systemImage: "xmark.circle") {
                            app.updateSettings { settings in
                                var lib = ConnectionProfileLibrary(settings: settings)
                                lib.selectedProfileID = nil
                                settings = lib.settings
                            }
                        }
                    }
                } label: {
                    if isApplying {
                        ProgressView()
                    } else {
                        Image(systemName: "ellipsis.circle")
                    }
                }
                .accessibilityLabel(Text("Opciones de perfiles"))
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    let captured = ConnectionProfileLibrary.capture(from: app.settings, name: "")
                    editorTarget = ProfileEditorTarget(profile: captured, isNew: true)
                } label: {
                    Image(systemName: "plus")
                }
                .disabled(isApplying)
                .accessibilityLabel(Text("Nuevo perfil"))
            }
        }
        .overlay {
            if profiles.isEmpty {
                ContentUnavailableView("Perfiles de conexión", systemImage: "point.3.connected.trianglepath.dotted")
            }
        }
        .sheet(item: $editorTarget) { target in
            ConnectionProfileEditorSheet(app: app, profile: target.profile, isNew: target.isNew) { saved in
                saveProfile(saved, applyImmediately: target.isNew || library.selectedProfileID == saved.id)
            }
        }
        .confirmationDialog(
            "¿Borrar «\(deleting?.name ?? "")»?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible
        ) {
            Button("Borrar perfil", role: .destructive) {
                guard let profile = deleting else { return }
                deleting = nil
                deleteProfile(profile)
            }
            Button("Cancelar", role: .cancel) { deleting = nil }
        }
        .fileImporter(isPresented: $showsImporter, allowedContentTypes: [.json], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                importProfiles(from: url)
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError {
                    errorMessage = error.localizedDescription
                }
            }
        }
        .fileExporter(
            isPresented: $showsExporter,
            document: exportDocument,
            contentType: .json,
            defaultFilename: exportFileName
        ) { result in
            if case .failure(let error) = result, (error as NSError).code != NSUserCancelledError {
                errorMessage = error.localizedDescription
            }
        }
        .alert("Error", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: - Rows & Menus

    private func row(_ profile: ConnectionProfile) -> some View {
        HStack(spacing: 12) {
            Image(systemName: providerSymbol(profile.provider))
                .foregroundStyle(.secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(profile.name)
                    .foregroundStyle(.primary)
                let summary = [profile.provider.title, profile.model, profile.preset]
                    .filter { !$0.isEmpty }
                    .joined(separator: " · ")
                if !summary.isEmpty {
                    Text(summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            if chat != nil, chatBoundProfileID == profile.id {
                Image(systemName: "pin.fill")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(Text("Fijado a este chat"))
            }
            if let chat, library.profileID(forCharacter: chat.character.avatar) == profile.id {
                Image(systemName: "person.crop.rectangle")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(Text("Vinculado al personaje"))
            }
            if library.selectedProfileID == profile.id {
                Image(systemName: "checkmark")
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func actions(_ profile: ConnectionProfile) -> some View {
        Button("Activar", systemImage: "checkmark.circle") {
            activate(profile)
        }
        Button("Editar", systemImage: "pencil") {
            editorTarget = ProfileEditorTarget(profile: profile, isNew: false)
        }
        Button("Actualizar con ajustes actuales", systemImage: "arrow.triangle.2.circlepath") {
            app.updateSettings { settings in
                var lib = ConnectionProfileLibrary(settings: settings)
                _ = lib.updateProfile(withID: profile.id, from: settings)
                settings = lib.settings
            }
        }
        Button("Duplicar", systemImage: "plus.square.on.square") {
            app.updateSettings { settings in
                var lib = ConnectionProfileLibrary(settings: settings)
                _ = lib.duplicateProfile(withID: profile.id)
                settings = lib.settings
            }
        }
        Button("Exportar", systemImage: "square.and.arrow.up") {
            exportSingleProfile(profile)
        }
        if let chat {
            let isPinned = chatBoundProfileID == profile.id
            Button(isPinned ? "Desfijar del chat" : "Fijar al chat", systemImage: "pin") {
                if isPinned {
                    chat.setMetadata(ConnectionProfileLibrary.chatMetadataKey, .null)
                } else {
                    activate(profile)
                    chat.setMetadata(ConnectionProfileLibrary.chatMetadataKey, .string(profile.id))
                }
            }
            .disabled(chat.isGenerating)

            let avatar = chat.character.avatar
            let isLinked = library.profileID(forCharacter: avatar) == profile.id
            Button(isLinked ? "Desvincular del personaje" : "Vincular al personaje", systemImage: "person.crop.rectangle") {
                app.updateSettings { settings in
                    var lib = ConnectionProfileLibrary(settings: settings)
                    lib.setProfileID(isLinked ? nil : profile.id, forCharacter: avatar)
                    settings = lib.settings
                }
            }
        }
        Button("Borrar", systemImage: "trash", role: .destructive) {
            deleting = profile
        }
    }

    private func providerSymbol(_ provider: ChatProvider) -> String {
        switch provider {
        case .deepSeek: "brain"
        case .openCodeGo: "bolt"
        case .nanoGPT: "sparkles"
        case .custom: "network"
        }
    }

    // MARK: - Actions

    private func activate(_ profile: ConnectionProfile) {
        guard !isApplying else { return }
        isApplying = true
        Task {
            defer { isApplying = false }
            await app.applyConnectionProfile(profile)
        }
    }

    private func saveProfile(_ profile: ConnectionProfile, applyImmediately: Bool) {
        app.updateSettings { settings in
            var lib = ConnectionProfileLibrary(settings: settings)
            lib.upsert(profile)
            settings = lib.settings
        }
        if applyImmediately {
            activate(profile)
        }
    }

    private func deleteProfile(_ profile: ConnectionProfile) {
        app.updateSettings { settings in
            var lib = ConnectionProfileLibrary(settings: settings)
            _ = lib.deleteProfile(withID: profile.id)
            settings = lib.settings
        }
        if chatBoundProfileID == profile.id {
            chat?.setMetadata(ConnectionProfileLibrary.chatMetadataKey, .null)
        }
    }

    private func importProfiles(from url: URL) {
        Task {
            do {
                let data = try await Task.detached(priority: .userInitiated) { () -> Data in
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    return try Data(contentsOf: url)
                }.value
                var importedCount = 0
                var importedError: Error?
                app.updateSettings { settings in
                    var lib = ConnectionProfileLibrary(settings: settings)
                    do {
                        let imported = try lib.importProfiles(from: data)
                        importedCount = imported.count
                        settings = lib.settings
                    } catch {
                        importedError = error
                    }
                }
                if let importedError {
                    throw importedError
                }
                _ = importedCount
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func exportSingleProfile(_ profile: ConnectionProfile) {
        exportDocument = ProfileJSONDocument(data: ConnectionProfileLibrary.exportProfileData(profile))
        let stem = STFormat.sanitizeFileName(profile.name)
        exportFileName = (stem.isEmpty ? "profile" : stem) + ".json"
        showsExporter = true
    }

    private func exportAllProfiles() {
        exportDocument = ProfileJSONDocument(data: library.exportAllProfilesData())
        exportFileName = "connection-profiles.json"
        showsExporter = true
    }
}

// MARK: - Profile Editor Sheet

public struct ConnectionProfileEditorSheet: View {
    public let app: AppModel
    private let initialProfile: ConnectionProfile
    private let isNew: Bool
    private let onSave: (ConnectionProfile) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft: ConnectionProfile
    @State private var presetNames: [String] = []
    @State private var confirmsDiscard = false

    public init(
        app: AppModel,
        profile: ConnectionProfile,
        isNew: Bool = false,
        onSave: @escaping (ConnectionProfile) -> Void
    ) {
        self.app = app
        self.initialProfile = profile
        self.isNew = isNew
        self.onSave = onSave
        _draft = State(initialValue: profile)
    }

    private var hasChanges: Bool {
        draft != initialProfile
    }

    private var canSave: Bool {
        !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var availablePresets: [String] {
        var choices = Set(presetNames)
        if !draft.preset.isEmpty {
            choices.insert(draft.preset)
        }
        return choices.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var providerBinding: Binding<ChatProvider> {
        Binding(
            get: { draft.provider },
            set: { newValue in
                draft.provider = newValue
                if newValue == .openCodeGo {
                    if draft.apiUrl.isEmpty || URL(string: draft.apiUrl).map(OpenCodeGo.serves) != true {
                        draft.apiUrl = OpenCodeGo.chatBaseURL.absoluteString
                    }
                } else if newValue == .nanoGPT {
                    if draft.apiUrl.isEmpty || URL(string: draft.apiUrl).map(NanoGPT.serves) != true {
                        draft.apiUrl = NanoGPT.chatBaseURL.absoluteString
                    }
                } else if newValue == .custom,
                          draft.apiUrl.isEmpty
                          || URL(string: draft.apiUrl).map({ OpenCodeGo.serves($0) || NanoGPT.serves($0) }) == true {
                    draft.apiUrl = ChatProvider.openAIBaseURL.absoluteString
                }
            }
        )
    }

    /// The profile records `/prompt-post-processing` values ("none"); the picker
    /// shares the settings' values ("") with the connection screen.
    private var postProcessingBinding: Binding<String> {
        Binding(
            get: {
                PromptProcessing(commandValue: draft.promptPostProcessing)?.rawValue ?? draft.promptPostProcessing
            },
            set: { draft.promptPostProcessing = PromptProcessing(rawValue: $0)?.commandValue ?? $0 }
        )
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Nombre", text: $draft.name)
                    Picker(selection: providerBinding) {
                        ForEach(ChatProvider.allCases) { Text($0.title).tag($0) }
                    } label: {
                        Label("Proveedor", systemImage: "network")
                    }
                    .pickerStyle(.menu)
                }

                Section {
                    if draft.provider == .custom {
                        LabeledContent {
                            TextField("https://…/v1", text: $draft.apiUrl)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        } label: {
                            Image(systemName: "link")
                        }
                    }
                    LabeledContent {
                        TextField("model", text: $draft.model)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } label: {
                        Image(systemName: "cpu")
                    }
                    Picker(selection: $draft.preset) {
                        Text("Ninguno").tag("")
                        ForEach(availablePresets, id: \.self) { Text($0).tag($0) }
                    } label: {
                        Label("Preset", systemImage: "slider.horizontal.3")
                    }
                    LabeledContent {
                        TextField("https://…", text: $draft.proxy)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } label: {
                        Image(systemName: "shield")
                    }
                    Picker(selection: postProcessingBinding) {
                        ForEach(PromptProcessingChoice.values(including: postProcessingBinding.wrappedValue), id: \.self) {
                            Text(PromptProcessingChoice.title($0)).tag($0)
                        }
                    } label: {
                        Image(systemName: "arrow.triangle.merge")
                    }
                    .accessibilityLabel(Text("Post-procesado"))
                    Toggle(isOn: $draft.examplesAsTurns) {
                        Image(systemName: "text.bubble")
                    }
                    .accessibilityLabel(Text("Ejemplos como turnos"))
                }

                Section {
                    Toggle(isOn: $draft.stream) {
                        Image(systemName: "dot.radiowaves.left.and.right")
                    }
                    Toggle(isOn: $draft.showThoughts) {
                        Image(systemName: "brain")
                    }
                    if draft.showThoughts {
                        Picker(selection: $draft.reasoningEffort) {
                            ForEach(["auto", "min", "low", "medium", "high", "max"], id: \.self) { Text($0).tag($0) }
                        } label: {
                            Image(systemName: "gauge.with.dots.needle.67percent")
                        }
                    }
                }

                Section {
                    Button("Capturar ajustes actuales", systemImage: "arrow.down.doc") {
                        let captured = ConnectionProfileLibrary.capture(
                            from: app.settings,
                            name: draft.name,
                            id: draft.id,
                            existing: draft
                        )
                        draft = captured
                    }
                }
            }
            .navigationTitle(isNew ? "Nuevo perfil" : (draft.name.isEmpty ? "Editar perfil" : draft.name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        if hasChanges { confirmsDiscard = true } else { dismiss() }
                    } label: { Image(systemName: "xmark") }
                    .accessibilityLabel(Text("Cancelar"))
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        var finalDraft = draft
                        finalDraft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        onSave(finalDraft)
                        dismiss()
                    } label: { Image(systemName: "checkmark") }
                    .accessibilityLabel(Text("Guardar"))
                    .disabled(!canSave)
                }
            }
        }
        .interactiveDismissDisabled(hasChanges)
        .confirmationDialog("¿Descartar los cambios?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button("Descartar", role: .destructive) { dismiss() }
            Button("Seguir editando", role: .cancel) {}
        }
        .task {
            guard let store = app.store else { return }
            presetNames = await Task.detached(priority: .utility) {
                PresetLibrary.presetNames(in: store)
            }.value
        }
    }
}

private struct ProfileEditorTarget: Identifiable {
    let profile: ConnectionProfile
    let isNew: Bool
    var id: String { profile.id + (isNew ? "-new" : "") }
}

private struct ProfileJSONDocument: FileDocument, Sendable {
    static let readableContentTypes: [UTType] = [.json]

    let data: Data

    init(data: Data = Data()) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
