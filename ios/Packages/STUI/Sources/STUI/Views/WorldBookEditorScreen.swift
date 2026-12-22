import Foundation
import STCore
import SwiftUI
import UniformTypeIdentifiers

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
    /// Entries and names of inclusion groups that look like categories
    /// (`WorldInfoBook.categoryLikeGroups`): only one of each group is sent.
    @State private var categoryGroupEntries: Set<Int> = []
    @State private var categoryGroups: [String] = []
    @State private var showsCategoryGroups = false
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
        .obsidianFormStyle()
        .navigationTitle(currentWorldName)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .automatic))
        .toolbar { toolbarContent }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if canReorder {
            ToolbarItem(placement: .topBarTrailing) {
                EditButton()
            }
        }
        if !categoryGroups.isEmpty {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showsCategoryGroups = true
                } label: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                .accessibilityLabel(Text("Grupos usados como categoría"))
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
                let decoded = updated.entries
                decodedEntries = decoded
                let groups = WorldInfoBook.categoryLikeGroups(in: decoded)
                categoryGroups = groups.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                categoryGroupEntries = WorldInfoBook.entryUIDs(in: decoded, groups: groups)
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
            .confirmationDialog("Solo entra una entrada por grupo", isPresented: $showsCategoryGroups, titleVisibility: .visible) {
                Button("Quitar de esos grupos") {
                    if book.removeCategoryLikeGroups() > 0 {
                        saveBook()
                    }
                }
                Button("Cancelar", role: .cancel) {}
            } message: {
                Text("\(categoryGroupEntries.count) entradas comparten un grupo como si fuera una categoría (\(categoryGroups.joined(separator: ", "))). En cada mensaje solo entra una de cada grupo.")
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
                    if categoryGroupEntries.contains(entry.uid) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .accessibilityLabel(Text("Grupo usado como categoría"))
                    }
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
