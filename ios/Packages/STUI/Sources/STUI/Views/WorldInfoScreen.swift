import Foundation
import STCore
import SwiftUI
import UniformTypeIdentifiers

private struct WorldJSONDocument: FileDocument, Sendable {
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

private enum WorldEntryStatus: Int, CaseIterable, Hashable {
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

private enum TriStateOverride: Int, CaseIterable, Hashable {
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

private enum WorldNamePrompt: Equatable {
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
        .navigationTitle("World Info")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search)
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
        worldNames = await Task.detached(priority: .utility) { store?.worldNames() ?? [] }.value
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

private struct ExtraLorebooksPicker: View {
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

/// Editor for all entries inside one Lorebook (`Worlds/<name>.json`).
public struct WorldBookEditorScreen: View {
    private enum SortMode: Int, CaseIterable, Hashable {
        case custom = 0
        case priority = 1
        case order = 2
        case title = 3
        case uid = 4

        var title: String {
            switch self {
            case .custom: "Manual"
            case .priority: "Prioridad"
            case .order: "Orden"
            case .title: "Título"
            case .uid: "UID"
            }
        }
    }

    let app: AppModel
    let worldName: String
    var chat: ChatModel?
    let onLibraryChanged: @MainActor () async -> Void

    @State private var currentWorldName: String
    @State private var book = WorldInfoBook()
    /// `book.entries` decodes and sorts every entry from JSON; keep the result
    /// until the book changes instead of redoing it on every render and keystroke.
    @State private var decodedEntries: [WorldInfoEditableEntry] = []
    @State private var isLoaded = false
    @State private var search = ""
    @State private var sortMode: SortMode = .custom
    @State private var editingEntry: WorldInfoEditableEntry?
    @State private var deletingEntry: WorldInfoEditableEntry?
    @State private var showsExporter = false
    @State private var exportDocument: WorldJSONDocument?
    @State private var showsRenameAlert = false
    @State private var renameText = ""
    @State private var errorMessage: String?
    @State private var saveTask: Task<Void, Never>?

    public init(app: AppModel, worldName: String, chat: ChatModel? = nil, onLibraryChanged: @escaping @MainActor () async -> Void = {}) {
        self.app = app
        self.worldName = worldName
        self.chat = chat
        self.onLibraryChanged = onLibraryChanged
        self._currentWorldName = State(initialValue: worldName)
    }

    private var canReorder: Bool {
        search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && sortMode == .custom
    }

    private var displayedEntries: [WorldInfoEditableEntry] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        var list = decodedEntries.filter { entry in
            guard !query.isEmpty else { return true }
            return entry.comment.localizedStandardContains(query)
                || entry.content.localizedStandardContains(query)
                || entry.key.contains { $0.localizedStandardContains(query) }
                || entry.keysecondary.contains { $0.localizedStandardContains(query) }
        }
        switch sortMode {
        case .custom:
            break
        case .priority:
            list.sort { lhs, rhs in
                let lp = lhs.disable ? 2 : (lhs.constant ? 0 : 1)
                let rp = rhs.disable ? 2 : (rhs.constant ? 0 : 1)
                if lp != rp { return lp < rp }
                if lhs.order != rhs.order { return lhs.order > rhs.order }
                return lhs.uid < rhs.uid
            }
        case .order:
            list.sort { lhs, rhs in
                if lhs.order != rhs.order { return lhs.order > rhs.order }
                return lhs.uid < rhs.uid
            }
        case .title:
            list.sort { lhs, rhs in
                let lt = entryDisplayTitle(lhs)
                let rt = entryDisplayTitle(rhs)
                let cmp = lt.localizedStandardCompare(rt)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return lhs.uid < rhs.uid
            }
        case .uid:
            list.sort { $0.uid < $1.uid }
        }
        return list
    }

    // The body is split into small pieces: as one modifier chain it was too
    // large for the type checker to solve in reasonable time.
    public var body: some View {
        withDialogs(withPresentation(entryList))
    }

    private var moveAction: ((IndexSet, Int) -> Void)? {
        guard canReorder else { return nil }
        return { offsets, destination in moveEntries(from: offsets, to: destination) }
    }

    private var entryList: some View {
        List {
            ForEach(displayedEntries) { entry in
                entryRow(entry)
            }
            .onMove(perform: moveAction)
        }
        .navigationTitle(currentWorldName)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search)
        .toolbar { toolbarContent }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if canReorder {
            ToolbarItem(placement: .topBarTrailing) {
                EditButton()
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            optionsMenu
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                let created = book.createEntry()
                saveBook()
                editingEntry = created
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel(Text("Nueva entrada"))
        }
    }

    private var optionsMenu: some View {
        Menu {
            Picker("Ordenar", selection: $sortMode) {
                ForEach(SortMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            Button("Rellenar títulos", systemImage: "text.badge.plus") {
                if book.backfillComments() > 0 {
                    saveBook()
                }
            }
            Button("Renombrar", systemImage: "pencil") {
                renameText = currentWorldName
                showsRenameAlert = true
            }
            Button("Exportar", systemImage: "square.and.arrow.up") {
                let data = JSON.stringifyData(.object(book.serialized()), indent: 4)
                exportDocument = WorldJSONDocument(data: data)
                showsExporter = true
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel(Text("Opciones del libro"))
    }

    @ViewBuilder
    private var stateOverlay: some View {
        if isLoaded, displayedEntries.isEmpty {
            if search.isEmpty {
                ContentUnavailableView("Sin entradas", systemImage: "doc.text")
            } else {
                ContentUnavailableView.search(text: search)
            }
        } else if !isLoaded {
            ProgressView()
        }
    }

    private func withPresentation<Content: View>(_ content: Content) -> some View {
        content
            .overlay { stateOverlay }
            .onChange(of: book, initial: true) { _, updated in
                decodedEntries = updated.entries
            }
            .task(id: worldName) {
                await loadBook()
            }
            .sheet(item: $editingEntry) { entry in
                WorldInfoEntrySheet(app: app, entry: entry) { updated in
                    book.updateEntry(updated)
                    saveBook()
                }
            }
            .fileExporter(isPresented: $showsExporter, document: exportDocument, contentType: .json, defaultFilename: "\(currentWorldName).json") { result in
                if case .failure(let error) = result, (error as NSError).code != NSUserCancelledError {
                    errorMessage = error.localizedDescription
                }
            }
    }

    private var isDeleting: Binding<Bool> {
        Binding(get: { deletingEntry != nil }, set: { if !$0 { deletingEntry = nil } })
    }

    private var hasError: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    private func withDialogs<Content: View>(_ content: Content) -> some View {
        content
            .alert("Renombrar", isPresented: $showsRenameAlert) {
                TextField("Nombre", text: $renameText)
                Button("Cancelar", role: .cancel) {}
                Button("Guardar") { renameBook(to: renameText) }
            }
            .confirmationDialog("¿Borrar entrada?", isPresented: isDeleting, titleVisibility: .visible) {
                Button("Borrar", role: .destructive) {
                    if let entry = deletingEntry {
                        deletingEntry = nil
                        if book.deleteEntry(uid: entry.uid) {
                            saveBook()
                        }
                    }
                }
                Button("Cancelar", role: .cancel) { deletingEntry = nil }
            }
            .alert("Error", isPresented: hasError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
    }

    private func entryRow(_ entry: WorldInfoEditableEntry) -> some View {
        let status = WorldEntryStatus(entry)
        return HStack(spacing: 10) {
            Button {
                var updated = entry
                updated.disable.toggle()
                book.updateEntry(updated)
                saveBook()
            } label: {
                Image(systemName: entry.disable ? "circle" : "checkmark.circle.fill")
                    .foregroundStyle(entry.disable ? Color.secondary : Color.accentColor)
                    .imageScale(.medium)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text(entry.disable ? "Activar" : "Desactivar"))

            Menu {
                ForEach(WorldEntryStatus.allCases, id: \.self) { option in
                    Button(option.title, systemImage: option.symbol) {
                        var updated = entry
                        switch option {
                        case .normal:
                            updated.constant = false
                            updated.vectorized = false
                        case .constant:
                            updated.constant = true
                            updated.vectorized = false
                        case .vectorized:
                            updated.constant = false
                            updated.vectorized = true
                        }
                        book.updateEntry(updated)
                        saveBook()
                    }
                }
            } label: {
                Image(systemName: status.symbol)
                    .font(.footnote)
                    .foregroundStyle(status == .normal ? Color.secondary : Color.accentColor)
                    .frame(width: 22)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text(status.title))

            Button {
                editingEntry = entry
            } label: {
                HStack {
                    Text(entryDisplayTitle(entry))
                        .foregroundStyle(entry.disable ? .secondary : .primary)
                        .lineLimit(1)
                    Spacer()
                    Text("\(entry.order)")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .contextMenu {
            Button("Editar", systemImage: "pencil") { editingEntry = entry }
            Button(entry.constant ? "Quitar constante" : "Constante", systemImage: "pin") {
                var updated = entry
                updated.constant.toggle()
                if updated.constant { updated.vectorized = false }
                book.updateEntry(updated)
                saveBook()
            }
            Button(entry.vectorized ? "Quitar vectorizada" : "Vectorizada", systemImage: "link") {
                var updated = entry
                updated.vectorized.toggle()
                if updated.vectorized { updated.constant = false }
                book.updateEntry(updated)
                saveBook()
            }
            Button(entry.disable ? "Activar" : "Desactivar", systemImage: entry.disable ? "checkmark.circle" : "slash.circle") {
                var updated = entry
                updated.disable.toggle()
                book.updateEntry(updated)
                saveBook()
            }
            Button("Duplicar", systemImage: "doc.on.doc") {
                if book.duplicateEntry(uid: entry.uid) != nil {
                    saveBook()
                }
            }
            Button("Borrar", systemImage: "trash", role: .destructive) {
                deletingEntry = entry
            }
        }
        .swipeActions(edge: .leading) {
            Button("Duplicar", systemImage: "doc.on.doc") {
                if book.duplicateEntry(uid: entry.uid) != nil {
                    saveBook()
                }
            }
            .tint(.blue)
        }
        .swipeActions(edge: .trailing) {
            Button("Borrar", systemImage: "trash", role: .destructive) {
                deletingEntry = entry
            }
        }
    }

    private func entryDisplayTitle(_ entry: WorldInfoEditableEntry) -> String {
        if !entry.comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return entry.comment
        }
        if !entry.key.isEmpty {
            return entry.key.joined(separator: ", ")
        }
        return "#\(entry.uid)"
    }

    private func moveEntries(from offsets: IndexSet, to destination: Int) {
        book.moveEntries(fromOffsets: offsets, toOffset: destination)
        saveBook()
    }

    private func loadBook() async {
        guard let store = app.store else { isLoaded = true; return }
        let target = currentWorldName
        do {
            let loaded = try await Task.detached(priority: .userInitiated) {
                try store.loadWorld(named: target)
            }.value
            book = WorldInfoBook(raw: loaded)
            isLoaded = true
        } catch {
            isLoaded = true
            errorMessage = error.localizedDescription
        }
    }

    private func saveBook() {
        guard let store = app.store else { return }
        let snapshot = book.serialized()
        let name = currentWorldName
        let previous = saveTask
        saveTask = Task {
            _ = await previous?.value
            do {
                try await Task.detached(priority: .userInitiated) {
                    try store.saveWorld(snapshot, named: name)
                }.value
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func renameBook(to rawName: String) {
        guard let store = app.store else { return }
        let sanitized = STFormat.sanitizeFileName(rawName.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !sanitized.isEmpty else {
            errorMessage = DataStoreError.invalidName(rawName).localizedDescription
            return
        }
        let oldName = currentWorldName
        guard oldName != sanitized else { return }
        let snapshot = book.serialized()
        let previous = saveTask
        saveTask = Task {
            _ = await previous?.value
            do {
                try await Task.detached(priority: .userInitiated) {
                    let existing = store.worldNames()
                    if oldName.caseInsensitiveCompare(sanitized) != .orderedSame,
                       existing.contains(where: { $0.caseInsensitiveCompare(sanitized) == .orderedSame }) {
                        throw DataStoreError.alreadyExists(sanitized)
                    }
                    try store.saveWorld(snapshot, named: sanitized)
                    try store.deleteWorld(named: oldName)
                }.value
                currentWorldName = sanitized
                app.updateSettings {
                    WorldInfoSettingsEditor.renameBookReferences(from: oldName, to: sanitized, in: &$0)
                }
                if chat?.metadataValue("world_info")?.stringValue == oldName {
                    chat?.setMetadata("world_info", .string(sanitized))
                }
                if let chat, !chat.isGenerating, chat.character.world == oldName {
                    var charDraft = CharacterEditorDraft(character: chat.character)
                    charDraft.form["world"] = .string(sanitized)
                    if let saved = try? await app.saveCharacter(chat.character, form: charDraft.form, image: nil) {
                        chat.updateCharacter(saved)
                    }
                }
                await onLibraryChanged()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

/// Full-field editor sheet for a single `WorldInfoEditableEntry`.
public struct WorldInfoEntrySheet: View {
    private static let allTriggers = ["normal", "continue", "impersonate", "swipe", "regenerate", "quiet"]

    let app: AppModel
    let original: WorldInfoEditableEntry
    let onSave: (WorldInfoEditableEntry) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft: WorldInfoEditableEntry
    @State private var primaryKeysText: String
    @State private var secondaryKeysText: String
    @State private var orderText: String
    @State private var groupWeightText: String
    @State private var scanDepthText: String
    @State private var confirmsDiscard = false

    public init(app: AppModel, entry: WorldInfoEditableEntry, onSave: @escaping (WorldInfoEditableEntry) -> Void) {
        self.app = app
        self.original = entry
        self.onSave = onSave
        self._draft = State(initialValue: entry)
        self._primaryKeysText = State(initialValue: entry.key.joined(separator: ", "))
        self._secondaryKeysText = State(initialValue: entry.keysecondary.joined(separator: ", "))
        self._orderText = State(initialValue: String(entry.order))
        self._groupWeightText = State(initialValue: String(entry.groupWeight))
        self._scanDepthText = State(initialValue: entry.scanDepth.map(String.init) ?? "")
    }

    private var currentEntry: WorldInfoEditableEntry {
        var resolved = draft
        resolved.key = WorldInfoBook.splitKeywords(primaryKeysText)
        resolved.keysecondary = WorldInfoBook.splitKeywords(secondaryKeysText)
        if let parsedOrder = Int(orderText.trimmingCharacters(in: .whitespacesAndNewlines)),
           parsedOrder != resolved.order {
            resolved.order = min(max(parsedOrder, 0), 9999)
        }
        if let parsedWeight = Int(groupWeightText.trimmingCharacters(in: .whitespacesAndNewlines)),
           parsedWeight != resolved.groupWeight {
            resolved.groupWeight = min(max(parsedWeight, 1), 10000)
        }
        let trimmedScanDepth = scanDepthText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedScanDepth.isEmpty {
            resolved.scanDepth = nil
        } else if let parsedScanDepth = Int(trimmedScanDepth), parsedScanDepth != resolved.scanDepth {
            resolved.scanDepth = min(max(parsedScanDepth, 0), 1000)
        }
        return resolved
    }

    private var hasChanges: Bool {
        currentEntry != original
    }

    public var body: some View {
        NavigationStack {
            Form {
                headerSection
                keysSection
                contentSection
                positionSection
                recursionSection
                groupSection
                timersSection
                overridesSection
                sourcesSection
                filtersSection
            }
            .navigationTitle(draft.comment.isEmpty ? "#\(draft.uid)" : draft.comment)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        if hasChanges { confirmsDiscard = true } else { dismiss() }
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel(Text("Cancelar"))
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        onSave(currentEntry)
                        dismiss()
                    } label: {
                        Image(systemName: "checkmark")
                    }
                    .accessibilityLabel(Text("Guardar"))
                }
            }
            .onChange(of: draft.position) { _, newPosition in
                if newPosition == WorldInfoPosition.atDepth.rawValue {
                    if draft.role == nil { draft.role = 0 }
                } else {
                    draft.role = nil
                }
            }
        }
        .interactiveDismissDisabled(hasChanges)
        .confirmationDialog("¿Descartar los cambios?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button("Descartar", role: .destructive) { dismiss() }
            Button("Seguir editando", role: .cancel) {}
        }
    }

    private var headerSection: some View {
        Section {
            TextField("Título / Memo", text: $draft.comment)
            Toggle("Activa", isOn: Binding(get: { !draft.disable }, set: { draft.disable = !$0 }))
            Picker(selection: statusBinding) {
                ForEach(WorldEntryStatus.allCases, id: \.self) { option in
                    Label(option.title, systemImage: option.symbol).tag(option)
                }
            } label: { HelpLabel("Estado", help: .wiStatus) }
        }
    }

    private var keysSection: some View {
        Section {
            TextField("Claves principales", text: $primaryKeysText, axis: .vertical)
                .lineLimit(1...5)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Toggle(isOn: $draft.selective) { HelpLabel("Selectiva", help: .wiSelective) }
            if draft.selective {
                Picker("Lógica", selection: $draft.selectiveLogic) {
                    Text("AND ANY").tag(WorldInfoLogic.andAny.rawValue)
                    Text("AND ALL").tag(WorldInfoLogic.andAll.rawValue)
                    Text("NOT ALL").tag(WorldInfoLogic.notAll.rawValue)
                    Text("NOT ANY").tag(WorldInfoLogic.notAny.rawValue)
                }
                TextField("Filtro opcional", text: $secondaryKeysText, axis: .vertical)
                    .lineLimit(1...5)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
        } header: {
            HelpLabel("Claves", help: .wiKeys)
        }
    }

    private var contentSection: some View {
        Section("Contenido") {
            TextField("", text: $draft.content, axis: .vertical)
                .lineLimit(6...18)
        }
    }

    private var positionSection: some View {
        Section("Posición y orden") {
            Picker(selection: $draft.position) {
                Text("Antes del personaje").tag(WorldInfoPosition.before.rawValue)
                Text("Después del personaje").tag(WorldInfoPosition.after.rawValue)
                Text("Antes de ejemplos").tag(WorldInfoPosition.examplesTop.rawValue)
                Text("Después de ejemplos").tag(WorldInfoPosition.examplesBottom.rawValue)
                Text("Antes de nota del autor").tag(WorldInfoPosition.authorsNoteTop.rawValue)
                Text("Después de nota del autor").tag(WorldInfoPosition.authorsNoteBottom.rawValue)
                Text("A profundidad").tag(WorldInfoPosition.atDepth.rawValue)
                Text("Outlet").tag(WorldInfoPosition.outlet.rawValue)
            } label: { HelpLabel("Posición", help: .wiPosition) }
            if draft.position == WorldInfoPosition.atDepth.rawValue {
                Stepper(value: $draft.depth, in: 0...9999) {
                    LabeledContent("Profundidad", value: "\(draft.depth)")
                }
                Picker("Rol", selection: roleBinding) {
                    Text("Sistema").tag(0)
                    Text("Usuario").tag(1)
                    Text("Asistente").tag(2)
                }
            }
            if draft.position == WorldInfoPosition.outlet.rawValue {
                LabeledContent("Outlet") {
                    TextField("", text: $draft.outletName)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            LabeledContent {
                TextField("100", text: $orderText)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
            } label: { HelpLabel("Orden", help: .wiOrder) }
            Toggle(isOn: $draft.useProbability) { HelpLabel("Probabilidad", help: .wiProbability) }
            if draft.useProbability {
                Stepper(value: $draft.probability, in: 0...100) {
                    LabeledContent("%", value: "\(draft.probability)%")
                }
            }
        }
    }

    private var recursionSection: some View {
        Section {
            Toggle("Excluir de recursión", isOn: $draft.excludeRecursion)
            Toggle("Evitar recursión", isOn: $draft.preventRecursion)
            Toggle("Retrasar hasta recursión", isOn: $draft.delayUntilRecursion)
            if draft.delayUntilRecursion {
                Stepper(value: recursionLevelBinding, in: 1...100) {
                    LabeledContent("Nivel", value: "\(recursionLevelBinding.wrappedValue)")
                }
            }
            Toggle(isOn: $draft.ignoreBudget) { HelpLabel("Ignorar presupuesto", help: .wiIgnoreBudget) }
        } header: {
            HelpLabel("Recursión", help: .wiRecursion)
        }
    }

    private var groupSection: some View {
        Section {
            LabeledContent("Grupo") {
                TextField("", text: $draft.group)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Toggle("Priorizar", isOn: $draft.groupOverride)
            LabeledContent("Peso") {
                TextField("100", text: $groupWeightText)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
            }
        } header: {
            HelpLabel("Grupo de inclusión", help: .wiInclusionGroup)
        }
    }

    private var timersSection: some View {
        Section {
            Stepper(value: $draft.sticky, in: 0...9999) {
                LabeledContent("Sticky", value: "\(draft.sticky)")
            }
            Stepper(value: $draft.cooldown, in: 0...9999) {
                LabeledContent("Cooldown", value: "\(draft.cooldown)")
            }
            Stepper(value: $draft.delay, in: 0...9999) {
                LabeledContent("Retraso", value: "\(draft.delay)")
            }
        } header: {
            HelpLabel("Temporizadores", help: .wiTimers)
        }
    }

    private var overridesSection: some View {
        Section {
            LabeledContent("Profundidad de escaneo") {
                TextField("Global", text: $scanDepthText)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
            }
            Picker("Mayúsculas", selection: triStateBinding(\.caseSensitive)) {
                ForEach(TriStateOverride.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker("Palabras completas", selection: triStateBinding(\.matchWholeWords)) {
                ForEach(TriStateOverride.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker("Puntuación de grupo", selection: triStateBinding(\.useGroupScoring)) {
                ForEach(TriStateOverride.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        } header: {
            HelpLabel("Anulaciones", help: .wiOverrides)
        }
    }

    private var sourcesSection: some View {
        Section {
            Toggle("Descripción del personaje", isOn: $draft.matchCharacterDescription)
            Toggle("Personalidad", isOn: $draft.matchCharacterPersonality)
            Toggle("Escenario", isOn: $draft.matchScenario)
            Toggle("Descripción de persona", isOn: $draft.matchPersonaDescription)
            Toggle("Nota del personaje", isOn: $draft.matchCharacterDepthPrompt)
            Toggle("Notas del creador", isOn: $draft.matchCreatorNotes)
        } header: {
            HelpLabel("Fuentes adicionales", help: .wiSources)
        }
    }

    private var filtersSection: some View {
        Section {
            NavigationLink {
                CharacterFilterEditor(app: app, filter: $draft.characterFilter)
            } label: {
                LabeledContent("Personajes y etiquetas", value: characterFilterSummary)
            }
            NavigationLink {
                TriggersPicker(triggers: $draft.triggers, allTriggers: Self.allTriggers)
            } label: {
                LabeledContent("Disparadores", value: draft.triggers.isEmpty ? "Todos" : "\(draft.triggers.count)")
            }
            LabeledContent("Automatización") {
                TextField("", text: $draft.automationId)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Toggle("Incluir memo", isOn: $draft.addMemo)
            LabeledContent("UID", value: "\(draft.uid)")
        } header: {
            HelpLabel("Filtros", help: .wiFilters)
        }
    }

    private var statusBinding: Binding<WorldEntryStatus> {
        Binding(
            get: { WorldEntryStatus(draft) },
            set: { status in
                switch status {
                case .normal:
                    draft.constant = false
                    draft.vectorized = false
                case .constant:
                    draft.constant = true
                    draft.vectorized = false
                case .vectorized:
                    draft.constant = false
                    draft.vectorized = true
                }
            }
        )
    }

    private var roleBinding: Binding<Int> {
        Binding(
            get: { draft.role ?? 0 },
            set: { draft.role = $0 }
        )
    }

    private var recursionLevelBinding: Binding<Int> {
        Binding(
            get: { draft.delayUntilRecursionLevel ?? 1 },
            set: { draft.delayUntilRecursionLevel = $0 }
        )
    }

    private func triStateBinding(_ keyPath: WritableKeyPath<WorldInfoEditableEntry, Bool?> & Sendable) -> Binding<TriStateOverride> {
        Binding(
            get: { TriStateOverride(draft[keyPath: keyPath]) },
            set: { draft[keyPath: keyPath] = $0.boolValue }
        )
    }

    private var characterFilterSummary: String {
        guard let filter = draft.characterFilter else { return "Ninguno" }
        let count = filter.names.count + filter.tags.count
        if count == 0 {
            return filter.isExclude ? "Excluir" : "Ninguno"
        }
        return filter.isExclude ? "Excluir (\(count))" : "\(count)"
    }
}

private struct TriggersPicker: View {
    @Binding var triggers: [String]
    let allTriggers: [String]

    var body: some View {
        List(allTriggers, id: \.self) { trigger in
            Button {
                if let index = triggers.firstIndex(of: trigger) {
                    triggers.remove(at: index)
                } else {
                    triggers.append(trigger)
                }
            } label: {
                HStack {
                    Text(trigger.capitalized).foregroundStyle(.primary)
                    Spacer()
                    if triggers.contains(trigger) {
                        Image(systemName: "checkmark").foregroundStyle(.tint)
                    }
                }
            }
        }
        .navigationTitle("Disparadores")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct CharacterFilterEditor: View {
    let app: AppModel
    @Binding var filter: WorldInfoCharacterFilter?

    private var current: WorldInfoCharacterFilter {
        filter ?? WorldInfoCharacterFilter()
    }

    private var tagItems: [(id: String, name: String)] {
        (app.settings["tags"]?.arrayValue ?? []).compactMap { item in
            guard let idValue = item["id"], !idValue.isNull else { return nil }
            let id = idValue.jsString
            guard !id.isEmpty, let name = item["name"]?.stringValue else { return nil }
            return (id, name)
        }
    }

    var body: some View {
        List {
            Section {
                Toggle("Excluir seleccionados", isOn: Binding(
                    get: { current.isExclude },
                    set: { isExclude in
                        var next = current
                        next.isExclude = isExclude
                        filter = next
                    }
                ))
            }

            Section("Personajes") {
                ForEach(app.characters, id: \.avatar) { character in
                    let fileName = GenerationPlanner.fileName(of: character.avatar)
                    let isSelected = current.names.contains(fileName)
                    Button {
                        var next = current
                        if let index = next.names.firstIndex(of: fileName) {
                            next.names.remove(at: index)
                        } else {
                            next.names.append(fileName)
                        }
                        filter = next
                    } label: {
                        HStack {
                            Text(character.name).foregroundStyle(.primary)
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark").foregroundStyle(.tint)
                            }
                        }
                    }
                }
            }

            if !tagItems.isEmpty {
                Section("Etiquetas") {
                    ForEach(tagItems, id: \.id) { tag in
                        let isSelected = current.tags.contains(tag.id)
                        Button {
                            var next = current
                            if let index = next.tags.firstIndex(of: tag.id) {
                                next.tags.remove(at: index)
                            } else {
                                next.tags.append(tag.id)
                            }
                            filter = next
                        } label: {
                            HStack {
                                Text(tag.name).foregroundStyle(.primary)
                                Spacer()
                                if isSelected {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Personajes y etiquetas")
        .navigationBarTitleDisplayMode(.inline)
    }
}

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
