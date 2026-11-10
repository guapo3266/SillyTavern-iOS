import STCore
import SwiftUI

/// The app: characters beside (or before) the open chat.
public struct RootView: View {
    @State private var app = AppModel()
    @State private var selection: String?
    @State private var current: ChatModel?
    @State private var chats: [String: ChatModel] = [:]
    @State private var compactColumn = NavigationSplitViewColumn.sidebar
    @State private var showsSettings = false
    @State private var search = ""

    public init() {}

    public var body: some View {
        NavigationSplitView(preferredCompactColumn: $compactColumn) {
            CharacterGrid(app: app, selected: selection, search: search) { avatar in
                selection = avatar
                open(avatar)
            }
                .searchable(text: $search)
                .toolbar {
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
            SettingsSheet(app: app)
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
        compactColumn = .detail
    }
}

/// Characters as a grid of portraits.
struct CharacterGrid: View {
    let app: AppModel
    let selected: String?
    let search: String
    let onSelect: (String) -> Void

    private var characters: [TavernCharacter] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return app.characters }
        return app.characters.filter { $0.name.localizedStandardContains(query) }
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 16)], spacing: 18) {
                ForEach(characters, id: \.avatar) { character in
                    Button {
                        onSelect(character.avatar)
                    } label: {
                        VStack(spacing: 6) {
                            Avatar(url: app.avatarURL(for: character), size: 96, cornerRadius: 22)
                                .overlay {
                                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                                        .strokeBorder(.tint, lineWidth: selected == character.avatar ? 3 : 0)
                                }
                            Text(character.name)
                                .font(.footnote.weight(.medium))
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding()
        }
    }
}
