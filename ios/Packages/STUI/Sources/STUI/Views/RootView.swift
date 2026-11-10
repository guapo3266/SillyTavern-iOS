import Foundation
import STCore
import SwiftUI
import UniformTypeIdentifiers

/// The app: characters beside (or before) the open chat.
public struct RootView: View {
    @State private var app: AppModel
    @State private var selection: String?
    @State private var current: ChatModel?
    @State private var chats: [String: ChatModel] = [:]
    @State private var compactColumn = NavigationSplitViewColumn.sidebar
    @State private var showsSettings = false
    @State private var showsPersonas = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var editor: CharacterEditorTarget?
    @State private var showsImporter = false
    @State private var search = ""

    public init() { _app = State(initialValue: AppModel()) }
    public init(app: AppModel) { _app = State(initialValue: app) }

    public var body: some View {
        NavigationSplitView(preferredCompactColumn: $compactColumn) {
            CharacterGrid(app: app, selected: selection, search: search, isGenerating: { chats[$0]?.isGenerating == true }, onEdit: {
                editor = CharacterEditorTarget(character: $0)
            }) { avatar in
                selection = avatar
                open(avatar)
            }
                .searchable(text: $search)
                .toolbar {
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
                .id(current.character.avatar)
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
        .fileImporter(isPresented: $showsImporter, allowedContentTypes: [.png, .json], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                Task { await app.importCharacters(from: urls) }
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { app.errorMessage = error.localizedDescription }
            }
        }
        .onChange(of: app.characters) { _, characters in
            let byAvatar = Dictionary(uniqueKeysWithValues: characters.map { ($0.avatar, $0) })
            for (avatar, model) in chats {
                if let updated = byAvatar[avatar] { model.updateCharacter(updated) }
            }
        }
        .alert(Text("Error"), isPresented: Binding(get: { app.errorMessage != nil }, set: { if !$0 { app.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(app.errorMessage ?? "")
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
    }
}

private struct CharacterEditorTarget: Identifiable {
    let character: TavernCharacter?
    var id: String { character?.avatar ?? "new-character" }
}

/// Characters as a grid of portraits.
struct CharacterGrid: View {
    let app: AppModel
    let selected: String?
    let search: String
    let isGenerating: (String) -> Bool
    let onEdit: (TavernCharacter) -> Void
    let onSelect: (String) -> Void

    private var characters: [TavernCharacter] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return app.characters }
        return app.characters.filter { character in
            character.name.localizedStandardContains(query) || character.tags.contains { $0.localizedStandardContains(query) }
        }
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 16)], spacing: 18) {
                ForEach(characters, id: \.avatar) { character in
                    Button {
                        onSelect(character.avatar)
                    } label: {
                        VStack(spacing: 6) {
                            Avatar(url: app.avatarURL(for: character), size: 96, cornerRadius: 22, revision: app.avatarRevisions[character.avatar, default: 0])
                                .overlay {
                                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                                        .strokeBorder(.tint, lineWidth: selected == character.avatar ? 3 : 0)
                                }
                                .overlay(alignment: .topTrailing) {
                                    if character.isFavorite {
                                        Image(systemName: "star.fill")
                                            .font(.caption2)
                                            .padding(5)
                                            .background(.regularMaterial, in: Circle())
                                            .padding(5)
                                    }
                                }
                            Text(character.name)
                                .font(.footnote.weight(.medium))
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("character.\(character.avatar)")
                    .contextMenu {
                        Button("Editar", systemImage: "pencil") { onEdit(character) }
                            .disabled(isGenerating(character.avatar) || app.isWritingCharacter)
                    }
                }
            }
            .padding()
        }
        .overlay {
            if app.isReady, characters.isEmpty, !search.isEmpty {
                ContentUnavailableView.search(text: search)
            }
        }
    }
}
