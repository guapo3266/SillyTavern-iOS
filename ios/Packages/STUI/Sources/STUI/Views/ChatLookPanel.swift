import PhotosUI
import STCore
import STPlatform
import SwiftUI

/// The cover color of the characters on screen, once their cover is ready.
@MainActor
@Observable
final class CoverPalette {
    static let shared = CoverPalette()

    private var fields: [String: CoverColor] = [:]

    /// - Parameter character: its cover is prepared if it was not yet.
    func field(of character: TavernCharacter, in app: AppModel) -> CoverColor? {
        app.coverEdit(for: character.avatar).field ?? fields[key(character, app)]
    }

    func prepare(_ character: TavernCharacter, in app: AppModel) async {
        let key = self.key(character, app)
        guard fields[key] == nil else { return }
        guard let art = await CoverCache.shared.load(CoverRequest(app: app, character: character)) else { return }
        fields[key] = art.field
    }

    private func key(_ character: TavernCharacter, _ app: AppModel) -> String {
        "\(character.avatar)#\(app.avatarRevisions[character.avatar, default: 0])"
    }
}

/// What a message row needs from the chat's look.
struct MessageLook: Equatable {
    var bubble = ChatLook.Bubble.solid
    /// The user's bubbles; nil while the character's cover is not ready.
    var userColor: CoverColor?

    @MainActor
    init(model: ChatModel) {
        let look = model.app.chatLook(for: model)
        bubble = look.bubble
        let character = model.isGroup ? model.groupMembers.first : model.character
        let field = character.flatMap { CoverPalette.shared.field(of: $0, in: model.app) }
        userColor = (look.bubbleColor ?? field)?.underWhiteText
    }
}

/// Changes what is behind the chat and what its bubbles are like, with the
/// chat itself showing the result above.
struct ChatLookPanel: View {
    let model: ChatModel

    @State private var scope = ChatLook.Scope.character
    @State private var files: [String] = []
    @State private var showsPhotos = false
    @State private var photo: PhotosPickerItem?
    @State private var isImporting = false
    @State private var errorMessage: String?

    private static let bubbleColors = ["#4a4a52", "#1f7a4d", "#c8125f", "#b8560f", "#5b3fc4"].compactMap(CoverColor.init(hex:))

    private var app: AppModel { model.app }
    private var look: ChatLook { app.chatLook(for: model) }
    private var character: TavernCharacter? { model.isGroup ? model.groupMembers.first : model.character }

    var body: some View {
        let look = look
        VStack(spacing: 14) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        choice(.none, "Sin fondo", look) {
                            Image(systemName: "circle.slash").font(.title3).foregroundStyle(.secondary)
                        }
                        if let character, let field = CoverPalette.shared.field(of: character, in: app) {
                            choice(.color, "Color de la portada", look) { Color(field) }
                        }
                        if !model.isGroup {
                            choice(.art, "Dibujo", look) {
                                PortraitImage(url: app.avatarURL(for: model.character), pixels: 300, revision: app.avatarRevisions[model.character.avatar, default: 0])
                            }
                        }
                        Button { showsPhotos = true } label: {
                            tile {
                                if isImporting { ProgressView() } else {
                                    Image(systemName: "photo.badge.plus").font(.title3).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .disabled(isImporting)
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Elegir foto"))
                        ForEach(files, id: \.self) { file in
                            choice(.file(file), (file as NSString).deletingPathExtension, look) {
                                PortraitImage(url: app.backgroundURL(named: file), pixels: 300)
                            }
                            .id(file)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 3)
                }
                .onChange(of: files) { _, _ in
                    if case .file(let name)? = self.look.backdrop { proxy.scrollTo(name, anchor: .center) }
                }
            }

            VStack(spacing: 4) {
                slider("moon", "Oscurecer", value: look.dim ?? app.backgroundDim, range: 0...0.9, step: 0.05) { .dim($0) }
                slider("drop", "Desenfocar", value: look.blur ?? Double(app.themeSettings.blurStrength), range: 0...30, step: 1) { .blur($0) }
            }
            .disabled(look.backdrop == nil || look.backdrop == ChatLook.Backdrop.none)
            .padding(.horizontal, 20)

            HStack(spacing: 0) {
                HStack(spacing: 2) {
                    ForEach(ChatLook.Bubble.allCases, id: \.self) { bubble in
                        Button { change(.bubble(bubble)) } label: {
                            BubbleSample(bubble: bubble)
                                .frame(width: 52, height: 38)
                                .background(look.bubble == bubble ? Color.primary.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(Self.title(of: bubble)))
                        .accessibilityAddTraits(look.bubble == bubble ? .isSelected : [])
                    }
                }
                .padding(3)
                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 15, style: .continuous))

                Spacer(minLength: 8)

                let automatic = character.flatMap { CoverPalette.shared.field(of: $0, in: app) }?.underWhiteText
                if let automatic {
                    dot(automatic, isOn: look.bubbleColor == nil, label: "Color de la portada") { change(.bubbleColor(nil)) }
                }
                ForEach(Self.bubbleColors.prefix(automatic == nil ? 5 : 3), id: \.self) { color in
                    dot(color, isOn: look.bubbleColor == color, label: "Color de tus mensajes") { change(.bubbleColor(color)) }
                }
                ColorPicker("Otro color", selection: Binding(
                    get: { Color(look.bubbleColor ?? automatic ?? Self.bubbleColors[0]) },
                    set: { picked in
                        let theme = ThemeColor(picked)
                        change(.bubbleColor(CoverColor(red: theme.red, green: theme.green, blue: theme.blue)))
                    }
                ), supportsOpacity: false)
                .labelsHidden()
                .padding(.leading, 6)
            }
            .padding(.horizontal, 20)

            Picker(selection: $scope) {
                Text("Este chat").tag(ChatLook.Scope.chat)
                Text(verbatim: model.displayTitle).tag(ChatLook.Scope.character)
                Text("Todos").tag(ChatLook.Scope.everywhere)
            } label: {
                EmptyView()
            }
            .pickerStyle(.segmented)
            .accessibilityLabel(Text("Dónde se aplica"))
            .padding(.horizontal, 20)
        }
        .padding(.top, 26)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .presentationDetents([.height(352)])
        .presentationBackgroundInteraction(.enabled)
        .presentationDragIndicator(.visible)
        .task {
            files = BackgroundOrder.sorted(app.store?.backgroundNames() ?? [])
            if let character { await CoverPalette.shared.prepare(character, in: app) }
        }
        .photosPicker(isPresented: $showsPhotos, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            if let item { importPhoto(item) }
        }
        .onDisappear { model.lookPreview = nil }
        .alert(Text("Error"), isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func change(_ change: ChatLook.Change) {
        // At once: animating it drew every message twice, before and after.
        app.change(change, at: scope, for: model)
    }

    // MARK: Pieces

    private func tile<Content: View>(isOn: Bool = false, @ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return ZStack {
            Color.primary.opacity(0.08)
            content()
        }
        .frame(width: 60, height: 88)
        .clipShape(shape)
        // A black or white background still shows where it ends.
        .overlay { shape.strokeBorder(isOn ? Color.primary : ObsidianTheme.hairlineStrong, lineWidth: isOn ? 2.5 : 1) }
        .contentShape(shape)
    }

    private func choice<Content: View>(
        _ backdrop: ChatLook.Backdrop,
        _ label: String,
        _ look: ChatLook,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let isOn = (look.backdrop ?? ChatLook.Backdrop.none) == backdrop
        return Button { change(.backdrop(backdrop)) } label: { tile(isOn: isOn, content: content) }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: label))
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func slider(
        _ icon: String,
        _ label: String,
        value: Double,
        range: ClosedRange<Double>,
        step: Double,
        make: @escaping (Double) -> ChatLook.Change
    ) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 17))
                .frame(width: 24)
                .foregroundStyle(.secondary)
            // The chat follows the thumb; settings are written once, on release.
            DeferredSlider(value: Binding(get: { value }, set: { change(make($0)) }), range: range, step: step) {
                model.lookPreview = $0.map(make)
            }
            .accessibilityLabel(Text(label))
        }
        .frame(height: 38)
    }

    private func dot(_ color: CoverColor, isOn: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle()
                .fill(Color(color))
                .frame(width: 24, height: 24)
                .padding(3)
                .overlay { Circle().strokeBorder(Color.primary, lineWidth: 2).opacity(isOn ? 1 : 0) }
                .frame(width: 34, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private static func title(of bubble: ChatLook.Bubble) -> String {
        switch bubble {
        case .solid: "Burbujas sólidas"
        case .glass: "Burbujas de vidrio"
        case .bare: "Sin burbujas"
        }
    }

    private func importPhoto(_ item: PhotosPickerItem) {
        guard let store = app.store else { return }
        isImporting = true
        Task {
            defer {
                isImporting = false
                photo = nil
            }
            do {
                guard let raw = try await item.loadTransferable(type: Data.self) else { throw DataStoreError.invalidFile("imagen") }
                let name = try await Task.detached(priority: .userInitiated) { () -> String in
                    let png = try AvatarImage.png(from: raw)
                    return try store.saveBackground(png, named: "bg_\(Int(Date().timeIntervalSince1970))_\(UUID().uuidString.prefix(4)).png")
                }.value
                files = BackgroundOrder.sorted(store.backgroundNames())
                change(.backdrop(.file(name)))
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

/// SillyTavern's plain ones (`_black`, `_white`, `__transparent`) go last, not
/// in front of the scenes.
enum BackgroundOrder {
    static func sorted(_ names: [String]) -> [String] {
        names.filter { !$0.hasPrefix("_") } + names.filter { $0.hasPrefix("_") }
    }
}

/// A tiny drawing of each kind of bubble.
private struct BubbleSample: View {
    let bubble: ChatLook.Bubble

    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 8, bottomLeadingRadius: 2.5, bottomTrailingRadius: 8, topTrailingRadius: 8, style: .continuous)
        switch bubble {
        case .solid:
            shape.fill(.primary).frame(width: 28, height: 18)
        case .glass:
            shape.fill(.primary.opacity(0.22)).overlay { shape.stroke(.primary, lineWidth: 1.5) }.frame(width: 28, height: 18)
        case .bare:
            VStack(alignment: .leading, spacing: 4) {
                Capsule().frame(width: 27, height: 2.5)
                Capsule().frame(width: 19, height: 2.5)
            }
        }
    }
}
