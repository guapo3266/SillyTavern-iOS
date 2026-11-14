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

    var body: some View {
        let readingScheme = ReadingScheme.override(for: model)

        // The messages change with every streamed frame. Only the list reads
        // them, so the rest of the screen, its menus included, stays put.
        ChatMessageList(model: model, scrollTarget: $scrollTarget) { index in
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
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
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
            .padding(.bottom, 6)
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
            NavigationStack {
                ThemesAndBackgroundsSheet(app: model.app, chat: model, onlyBackground: true)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button { showsBackground = false } label: { Image(systemName: "xmark") }
                                .accessibilityLabel(Text("Cerrar"))
                        }
                    }
            }
            .presentationDetents([.medium, .large])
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

    @ToolbarContentBuilder
    private func toolbarContent(readingScheme: ColorScheme?) -> some ToolbarContent {
        ToolbarItem(placement: .principal) {
            ChatTitle(model: model) {
                if model.isGroup {
                    showsGroupEditor = true
                } else {
                    showsCharacter = true
                }
            }
            .modifier(ReadingScheme(overrideScheme: readingScheme))
        }
        ToolbarItem(placement: .topBarLeading) {
            Button { showsPersonas = true } label: {
                Avatar(url: model.app.personaAvatarURL(model.personaAvatar), size: 28,
                       revision: model.app.personaAvatarRevision(model.personaAvatar))
                    .modifier(ReadingScheme(overrideScheme: readingScheme))
            }
            .accessibilityLabel(Text("Persona"))
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                ControlGroup {
                    Button("Nuevo", systemImage: "square.and.pencil") { model.startNewChat() }
                    Button("Chats", systemImage: "bubble.left.and.bubble.right") { showsChats = true }
                    Button("Buscar", systemImage: "magnifyingglass") { showsSearch = true }
                }
                Section("Contexto") {
                    Button("Nota del autor", systemImage: "note.text") { showsNote = true }
                    Button("World Info", systemImage: "book.closed") { showsWorldInfo = true }
                    Button("Data Bank y vectores", systemImage: "books.vertical") { showsDataBank = true }
                    Button("Resumen", systemImage: "text.quote") { showsSummarize = true }
                }
                Section("Herramientas") {
                    Button("Regex", systemImage: "text.magnifyingglass") { showsRegex = true }
                    Button("Respuestas rápidas", systemImage: "bolt") { showsQuickReplies = true }
                    Button("Inspector de prompt", systemImage: "doc.text.magnifyingglass") { showsPromptInspector = true }
                }
                Section("App") {
                    Button("Fondo", systemImage: "photo") { showsBackground = true }
                    Button("Apariencia", systemImage: "paintbrush") { showsAppearance = true }
                    Button("Perfiles de conexión", systemImage: "point.3.connected.trianglepath.dotted") { showsProfiles = true }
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
        let hasBackground = model.app.effectiveBackgroundURL(chatMetadata: model.chatMetadata) != nil

        ScrollViewReader { scrollProxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 22) {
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
                            theme: theme,
                            hasBackground: hasBackground
                        ) {
                            onEdit(index)
                        }
                        .equatable()
                        .id(index)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 16)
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

/// The chat's background picture, apart from the screen like the list: it
/// depends on the chat metadata.
private struct ChatBackgroundLayer: View {
    let model: ChatModel

    var body: some View {
        let app = model.app
        if let url = app.effectiveBackgroundURL(chatMetadata: model.chatMetadata) {
            let theme = app.themeSettings
            GeometryReader { proxy in
                ChatBackgroundView(
                    url: url,
                    fitting: app.backgroundSettings.fitting,
                    blurRadius: CGFloat(min(max(theme.blurStrength, 0), 30)),
                    tint: theme.chatTintColor ?? theme.blurTintColor,
                    // Light theme text gets a dark shade, dark text a light one.
                    prefersDarkScrim: ReadingScheme.prefersDarkScrim(for: theme),
                    app: app,
                    size: proxy.size
                )
            }
            .ignoresSafeArea()
        }
    }
}

/// One message. Replies sit on the background with the character's picture;
/// the user's own messages are bubbles on the right.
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
    let theme: ThemeSettings
    let hasBackground: Bool
    let onEdit: () -> Void

    /// Everything but the edit action, a new closure on every redraw.
    nonisolated static func == (lhs: MessageRow, rhs: MessageRow) -> Bool {
        lhs.model === rhs.model && lhs.index == rhs.index && lhs.isLast == rhs.isLast
            && lhs.isStreaming == rhs.isStreaming && lhs.hasBackground == rhs.hasBackground
            && lhs.displayText == rhs.displayText && lhs.message == rhs.message && lhs.theme == rhs.theme
    }

    var body: some View {
        if message.isUser {
            HStack(alignment: .bottom) {
                Spacer(minLength: 48)
                VStack(alignment: .trailing, spacing: 6) {
                    MessageAttachmentsView(message: message, store: model.app.store)
                    if !message.text.isEmpty {
                        RichMessageView(displayText, theme: theme, hasBackground: hasBackground)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(Color.accentColor.opacity(0.18), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                }
                .contextMenu { menu }
                Avatar(url: model.app.personaAvatarURL(model.messagePersonaAvatar(message)), size: 28,
                       revision: model.app.personaAvatarRevision(model.messagePersonaAvatar(message)))
            }
        } else {
            HStack(alignment: .top, spacing: 10) {
                Avatar(url: model.messageCharacterAvatarURL(message), size: 36, revision: model.messageCharacterRevision(message))
                VStack(alignment: .leading, spacing: 8) {
                    if model.isGroup, !message.name.isEmpty {
                        Text(message.name)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    ReasoningBlock(message: message, isThinking: isStreaming && model.reasoningPhase == .thinking)
                    if isStreaming, message.text.isEmpty || message.text == "..." {
                        ProgressView().controlSize(.small)
                    } else if !message.text.isEmpty {
                        RichMessageView(displayText, theme: theme, hasBackground: hasBackground, isStreaming: isStreaming)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    MessageAttachmentsView(message: message, store: model.app.store)
                    if isLast, !model.isGenerating {
                        SwipeBar(model: model, message: message, index: index)
                    }
                }
            }
            .contextMenu { menu }
        }
    }

    @ViewBuilder private var menu: some View {
        Button("Copiar", systemImage: "doc.on.doc") { UIPasteboard.general.string = message.text }
        // While generating, each streamed frame replaces the chat with the
        // generation's copy, so an edit made now would be lost.
        Button("Editar", systemImage: "pencil", action: onEdit)
            .disabled(model.isGenerating)
        Button("Crear rama", systemImage: "arrow.triangle.branch") {
            Task { await model.createBranch(at: index) }
        }
        .disabled(model.isGenerating)
        if isLast, !message.isUser {
            Button("Regenerar", systemImage: "arrow.clockwise") { model.regenerate() }
            Button("Continuar", systemImage: "text.append") { model.continueLast() }
        }
        Button("Borrar", systemImage: "trash", role: .destructive) { model.delete(at: index) }
            .disabled(model.isGenerating)
    }
}

/// Reasoning, folded away: a pulsing symbol while thinking, its text on tap.
struct ReasoningBlock: View {
    let message: ChatMessage
    let isThinking: Bool
    @State private var expanded = false

    private var reasoning: String { message.extra["reasoning"]?.stringValue ?? "" }
    private var seconds: Int? {
        guard let duration = message.extra["reasoning_duration"]?.doubleValue, duration > 0 else { return nil }
        return (duration / 1000).rounded().clampedInt
    }

    var body: some View {
        if isThinking || !reasoning.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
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
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Razonamiento"))
                if expanded {
                    Text(reasoning)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        }
    }
}

/// Swipes of the last reply: previous, position, next (next past the end generates).
struct SwipeBar: View {
    let model: ChatModel
    let message: ChatMessage
    let index: Int

    var body: some View {
        let count = message.swipes?.count ?? 1
        let current = (message.swipeID ?? 0) + 1
        if count > 1 || index > 0 {
            HStack(spacing: 2) {
                Button { model.swipe(forward: false) } label: {
                    Image(systemName: "chevron.left").frame(width: 32, height: 28)
                }
                .disabled(current <= 1)
                .accessibilityLabel(Text("Anterior"))
                if count > 1 {
                    Text(verbatim: "\(current)/\(count)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Button { model.swipe(forward: true) } label: {
                    Image(systemName: "chevron.right").frame(width: 32, height: 28)
                }
                .disabled(index == 0 && current >= count)
                .accessibilityLabel(Text("Siguiente"))
            }
            .font(.footnote.weight(.semibold))
            .buttonStyle(.borderless)
            .padding(.horizontal, 2)
            .background(.ultraThinMaterial, in: Capsule())
        }
    }
}

/// The input bar: actions, text, send or stop.
struct Composer: View {
    @Bindable var model: ChatModel
    @FocusState private var focused: Bool
    @State private var showsPhotoPicker = false
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var showsFileImporter = false

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            Menu {
                Button("Adjuntar imagen", systemImage: "photo") { showsPhotoPicker = true }
                Button("Adjuntar archivo", systemImage: "doc") { showsFileImporter = true }
                Divider()
                Button("Continuar", systemImage: "text.append") { model.continueLast() }
                Button("Hablar por mí", systemImage: "person.wave.2") { model.impersonate() }
                Button("Regenerar", systemImage: "arrow.clockwise") { model.regenerate() }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .disabled(model.isGenerating || model.isExecutingScript)
            .accessibilityLabel(Text("Más"))

            TextField("Mensaje", text: $model.draft, axis: .vertical)
                .accessibilityIdentifier("chat.composer")
                .lineLimit(1...6)
                .focused($focused)
                .padding(.vertical, 8)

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
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Color.accentColor.opacity(canSend ? 1 : 0.4), in: Circle())
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .accessibilityLabel(Text(model.isGenerating ? "Detener" : "Enviar"))
            .accessibilityIdentifier("chat.send")
            .padding(.bottom, 1)
        }
        .padding(.leading, 4)
        .padding(.trailing, 5)
        .padding(.vertical, 4)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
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
                    Button {
                        model.open(info)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(info.fileID)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(info.fileID == model.chatName ? Color.accentColor : .primary)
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

    func cached(_ url: URL, pixels: Int) -> UIImage? {
        cache.object(forKey: key(url, pixels))
    }

    func load(_ url: URL, pixels: Int) async -> UIImage? {
        if let image = cached(url, pixels: pixels) {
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
            cache.setObject(image, forKey: key(url, pixels), cost: image.decodedByteCount)
        }
        return image
    }

    private func key(_ url: URL, _ pixels: Int) -> NSString {
        "\(url.path)#\(pixels)" as NSString
    }
}

private struct ChatBackgroundView: View {
    let url: URL
    let fitting: BackgroundFitting
    let blurRadius: CGFloat
    let tint: ThemeColor?
    let prefersDarkScrim: Bool
    /// Read here, not passed in: moving the shade slider then redraws only the
    /// background, not the chat.
    let app: AppModel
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
        let dim = app.backgroundDim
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
                    .blur(radius: blurRadius)
            }
            scrim
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .task(id: "\(url.path)#\(Int(max(size.width, size.height)))#\(scale)") {
            let maxDimension = max(size.width, size.height, 400)
            let pixels = min(max(Int(maxDimension * scale), 800), 2400)
            if let cached = ChatBackgroundCache.shared.cached(url, pixels: pixels) {
                image = cached
                return
            }
            let loaded = await ChatBackgroundCache.shared.load(url, pixels: pixels)
            guard !Task.isCancelled else { return }
            image = loaded
        }
    }

    @ViewBuilder
    private func fittedImage(_ uiImage: UIImage) -> some View {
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
        default: .accentColor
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
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("Cerrar"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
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
        guard model.app.effectiveBackgroundURL(chatMetadata: model.chatMetadata) != nil else { return nil }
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

/// Who the chat is with (tap to edit) and the model that answers.
struct ChatTitle: View {
    let model: ChatModel
    let onEdit: () -> Void

    var body: some View {
        let app = model.app
        HStack(spacing: 8) {
            Button(action: onEdit) {
                if model.isGroup {
                    Image(systemName: "person.3.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(Color.accentColor.gradient, in: Circle())
                } else {
                    Avatar(url: app.avatarURL(for: model.character), size: 32,
                           revision: app.avatarRevisions[model.character.avatar, default: 0])
                }
            }
            .buttonStyle(.plain)
            .disabled(isBusy)
            .accessibilityLabel(Text(model.isGroup ? "Editar grupo" : "Editar personaje"))
            VStack(alignment: .leading, spacing: 0) {
                Button(action: onEdit) {
                    Text(verbatim: model.displayTitle)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .disabled(isBusy)
                .accessibilityHidden(true)
                ModelMenu(app: app)
            }
        }
    }

    /// The editors stay closed while a reply streams, as the menu did.
    private var isBusy: Bool {
        model.isGenerating || (!model.isGroup && model.app.isWritingCharacter)
    }
}

/// The model that answers, switchable from the chat. Like SillyTavern, the
/// choice is global: every chat uses the active connection.
struct ModelMenu: View {
    let app: AppModel

    private var statusColor: Color {
        switch app.connectionCheck {
        case .ok: .green
        case .failed: .red
        case .unknown: Color.secondary.opacity(0.5)
        }
    }

    var body: some View {
        let current = app.currentModel
        let library = app.connectionProfileLibrary
        let profiles = library.profiles
        Menu {
            if !app.models.isEmpty {
                Picker(selection: Binding(get: { app.currentModel }, set: { app.setModel($0) })) {
                    ForEach(app.modelChoices, id: \.self) { Text(verbatim: $0).tag($0) }
                } label: {
                    EmptyView()
                }
                .pickerStyle(.inline)
            }
            Button("Recargar modelos", systemImage: "arrow.clockwise") {
                Task { await app.loadModels() }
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
            HStack(spacing: 4) {
                if app.isLoadingModels {
                    ProgressView().controlSize(.mini)
                } else {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 6, height: 6)
                }
                Text(verbatim: current.isEmpty ? app.provider.title : current)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .imageScale(.small)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .accessibilityLabel(Text("Modelo"))
        .accessibilityValue(Text(verbatim: current))
    }
}
