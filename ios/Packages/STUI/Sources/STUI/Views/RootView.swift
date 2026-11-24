import Foundation
import STCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private enum AppTab: Hashable {
    case home
    case chats
    case profile
}

private enum HomeFilter: Hashable {
    case all
    case favorites
    case groups
}

private enum ChatRoute: Hashable {
    case character(String)
    case group(String)
}

/// The app: 3-tab obsidian shell (Inicio, Chats, Perfil) with full-screen chats.
public struct RootView: View {
    @State private var app: AppModel
    @State private var selectedTab: AppTab = .home
    @State private var homePath: [ChatRoute] = []
    @State private var chatsPath: [ChatRoute] = []
    @State private var current: ChatModel?
    @State private var chats: [String: ChatModel] = [:]
    @State private var groupChats: [String: ChatModel] = [:]
    /// Open chats, least recent first ("c:" + avatar, "g:" + group id).
    @State private var recentChatKeys: [String] = []
    @Environment(\.scenePhase) private var scenePhase

    @State private var activeFilter: HomeFilter = .all
    @State private var selectedTagIDs: Set<String> = []
    @State private var homeSearch = ""
    @State private var chatsSearch = ""

    @State private var editor: CharacterEditorTarget?
    @State private var groupEditor: GroupEditorTarget?
    @State private var tagTarget: TagManagerTarget?
    @State private var showsImporter = false
    @State private var showsSillyTavernImport = false
    @State private var showsExporter = false
    @State private var exportTarget: CharacterExportTarget?
    @State private var deletingCharacter: TavernCharacter?
    @State private var deletingGroup: TavernGroup?

    public init() { _app = State(initialValue: AppModel()) }
    public init(app: AppModel) { _app = State(initialValue: app) }

    public var body: some View {
        dialogsShell
            .onChange(of: selectedTab) { _, tab in
                syncActiveChat(for: tab)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { Task { await app.flushSettings() } }
            }
            .onChange(of: app.characters) { _, characters in
                handleCharactersChanged(characters)
            }
            .onChange(of: app.groups) { _, groups in
                handleGroupsChanged(groups)
            }
            .onChange(of: app.reloadGeneration) { _, _ in
                handleReloadGenerationChanged()
            }
            .onChange(of: app.settings["tags"]) { _, _ in
                let valid = Set(app.tagLibrary.tags.map(\.id))
                selectedTagIDs.formIntersection(valid)
            }
            .onChange(of: app.requestedCharacterAvatar) { _, avatar in
                guard let avatar, app.characters.contains(where: { $0.avatar == avatar }) else { return }
                selectedTab = .home
                openCharacter(avatar, in: .home)
                app.clearRequestedCharacterSelection()
            }
    }

    private var tabShell: some View {
        TabView(selection: $selectedTab) {
            Tab("Inicio", systemImage: "square.grid.2x2", value: AppTab.home) {
                NavigationStack(path: $homePath) {
                    homeScreen
                        .navigationDestination(for: ChatRoute.self) { route in
                            chatDestination(for: route)
                        }
                }
            }

            Tab("Chats", systemImage: "bubble.left.and.bubble.right", value: AppTab.chats) {
                NavigationStack(path: $chatsPath) {
                    chatsScreen
                        .navigationDestination(for: ChatRoute.self) { route in
                            chatDestination(for: route)
                        }
                }
            }

            Tab("Perfil", systemImage: "person.crop.circle", value: AppTab.profile) {
                NavigationStack {
                    ProfileScreen(app: app, chat: current)
                }
            }
        }
        .preferredColorScheme(app.appColorScheme.preferredColorScheme)
        .background {
            WindowAppearanceBridge(style: app.appColorScheme.uiInterfaceStyle)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
    }

    private var sheetsShell: some View {
        tabShell
            .sheet(item: $editor) { target in
                CharacterEditorSheet(app: app, character: target.character) { saved in
                    if target.character == nil {
                        openCharacter(saved.avatar, in: selectedTab == .chats ? .chats : .home)
                    }
                }
                .preferredColorScheme(app.appColorScheme.preferredColorScheme)
            }
            .sheet(item: $groupEditor) { target in
                GroupEditorSheet(app: app, group: target.group) { saved in
                    app.upsertGroupInMemory(saved)
                    if target.group == nil {
                        openGroup(saved, in: selectedTab == .chats ? .chats : .home)
                    }
                }
                .preferredColorScheme(app.appColorScheme.preferredColorScheme)
            }
            .sheet(item: $tagTarget) { target in
                NavigationStack {
                    TagManagerSheet(app: app, character: target.character)
                }
                .preferredColorScheme(app.appColorScheme.preferredColorScheme)
            }
            .sheet(isPresented: $showsSillyTavernImport) {
                SillyTavernImportSheet(app: app)
                    .preferredColorScheme(app.appColorScheme.preferredColorScheme)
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
    }

    private var dialogsShell: some View {
        sheetsShell
            .confirmationDialog(
                "¿Borrar «\(deletingCharacter?.name ?? "")»?",
                isPresented: isDeletingCharacter,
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
            .confirmationDialog(
                "¿Borrar «\(deletingGroup?.name ?? "")»?",
                isPresented: isDeletingGroup,
                titleVisibility: .visible
            ) {
                Button("Borrar grupo y chats", role: .destructive) {
                    deleteTargetGroup(deleteChats: true)
                }
                Button("Borrar solo grupo", role: .destructive) {
                    deleteTargetGroup(deleteChats: false)
                }
                Button("Cancelar", role: .cancel) { deletingGroup = nil }
            }
            .alert(Text("Error"), isPresented: isShowingError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(app.errorMessage ?? "")
            }
    }

    private var isDeletingCharacter: Binding<Bool> {
        Binding(
            get: { deletingCharacter != nil },
            set: { presented in if !presented { deletingCharacter = nil } }
        )
    }

    private var isDeletingGroup: Binding<Bool> {
        Binding(
            get: { deletingGroup != nil },
            set: { presented in if !presented { deletingGroup = nil } }
        )
    }

    private var isShowingError: Binding<Bool> {
        Binding(
            get: { app.errorMessage != nil },
            set: { presented in if !presented { app.errorMessage = nil } }
        )
    }

    private func handleCharactersChanged(_ characters: [TavernCharacter]) {
        let byAvatar = Dictionary(characters.map { ($0.avatar, $0) }, uniquingKeysWith: { first, _ in first })
        for (avatar, model) in chats {
            if let updated = byAvatar[avatar] {
                model.updateCharacter(updated)
            } else {
                model.stop()
                chats.removeValue(forKey: avatar)
            }
        }
        for model in groupChats.values {
            model.invalidateDisplayCache()
        }
        homePath.removeAll { route in
            if case .character(let avatar) = route { return byAvatar[avatar] == nil }
            return false
        }
        chatsPath.removeAll { route in
            if case .character(let avatar) = route { return byAvatar[avatar] == nil }
            return false
        }
        if let active = current, !active.isGroup, byAvatar[active.character.avatar] == nil {
            current = nil
        }
    }

    private func handleGroupsChanged(_ groups: [TavernGroup]) {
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
        homePath.removeAll { route in
            if case .group(let id) = route { return byID[id] == nil }
            return false
        }
        chatsPath.removeAll { route in
            if case .group(let id) = route { return byID[id] == nil }
            return false
        }
        if let activeGroupID = current?.group?.id, byID[activeGroupID] == nil {
            current = nil
        }
    }

    private func handleReloadGenerationChanged() {
        let activeRoute: ChatRoute?
        if let active = current {
            activeRoute = active.group.map { .group($0.id) } ?? .character(active.character.avatar)
        } else {
            activeRoute = nil
        }
        let wasShowingChat = !homePath.isEmpty || !chatsPath.isEmpty
        let restoreTab: AppTab = !chatsPath.isEmpty ? .chats : .home
        // These copies predate the reload and no longer save: stop what
        // they are still generating instead of paying for it.
        for model in Array(chats.values) + Array(groupChats.values) where model.isGenerating {
            model.stop()
        }
        chats.removeAll()
        groupChats.removeAll()
        current = nil
        homePath.removeAll()
        chatsPath.removeAll()
        guard wasShowingChat, let activeRoute else { return }
        switch activeRoute {
        case .character(let avatar):
            if app.characters.contains(where: { $0.avatar == avatar }) {
                openCharacter(avatar, in: restoreTab)
            }
        case .group(let id):
            if let group = app.groups.first(where: { $0.id == id }) {
                openGroup(group, in: restoreTab)
            }
        }
    }

    // MARK: Tab 1 — Inicio

    private var homeScreen: some View {
        HomeFeedView(
            app: app,
            chats: chats,
            groupChats: groupChats,
            search: homeSearch,
            activeFilter: $activeFilter,
            selectedTagIDs: $selectedTagIDs,
            onSelectCharacter: { openCharacter($0, in: .home) },
            onSelectGroup: { openGroup($0, in: .home) },
            onEditCharacter: { editor = CharacterEditorTarget(character: $0) },
            onTagsCharacter: { tagTarget = TagManagerTarget(character: $0) },
            onDuplicateCharacter: { duplicateCharacter($0) },
            onExportPNG: { exportCharacter($0, as: .png) },
            onExportJSON: { exportCharacter($0, as: .json) },
            onDeleteCharacter: { deletingCharacter = $0 },
            onCreateCharacter: { editor = CharacterEditorTarget(character: nil) },
            onImport: { showsImporter = true },
            onImportSillyTavern: { showsSillyTavernImport = true },
            onCreateGroup: { groupEditor = GroupEditorTarget(group: nil) },
            onEditGroup: { groupEditor = GroupEditorTarget(group: $0) },
            onToggleFavoriteGroup: { toggleFavoriteGroup($0) },
            onDuplicateGroup: { duplicateGroup($0) },
            onDeleteGroup: { deletingGroup = $0 }
        )
        .navigationTitle("Inicio")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $homeSearch, prompt: "Personajes y grupos")
        .task {
            if app.isReady, app.chatPreviews.isEmpty {
                await app.refreshChatPreviews()
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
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
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .accessibilityLabel(Text("Ordenar"))
                .disabled(!app.isReady)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Nuevo personaje", systemImage: "person.crop.rectangle.badge.plus") {
                        editor = CharacterEditorTarget(character: nil)
                    }
                    Button("Nuevo grupo", systemImage: "person.3") {
                        groupEditor = GroupEditorTarget(group: nil)
                    }
                    Divider()
                    Button("Importar tarjeta", systemImage: "square.and.arrow.down") { showsImporter = true }
                    Button("Importar desde SillyTavern", systemImage: "square.and.arrow.down.on.square") {
                        showsSillyTavernImport = true
                    }
                } label: {
                    if app.isWritingCharacter { ProgressView() } else { Image(systemName: "plus") }
                }
                .accessibilityLabel(Text("Crear o importar"))
                .disabled(!app.isReady || app.isWritingCharacter)
            }
        }
        .overlay {
            if !app.isReady {
                ProgressView()
            }
        }
    }

    // MARK: Tab 2 — Chats

    private var chatsScreen: some View {
        ChatsFeedView(
            app: app,
            chats: chats,
            groupChats: groupChats,
            search: chatsSearch,
            onSelectCharacter: { openCharacter($0, in: .chats) },
            onSelectGroup: { openGroup($0, in: .chats) },
            onEditCharacter: { editor = CharacterEditorTarget(character: $0) },
            onEditGroup: { groupEditor = GroupEditorTarget(group: $0) }
        )
        .navigationTitle("Chats")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $chatsSearch, prompt: "Conversaciones")
        .task {
            if app.isReady, app.chatPreviews.isEmpty {
                await app.refreshChatPreviews()
            }
        }
    }

    // MARK: Chat destination

    @ViewBuilder
    private func chatDestination(for route: ChatRoute) -> some View {
        switch route {
        case .character(let avatar):
            if let model = chats[avatar] {
                ChatScreen(model: model)
                    .id("char:\(avatar)")
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .obsidianCanvas()
            }
        case .group(let id):
            if let model = groupChats[id] {
                ChatScreen(model: model)
                    .id("group:\(id)")
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .obsidianCanvas()
            }
        }
    }

    // MARK: Actions

    private func openCharacter(_ avatar: String, in tab: AppTab) {
        if let existing = chats[avatar] {
            current = existing
        } else if let character = app.characters.first(where: { $0.avatar == avatar }) {
            let model = ChatModel(app: app, character: character)
            chats[avatar] = model
            current = model
        } else {
            return
        }
        current?.activatePersona()
        keepRecentChats(opening: "c:" + avatar)
        pushRoute(.character(avatar), in: tab)
    }

    private func openGroup(_ group: TavernGroup, in tab: AppTab) {
        guard !app.removedGroupIDs.contains(group.id) else { return }
        app.upsertGroupInMemory(group)
        if let existing = groupChats[group.id] {
            existing.updateGroup(group)
            current = existing
        } else {
            let model = ChatModel(app: app, group: group)
            groupChats[group.id] = model
            current = model
        }
        current?.activatePersona()
        keepRecentChats(opening: "g:" + group.id)
        pushRoute(.group(group.id), in: tab)
    }

    private func pushRoute(_ route: ChatRoute, in tab: AppTab) {
        switch tab {
        case .chats:
            if chatsPath.last != route {
                chatsPath = [route]
            }
        case .home, .profile:
            if homePath.last != route {
                homePath = [route]
            }
        }
    }

    private func syncActiveChat(for tab: AppTab) {
        let activeRoute: ChatRoute? = switch tab {
        case .home: homePath.last
        case .chats: chatsPath.last
        case .profile: nil
        }
        guard let activeRoute else { return }
        switch activeRoute {
        case .character(let avatar):
            if let model = chats[avatar], model !== current {
                current = model
                model.activatePersona()
            }
        case .group(let id):
            if let model = groupChats[id], model !== current {
                current = model
                model.activatePersona()
            }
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
                chats[avatar]?.stop()
                chats.removeValue(forKey: avatar)
                homePath.removeAll { $0 == .character(avatar) }
                chatsPath.removeAll { $0 == .character(avatar) }
                if let active = current, !active.isGroup, active.character.avatar == avatar {
                    current = nil
                }
            } catch {
                app.errorMessage = error.localizedDescription
            }
        }
    }

    private func toggleFavoriteGroup(_ group: TavernGroup) {
        let favorite = !group.isFavorite
        Task {
            do {
                _ = try await app.updateGroup(group) { $0.isFavorite = favorite }
            } catch {
                app.errorMessage = error.localizedDescription
            }
        }
    }

    private func duplicateGroup(_ group: TavernGroup) {
        let copy = GroupLibrary.duplicateGroup(group)
        Task {
            do {
                _ = try await app.saveGroup(copy)
            } catch {
                app.errorMessage = error.localizedDescription
            }
        }
    }

    private func deleteTargetGroup(deleteChats: Bool) {
        guard let group = deletingGroup else { return }
        deletingGroup = nil
        let id = group.id
        Task {
            do {
                try await app.deleteGroup(group, deleteChats: deleteChats)
                groupChats[id]?.stop()
                groupChats.removeValue(forKey: id)
                homePath.removeAll { $0 == .group(id) }
                chatsPath.removeAll { $0 == .group(id) }
                if current?.group?.id == id {
                    current = nil
                }
            } catch {
                app.errorMessage = error.localizedDescription
            }
        }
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

// MARK: - Supporting targets & models

private struct CharacterEditorTarget: Identifiable {
    let character: TavernCharacter?
    var id: String { character?.avatar ?? "new-character" }
}

private struct GroupEditorTarget: Identifiable {
    let group: TavernGroup?
    var id: String { group?.id ?? "new-group" }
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

private struct RecentChatItem: Identifiable {
    enum Target {
        case character(TavernCharacter)
        case group(TavernGroup)
    }

    let id: String
    let target: Target
    let title: String
    let preview: ChatPreview?
    let fallbackSnippet: String
    let date: Date
    let isGenerating: Bool

    var isGroup: Bool {
        if case .group = target { return true }
        return false
    }

    var snippetText: String {
        if let preview {
            let clean = ObsidianTheme.cleanPreview(preview.lastMessage)
            if !clean.isEmpty {
                if preview.isUser {
                    return "Tú: \(clean)"
                }
                if isGroup, !preview.senderName.isEmpty {
                    return "\(preview.senderName): \(clean)"
                }
                return clean
            }
        }
        return ObsidianTheme.cleanPreview(fallbackSnippet)
    }

    @MainActor
    static func build(
        app: AppModel,
        chats: [String: ChatModel],
        groupChats: [String: ChatModel]
    ) -> [RecentChatItem] {
        var result: [RecentChatItem] = []
        result.reserveCapacity(app.characters.count + app.groups.count)

        for character in app.characters {
            let preview = app.chatPreviews["c:" + character.avatar]
            let openModel = chats[character.avatar]
            let activity = app.latestActivityDate(for: character)
            guard preview != nil || activity != nil || openModel != nil else { continue }
            let date = activity ?? preview?.date ?? Date()
            result.append(RecentChatItem(
                id: "c:" + character.avatar,
                target: .character(character),
                title: character.name,
                preview: preview,
                fallbackSnippet: character.firstMessage,
                date: date,
                isGenerating: openModel?.isGenerating == true
            ))
        }

        for group in app.groups {
            let preview = app.chatPreviews["g:" + group.id]
            let openModel = groupChats[group.id]
            let activity = app.latestActivityDate(for: group)
            guard preview != nil || activity != nil || openModel != nil else { continue }
            let date = activity ?? preview?.date ?? Date()
            result.append(RecentChatItem(
                id: "g:" + group.id,
                target: .group(group),
                title: group.name.isEmpty ? "Grupo" : group.name,
                preview: preview,
                fallbackSnippet: "",
                date: date,
                isGenerating: openModel?.isGenerating == true
            ))
        }

        return result.sorted { $0.date > $1.date }
    }
}

// MARK: - Home Feed (Continuar + Filter Pills + 2-Column Editorial Posters)

private struct HomeFeedView: View {
    let app: AppModel
    let chats: [String: ChatModel]
    let groupChats: [String: ChatModel]
    let search: String
    @Binding var activeFilter: HomeFilter
    @Binding var selectedTagIDs: Set<String>
    let onSelectCharacter: (String) -> Void
    let onSelectGroup: (TavernGroup) -> Void
    let onEditCharacter: (TavernCharacter) -> Void
    let onTagsCharacter: (TavernCharacter?) -> Void
    let onDuplicateCharacter: (TavernCharacter) -> Void
    let onExportPNG: (TavernCharacter) -> Void
    let onExportJSON: (TavernCharacter) -> Void
    let onDeleteCharacter: (TavernCharacter) -> Void
    let onCreateCharacter: () -> Void
    let onImport: () -> Void
    let onImportSillyTavern: () -> Void
    let onCreateGroup: () -> Void
    let onEditGroup: (TavernGroup) -> Void
    let onToggleFavoriteGroup: (TavernGroup) -> Void
    let onDuplicateGroup: (TavernGroup) -> Void
    let onDeleteGroup: (TavernGroup) -> Void

    @Environment(\.horizontalSizeClass) private var sizeClass

    private var tagLibrary: TagLibrary { app.tagLibrary }
    private var filterTags: [TavernTag] { tagLibrary.filterTags(for: app.characters) }
    private func isCharacterGenerating(_ avatar: String) -> Bool { chats[avatar]?.isGenerating == true }
    private func isGroupGenerating(_ id: String) -> Bool { groupChats[id]?.isGenerating == true }

    private var filteredCharacters: [TavernCharacter] {
        let validIDs = Set(tagLibrary.tags.map(\.id))
        let activeTags = selectedTagIDs.intersection(validIDs)
        let favoritesOnly = activeFilter == .favorites
        let tagged = app.sortedCharacters(
            tagLibrary.filterCharacters(app.characters, matchingTagIDs: activeTags, favoritesOnly: favoritesOnly)
        )
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return tagged }
        let library = tagLibrary
        let namesByID = Dictionary(library.tags.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        return tagged.filter { character in
            character.name.localizedStandardContains(query)
                || character.tags.contains { $0.localizedStandardContains(query) }
                || library.tagIDs(for: character.avatar).contains { namesByID[$0]?.localizedStandardContains(query) == true }
        }
    }

    private var filteredGroups: [TavernGroup] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let sorted = app.groups.sorted {
            let a = app.latestActivityDate(for: $0) ?? $0.dateAdded ?? .distantPast
            let b = app.latestActivityDate(for: $1) ?? $1.dateAdded ?? .distantPast
            return a != b ? a > b : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        guard !query.isEmpty else { return sorted }
        let namesByAvatar = Dictionary(app.characters.map { ($0.avatar, $0.name) }, uniquingKeysWith: { first, _ in first })
        return sorted.filter { group in
            group.name.localizedStandardContains(query)
                || group.members.contains { (namesByAvatar[$0] ?? $0).localizedStandardContains(query) }
        }
    }

    private var gridColumns: [GridItem] {
        if sizeClass == .regular {
            return [GridItem(.adaptive(minimum: 170, maximum: 230), spacing: 14)]
        }
        return [
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12),
        ]
    }

    var body: some View {
        let recentItems = RecentChatItem.build(app: app, chats: chats, groupChats: groupChats)
        let characters = filteredCharacters
        let groups = filteredGroups
        let library = tagLibrary
        let tagNamesByID = Dictionary(library.tags.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let showContinue = !recentItems.isEmpty
            && search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && activeFilter == .all
            && selectedTagIDs.isEmpty

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if showContinue {
                    continueSection(recentItems)
                }

                if !app.characters.isEmpty || !app.groups.isEmpty {
                    filterBar
                }

                if activeFilter == .groups {
                    groupsSection(groups)
                } else {
                    LazyVGrid(columns: gridColumns, spacing: 12) {
                        ForEach(characters, id: \.avatar) { character in
                            Button {
                                onSelectCharacter(character.avatar)
                            } label: {
                                CharacterCard(
                                    url: app.avatarURL(for: character),
                                    name: character.name,
                                    subtitle: characterSubtitle(for: character, library: library, tagNamesByID: tagNamesByID),
                                    revision: app.avatarRevisions[character.avatar, default: 0],
                                    isFavorite: character.isFavorite,
                                    isGenerating: isCharacterGenerating(character.avatar)
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("character.\(character.avatar)")
                            .contextMenu {
                                Button("Editar", systemImage: "pencil") { onEditCharacter(character) }
                                    .disabled(isCharacterGenerating(character.avatar) || app.isWritingCharacter)
                                Button("Etiquetas", systemImage: "tag") { onTagsCharacter(character) }
                                Button("Duplicar", systemImage: "plus.square.on.square") { onDuplicateCharacter(character) }
                                    .disabled(app.isWritingCharacter)
                                Divider()
                                Button("Exportar PNG", systemImage: "photo") { onExportPNG(character) }
                                Button("Exportar JSON", systemImage: "doc.text") { onExportJSON(character) }
                                Divider()
                                Button("Borrar", systemImage: "trash", role: .destructive) { onDeleteCharacter(character) }
                                    .disabled(isCharacterGenerating(character.avatar) || app.isWritingCharacter)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 28)
        }
        .obsidianCanvas()
        .overlay {
            if app.isReady, app.characters.isEmpty, app.groups.isEmpty {
                LibraryWelcome(onImportSillyTavern: onImportSillyTavern, onImport: onImport, onCreate: onCreateCharacter)
            } else if app.isReady, activeFilter == .groups, groups.isEmpty {
                if !search.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else {
                    VStack(spacing: 16) {
                        ContentUnavailableView("Sin grupos", systemImage: "person.3")
                        Button(action: onCreateGroup) {
                            Label("Nuevo grupo", systemImage: "plus")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 18)
                                .padding(.vertical, 10)
                                .foregroundStyle(ObsidianTheme.onPrimaryAction)
                                .background(ObsidianTheme.primaryAction, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else if app.isReady, activeFilter != .groups, characters.isEmpty {
                if !search.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else if activeFilter == .favorites || !selectedTagIDs.isEmpty {
                    ContentUnavailableView("Sin personajes", systemImage: "tag")
                }
            }
        }
    }

    private func characterSubtitle(
        for character: TavernCharacter,
        library: TagLibrary,
        tagNamesByID: [String: String]
    ) -> String? {
        for id in library.tagIDs(for: character.avatar) {
            if let name = tagNamesByID[id]?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                return name
            }
        }
        let cardTag = character.tags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        if let cardTag { return cardTag }
        let creator = character.creator.trimmingCharacters(in: .whitespacesAndNewlines)
        return creator.isEmpty ? nil : creator
    }

    private func continueSection(_ recentItems: [RecentChatItem]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(recentItems.prefix(8)) { item in
                    Button {
                        switch item.target {
                        case .character(let character): onSelectCharacter(character.avatar)
                        case .group(let group): onSelectGroup(group)
                        }
                    } label: {
                        RecentChatCard(app: app, item: item)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("recent.\(item.id)")
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterPill(
                    title: "Todos",
                    systemImage: nil,
                    isSelected: activeFilter == .all && selectedTagIDs.isEmpty
                ) {
                    activeFilter = .all
                    selectedTagIDs.removeAll()
                }

                filterPill(
                    title: "Favoritos",
                    systemImage: activeFilter == .favorites ? "star.fill" : "star",
                    isSelected: activeFilter == .favorites
                ) {
                    activeFilter = activeFilter == .favorites ? .all : .favorites
                }

                filterPill(
                    title: "Grupos",
                    systemImage: "person.2",
                    isSelected: activeFilter == .groups
                ) {
                    if activeFilter == .groups {
                        activeFilter = .all
                    } else {
                        activeFilter = .groups
                        selectedTagIDs.removeAll()
                    }
                }

                ForEach(filterTags) { tag in
                    let isSelected = selectedTagIDs.contains(tag.id)
                    Button {
                        if activeFilter == .groups { activeFilter = .all }
                        if isSelected {
                            selectedTagIDs.remove(tag.id)
                        } else {
                            selectedTagIDs.insert(tag.id)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if let raw = tag.color, let color = ThemeColor(cssString: raw) {
                                Circle()
                                    .fill(Color(color))
                                    .frame(width: 7, height: 7)
                            }
                            Text(tag.name)
                                .font(.footnote.weight(.medium))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .foregroundStyle(isSelected ? ObsidianTheme.onPrimaryAction : Color.primary)
                        .background(
                            isSelected ? ObsidianTheme.primaryAction : ObsidianTheme.surface,
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    onTagsCharacter(nil)
                } label: {
                    Image(systemName: "tag")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ObsidianTheme.mutedText)
                        .frame(width: 34, height: 34)
                        .background(ObsidianTheme.surface, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Gestionar etiquetas"))

                if activeFilter != .all || !selectedTagIDs.isEmpty {
                    Button {
                        activeFilter = .all
                        selectedTagIDs.removeAll()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(ObsidianTheme.mutedText)
                            .frame(width: 34, height: 34)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Limpiar filtros"))
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func filterPill(title: String, systemImage: String?, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.caption.weight(.semibold))
                }
                Text(title)
                    .font(.footnote.weight(.medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .foregroundStyle(isSelected ? ObsidianTheme.onPrimaryAction : Color.primary)
            .background(
                isSelected ? ObsidianTheme.primaryAction : ObsidianTheme.surface,
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
    }

    private func groupsSection(_ groups: [TavernGroup]) -> some View {
        LazyVStack(spacing: 10) {
            ForEach(groups) { group in
                let members = group.memberCharacters(from: app.characters)
                let memberNames = members.map(\.name).filter { !$0.isEmpty }.prefix(4).joined(separator: " · ")
                Button {
                    onSelectGroup(group)
                } label: {
                    HStack(spacing: 14) {
                        GroupAvatarCollage(app: app, members: members, size: 54)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(group.name.isEmpty ? "Grupo" : group.name)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                if group.isFavorite {
                                    Image(systemName: "star.fill")
                                        .font(.caption2)
                                        .foregroundStyle(ObsidianTheme.mutedText)
                                }
                            }
                            if !memberNames.isEmpty {
                                Text(verbatim: memberNames)
                                    .font(.caption)
                                    .foregroundStyle(ObsidianTheme.mutedText)
                                    .lineLimit(1)
                            }
                        }

                        Spacer(minLength: 8)

                        if isGroupGenerating(group.id) {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(ObsidianTheme.mutedText)
                        }
                    }
                    .padding(12)
                    .background(ObsidianTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button {
                        onToggleFavoriteGroup(group)
                    } label: {
                        Label(
                            group.isFavorite ? "Quitar favorito" : "Favorito",
                            systemImage: group.isFavorite ? "star.slash" : "star.fill"
                        )
                    }
                    Button("Editar", systemImage: "pencil") { onEditGroup(group) }
                    Button("Duplicar", systemImage: "plus.square.on.square") { onDuplicateGroup(group) }
                    Divider()
                    Button("Borrar", systemImage: "trash", role: .destructive) { onDeleteGroup(group) }
                }
            }
        }
        .padding(.horizontal, 16)
    }
}

// MARK: - Horizontal Recent Card (Character.AI style)

private struct RecentChatCard: View {
    let app: AppModel
    let item: RecentChatItem

    var body: some View {
        let snippet = item.snippetText
        HStack(spacing: 12) {
            avatarView

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if item.isGenerating {
                        ProgressView().controlSize(.mini)
                    } else {
                        Text(ObsidianTheme.shortDate(item.date))
                            .font(.caption2)
                            .foregroundStyle(ObsidianTheme.mutedText)
                            .monospacedDigit()
                    }
                }
                if !snippet.isEmpty {
                    Text(snippet)
                        .font(.caption)
                        .foregroundStyle(ObsidianTheme.mutedText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .frame(width: 264, height: 80)
        .background(ObsidianTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ViewBuilder
    private var avatarView: some View {
        switch item.target {
        case .character(let character):
            Avatar(
                url: app.avatarURL(for: character),
                size: 56,
                cornerRadius: 12,
                revision: app.avatarRevisions[character.avatar, default: 0]
            )
        case .group(let group):
            GroupAvatarCollage(
                app: app,
                members: group.memberCharacters(from: app.characters),
                size: 56
            )
        }
    }
}

// MARK: - Tab 2: Chats Feed (Clean Full-Bleed Native Rows)

private struct ChatsFeedView: View {
    let app: AppModel
    let chats: [String: ChatModel]
    let groupChats: [String: ChatModel]
    let search: String
    let onSelectCharacter: (String) -> Void
    let onSelectGroup: (TavernGroup) -> Void
    let onEditCharacter: (TavernCharacter) -> Void
    let onEditGroup: (TavernGroup) -> Void

    private var filteredItems: [RecentChatItem] {
        let items = RecentChatItem.build(app: app, chats: chats, groupChats: groupChats)
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return items }
        return items.filter { item in
            item.title.localizedStandardContains(query)
                || item.snippetText.localizedStandardContains(query)
        }
    }

    var body: some View {
        let rows = filteredItems
        List {
            ForEach(rows) { item in
                Button {
                    switch item.target {
                    case .character(let character): onSelectCharacter(character.avatar)
                    case .group(let group): onSelectGroup(group)
                    }
                } label: {
                    ChatListRow(app: app, item: item)
                }
                .buttonStyle(.plain)
                .listRowBackground(ObsidianTheme.canvas)
                .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                .listRowSeparatorTint(ObsidianTheme.hairline)
                .alignmentGuide(.listRowSeparatorLeading) { _ in 66 }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    switch item.target {
                    case .character(let character):
                        Button {
                            onEditCharacter(character)
                        } label: {
                            Label("Editar", systemImage: "pencil")
                        }
                        .tint(.gray)
                        .disabled(item.isGenerating || app.isWritingCharacter)
                    case .group(let group):
                        Button {
                            onEditGroup(group)
                        } label: {
                            Label("Editar", systemImage: "pencil")
                        }
                        .tint(.gray)
                    }
                }
                .contextMenu {
                    switch item.target {
                    case .character(let character):
                        Button("Editar", systemImage: "pencil") { onEditCharacter(character) }
                            .disabled(item.isGenerating || app.isWritingCharacter)
                    case .group(let group):
                        Button("Editar", systemImage: "pencil") { onEditGroup(group) }
                    }
                }
            }
        }
        .listStyle(.plain)
        .obsidianFormStyle()
        .overlay {
            if app.isReady, rows.isEmpty {
                if !search.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else {
                    ContentUnavailableView("Sin chats", systemImage: "bubble.left.and.bubble.right")
                }
            }
        }
    }
}

private struct ChatListRow: View {
    let app: AppModel
    let item: RecentChatItem

    var body: some View {
        let snippet = item.snippetText
        HStack(spacing: 14) {
            avatarView

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if item.isGroup {
                        Image(systemName: "person.2.fill")
                            .font(.caption2)
                            .foregroundStyle(ObsidianTheme.mutedText)
                    }
                    Spacer(minLength: 6)
                    if item.isGenerating {
                        ProgressView().controlSize(.mini)
                    } else {
                        Text(ObsidianTheme.shortDate(item.date))
                            .font(.caption)
                            .foregroundStyle(ObsidianTheme.mutedText)
                            .monospacedDigit()
                    }
                }

                if !snippet.isEmpty {
                    Text(snippet)
                        .font(.subheadline)
                        .foregroundStyle(ObsidianTheme.mutedText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var avatarView: some View {
        switch item.target {
        case .character(let character):
            Avatar(
                url: app.avatarURL(for: character),
                size: 52,
                revision: app.avatarRevisions[character.avatar, default: 0]
            )
        case .group(let group):
            GroupAvatarCollage(
                app: app,
                members: group.memberCharacters(from: app.characters),
                size: 52
            )
        }
    }
}

// MARK: - Editorial 2-Column Character Poster Card

/// A character in the library: tall portrait poster with bottom scrim and clean typography.
struct CharacterCard: View {
    let url: URL?
    let name: String
    var subtitle: String? = nil
    let revision: Int
    let isFavorite: Bool
    let isGenerating: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        PortraitImage(url: url, revision: revision)
            .aspectRatio(0.72, contentMode: .fit)
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .shadow(color: .black.opacity(0.55), radius: 3, y: 1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(verbatim: subtitle)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.72))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.top, 44)
                .padding(.bottom, 11)
                .background(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black.opacity(0.22), location: 0.42),
                            .init(color: .black.opacity(0.84), location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }
            .overlay(alignment: .topTrailing) {
                if isFavorite {
                    Image(systemName: "star.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(6)
                        .background(.black.opacity(0.36), in: Circle())
                        .padding(8)
                }
            }
            .overlay(alignment: .topLeading) {
                if isGenerating {
                    ProgressView()
                        .tint(.white)
                        .controlSize(.small)
                        .padding(7)
                        .background(.black.opacity(0.45), in: Circle())
                        .padding(8)
                }
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(ObsidianTheme.posterHairline, lineWidth: 0.5)
            }
            .contentShape(shape)
    }
}

// MARK: - Empty Library Welcome

/// The library with no characters yet: clean emblem on obsidian and monochrome actions.
struct LibraryWelcome: View {
    let onImportSillyTavern: () -> Void
    let onImport: () -> Void
    let onCreate: () -> Void

    var body: some View {
        VStack(spacing: 32) {
            Image("Logo")
                .resizable()
                .scaledToFit()
                .frame(width: 84)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .accessibilityHidden(true)

            VStack(spacing: 12) {
                Button(action: onImportSillyTavern) {
                    Label("Importar desde SillyTavern", systemImage: "square.and.arrow.down.on.square")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .foregroundStyle(ObsidianTheme.onPrimaryAction)
                        .background(ObsidianTheme.primaryAction, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)

                Button(action: onImport) {
                    Label("Importar tarjeta", systemImage: "square.and.arrow.down")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .foregroundStyle(.primary)
                        .background(ObsidianTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)

                Button(action: onCreate) {
                    Label("Nuevo personaje", systemImage: "person.crop.rectangle.badge.plus")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .foregroundStyle(.primary)
                        .background(ObsidianTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: 320)
        }
        .padding(32)
    }
}
