import Foundation
import STCore
import SwiftUI
import UniformTypeIdentifiers

struct WorldJSONDocument: FileDocument, Sendable {
    static let readableContentTypes: [UTType] = [.json]
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

enum WorldEntryStatus: Int, CaseIterable, Hashable {
    case normal = 0
    case constant = 1
    case vectorized = 2

    init(_ entry: WorldInfoEditableEntry) {
        if entry.constant {
            self = .constant
        } else if entry.vectorized {
            self = .vectorized
        } else {
            self = .normal
        }
    }

    var symbol: String {
        switch self {
        case .normal: "circle"
        case .constant: "pin.fill"
        case .vectorized: "link"
        }
    }

    var title: String {
        switch self {
        case .normal: "Normal"
        case .constant: "Constante"
        case .vectorized: "Vectorizada"
        }
    }
}

enum TriStateOverride: Int, CaseIterable, Hashable {
    case global = 0
    case enabled = 1
    case disabled = 2

    init(_ value: Bool?) {
        switch value {
        case nil: self = .global
        case true?: self = .enabled
        case false?: self = .disabled
        }
    }

    var boolValue: Bool? {
        switch self {
        case .global: nil
        case .enabled: true
        case .disabled: false
        }
    }

    var title: String {
        switch self {
        case .global: "Global"
        case .enabled: "Sí"
        case .disabled: "No"
        }
    }
}

enum WorldNamePrompt: Equatable {
    case create
    case rename(oldName: String)

    var title: String {
        switch self {
        case .create: "Nuevo libro"
        case .rename: "Renombrar"
        }
    }

    var actionTitle: String {
        switch self {
        case .create: "Crear"
        case .rename: "Guardar"
        }
    }
}

/// Global, chat, and character Lorebooks management.
public struct WorldInfoScreen: View {
    @Bindable var app: AppModel
    var chat: ChatModel?

    @State private var worldNames: [String] = []
    /// Books with inclusion groups used as categories (`WorldInfoBook.categoryLikeGroups`).
    @State private var booksWithCategoryGroups: Set<String> = []
    @State private var search = ""
    @State private var showsScanSettings = false
    @State private var showsImporter = false
    @State private var showsExporter = false
    @State private var exportDocument: WorldJSONDocument?
    @State private var exportFilename = "world.json"
    @State private var namePrompt: WorldNamePrompt?
    @State private var promptText = ""
    @State private var deletingWorld: String?
    @State private var isUpdatingCharacterWorld = false
    @State private var errorMessage: String?

    public init(app: AppModel, chat: ChatModel? = nil) {
        self._app = Bindable(wrappedValue: app)
        self.chat = chat
    }

    private var wiSettings: WorldInfoSettings {
        WorldInfoSettings(settings: app.settings)
    }

    private var globalSet: Set<String> {
        Set(wiSettings.globalSelect)
    }

    private var filteredWorlds: [String] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return worldNames }
        return worldNames.filter { $0.localizedStandardContains(query) }
    }

    private var chatWorldChoices: [String] {
        var names = worldNames
        if let current = chat?.metadataValue("world_info")?.stringValue, !current.isEmpty, !names.contains(current) {
            names.append(current)
        }
        return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var characterWorldChoices: [String] {
        var names = worldNames
        if let current = chat?.character.world, !current.isEmpty, !names.contains(current) {
            names.append(current)
        }
        return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var characterExtraBooks: [String] {
        guard let chat else { return [] }
        let fileName = GenerationPlanner.fileName(of: chat.character.avatar)
        return wiSettings.characterLore[fileName] ?? []
    }

    private var characterBoundSet: Set<String> {
        guard let chat else { return [] }
        var result = Set(characterExtraBooks)
        if let primary = chat.character.world, !primary.isEmpty {
            result.insert(primary)
        }
        return result
    }

    public var body: some View {
        List {
            if let chat {
                Section {
                    Picker(selection: chatWorldBinding(chat)) {
                        Text("Ninguno").tag("")
                        ForEach(chatWorldChoices, id: \.self) { Text($0).tag($0) }
                    } label: {
                        HelpLabel("Chat", systemImage: "bubble.left", help: .activeBooks)
                    }
                    .disabled(chat.isGenerating)

                    Picker(selection: characterPrimaryWorldBinding(chat)) {
                        Text("Ninguno").tag("")
                        ForEach(characterWorldChoices, id: \.self) { Text($0).tag($0) }
                    } label: {
                        Label(chat.character.name, systemImage: "person.crop.rectangle")
                    }
                    .disabled(chat.isGenerating || app.isWritingCharacter || isUpdatingCharacterWorld)

                    NavigationLink {
                        ExtraLorebooksPicker(
                            app: app,
                            characterFileName: GenerationPlanner.fileName(of: chat.character.avatar),
                            worldNames: worldNames
                        )
                        .coversTabBar()
                    } label: {
                        LabeledContent {
                            if !characterExtraBooks.isEmpty {
                                Text("\(characterExtraBooks.count)")
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        } label: {
                            Label("Adicionales", systemImage: "books.vertical")
                        }
                    }

                    if let embedded = chat.character.characterBook, chat.character.world == nil {
                        Button {
                            importEmbeddedBook(embedded, for: chat)
                        } label: {
                            Label("Importar libro incrustado", systemImage: "tray.and.arrow.down")
                        }
                        .disabled(chat.isGenerating || app.isWritingCharacter || isUpdatingCharacterWorld)
                    }
                }
            }

            Section {
                ForEach(filteredWorlds, id: \.self) { name in
                    worldRow(name)
                }
            }
        }
        .obsidianFormStyle()
        .navigationTitle("World Info")
        .navigationBarTitleDisplayMode(.inline)
        // At the top: the floating field at the bottom sat on a row.
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .automatic))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showsScanSettings = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .accessibilityLabel(Text("Ajustes de escaneo"))
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Nuevo libro", systemImage: "plus") {
                        promptText = WorldInfoBook.freeWorldName(existing: worldNames)
                        namePrompt = .create
                    }
                    Button("Importar", systemImage: "square.and.arrow.down") {
                        showsImporter = true
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(Text("Añadir libro"))
            }
        }
        .overlay {
            if filteredWorlds.isEmpty {
                if search.isEmpty {
                    ContentUnavailableView("World Info", systemImage: "book.closed")
                } else {
                    ContentUnavailableView.search(text: search)
                }
            }
        }
        .onAppear {
            Task { await reloadWorlds() }
        }
        .sheet(isPresented: $showsScanSettings) {
            WorldInfoScanSettingsSheet(app: app)
        }
        .fileImporter(isPresented: $showsImporter, allowedContentTypes: [.json, .png, .data], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                Task { await importWorlds(from: urls) }
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError {
                    errorMessage = error.localizedDescription
                }
            }
        }
        .background {
            Color.clear
                .fileExporter(isPresented: $showsExporter, document: exportDocument, contentType: .json, defaultFilename: exportFilename) { result in
                    if case .failure(let error) = result, (error as NSError).code != NSUserCancelledError {
                        errorMessage = error.localizedDescription
                    }
                }
                .alert(namePrompt?.title ?? "", isPresented: Binding(get: { namePrompt != nil }, set: { if !$0 { namePrompt = nil } })) {
                    TextField("Nombre", text: $promptText)
                    Button("Cancelar", role: .cancel) { namePrompt = nil }
                    Button(namePrompt?.actionTitle ?? "OK") {
                        let currentPrompt = namePrompt
                        namePrompt = nil
                        switch currentPrompt {
                        case .create:
                            createWorld(named: promptText)
                        case .rename(let oldName):
                            renameWorld(from: oldName, to: promptText)
                        case nil:
                            break
                        }
                    }
                }
        }
        .confirmationDialog("¿Borrar «\(deletingWorld ?? "")»?", isPresented: Binding(get: { deletingWorld != nil }, set: { if !$0 { deletingWorld = nil } }), titleVisibility: .visible) {
            Button("Borrar", role: .destructive) {
                if let name = deletingWorld {
                    deletingWorld = nil
                    deleteWorld(name)
                }
            }
            Button("Cancelar", role: .cancel) { deletingWorld = nil }
        }
        .alert("Error", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    @ViewBuilder
    private func worldRow(_ name: String) -> some View {
        let isGlobal = globalSet.contains(name)
        let isChat = chat?.metadataValue("world_info")?.stringValue == name
        let isChar = characterBoundSet.contains(name)

        HStack(spacing: 12) {
            Button {
                app.updateSettings { WorldInfoSettingsEditor.toggleGlobalBook(name, in: &$0) }
            } label: {
                Image(systemName: isGlobal ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isGlobal ? Color.accentColor : Color.secondary)
                    .imageScale(.large)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text(isGlobal ? "Desactivar global" : "Activar global"))

            NavigationLink {
                WorldBookEditorScreen(app: app, worldName: name, chat: chat) {
                    await reloadWorlds()
                }
                .coversTabBar()
            } label: {
                HStack {
                    Text(name)
                    Spacer()
                    if isChat {
                        Image(systemName: "bubble.left")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if isChar {
                        Image(systemName: "person.crop.rectangle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if booksWithCategoryGroups.contains(name) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .accessibilityLabel(Text("Grupos usados como categoría"))
                    }
                }
            }
        }
        .contextMenu {
            Button(isGlobal ? "Desactivar global" : "Activar global", systemImage: isGlobal ? "circle" : "checkmark.circle") {
                app.updateSettings { WorldInfoSettingsEditor.toggleGlobalBook(name, in: &$0) }
            }
            Button("Renombrar", systemImage: "pencil") {
                promptText = name
                namePrompt = .rename(oldName: name)
            }
            Button("Duplicar", systemImage: "doc.on.doc") {
                duplicateWorld(name)
            }
            Button("Exportar", systemImage: "square.and.arrow.up") {
                exportWorld(name)
            }
            Button("Borrar", systemImage: "trash", role: .destructive) {
                deletingWorld = name
            }
        }
        .swipeActions(edge: .trailing) {
            Button("Borrar", systemImage: "trash", role: .destructive) {
                deletingWorld = name
            }
        }
        .swipeActions(edge: .leading) {
            Button("Exportar", systemImage: "square.and.arrow.up") {
                exportWorld(name)
            }
            .tint(.blue)
        }
    }

    // MARK: Bindings & Actions

    private func chatWorldBinding(_ chat: ChatModel) -> Binding<String> {
        Binding(
            get: { chat.metadataValue("world_info")?.stringValue ?? "" },
            set: { newValue in
                chat.setMetadata("world_info", newValue.isEmpty ? .null : .string(newValue))
            }
        )
    }

    private func characterPrimaryWorldBinding(_ chat: ChatModel) -> Binding<String> {
        Binding(
            get: { chat.character.world ?? "" },
            set: { newValue in
                guard newValue != (chat.character.world ?? "") else { return }
                updateCharacterPrimaryWorld(newValue, for: chat)
            }
        )
    }

    private func updateCharacterPrimaryWorld(_ worldName: String, for chat: ChatModel) {
        guard !isUpdatingCharacterWorld else { return }
        isUpdatingCharacterWorld = true
        var draft = CharacterEditorDraft(character: chat.character)
        draft.form["world"] = .string(worldName)
        let character = chat.character
        let form = draft.form
        Task {
            defer { isUpdatingCharacterWorld = false }
            do {
                let saved = try await app.saveCharacter(character, form: form, image: nil)
                chat.updateCharacter(saved)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func importEmbeddedBook(_ embedded: JSONObject, for chat: ChatModel) {
        guard let store = app.store else { return }
        let base = embedded["name"]?.stringValue ?? "\(chat.character.name) Lorebook"
        let sanitizedBase = STFormat.sanitizeFileName(base)
        let targetName = WorldInfoBook.freeWorldName(
            basedOn: sanitizedBase.isEmpty ? "Lorebook" : sanitizedBase,
            existing: worldNames
        )
        let serialized = WorldInfoBook.fromCharacterBook(embedded).serialized()
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try store.saveWorld(serialized, named: targetName)
                }.value
                await reloadWorlds()
                updateCharacterPrimaryWorld(targetName, for: chat)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func reloadWorlds() async {
        let store = app.store
        let names = await Task.detached(priority: .utility) { store?.worldNames() ?? [] }.value
        worldNames = names
        // The list shows first; reading every book for the warning comes after.
        booksWithCategoryGroups = await Task.detached(priority: .utility) {
            guard let store else { return Set<String>() }
            var flagged = Set<String>()
            for name in names {
                if let raw = try? store.loadWorld(named: name), !WorldInfoBook(raw: raw).categoryLikeGroups.isEmpty {
                    flagged.insert(name)
                }
            }
            return flagged
        }.value
    }

    private func createWorld(named rawName: String) {
        guard let store = app.store else { return }
        let sanitized = STFormat.sanitizeFileName(rawName.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !sanitized.isEmpty else {
            errorMessage = DataStoreError.invalidName(rawName).localizedDescription
            return
        }
        if worldNames.contains(where: { $0.caseInsensitiveCompare(sanitized) == .orderedSame }) {
            errorMessage = DataStoreError.alreadyExists(sanitized).localizedDescription
            return
        }
        let empty = WorldInfoBook().serialized()
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try store.saveWorld(empty, named: sanitized)
                }.value
                await reloadWorlds()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func duplicateWorld(_ name: String) {
        guard let store = app.store else { return }
        let copyName = WorldInfoBook.freeWorldName(basedOn: name, existing: worldNames)
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    let loaded = try store.loadWorld(named: name)
                    try store.saveWorld(loaded, named: copyName)
                }.value
                await reloadWorlds()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func renameWorld(from oldName: String, to rawNewName: String) {
        guard let store = app.store else { return }
        let sanitized = STFormat.sanitizeFileName(rawNewName.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !sanitized.isEmpty else {
            errorMessage = DataStoreError.invalidName(rawNewName).localizedDescription
            return
        }
        guard oldName != sanitized else { return }
        if oldName.caseInsensitiveCompare(sanitized) != .orderedSame,
           worldNames.contains(where: { $0.caseInsensitiveCompare(sanitized) == .orderedSame }) {
            errorMessage = DataStoreError.alreadyExists(sanitized).localizedDescription
            return
        }
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    let loaded = try store.loadWorld(named: oldName)
                    try store.saveWorld(loaded, named: sanitized)
                    try store.deleteWorld(named: oldName)
                }.value
                app.updateSettings {
                    WorldInfoSettingsEditor.renameBookReferences(from: oldName, to: sanitized, in: &$0)
                }
                if chat?.metadataValue("world_info")?.stringValue == oldName {
                    chat?.setMetadata("world_info", .string(sanitized))
                }
                if let chat, !chat.isGenerating, chat.character.world == oldName {
                    updateCharacterPrimaryWorld(sanitized, for: chat)
                }
                await reloadWorlds()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func deleteWorld(_ name: String) {
        guard let store = app.store else { return }
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try store.deleteWorld(named: name)
                }.value
                app.updateSettings {
                    WorldInfoSettingsEditor.removeBookReferences(named: name, in: &$0)
                }
                if chat?.metadataValue("world_info")?.stringValue == name {
                    chat?.setMetadata("world_info", .null)
                }
                await reloadWorlds()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func exportWorld(_ name: String) {
        guard let store = app.store else { return }
        Task {
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    let loaded = try store.loadWorld(named: name)
                    return JSON.stringifyData(.object(loaded), indent: 4)
                }.value
                exportDocument = WorldJSONDocument(data: data)
                exportFilename = "\(name).json"
                showsExporter = true
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func importWorlds(from urls: [URL]) async {
        guard let store = app.store else { return }
        let existingNames = worldNames
        let result = await Task.detached(priority: .userInitiated) { () -> ([String], [String]) in
            var imported: [String] = []
            var failures: [String] = []
            var taken = existingNames
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    let data = try Data(contentsOf: url)
                    let book = try WorldInfoBook.importData(data)
                    let rawBase = url.deletingPathExtension().lastPathComponent
                    let sanitized = STFormat.sanitizeFileName(rawBase)
                    let targetName = WorldInfoBook.freeWorldName(
                        basedOn: sanitized.isEmpty ? "Imported World" : sanitized,
                        existing: taken
                    )
                    try store.saveWorld(book.serialized(), named: targetName)
                    taken.append(targetName)
                    imported.append(targetName)
                } catch {
                    failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            return (imported, failures)
        }.value
        await reloadWorlds()
        if !result.1.isEmpty {
            errorMessage = result.1.joined(separator: "\n")
        }
    }
}

struct ExtraLorebooksPicker: View {
    @Bindable var app: AppModel
    let characterFileName: String
    let worldNames: [String]

    private var selected: Set<String> {
        Set(WorldInfoSettingsEditor.extraBooks(forCharacterFile: characterFileName, in: app.settings))
    }

    private var choices: [String] {
        Array(Set(worldNames).union(selected))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var body: some View {
        List(choices, id: \.self) { name in
            Button {
                app.updateSettings {
                    WorldInfoSettingsEditor.toggleExtraBook(name, forCharacterFile: characterFileName, in: &$0)
                }
            } label: {
                HStack {
                    Text(name).foregroundStyle(.primary)
                    Spacer()
                    if selected.contains(name) {
                        Image(systemName: "checkmark").foregroundStyle(.tint)
                    }
                }
            }
        }
        .navigationTitle("Adicionales")
        .navigationBarTitleDisplayMode(.inline)
    }
}
