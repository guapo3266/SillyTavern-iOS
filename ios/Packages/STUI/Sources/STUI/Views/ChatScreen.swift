import ImageIO
import PhotosUI
import STCore
import STPlatform
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// A chat: messages, swipes, reasoning and the composer.
struct ChatScreen: View {
    @Bindable var model: ChatModel
    @State private var editingIndex: Int?
    @State private var editText = ""
    @State private var showsProfile = false
    @State private var pendingProfileDestination: PendingProfileDestination?
    @State private var showsChats = false
    @State private var showsSearch = false
    @State private var showsNote = false
    @State private var showsWorldInfo = false
    @State private var showsRegex = false
    @State private var showsQuickReplies = false
    @State private var showsSummarize = false
    @State private var showsDataBank = false
    @State private var showsPromptInspector = false
    @State private var showsAppearance = false
    @State private var showsProfiles = false
    @State private var showsCharacter = false
    @State private var showsGroupEditor = false
    @State private var showsPersonas = false
    @State private var showsGlossary = false
    @State private var showsBackground = false
    @State private var scrollTarget: Int?
    @State private var scriptInputDraft = ""

    private enum PendingProfileDestination {
        case chats
        case background
        case personas
        case editCharacter
        case editGroup
    }

    var body: some View {
        let hasBackdrop = effectiveBackdrop(for: model) != nil
        let readingScheme = ReadingScheme.override(for: model)

        // The messages change with every streamed frame. Only the list reads
        // them, so the rest of the screen, its menus included, stays put.
        ChatMessageList(
            model: model,
            scrollTarget: $scrollTarget
        ) { index in
            guard model.messages.indices.contains(index) else { return }
            editText = model.messages[index].text
            editingIndex = index
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Everything floats on glass over the chat, which scrolls behind it.
            // Each piece adds its own gap, so hidden ones leave none.
            VStack(spacing: 0) {
                if let banner = model.scriptBanner {
                    ScriptEchoBanner(banner: banner) {
                        model.dismissScriptBanner()
                    }
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
                }
                if let group = model.group {
                    GroupMemberBar(
                        app: model.app,
                        group: group,
                        activeSpeakerAvatar: model.activeSpeakerAvatar,
                        isGenerating: model.isGenerating,
                        onTriggerSpeaker: { model.triggerGroupSpeaker($0) },
                        onToggleMute: { model.toggleGroupMemberMute($0) },
                        onAutoTurn: { model.triggerGroupAutoTurn() }
                    )
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
                }
                QuickReplyBar(model: model) { entry in
                    model.triggerQuickReply(entry)
                }
                PendingAttachmentsStrip(attachments: model.pendingAttachments) { index in
                    model.removeAttachment(at: index)
                }
                Composer(model: model)
                    .padding(.horizontal, 12)
            }
            .padding(.top, 8)
            .padding(.bottom, 6)
            .background {
                if !hasBackdrop {
                    LinearGradient(
                        stops: [
                            .init(color: ObsidianTheme.canvas.opacity(0), location: 0.0),
                            .init(color: ObsidianTheme.canvas.opacity(0.88), location: 0.45),
                            .init(color: ObsidianTheme.canvas, location: 1.0),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .ignoresSafeArea(edges: .bottom)
                    .allowsHitTesting(false)
                }
            }
        }
        .modifier(ReadingScheme(overrideScheme: readingScheme))
        .background {
            ChatBackgroundLayer(model: model)
        }
        .background {
            NavigationBarStyleBridge(style: ReadingScheme.interfaceStyle(for: readingScheme))
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
        .navigationTitle(model.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .task(id: "\(model.app.provider.rawValue)#\(model.app.connectionCheck == .unknown)") {
            // Fills the model menu and the connection dot without bothering
            // anyone; again after a new key or provider resets the check.
            let app = model.app
            if app.connectionCheck == .unknown, !app.isLoadingModels {
                await app.loadModels(quiet: true)
            }
        }
        .toolbar { toolbarContent(readingScheme: readingScheme) }
        .toolbarColorScheme(readingScheme, for: .navigationBar)
        .sheet(isPresented: $showsProfile, onDismiss: handlePendingProfileDestination) {
            if model.isGroup {
                GroupProfileSheet(
                    model: model,
                    onNewChat: {
                        showsProfile = false
                        model.startNewChat()
                    },
                    onOpenChats: { navigateFromProfile(.chats) },
                    onOpenBackground: { navigateFromProfile(.background) },
                    onOpenPersonas: { navigateFromProfile(.personas) },
                    onEdit: { navigateFromProfile(.editGroup) }
                )
            } else {
                CharacterProfileSheet(
                    model: model,
                    onNewChat: {
                        showsProfile = false
                        model.startNewChat()
                    },
                    onOpenChats: { navigateFromProfile(.chats) },
                    onOpenBackground: { navigateFromProfile(.background) },
                    onOpenPersonas: { navigateFromProfile(.personas) },
                    onEdit: { navigateFromProfile(.editCharacter) }
                )
            }
        }
        .sheet(isPresented: $showsChats) {
            if model.isGroup {
                GroupChatListSheet(model: model)
            } else {
                ChatManageSheet(model: model)
            }
        }
        .sheet(isPresented: $showsSearch) {
            ChatSearchSheet(model: model) { hit in
                scrollTarget = hit.messageIndex
            }
        }
        .sheet(isPresented: $showsNote) {
            AuthorsNoteSheet(model: model)
        }
        .sheet(isPresented: $showsWorldInfo) {
            NavigationStack {
                WorldInfoScreen(app: model.app, chat: model)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button { showsWorldInfo = false } label: { Image(systemName: "xmark") }
                                .accessibilityLabel(Text("Cerrar"))
                        }
                    }
            }
        }
        .sheet(isPresented: $showsRegex) {
            NavigationStack {
                RegexScriptsScreen(app: model.app, chat: model)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button { showsRegex = false } label: { Image(systemName: "xmark") }
                                .accessibilityLabel(Text("Cerrar"))
                        }
                    }
            }
        }
        .sheet(isPresented: $showsQuickReplies) {
            NavigationStack {
                QuickRepliesScreen(app: model.app, chat: model)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button { showsQuickReplies = false } label: { Image(systemName: "xmark") }
                                .accessibilityLabel(Text("Cerrar"))
                        }
                    }
            }
        }
        .sheet(isPresented: $showsSummarize) {
            NavigationStack {
                SummarizeSheet(app: model.app, chat: model)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button { showsSummarize = false } label: { Image(systemName: "xmark") }
                                .accessibilityLabel(Text("Cerrar"))
                        }
                    }
            }
        }
        .sheet(isPresented: $showsDataBank) {
            NavigationStack {
                DataBankScreen(app: model.app, chat: model)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button { showsDataBank = false } label: { Image(systemName: "xmark") }
                                .accessibilityLabel(Text("Cerrar"))
                        }
                    }
            }
        }
        .sheet(isPresented: $showsPromptInspector) {
            PromptInspectorSheet(model: model)
        }
        .sheet(isPresented: $showsAppearance) {
            NavigationStack {
                ThemesAndBackgroundsSheet(app: model.app, chat: model)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button { showsAppearance = false } label: { Image(systemName: "xmark") }
                                .accessibilityLabel(Text("Cerrar"))
                        }
                    }
            }
        }
        .sheet(isPresented: $showsBackground) {
            ChatLookPanel(model: model)
        }
        .sheet(isPresented: $showsProfiles) {
            NavigationStack {
                ConnectionProfilesScreen(app: model.app, chat: model)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button { showsProfiles = false } label: { Image(systemName: "xmark") }
                                .accessibilityLabel(Text("Cerrar"))
                        }
                    }
            }
        }
        .sheet(isPresented: $showsCharacter) {
            CharacterEditorSheet(app: model.app, character: model.character) { model.updateCharacter($0) }
        }
        .sheet(isPresented: $showsGroupEditor) {
            if let group = model.group {
                GroupEditorSheet(app: model.app, group: group) { saved in
                    model.app.upsertGroupInMemory(saved)
                    model.updateGroup(saved)
                }
            }
        }
        .sheet(isPresented: $showsGlossary) {
            GlossarySheet(focus: .chat)
        }
        .sheet(isPresented: $showsPersonas) {
            NavigationStack { PersonasScreen(app: model.app, chat: model) { showsPersonas = false } }
        }
        .confirmationDialog("Persona", isPresented: Binding(get: { !model.personaChoices.isEmpty }, set: { if !$0 { model.personaChoices = [] } }), titleVisibility: .visible) {
            ForEach(model.personaChoices, id: \.self) { avatar in
                Button(model.app.personas.first { $0.avatar == avatar }?.name ?? avatar) { model.selectPersona(avatar) }
            }
            Button("Cancelar", role: .cancel) { model.personaChoices = [] }
        }
        .sheet(isPresented: Binding(get: { editingIndex != nil }, set: { if !$0 { editingIndex = nil } })) {
            NavigationStack {
                LongTextEditor(title: "Mensaje", text: $editText)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button { editingIndex = nil } label: { Image(systemName: "xmark") }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button {
                                if let index = editingIndex { model.edit(at: index, text: editText) }
                                editingIndex = nil
                            } label: { Image(systemName: "checkmark") }
                            .disabled(model.isGenerating)
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        }
        .alert(Text("Error"), isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
        .onChange(of: model.scriptInputRequest?.id) { _, _ in
            scriptInputDraft = model.scriptInputRequest?.defaultValue ?? ""
        }
        .alert(
            model.scriptInputRequest?.prompt.isEmpty == false ? (model.scriptInputRequest?.prompt ?? "Entrada") : "Entrada",
            isPresented: Binding(
                get: { model.scriptInputRequest != nil },
                set: { presented in
                    if !presented && model.scriptInputRequest != nil {
                        model.resolveScriptInput(nil)
                    }
                }
            )
        ) {
            TextField("", text: $scriptInputDraft)
            Button("Aceptar") {
                model.resolveScriptInput(scriptInputDraft)
            }
            Button("Cancelar", role: .cancel) {
                model.resolveScriptInput(nil)
            }
        }
    }

    private func navigateFromProfile(_ destination: PendingProfileDestination) {
        pendingProfileDestination = destination
        showsProfile = false
    }

    private func handlePendingProfileDestination() {
        guard let destination = pendingProfileDestination else { return }
        pendingProfileDestination = nil
        switch destination {
        case .chats: showsChats = true
        case .background: showsBackground = true
        case .personas: showsPersonas = true
        case .editCharacter: showsCharacter = true
        case .editGroup: showsGroupEditor = true
        }
    }

    @ToolbarContentBuilder
    private func toolbarContent(readingScheme: ColorScheme?) -> some ToolbarContent {
        ToolbarItem(placement: .principal) {
            ChatTitle(model: model) {
                showsProfile = true
            }
            .modifier(ReadingScheme(overrideScheme: readingScheme))
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                ControlGroup {
                    Button("Nuevo", systemImage: "square.and.pencil") { model.startNewChat() }
                        .disabled(model.isGenerating)
                    Button("Chats", systemImage: "bubble.left.and.bubble.right") { showsChats = true }
                    Button("Buscar", systemImage: "magnifyingglass") { showsSearch = true }
                }
                // Short enough to open whole; the rest is one tap further.
                Section {
                    Button("Fondo", systemImage: "photo.on.rectangle") { showsBackground = true }
                    Button("Nota del autor", systemImage: "note.text") { showsNote = true }
                    Button("World Info", systemImage: "book.closed") { showsWorldInfo = true }
                    Button("Resumen", systemImage: "text.quote") { showsSummarize = true }
                    Button("Respuestas rápidas", systemImage: "bolt") { showsQuickReplies = true }
                    Button("Inspector de prompt", systemImage: "doc.text.magnifyingglass") { showsPromptInspector = true }
                }
                Menu("Más", systemImage: "ellipsis") {
                    Button("Data Bank", systemImage: "books.vertical") { showsDataBank = true }
                    Button("Regex", systemImage: "asterisk") { showsRegex = true }
                    Button("Apariencia", systemImage: "paintbrush") { showsAppearance = true }
                    Button("Conexiones", systemImage: "point.3.connected.trianglepath.dotted") { showsProfiles = true }
                    Button("Glosario", systemImage: "character.book.closed") { showsGlossary = true }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .foregroundStyle(.primary)
                    .modifier(ReadingScheme(overrideScheme: readingScheme))
            }
            .accessibilityLabel(Text("Chat"))
        }
    }
}

/// The messages, in their own view: they change with every streamed frame,
/// and redrawing the whole chat screen that often reset its open menus.
private struct ChatMessageList: View {
    let model: ChatModel
    @Binding var scrollTarget: Int?
    let onEdit: (Int) -> Void
    /// Reading older messages: the way back to the last one shows.
    @State private var isAwayFromEnd = false

    var body: some View {
        let messages = model.messages
        let streamingIndex = model.streamingIndex
        let theme = model.app.themeSettings
        let fontFamily = model.app.appFontFamily
        let hasBackground = effectiveBackdrop(for: model) != nil
        let look = MessageLook(model: model)

        ScrollViewReader { scrollProxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: theme.chatDisplay == 2 ? 18 : 10) {
                    ForEach(messages.indices, id: \.self) { index in
                        // Retiring rows may render after a failed stream removes
                        // its placeholder. Read the row's snapshot, not a live index.
                        MessageRow(
                            model: model,
                            index: index,
                            message: messages[index],
                            displayText: model.displayText(at: index),
                            isLast: index == messages.count - 1,
                            isStreaming: index == streamingIndex,
                            isGenerating: model.isGenerating,
                            theme: theme,
                            fontFamily: fontFamily,
                            hasBackground: hasBackground,
                            look: look
                        ) {
                            onEdit(index)
                        }
                        .equatable()
                        .id(index)
                    }
                }
                .padding(.horizontal, theme.chatDisplay == 2 ? 16 : 14)
                .padding(.vertical, 16)
            }
            .task(id: model.lookOwner) {
                if let character = model.isGroup ? model.groupMembers.first : model.character {
                    await CoverPalette.shared.prepare(character, in: model.app)
                }
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                // More than half a screen above the end.
                let end = geometry.contentSize.height + geometry.contentInsets.bottom
                return end - geometry.visibleRect.maxY > geometry.containerSize.height / 2
            } action: { _, isAway in
                withAnimation(.snappy) { isAwayFromEnd = isAway }
            }
            .overlay(alignment: .bottom) {
                if isAwayFromEnd, !messages.isEmpty {
                    Button {
                        withAnimation(.snappy) {
                            scrollProxy.scrollTo(messages.count - 1, anchor: .bottom)
                        }
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 40, height: 40)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .padding(.bottom, 8)
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityLabel(Text("Ir al último mensaje"))
                }
            }
            .onChange(of: scrollTarget) { _, target in
                guard let target else { return }
                withAnimation(.snappy) {
                    scrollProxy.scrollTo(target, anchor: .center)
                }
                scrollTarget = nil
            }
        }
    }
}

/// What is behind a chat, ready to draw.
private enum ChatBackdrop: Equatable {
    case color(CoverColor)
    case picture(URL, isPortrait: Bool)
}

/// Nil leaves the app's plain canvas.
@MainActor
private func effectiveBackdrop(for model: ChatModel) -> ChatBackdrop? {
    let app = model.app
    switch app.chatLook(for: model).backdrop {
    case nil, ChatLook.Backdrop.none?:
        return nil
    case .color?:
        let character = model.isGroup ? model.groupMembers.first : model.character
        return character.flatMap { CoverPalette.shared.field(of: $0, in: app) }.map(ChatBackdrop.color)
    case .art?:
        guard !model.isGroup, let url = app.avatarURL(for: model.character) else { return nil }
        return .picture(url, isPortrait: true)
    case .file(let name)?:
        return app.backgroundURL(named: name).map { .picture($0, isPortrait: false) }
    }
}

/// The chat's background, apart from the screen like the list so streaming
/// messages never redraw it.
private struct ChatBackgroundLayer: View {
    let model: ChatModel

    var body: some View {
        let app = model.app
        // Light theme text gets a dark shade, dark text a light one.
        let prefersDark = ReadingScheme.prefersDarkScrim(for: app.themeSettings)
        switch effectiveBackdrop(for: model) {
        case .picture(let url, let isPortrait)?:
            let theme = app.themeSettings
            GeometryReader { proxy in
                ChatBackgroundView(
                    url: url,
                    fitting: app.backgroundSettings.fitting,
                    isPortraitMode: isPortrait,
                    revision: isPortrait ? app.avatarRevisions[model.character.avatar, default: 0] : 0,
                    tint: theme.chatTintColor ?? theme.blurTintColor,
                    prefersDarkScrim: prefersDark,
                    model: model,
                    size: proxy.size
                )
            }
            .ignoresSafeArea()
        case .color(let color)?:
            Color(color)
                .overlay { ChatShade(model: model, color: prefersDark ? .black : .white) }
                .ignoresSafeArea()
        case nil:
            ObsidianTheme.canvas.ignoresSafeArea()
        }
    }
}

/// The shade over a background. Its own view: moving the slider redraws only
/// this, not the chat.
private struct ChatShade: View {
    let model: ChatModel
    let color: Color

    var body: some View {
        color.opacity(model.shownDim)
    }
}

/// One message, adapting to `theme.chatDisplay` (0: Character.AI-style cards,
/// 1: bubbles, 2: document).
///
/// Equal while its message and place are unchanged, so a reply streaming into
/// another row does not redraw it (and close its context menu).
struct MessageRow: View, Equatable {
    let model: ChatModel
    let index: Int
    let message: ChatMessage
    /// The text as shown (macros, display regex), worked out by the list.
    let displayText: String
    let isLast: Bool
    let isStreaming: Bool
    let isGenerating: Bool
    let theme: ThemeSettings
    let fontFamily: AppFontFamily
    let hasBackground: Bool
    let look: MessageLook
    let onEdit: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    /// Everything but the edit action, a new closure on every redraw.
    nonisolated static func == (lhs: MessageRow, rhs: MessageRow) -> Bool {
        lhs.model === rhs.model && lhs.index == rhs.index && lhs.isLast == rhs.isLast
            && lhs.isStreaming == rhs.isStreaming && lhs.isGenerating == rhs.isGenerating
            && lhs.hasBackground == rhs.hasBackground && lhs.look == rhs.look && lhs.fontFamily == rhs.fontFamily
            && lhs.displayText == rhs.displayText && lhs.message == rhs.message && lhs.theme == rhs.theme
    }

    private var speakerName: String {
        message.name.isEmpty ? model.displayTitle : message.name
    }

    private var canHorizontalSwipe: Bool {
        isLast && !message.isUser && !isGenerating
    }

    var body: some View {
        if message.isUser {
            userMessageView
        } else {
            characterMessageView
        }
    }

    @ViewBuilder
    private var userMessageView: some View {
        let isDocument = theme.chatDisplay == 2
        let color = isDocument ? nil : look.userColor
        let bubbleFill: Color = color.map { Color($0) } ?? (isDocument
            ? ObsidianTheme.cardSurface(overBackdrop: hasBackground, colorScheme: colorScheme)
            : ObsidianTheme.userBubbleSurface(overBackdrop: hasBackground, colorScheme: colorScheme))

        HStack(alignment: .bottom, spacing: 0) {
            Spacer(minLength: 56)
            VStack(alignment: .trailing, spacing: 6) {
                MessageAttachmentsView(message: message, store: model.app.store)
                if !message.text.isEmpty {
                    RichMessageView(
                        displayText,
                        theme: theme,
                        hasBackground: hasBackground,
                        isOnColor: color != nil,
                        fontDesign: fontFamily.fontDesign
                    )
                    .padding(.horizontal, 15)
                    .padding(.vertical, 10)
                    .background(bubbleFill, in: Self.bubbleShape(isUser: true))
                }
            }
            .contextMenu { menu }
        }
    }

    /// Rounder everywhere but the corner next to whoever is speaking.
    private static func bubbleShape(isUser: Bool) -> UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: 21,
            bottomLeadingRadius: isUser ? 21 : 7,
            bottomTrailingRadius: isUser ? 7 : 21,
            topTrailingRadius: 21,
            style: .continuous
        )
    }

    @ViewBuilder
    private var characterMessageView: some View {
        let muted = ObsidianTheme.resolvedMutedText(for: colorScheme)
        switch theme.chatDisplay {
        case 2:
            // Documento: full-width unboxed reading on canvas.
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 8) {
                    characterHeader(avatarSize: 22)
                    replyBodyContent(expandWidth: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contextMenu { menu }
                .simultaneousGesture(swipeDragGesture, including: canHorizontalSwipe ? .all : .subviews)

                if isLast, !isGenerating {
                    lastReplyFooter
                }
            }

        default:
            // Standard (0): bubbles; the face only where someone else may be
            // speaking. Bubbles (1) always show it.
            HStack(alignment: .top, spacing: 9) {
                if model.isGroup || theme.chatDisplay == 1 {
                    Avatar(
                        url: model.messageCharacterAvatarURL(message),
                        size: 32,
                        cornerRadius: 10,
                        revision: model.messageCharacterRevision(message)
                    )
                }

                VStack(alignment: .leading, spacing: 4) {
                    VStack(alignment: .leading, spacing: 5) {
                        if model.isGroup, !speakerName.isEmpty {
                            Text(verbatim: speakerName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(muted)
                                .lineLimit(1)
                        }
                        bubble(replyBodyContent(expandWidth: false))
                    }
                    .contextMenu { menu }
                    .simultaneousGesture(swipeDragGesture, including: canHorizontalSwipe ? .all : .subviews)

                    if isLast, !isGenerating {
                        lastReplyFooter
                    }
                }
                Spacer(minLength: look.bubble == .bare ? 12 : 40)
            }
        }
    }

    /// One view whatever the style: only its numbers change, so switching never
    /// takes a message off the screen and puts it back.
    private func bubble(_ content: some View) -> some View {
        let isBare = look.bubble == .bare
        let isGlass = look.bubble == .glass && hasBackground
        let halo: Color = colorScheme == .dark ? .black : .white
        let shape = Self.bubbleShape(isUser: false)
        return content
            .shadow(color: halo.opacity(isBare && hasBackground ? 0.85 : 0), radius: 3)
            .padding(.horizontal, isBare ? 4 : 15)
            .padding(.vertical, isBare ? 4 : 11)
            .background {
                if isBare, hasBackground {
                    // A shade with no edges: the text stays readable over light
                    // clothes or hair without looking like a bubble.
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .fill(halo.opacity(0.5))
                        .padding(-5)
                        .blur(radius: 13)
                } else if !isBare {
                    if isGlass { shape.fill(.ultraThinMaterial) }
                    // Under glass too, thinner: the material can take a moment.
                    shape.fill(ObsidianTheme.resolvedSurfaceRaised(for: colorScheme).opacity(isGlass ? 0.42 : 1))
                }
            }
    }

    private func characterHeader(avatarSize: CGFloat) -> some View {
        HStack(spacing: 8) {
            Avatar(
                url: model.messageCharacterAvatarURL(message),
                size: avatarSize,
                revision: model.messageCharacterRevision(message)
            )
            Text(verbatim: speakerName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary.opacity(0.72))
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private func replyBodyContent(expandWidth: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ReasoningBlock(message: message, isThinking: isStreaming && model.reasoningPhase == .thinking)
            if (isStreaming || (isLast && isGenerating)), message.text.isEmpty || message.text == "..." {
                ProgressView().controlSize(.small)
            } else if !message.text.isEmpty {
                if expandWidth {
                    RichMessageView(
                        displayText,
                        theme: theme,
                        hasBackground: hasBackground,
                        isStreaming: isStreaming,
                        fontDesign: fontFamily.fontDesign
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    RichMessageView(
                        displayText,
                        theme: theme,
                        hasBackground: hasBackground,
                        isStreaming: isStreaming,
                        fontDesign: fontFamily.fontDesign
                    )
                }
            }
            MessageAttachmentsView(message: message, store: model.app.store)
        }
    }

    private var lastReplyFooter: some View {
        let muted = ObsidianTheme.resolvedMutedText(for: colorScheme)
        let isCut = model.isCut(message, at: index)
        return HStack(spacing: 4) {
            SwipeBar(model: model, message: message, index: index)

            Button {
                model.regenerate()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(muted)
                    .frame(minWidth: 38, minHeight: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("Regenerar"))

            Button {
                model.continueLast()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "text.append")
                    if isCut {
                        Text("Cortada")
                    }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(isCut ? Color.orange : muted)
                .frame(minWidth: 38, minHeight: 38)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text(isCut ? "Respuesta cortada. Continuar" : "Continuar"))
        }
    }

    private var swipeDragGesture: some Gesture {
        DragGesture(minimumDistance: 28, coordinateSpace: .local)
            .onEnded { value in
                guard canHorizontalSwipe else { return }
                guard value.startLocation.x > 36 else { return }
                let dx = value.translation.width
                let dy = value.translation.height
                guard abs(dx) > 64, abs(dx) > abs(dy) * 1.8 else { return }
                let count = message.swipes?.count ?? 1
                let current = (message.swipeID ?? 0) + 1
                if dx < -64 {
                    guard !(index == 0 && current >= count) else { return }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    model.swipe(forward: true)
                } else if dx > 64 {
                    guard current > 1 else { return }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    model.swipe(forward: false)
                }
            }
    }

    @ViewBuilder private var menu: some View {
        Button("Copiar", systemImage: "doc.on.doc") { UIPasteboard.general.string = message.text }
        // While generating, each streamed frame replaces the chat with the
        // generation's copy, so an edit made now would be lost.
        Button("Editar", systemImage: "pencil", action: onEdit)
            .disabled(isGenerating)
        Button("Crear rama", systemImage: "arrow.triangle.branch") {
            Task { await model.createBranch(at: index) }
        }
        .disabled(isGenerating)
        if isLast, !message.isUser {
            Button("Regenerar", systemImage: "arrow.clockwise") { model.regenerate() }
            Button("Continuar", systemImage: "text.append") { model.continueLast() }
        }
        Button("Borrar", systemImage: "trash", role: .destructive) { model.delete(at: index) }
            .disabled(isGenerating)
    }
}

/// Reasoning, folded away: a pulsing symbol while thinking, its text on tap.
struct ReasoningBlock: View {
    let message: ChatMessage
    let isThinking: Bool
    @Environment(\.colorScheme) private var colorScheme
    @State private var expanded = false

    private var reasoning: String { message.extra["reasoning"]?.stringValue ?? "" }
    private var seconds: Int? {
        guard let duration = message.extra["reasoning_duration"]?.doubleValue, duration > 0 else { return nil }
        return (duration / 1000).rounded().clampedInt
    }

    var body: some View {
        let muted = ObsidianTheme.resolvedMutedText(for: colorScheme)
        let fill = ObsidianTheme.resolvedSurfaceMuted(for: colorScheme)
        if isThinking || !reasoning.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    withAnimation(.snappy) { expanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "brain")
                            .symbolEffect(.pulse, isActive: isThinking)
                        if let seconds {
                            Text("\(seconds) s").monospacedDigit()
                        }
                        Image(systemName: "chevron.right")
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                            .imageScale(.small)
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(muted)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(fill, in: Capsule())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("Razonamiento"))
                if expanded {
                    Text(reasoning)
                        .font(.footnote)
                        .lineSpacing(3)
                        .foregroundStyle(muted)
                        .textSelection(.enabled)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
    }
}

/// Swipes of the last reply: single next chevron when only one variant exists,
/// or compact `< n/m >` capsule once multiple variants exist.
struct SwipeBar: View {
    let model: ChatModel
    let message: ChatMessage
    let index: Int

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let count = message.swipes?.count ?? 1
        let current = (message.swipeID ?? 0) + 1
        let muted = ObsidianTheme.resolvedMutedText(for: colorScheme)
        if count > 1 {
            let canGoBack = current > 1
            let canGoForward = !(index == 0 && current >= count)
            HStack(spacing: 0) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    model.swipe(forward: false)
                } label: {
                    Image(systemName: "chevron.left")
                        .frame(minWidth: 38, minHeight: 38)
                        .contentShape(Rectangle())
                        .opacity(canGoBack ? 1 : 0.3)
                }
                .disabled(!canGoBack)
                .accessibilityLabel(Text("Anterior"))

                Text(verbatim: "\(current)/\(count)")
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(muted)
                    .padding(.horizontal, 2)

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    model.swipe(forward: true)
                } label: {
                    Image(systemName: "chevron.right")
                        .frame(minWidth: 38, minHeight: 38)
                        .contentShape(Rectangle())
                        .opacity(canGoForward ? 1 : 0.3)
                }
                .disabled(!canGoForward)
                .accessibilityLabel(Text("Siguiente"))
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.primary)
            .buttonStyle(.borderless)
            .padding(.horizontal, 2)
            .background(ObsidianTheme.resolvedSurfaceRaised(for: colorScheme), in: Capsule())
        } else if index > 0 {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                model.swipe(forward: true)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(muted)
                    .frame(minWidth: 38, minHeight: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("Siguiente"))
        }
    }
}

/// The input bar: actions, text, send or stop.
struct Composer: View {
    @Bindable var model: ChatModel
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var focused: Bool
    @State private var showsPhotoPicker = false
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var showsFileImporter = false

    var body: some View {
        let muted = ObsidianTheme.resolvedMutedText(for: colorScheme)
        let color = MessageLook(model: model).userColor
        let sendBackground: Color = color.map { Color($0) } ?? (colorScheme == .dark
            ? Color(red: 0.949, green: 0.949, blue: 0.961)
            : Color(red: 0.094, green: 0.094, blue: 0.114))
        let sendForeground: Color = color != nil ? .white : colorScheme == .dark
            ? Color(red: 0.063, green: 0.063, blue: 0.078)
            : Color(red: 0.973, green: 0.973, blue: 0.980)

        HStack(alignment: .bottom, spacing: 4) {
            Menu {
                Button("Adjuntar imagen", systemImage: "photo") { showsPhotoPicker = true }
                Button("Adjuntar archivo", systemImage: "doc") { showsFileImporter = true }
                Divider()
                Button("Hablar por mí", systemImage: "person.wave.2") { model.impersonate() }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(muted)
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
            }
            .disabled(model.isGenerating || model.isExecutingScript)
            .accessibilityLabel(Text("Más"))

            TextField("", text: $model.draft, axis: .vertical)
                .accessibilityLabel(Text("Mensaje"))
                .accessibilityIdentifier("chat.composer")
                .lineLimit(1...6)
                .focused($focused)
                .padding(.vertical, 9)

            let canSend = !(model.isExecutingScript && !model.isGenerating)
            Button {
                if model.isGenerating {
                    model.stop()
                } else {
                    model.send()
                }
            } label: {
                Image(systemName: model.isGenerating ? "stop.fill" : "arrow.up")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(sendForeground)
                    .frame(width: 34, height: 34)
                    .background(sendBackground.opacity(canSend ? 1 : 0.35), in: Circle())
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .accessibilityLabel(Text(model.isGenerating ? "Detener" : "Enviar"))
            .accessibilityIdentifier("chat.send")
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .photosPicker(isPresented: $showsPhotoPicker, selection: $selectedPhotos, maxSelectionCount: 5, matching: .images)
        .onChange(of: selectedPhotos) { _, items in
            guard !items.isEmpty else { return }
            selectedPhotos = []
            importPhotos(items)
        }
        .fileImporter(
            isPresented: $showsFileImporter,
            allowedContentTypes: [.text, .json, .image, .item],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                importFiles(urls)
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError {
                    model.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func importPhotos(_ items: [PhotosPickerItem]) {
        Task {
            for item in items {
                do {
                    guard let raw = try await item.loadTransferable(type: Data.self) else {
                        throw DataStoreError.invalidFile("imagen")
                    }
                    let attachment = try await Task.detached(priority: .userInitiated) {
                        try Self.makeImageAttachment(from: raw, baseName: "photo_\(Int(Date().timeIntervalSince1970))")
                    }.value
                    model.addAttachment(attachment)
                } catch {
                    model.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func importFiles(_ urls: [URL]) {
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> ([ChatAttachment], [String]) in
                var loaded: [ChatAttachment] = []
                var failures: [String] = []
                for url in urls {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    do {
                        let data = try Data(contentsOf: url)
                        let fileName = url.lastPathComponent
                        let type = UTType(filenameExtension: url.pathExtension)
                        if type?.conforms(to: .image) == true || Self.hasImageSignature(data) {
                            let stem = url.deletingPathExtension().lastPathComponent
                            loaded.append(try Self.makeImageAttachment(from: data, baseName: stem.isEmpty ? "image" : stem))
                        } else if let text = String(data: data, encoding: .utf8) {
                            loaded.append(.file(data: data, fileName: fileName, textContent: text))
                        } else {
                            throw DataStoreError.invalidFile(fileName)
                        }
                    } catch {
                        failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
                    }
                }
                return (loaded, failures)
            }.value
            for item in result.0 {
                model.addAttachment(item)
            }
            if !result.1.isEmpty {
                model.errorMessage = result.1.joined(separator: "\n")
            }
        }
    }

    nonisolated private static func hasImageSignature(_ data: Data) -> Bool {
        let bytes = [UInt8](data.prefix(12))
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return true }
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) { return true }
        if bytes.count >= 6, bytes[0] == 0x47, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x38 { return true }
        return false
    }

    nonisolated private static func makeImageAttachment(from data: Data, baseName: String) throws -> ChatAttachment {
        let bytes = [UInt8](data.prefix(12))
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) {
            return .image(data: data, mimeType: "image/png", fileName: "\(baseName).png", title: "")
        }
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) {
            return .image(data: data, mimeType: "image/jpeg", fileName: "\(baseName).jpg", title: "")
        }
        if bytes.count >= 6, bytes[0] == 0x47, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x38 {
            return .image(data: data, mimeType: "image/gif", fileName: "\(baseName).gif", title: "")
        }
        let png = try AvatarImage.png(from: data)
        return .image(data: png, mimeType: "image/png", fileName: "\(baseName).png", title: "")
    }
}

/// The group's chats, newest first.
struct GroupChatListSheet: View {
    let model: ChatModel
    @Environment(\.dismiss) private var dismiss
    /// Read off the main thread: listing parses every chat file.
    @State private var chats: [ChatInfo] = []

    var body: some View {
        NavigationStack {
            List {
                ForEach(chats) { info in
                    let isActive = info.fileID == model.chatName
                    Button {
                        model.open(info)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                if isActive {
                                    Image(systemName: "checkmark")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(ObsidianTheme.primaryAction)
                                }
                                Text(info.fileID)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                            }
                            Text(info.lastMessage)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    .swipeActions {
                        Button("Borrar", systemImage: "trash", role: .destructive) {
                            Task {
                                await model.deleteGroupChat(info)
                                await reload()
                            }
                        }
                        .disabled(model.isGenerating)
                    }
                }
            }
            .obsidianFormStyle()
            .navigationTitle("Chats")
            .navigationBarTitleDisplayMode(.inline)
            .task { await reload() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(Text("Cerrar"))
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        model.startNewChat()
                        dismiss()
                    } label: { Image(systemName: "square.and.pencil") }
                        .disabled(model.isGenerating)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func reload() async {
        guard let store = model.app.store, let group = model.group else { return }
        chats = await Task.detached(priority: .userInitiated) {
            store.listGroupChats(group: group)
        }.value
    }
}

private final class ChatBackgroundCache: @unchecked Sendable {
    static let shared = ChatBackgroundCache()
    /// Weighed by decoded bytes: without a limit, scrolling hundreds of
    /// chat backgrounds, a few screens worth keeps them all in memory until iOS stops the app.
    private let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 64 * 1024 * 1024
        return cache
    }()

    func cached(_ url: URL, pixels: Int, revision: Int = 0) -> UIImage? {
        cache.object(forKey: key(url, pixels, revision))
    }

    func load(_ url: URL, pixels: Int, revision: Int = 0) async -> UIImage? {
        if let image = cached(url, pixels: pixels, revision: revision) {
            return image
        }
        let image = await Task.detached(priority: .userInitiated) { () -> Handoff<UIImage?> in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return Handoff(value: nil) }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: pixels,
            ]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                return Handoff(value: nil)
            }
            return Handoff(value: UIImage(cgImage: cgImage))
        }.value.value
        if let image {
            cache.setObject(image, forKey: key(url, pixels, revision), cost: image.decodedByteCount)
        }
        return image
    }

    private func key(_ url: URL, _ pixels: Int, _ revision: Int) -> NSString {
        "\(url.path)#\(pixels)#\(revision)" as NSString
    }
}

private struct ChatBackgroundView: View {
    let url: URL
    let fitting: BackgroundFitting
    let isPortraitMode: Bool
    let revision: Int
    let tint: ThemeColor?
    let prefersDarkScrim: Bool
    /// Read here, not passed in: moving a slider then redraws only the
    /// background, not the chat.
    let model: ChatModel
    let size: CGSize

    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?

    /// The theme's tint if it has one; otherwise black under light text and
    /// white under dark text.
    private var shade: Color {
        if let tint {
            return Color(red: tint.red, green: tint.green, blue: tint.blue)
        }
        return prefersDarkScrim ? .black : .white
    }

    /// Heavier at the bottom, where the newest messages and the composer sit,
    /// and at the top under the title.
    private var scrim: some View {
        let dim = model.shownDim
        return LinearGradient(
            stops: [
                .init(color: shade.opacity(dim * 0.9), location: 0),
                .init(color: shade.opacity(dim * 0.7), location: 0.35),
                .init(color: shade.opacity(dim * 0.85), location: 0.7),
                .init(color: shade.opacity(min(dim * 1.2, 0.95)), location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    var body: some View {
        ZStack {
            if let image {
                fittedImage(image)
                    .blur(radius: model.shownBlur, opaque: true)
            }
            scrim
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .task(id: "\(url.path)#\(revision)#\(Int(max(size.width, size.height)))#\(scale)") {
            let maxDimension = max(size.width, size.height, 400)
            let pixels = min(max(Int(maxDimension * scale), 800), 2400)
            if let cached = ChatBackgroundCache.shared.cached(url, pixels: pixels, revision: revision) {
                image = cached
                return
            }
            let loaded = await ChatBackgroundCache.shared.load(url, pixels: pixels, revision: revision)
            guard !Task.isCancelled else { return }
            image = loaded
        }
    }

    @ViewBuilder
    private func fittedImage(_ uiImage: UIImage) -> some View {
        if isPortraitMode {
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFill()
                .frame(width: size.width, height: size.height, alignment: .top)
        } else {
            switch fitting {
            case .classic, .cover:
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
            case .contain:
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size.width, height: size.height)
            case .stretch:
                Image(uiImage: uiImage)
                    .resizable()
                    .frame(width: size.width, height: size.height)
            case .center:
                Image(uiImage: uiImage)
            }
        }
    }
}

private struct ScriptEchoBanner: View {
    let banner: STScriptEcho
    let onDismiss: () -> Void

    private var icon: String {
        switch banner.severity {
        case "error": "xmark.octagon.fill"
        case "warning": "exclamationmark.triangle.fill"
        case "success": "checkmark.circle.fill"
        default: "info.circle.fill"
        }
    }

    private var tint: Color {
        switch banner.severity {
        case "error": .red
        case "warning": .orange
        case "success": .green
        default: ObsidianTheme.primaryAction
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 1) {
                if let title = banner.title, !title.isEmpty {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                Text(banner.text)
                    .font(.caption)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Cerrar"))
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
    }
}

/// Over a background picture, system colours (names, reasoning, swipes, bars)
/// follow the shade: light on a dark one, dark on a light one.
private struct ReadingScheme: ViewModifier {
    let overrideScheme: ColorScheme?
    @Environment(\.colorScheme) private var scheme

    static func prefersDarkScrim(for theme: ThemeSettings) -> Bool {
        theme.mainTextColor.relativeLuminance > 0.55
    }

    static func override(for model: ChatModel) -> ColorScheme? {
        guard effectiveBackdrop(for: model) != nil else { return nil }
        // Light theme text gets a dark shade over the picture, dark text a light one.
        return prefersDarkScrim(for: model.app.themeSettings) ? .dark : .light
    }

    static func interfaceStyle(for scheme: ColorScheme?) -> UIUserInterfaceStyle {
        scheme.map { $0 == .dark ? .dark : .light } ?? .unspecified
    }

    /// One branch, so adding or removing a background keeps the message list
    /// (and its scroll position) instead of rebuilding it.
    func body(content: Content) -> some View {
        content.environment(\.colorScheme, overrideScheme ?? scheme)
    }
}

/// Matches the hosting navigation bar's light/dark interface style to the chat
/// backdrop without replacing its transparent Liquid Glass material.
private struct NavigationBarStyleBridge: UIViewControllerRepresentable {
    let style: UIUserInterfaceStyle

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        controller.style = style
        return controller
    }

    func updateUIViewController(_ uiViewController: Controller, context: Context) {
        uiViewController.style = style
        uiViewController.applyStyleIfAttached()
    }

    static func dismantleUIViewController(_ uiViewController: Controller, coordinator: Void) {
        uiViewController.releaseTrackedBarIfOwned()
    }

    final class Controller: UIViewController {
        private static let owners = NSMapTable<UINavigationBar, Controller>(
            keyOptions: [.weakMemory, .objectPointerPersonality],
            valueOptions: [.weakMemory, .objectPointerPersonality]
        )

        var style: UIUserInterfaceStyle = .unspecified
        private weak var trackedBar: UINavigationBar?

        private final class ProbeView: UIView {
            var onMoveToWindow: (() -> Void)?

            override func didMoveToWindow() {
                super.didMoveToWindow()
                if window != nil {
                    onMoveToWindow?()
                }
            }
        }

        override func loadView() {
            let probe = ProbeView()
            probe.isHidden = true
            probe.isUserInteractionEnabled = false
            probe.onMoveToWindow = { [weak self] in
                self?.applyStyleIfAttached()
            }
            view = probe
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent != nil {
                applyStyleIfAttached()
            } else {
                releaseTrackedBarIfOwned()
            }
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            applyStyleIfAttached()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            applyStyleIfAttached()
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            guard let bar = navigationController?.navigationBar, isPoppingFromNavigationStack else { return }
            if let coordinator = transitionCoordinator {
                coordinator.animate(alongsideTransition: { [weak self, weak bar] _ in
                    guard let self, let bar else { return }
                    if Self.owners.object(forKey: bar) === self, bar.overrideUserInterfaceStyle != .unspecified {
                        bar.overrideUserInterfaceStyle = .unspecified
                    }
                }, completion: { [weak self, weak bar] context in
                    guard let self, let bar else { return }
                    if context.isCancelled {
                        self.forceApplyStyle(on: bar)
                    } else {
                        self.releaseBarIfOwned(bar)
                    }
                })
            } else {
                releaseBarIfOwned(bar)
            }
        }

        func applyStyleIfAttached() {
            guard parent != nil || viewIfLoaded?.window != nil,
                  !isPoppingFromNavigationStack,
                  let bar = navigationController?.navigationBar else { return }
            forceApplyStyle(on: bar)
        }

        func releaseTrackedBarIfOwned() {
            guard let bar = trackedBar else { return }
            releaseBarIfOwned(bar)
        }

        private func forceApplyStyle(on bar: UINavigationBar) {
            trackedBar = bar
            Self.owners.setObject(self, forKey: bar)
            if bar.overrideUserInterfaceStyle != style {
                bar.overrideUserInterfaceStyle = style
            }
        }

        private func releaseBarIfOwned(_ bar: UINavigationBar) {
            if Self.owners.object(forKey: bar) === self {
                if bar.overrideUserInterfaceStyle != .unspecified {
                    bar.overrideUserInterfaceStyle = .unspecified
                }
                Self.owners.removeObject(forKey: bar)
            }
            if trackedBar === bar {
                trackedBar = nil
            }
        }

        private var isPoppingFromNavigationStack: Bool {
            guard let nav = navigationController else { return false }
            var current: UIViewController? = self
            while let vc = current {
                if vc.parent === nav {
                    return vc.isMovingFromParent
                }
                current = vc.parent
            }
            return false
        }
    }
}

/// Who the chat is with: clean centered title only (tap opens profile sheet).
struct ChatTitle: View {
    let model: ChatModel
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 9) {
                if model.isGroup {
                    GroupAvatarCollage(app: model.app, members: model.groupMembers, size: 32)
                } else {
                    CoverView(app: model.app, character: model.character, style: .thumbnail)
                        .frame(width: 32, height: 32)
                        .clipShape(Circle())
                }
                Text(verbatim: model.displayTitle)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .padding(.leading, 6)
            .padding(.trailing, 15)
            .padding(.vertical, 6)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .accessibilityLabel(Text(model.displayTitle))
        .accessibilityHint(Text(model.isGroup ? "Abrir detalles del grupo" : "Abrir perfil del personaje"))
    }
}

/// The model that answers, switchable in one tap. Like SillyTavern, the
/// choice is global: every chat uses the active connection.
struct ModelMenu: View {
    let app: AppModel
    @State private var showsModelPicker = false
    @State private var showsProviderPicker = false

    /// "NanoGPT · ArliAI" when a provider was chosen for the model.
    private var service: String {
        [app.provider.title, app.modelProviderName].compactMap(\.self).joined(separator: " · ")
    }

    var body: some View {
        let current = app.currentModel
        let library = app.connectionProfileLibrary
        let profiles = library.profiles
        Menu {
            if !app.models.isEmpty {
                if app.modelChoices.count <= 25 {
                    Picker(selection: Binding(get: { app.currentModel }, set: { app.setModel($0) })) {
                        ForEach(app.modelChoices, id: \.self) { Text(verbatim: $0).tag($0) }
                    } label: {
                        EmptyView()
                    }
                    .pickerStyle(.inline)
                } else {
                    Button("Elegir modelo", systemImage: "magnifyingglass") {
                        showsModelPicker = true
                    }
                }
            }
            Button("Recargar modelos", systemImage: "arrow.clockwise") {
                Task { await app.loadModels() }
            }
            if app.provider == .nanoGPT, !current.isEmpty {
                Button("Proveedor", systemImage: "server.rack") {
                    showsProviderPicker = true
                }
            }
            if !profiles.isEmpty {
                Section("Perfiles de conexión") {
                    ForEach(profiles) { profile in
                        Button {
                            Task {
                                await app.applyConnectionProfile(profile)
                                await app.loadModels(quiet: true)
                            }
                        } label: {
                            if library.selectedProfileID == profile.id {
                                Label(profile.name, systemImage: "checkmark")
                            } else {
                                Text(verbatim: profile.name)
                            }
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 12) {
                if app.isLoadingModels {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 14, height: 14)
                } else {
                    ConnectionDot(check: app.connectionCheck)
                        .frame(width: 14, height: 14)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: current.isEmpty ? app.provider.title : current)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if !current.isEmpty {
                        Text(verbatim: service)
                            .font(.caption)
                            .foregroundStyle(ObsidianTheme.mutedText)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ObsidianTheme.mutedText)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(ObsidianTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Modelo"))
        .accessibilityValue(Text(verbatim: current))
        .task(id: app.modelProvider) {
            // For its name; automatic has none to show.
            if app.modelProvider != nil { await app.loadModelProviders() }
        }
        .sheet(isPresented: $showsModelPicker) {
            ModelPickerSheet(app: app)
        }
        .sheet(isPresented: $showsProviderPicker) {
            ModelProviderSheet(app: app)
        }
    }
}

/// Visual character profile sheet: fits cleanly inside `.medium` without scrolling.
private struct CharacterProfileSheet: View {
    let model: ChatModel
    let onNewChat: () -> Void
    let onOpenChats: () -> Void
    let onOpenBackground: () -> Void
    let onOpenPersonas: () -> Void
    let onEdit: () -> Void

    @Environment(\.dismiss) private var dismiss

    private var tags: [String] {
        let app = model.app
        let avatar = model.character.avatar
        let tagIDs = app.tagLibrary.tagIDs(for: avatar)
        let libraryTags = tagIDs.isEmpty ? [] : app.tagLibrary.tagNames(for: avatar)
        let source = libraryTags.isEmpty ? model.character.tags : libraryTags
        var seen = Set<String>()
        var result: [String] = []
        for entry in source {
            let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else { continue }
            result.append(trimmed)
            if result.count == 3 { break }
        }
        return result
    }

    private var creator: String {
        model.character.creator.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var activePersonaName: String {
        let app = model.app
        let matched = app.personas.first(where: { $0.avatar == model.personaAvatar })?.name
        let candidate = (matched ?? app.userName).trimmingCharacters(in: .whitespacesAndNewlines)
        return candidate.isEmpty ? "Persona" : candidate
    }

    var body: some View {
        let app = model.app
        let character = model.character
        let editDisabled = model.isGenerating || app.isWritingCharacter

        ScrollView {
            VStack(spacing: 14) {
                VStack(spacing: 10) {
                    PortraitImage(
                        url: app.avatarURL(for: character),
                        pixels: 360,
                        revision: app.avatarRevisions[character.avatar, default: 0]
                    )
                    .frame(width: 76, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                    VStack(spacing: 4) {
                        Text(verbatim: character.name)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)

                        if !creator.isEmpty {
                            Text(verbatim: creator)
                                .font(.caption)
                                .foregroundStyle(ObsidianTheme.mutedText)
                                .lineLimit(1)
                        }

                        if !tags.isEmpty {
                            HStack(spacing: 6) {
                                ForEach(tags, id: \.self) { tag in
                                    Text(verbatim: tag)
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(ObsidianTheme.mutedText)
                                        .lineLimit(1)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(ObsidianTheme.surfaceRaised, in: Capsule())
                                }
                            }
                            .padding(.top, 2)
                        }
                    }
                }
                .frame(maxWidth: .infinity)

                HStack(spacing: 8) {
                    ProfileActionButton(
                        title: "Nuevo",
                        systemImage: "square.and.pencil",
                        isDisabled: model.isGenerating,
                        action: onNewChat
                    )
                    ProfileActionButton(
                        title: "Chats",
                        systemImage: "bubble.left.and.bubble.right",
                        action: onOpenChats
                    )
                    ProfileActionButton(
                        title: "Fondo",
                        systemImage: "photo",
                        action: onOpenBackground
                    )
                    ProfilePersonaButton(
                        name: activePersonaName,
                        avatarURL: app.personaAvatarURL(model.personaAvatar),
                        revision: app.personaAvatarRevision(model.personaAvatar),
                        action: onOpenPersonas
                    )
                }

                ModelMenu(app: app)

                Button(action: onEdit) {
                    HStack(spacing: 8) {
                        Image(systemName: "pencil")
                            .font(.subheadline.weight(.semibold))
                        Text("Editar tarjeta")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(ObsidianTheme.onPrimaryAction)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(
                        ObsidianTheme.primaryAction.opacity(editDisabled ? 0.35 : 1),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .disabled(editDisabled)
            }
            .padding(.horizontal, 20)
            .padding(.top, 22)
            .padding(.bottom, 20)
        }
        .obsidianCanvas()
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ObsidianTheme.mutedText)
                    .frame(width: 32, height: 32)
                    .background(ObsidianTheme.surfaceRaised, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Cerrar"))
            .padding(.top, 8)
            .padding(.trailing, 8)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(model.app.appColorScheme.preferredColorScheme)
    }
}

/// Visual group profile sheet: fits cleanly inside `.medium` without scrolling.
private struct GroupProfileSheet: View {
    let model: ChatModel
    let onNewChat: () -> Void
    let onOpenChats: () -> Void
    let onOpenBackground: () -> Void
    let onOpenPersonas: () -> Void
    let onEdit: () -> Void

    @Environment(\.dismiss) private var dismiss

    private var activePersonaName: String {
        let app = model.app
        let matched = app.personas.first(where: { $0.avatar == model.personaAvatar })?.name
        let candidate = (matched ?? app.userName).trimmingCharacters(in: .whitespacesAndNewlines)
        return candidate.isEmpty ? "Persona" : candidate
    }

    var body: some View {
        let app = model.app
        let members = model.groupMembers
        let memberNames = members.map(\.name).filter { !$0.isEmpty }.prefix(4).joined(separator: " · ")
        let editDisabled = model.isGenerating

        ScrollView {
            VStack(spacing: 14) {
                VStack(spacing: 10) {
                    GroupAvatarCollage(app: app, members: members, size: 76)

                    VStack(spacing: 4) {
                        Text(verbatim: model.displayTitle)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)

                        if !memberNames.isEmpty {
                            Text(verbatim: memberNames)
                                .font(.caption)
                                .foregroundStyle(ObsidianTheme.mutedText)
                                .lineLimit(1)
                        }
                    }
                }
                .frame(maxWidth: .infinity)

                HStack(spacing: 8) {
                    ProfileActionButton(
                        title: "Nuevo",
                        systemImage: "square.and.pencil",
                        isDisabled: model.isGenerating,
                        action: onNewChat
                    )
                    ProfileActionButton(
                        title: "Chats",
                        systemImage: "bubble.left.and.bubble.right",
                        action: onOpenChats
                    )
                    ProfileActionButton(
                        title: "Fondo",
                        systemImage: "photo",
                        action: onOpenBackground
                    )
                    ProfilePersonaButton(
                        name: activePersonaName,
                        avatarURL: app.personaAvatarURL(model.personaAvatar),
                        revision: app.personaAvatarRevision(model.personaAvatar),
                        action: onOpenPersonas
                    )
                }

                ModelMenu(app: app)

                Button(action: onEdit) {
                    HStack(spacing: 8) {
                        Image(systemName: "pencil")
                            .font(.subheadline.weight(.semibold))
                        Text("Editar grupo")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(ObsidianTheme.onPrimaryAction)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(
                        ObsidianTheme.primaryAction.opacity(editDisabled ? 0.35 : 1),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .disabled(editDisabled)
            }
            .padding(.horizontal, 20)
            .padding(.top, 22)
            .padding(.bottom, 20)
        }
        .obsidianCanvas()
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ObsidianTheme.mutedText)
                    .frame(width: 32, height: 32)
                    .background(ObsidianTheme.surfaceRaised, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Cerrar"))
            .padding(.top, 8)
            .padding(.trailing, 8)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(model.app.appColorScheme.preferredColorScheme)
    }
}

private struct ProfileActionButton: View {
    let title: String
    let systemImage: String
    var isDisabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(height: 22)
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 62)
            .background(ObsidianTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .opacity(isDisabled ? 0.45 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
    }
}

private struct ProfilePersonaButton: View {
    let name: String
    let avatarURL: URL?
    let revision: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Avatar(url: avatarURL, size: 22, revision: revision)
                Text(verbatim: name)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .padding(.horizontal, 4)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 62)
            .background(ObsidianTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Persona: \(name)"))
    }
}
