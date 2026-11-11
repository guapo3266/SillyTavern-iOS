import Foundation
import STCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private enum SidebarMode: Hashable {
    case characters
    case groups
}

/// The app: characters or groups beside (or before) the open chat.
public struct RootView: View {
    @State private var app: AppModel
    @State private var sidebarMode: SidebarMode = .characters
    @State private var selection: String?
    @State private var current: ChatModel?
    @State private var chats: [String: ChatModel] = [:]
    @State private var groupChats: [String: ChatModel] = [:]
    /// Open chats, least recent first ("c:" + avatar, "g:" + group id).
    @State private var recentChatKeys: [String] = []
    @State private var compactColumn = NavigationSplitViewColumn.sidebar
    @State private var showsSettings = false
    @State private var showsPersonas = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var editor: CharacterEditorTarget?
    @State private var tagTarget: TagManagerTarget?
    @State private var showsImporter = false
    @State private var showsSillyTavernImport = false
    @State private var showsExporter = false
    @State private var exportTarget: CharacterExportTarget?
    @State private var deletingCharacter: TavernCharacter?
    @State private var selectedTagIDs: Set<String> = []
    @State private var favoritesOnly = false
    @State private var search = ""

    public init() { _app = State(initialValue: AppModel()) }
    public init(app: AppModel) { _app = State(initialValue: app) }

    public var body: some View {
        let filterTags = app.tagLibrary.filterTags(for: app.characters)

        NavigationSplitView(preferredCompactColumn: $compactColumn) {
            Group {
                switch sidebarMode {
                case .characters:
                    CharacterGrid(
                        app: app,
                        selected: selection,
                        search: search,
                        selectedTagIDs: $selectedTagIDs,
                        favoritesOnly: $favoritesOnly,
                        isGenerating: { chats[$0]?.isGenerating == true },
                        onEdit: { editor = CharacterEditorTarget(character: $0) },
                        onTags: { tagTarget = TagManagerTarget(character: $0) },
                        onDuplicate: { duplicateCharacter($0) },
                        onExportPNG: { exportCharacter($0, as: .png) },
                        onExportJSON: { exportCharacter($0, as: .json) },
                        onDelete: { deletingCharacter = $0 },
                        onCreate: { editor = CharacterEditorTarget(character: nil) },
                        onImport: { showsImporter = true },
                        onImportSillyTavern: { showsSillyTavernImport = true }
                    ) { avatar in
                        selection = avatar
                        open(avatar)
                    }
                    .navigationTitle("Personajes")
                    .navigationBarTitleDisplayMode(.inline)
                    .searchable(text: $search)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Menu {
                                Section("Ordenar") {
                                    Picker(selection: Binding(
                                        get: { app.characterSort },
                                        set: { app.setCharacterSort($0) }
                                    )) {
                                        Label("Recientes", systemImage: "clock").tag(CharacterSort.recent)
                                        Label("Nombre", systemImage: "textformat").tag(CharacterSort.name)
                                        Label("Añadidos", systemImage: "calendar.badge.plus").tag(CharacterSort.added)
                                    } label: {
                                        EmptyView()
                                    }
                                    .pickerStyle(.inline)
                                }
                                Toggle("Favoritos", systemImage: "star", isOn: $favoritesOnly)
                                if !filterTags.isEmpty {
                                    Section("Etiquetas") {
                                        ForEach(filterTags) { tag in
                                            Button {
                                                if selectedTagIDs.contains(tag.id) {
                                                    selectedTagIDs.remove(tag.id)
                                                } else {
                                                    selectedTagIDs.insert(tag.id)
                                                }
                                            } label: {
                                                if selectedTagIDs.contains(tag.id) {
                                                    Label(tag.name, systemImage: "checkmark")
                                                } else {
                                                    Text(tag.name)
                                                }
                                            }
                                        }
                                    }
                                }
                                if favoritesOnly || !selectedTagIDs.isEmpty {
                                    Button("Limpiar filtros", systemImage: "xmark.circle") {
                                        favoritesOnly = false
                                        selectedTagIDs.removeAll()
                                    }
                                }
                                Divider()
                                Button("Gestionar etiquetas", systemImage: "tag") {
                                    tagTarget = TagManagerTarget(character: nil)
                                }
                            } label: {
                                let active = favoritesOnly || !selectedTagIDs.isEmpty
                                Image(systemName: active ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                            }
                            .accessibilityLabel(Text("Ordenar y filtrar"))
                            .disabled(!app.isReady)
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button { showsPersonas = true } label: { Image(systemName: "person.crop.circle") }
                                .accessibilityLabel(Text("Personas"))
                                .disabled(!app.isReady)
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Menu {
                                Button("Nuevo personaje", systemImage: "person.crop.rectangle.badge.plus") {
                                    editor = CharacterEditorTarget(character: nil)
                                }
                                Button("Importar", systemImage: "square.and.arrow.down") { showsImporter = true }
                                Button("Importar desde SillyTavern", systemImage: "square.and.arrow.down.on.square") {
                                    showsSillyTavernImport = true
                                }
                            } label: {
                                if app.isWritingCharacter { ProgressView() } else { Image(systemName: "plus") }
                            }
                            .accessibilityLabel(Text("Añadir personaje"))
                            .disabled(!app.isReady || app.isWritingCharacter)
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button { showsSettings = true } label: { Image(systemName: "gearshape") }
                                .accessibilityLabel(Text("Ajustes"))
                        }
                    }

                case .groups:
                    GroupsScreen(app: app) { group in
                        openGroup(group)
                    }
                    .id(app.reloadGeneration)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button { showsSettings = true } label: { Image(systemName: "gearshape") }
                                .accessibilityLabel(Text("Ajustes"))
                        }
                    }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                Picker("", selection: $sidebarMode) {
                    Text("Personajes").tag(SidebarMode.characters)
                    Text("Grupos").tag(SidebarMode.groups)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal)
                .padding(.vertical, 6)
                .background(.bar)
            }
            .overlay {
                if !app.isReady {
                    ProgressView()
                }
            }
        } detail: {
            if let current {
                NavigationStack {
                    ChatScreen(model: current)
                }
                .id(current.group.map { "group:\($0.id)" } ?? current.character.avatar)
            } else {
                Image(systemName: "bubble.left.and.text.bubble.right")
                    .font(.system(size: 56))
                    .foregroundStyle(.quaternary)
            }
        }
        .sheet(isPresented: $showsSettings) {
            SettingsSheet(app: app, chat: current)
        }
        .sheet(isPresented: $showsPersonas) {
            NavigationStack {
                PersonasScreen(app: app, chat: current) { showsPersonas = false }
            }
        }
        .sheet(item: $tagTarget) { target in
            NavigationStack {
                TagManagerSheet(app: app, character: target.character)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { Task { await app.flushSettings() } }
        }
        .sheet(item: $editor) { target in
            CharacterEditorSheet(app: app, character: target.character) { saved in
                if target.character == nil {
                    selection = saved.avatar
                    open(saved.avatar)
                }
            }
        }
        .sheet(isPresented: $showsSillyTavernImport) {
            SillyTavernImportSheet(app: app)
        }
        .fileImporter(isPresented: $showsImporter, allowedContentTypes: [.png, .json], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                Task { await app.importCharacters(from: urls) }
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { app.errorMessage = error.localizedDescription }
            }
        }
        .fileExporter(
            isPresented: $showsExporter,
            document: exportTarget?.document,
            contentType: exportTarget?.contentType ?? .json,
            defaultFilename: exportTarget?.filename ?? "character"
        ) { result in
            if case .failure(let error) = result, (error as NSError).code != NSUserCancelledError {
                app.errorMessage = error.localizedDescription
            }
            exportTarget = nil
        }
        .confirmationDialog(
            "¿Borrar «\(deletingCharacter?.name ?? "")»?",
            isPresented: Binding(get: { deletingCharacter != nil }, set: { if !$0 { deletingCharacter = nil } }),
            titleVisibility: .visible
        ) {
            Button("Borrar personaje y chats", role: .destructive) {
                deleteTargetCharacter(deleteChats: true)
            }
            Button("Mantener chats", role: .destructive) {
                deleteTargetCharacter(deleteChats: false)
            }
            Button("Cancelar", role: .cancel) { deletingCharacter = nil }
        }
        .onChange(of: app.characters) { _, characters in
            let byAvatar = Dictionary(characters.map { ($0.avatar, $0) }, uniquingKeysWith: { first, _ in first })
            for (avatar, model) in chats {
                if let updated = byAvatar[avatar] {
                    model.updateCharacter(updated)
                } else {
                    chats.removeValue(forKey: avatar)
                }
            }
            for model in groupChats.values {
                model.invalidateDisplayCache()
            }
            if let active = current, !active.isGroup, byAvatar[active.character.avatar] == nil {
                current = nil
            }
            if let selected = selection, !selected.hasPrefix("group:"), byAvatar[selected] == nil {
                selection = nil
            }
        }
        .onChange(of: app.groups) { _, groups in
            // Group ids come from the files' contents, which a copied file can repeat.
            let byID = Dictionary(groups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for (id, model) in groupChats {
                if let updated = byID[id] {
                    model.updateGroup(updated)
                } else {
                    model.stop()
                    groupChats.removeValue(forKey: id)
                }
            }
            if let activeGroupID = current?.group?.id, byID[activeGroupID] == nil {
                current = nil
            }
            if let selected = selection, selected.hasPrefix("group:") {
                let id = String(selected.dropFirst("group:".count))
                if byID[id] == nil {
                    selection = nil
                }
            }
        }
        .onChange(of: app.reloadGeneration) { _, _ in
            let activeCharacterAvatar = current?.isGroup == false ? current?.character.avatar : nil
            let activeGroupID = current?.group?.id
            // These copies predate the reload and no longer save: stop what
            // they are still generating instead of paying for it.
            for model in Array(chats.values) + Array(groupChats.values) where model.isGenerating {
                model.stop()
            }
            chats.removeAll()
            groupChats.removeAll()
            current = nil
            if let avatar = activeCharacterAvatar, app.characters.contains(where: { $0.avatar == avatar }) {
                selection = avatar
                open(avatar)
            } else if let groupID = activeGroupID, let group = app.groups.first(where: { $0.id == groupID }) {
                openGroup(group)
            } else {
                selection = nil
            }
        }
        .onChange(of: app.settings["tags"]) { _, _ in
            let valid = Set(app.tagLibrary.tags.map(\.id))
            selectedTagIDs.formIntersection(valid)
        }
        .onChange(of: app.requestedCharacterAvatar) { _, avatar in
            guard let avatar, app.characters.contains(where: { $0.avatar == avatar }) else { return }
            sidebarMode = .characters
            selection = avatar
            open(avatar)
            app.clearRequestedCharacterSelection()
        }
        .alert(Text("Error"), isPresented: Binding(get: { app.errorMessage != nil }, set: { if !$0 { app.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(app.errorMessage ?? "")
        }
    }

    private func duplicateCharacter(_ character: TavernCharacter) {
        Task {
            do {
                _ = try await app.duplicateCharacter(character)
            } catch {
                app.errorMessage = error.localizedDescription
            }
        }
    }

    private func exportCharacter(_ character: TavernCharacter, as type: UTType) {
        Task {
            do {
                let data = type == .png
                    ? try await app.exportCharacterPNG(character)
                    : try await app.exportCharacterJSON(character)
                let stem = URL(fileURLWithPath: character.avatar).deletingPathExtension().lastPathComponent
                let clean = STFormat.sanitizeFileName(character.name)
                let filename = clean.isEmpty ? (stem.isEmpty ? "character" : stem) : clean
                exportTarget = CharacterExportTarget(
                    document: CharacterExportDocument(data: data),
                    filename: filename,
                    contentType: type
                )
                showsExporter = true
            } catch {
                app.errorMessage = error.localizedDescription
            }
        }
    }

    private func deleteTargetCharacter(deleteChats: Bool) {
        guard let character = deletingCharacter else { return }
        deletingCharacter = nil
        let avatar = character.avatar
        Task {
            do {
                try await app.deleteCharacter(character, deleteChats: deleteChats)
                chats.removeValue(forKey: avatar)
                if let active = current, !active.isGroup, active.character.avatar == avatar {
                    current = nil
                }
                if selection == avatar {
                    selection = nil
                    compactColumn = .sidebar
                }
            } catch {
                app.errorMessage = error.localizedDescription
            }
        }
    }

    private func open(_ avatar: String?) {
        guard let avatar else {
            current = nil
            return
        }
        if let existing = chats[avatar] {
            current = existing
        } else if let character = app.characters.first(where: { $0.avatar == avatar }) {
            let model = ChatModel(app: app, character: character)
            chats[avatar] = model
            current = model
        }
        current?.activatePersona()
        compactColumn = .detail
        keepRecentChats(opening: "c:" + avatar)
    }

    private func openGroup(_ group: TavernGroup) {
        guard !app.removedGroupIDs.contains(group.id) else { return }
        app.upsertGroupInMemory(group)
        selection = "group:\(group.id)"
        if let existing = groupChats[group.id] {
            existing.updateGroup(group)
            current = existing
        } else {
            let model = ChatModel(app: app, group: group)
            groupChats[group.id] = model
            current = model
        }
        current?.activatePersona()
        compactColumn = .detail
        keepRecentChats(opening: "g:" + group.id)
    }

    /// Open chats stay loaded so a reply can finish while another chat is on
    /// screen, but each holds its whole history: past a few, the least recent
    /// idle ones without unsent text are let go (they reload from disk when
    /// opened again).
    private func keepRecentChats(opening key: String) {
        let limit = 4
        recentChatKeys.removeAll { $0 == key }
        recentChatKeys.append(key)
        var excess = chats.count + groupChats.count - limit
        for candidate in recentChatKeys where excess > 0 {
            let id = String(candidate.dropFirst(2))
            let isGroup = candidate.hasPrefix("g:")
            guard let model = isGroup ? groupChats[id] : chats[id] else {
                recentChatKeys.removeAll { $0 == candidate }
                continue
            }
            // Not the visible chat, one still at work, or one holding a draft
            // or attachments: those live only in memory.
            guard model !== current, !model.isGenerating, !model.isExecutingScript, !model.isSummarizing,
                  model.draft.isEmpty, model.pendingAttachments.isEmpty else { continue }
            if isGroup {
                groupChats.removeValue(forKey: id)
            } else {
                chats.removeValue(forKey: id)
            }
            recentChatKeys.removeAll { $0 == candidate }
            excess -= 1
        }
    }
}

private struct CharacterEditorTarget: Identifiable {
    let character: TavernCharacter?
    var id: String { character?.avatar ?? "new-character" }
}

private struct TagManagerTarget: Identifiable {
    let character: TavernCharacter?
    var id: String { character?.avatar ?? "all-tags" }
}

private struct CharacterExportTarget {
    let document: CharacterExportDocument
    let filename: String
    let contentType: UTType
}

private struct CharacterExportDocument: FileDocument, Sendable {
    static let readableContentTypes: [UTType] = [.png, .json]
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

/// Characters as a grid of portraits.
struct CharacterGrid: View {
    let app: AppModel
    let selected: String?
    let search: String
    @Binding var selectedTagIDs: Set<String>
    @Binding var favoritesOnly: Bool
    let isGenerating: (String) -> Bool
    let onEdit: (TavernCharacter) -> Void
    let onTags: (TavernCharacter?) -> Void
    let onDuplicate: (TavernCharacter) -> Void
    let onExportPNG: (TavernCharacter) -> Void
    let onExportJSON: (TavernCharacter) -> Void
    let onDelete: (TavernCharacter) -> Void
    let onCreate: () -> Void
    let onImport: () -> Void
    let onImportSillyTavern: () -> Void
    let onSelect: (String) -> Void

    private var tagLibrary: TagLibrary { app.tagLibrary }
    private var filterTags: [TavernTag] { tagLibrary.filterTags(for: app.characters) }

    private var characters: [TavernCharacter] {
        let validIDs = Set(tagLibrary.tags.map(\.id))
        let activeTags = selectedTagIDs.intersection(validIDs)
        let tagged = app.sortedCharacters(
            tagLibrary.filterCharacters(app.characters, matchingTagIDs: activeTags, favoritesOnly: favoritesOnly)
        )
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return tagged }
        // Decode the tag list once per search, not once per character
        // (`tagNames(for:)` decodes every tag on each call).
        let library = tagLibrary
        let namesByID = Dictionary(library.tags.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        return tagged.filter { character in
            character.name.localizedStandardContains(query)
                || character.tags.contains { $0.localizedStandardContains(query) }
                || library.tagIDs(for: character.avatar).contains { namesByID[$0]?.localizedStandardContains(query) == true }
        }
    }

    var body: some View {
        // Filtered and sorted once per render.
        let characters = self.characters
        ScrollView {
            if !filterTags.isEmpty || favoritesOnly || !selectedTagIDs.isEmpty {
                filterBar
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 190), spacing: 12)], spacing: 12) {
                ForEach(characters, id: \.avatar) { character in
                    Button {
                        onSelect(character.avatar)
                    } label: {
                        CharacterCard(
                            url: app.avatarURL(for: character),
                            name: character.name,
                            revision: app.avatarRevisions[character.avatar, default: 0],
                            isSelected: selected == character.avatar,
                            isFavorite: character.isFavorite,
                            isGenerating: isGenerating(character.avatar)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("character.\(character.avatar)")
                    .contextMenu {
                        Button("Editar", systemImage: "pencil") { onEdit(character) }
                            .disabled(isGenerating(character.avatar) || app.isWritingCharacter)
                        Button("Etiquetas", systemImage: "tag") { onTags(character) }
                        Button("Duplicar", systemImage: "plus.square.on.square") { onDuplicate(character) }
                            .disabled(app.isWritingCharacter)
                        Divider()
                        Button("Exportar PNG", systemImage: "photo") { onExportPNG(character) }
                        Button("Exportar JSON", systemImage: "doc.text") { onExportJSON(character) }
                        Divider()
                        Button("Borrar", systemImage: "trash", role: .destructive) { onDelete(character) }
                            .disabled(isGenerating(character.avatar) || app.isWritingCharacter)
                    }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 12)
        }
        .overlay {
            if app.isReady, app.characters.isEmpty {
                LibraryWelcome(onImportSillyTavern: onImportSillyTavern, onImport: onImport, onCreate: onCreate)
            } else if app.isReady, characters.isEmpty {
                if !search.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else if favoritesOnly || !selectedTagIDs.isEmpty {
                    ContentUnavailableView("Sin personajes", systemImage: "tag")
                }
            }
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button {
                    favoritesOnly.toggle()
                } label: {
                    Image(systemName: favoritesOnly ? "star.fill" : "star")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .foregroundStyle(favoritesOnly ? Color.white : Color.primary)
                        .background(favoritesOnly ? Color.accentColor : Color(uiColor: .secondarySystemFill), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Favoritos"))

                ForEach(filterTags) { tag in
                    let isSelected = selectedTagIDs.contains(tag.id)
                    Button {
                        if isSelected {
                            selectedTagIDs.remove(tag.id)
                        } else {
                            selectedTagIDs.insert(tag.id)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            if let raw = tag.color, let color = ThemeColor(cssString: raw) {
                                Circle()
                                    .fill(Color(color))
                                    .frame(width: 7, height: 7)
                            }
                            Text(tag.name)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .background(isSelected ? Color.accentColor : Color(uiColor: .secondarySystemFill), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                if favoritesOnly || !selectedTagIDs.isEmpty {
                    Button {
                        favoritesOnly = false
                        selectedTagIDs.removeAll()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Limpiar filtros"))
                }
            }
            .padding(.horizontal)
            .padding(.top, 8)
        }
    }
}

/// A character in the library: its card picture in portrait, the name on a shade.
struct CharacterCard: View {
    let url: URL?
    let name: String
    let revision: Int
    let isSelected: Bool
    let isFavorite: Bool
    let isGenerating: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        PortraitImage(url: url, revision: revision)
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay(alignment: .bottomLeading) {
                Text(name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 9)
                    .padding(.top, 30)
                    .padding(.bottom, 8)
                    .background(
                        LinearGradient(colors: [.clear, .black.opacity(0.78)], startPoint: .top, endPoint: .bottom)
                    )
            }
            .overlay(alignment: .topTrailing) {
                if isFavorite {
                    Image(systemName: "star.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.yellow)
                        .padding(6)
                        .background(.ultraThinMaterial, in: Circle())
                        .padding(6)
                }
            }
            .overlay(alignment: .topLeading) {
                if isGenerating {
                    ProgressView()
                        .controlSize(.small)
                        .padding(6)
                        .background(.ultraThinMaterial, in: Circle())
                        .padding(6)
                }
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(Color.accentColor, lineWidth: isSelected ? 3 : 0)
            }
            .contentShape(shape)
    }
}

/// The library with no characters yet: the logo and the ways to bring some in.
struct LibraryWelcome: View {
    let onImportSillyTavern: () -> Void
    let onImport: () -> Void
    let onCreate: () -> Void

    var body: some View {
        VStack(spacing: 28) {
            Image("Logo")
                .resizable()
                .scaledToFit()
                .frame(width: 84)
                .padding(20)
                .background(Color("LaunchBackground"), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                .accessibilityHidden(true)
            VStack(spacing: 12) {
                Button(action: onImportSillyTavern) {
                    Label("Importar desde SillyTavern", systemImage: "square.and.arrow.down.on.square")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                Button(action: onImport) {
                    Label("Importar tarjeta", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                Button(action: onCreate) {
                    Label("Nuevo personaje", systemImage: "person.crop.rectangle.badge.plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
            }
            .controlSize(.large)
            .frame(maxWidth: 320)
        }
        .padding(32)
    }
}
