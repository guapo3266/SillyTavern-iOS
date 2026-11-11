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
    @State private var scrollTarget: Int?
    @State private var scriptInputDraft = ""

    var body: some View {
        let messages = model.messages
        let theme = model.app.themeSettings
        let backgroundSettings = model.app.backgroundSettings
        let backgroundURL = model.app.effectiveBackgroundURL(chatMetadata: model.file.metadata)
        let hasBackground = backgroundURL != nil

        ScrollViewReader { scrollProxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(messages.indices, id: \.self) { index in
                        // Retiring rows may render after a failed stream removes
                        // its placeholder. Read the row's snapshot, not a live index.
                        MessageRow(
                            model: model,
                            index: index,
                            message: messages[index],
                            theme: theme,
                            hasBackground: hasBackground
                        ) {
                            guard model.messages.indices.contains(index) else { return }
                            editText = model.messages[index].text
                            editingIndex = index
                        }
                        .id(index)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 12)
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: scrollTarget) { _, target in
                guard let target else { return }
                withAnimation(.snappy) {
                    scrollProxy.scrollTo(target, anchor: .center)
                }
                scrollTarget = nil
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                if let banner = model.scriptBanner {
                    ScriptEchoBanner(banner: banner) {
                        model.dismissScriptBanner()
                    }
                    .background(.bar)
                    Divider()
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
                    .background(.bar)
                    Divider()
                }
                QuickReplyBar(model: model) { entry in
                    model.triggerQuickReply(entry)
                }
                .background(.bar)
                PendingAttachmentsStrip(attachments: model.pendingAttachments) { index in
                    model.removeAttachment(at: index)
                }
                .background(.bar)
                Composer(model: model)
            }
        }
        .background {
            if let backgroundURL {
                GeometryReader { proxy in
                    ChatBackgroundView(
                        url: backgroundURL,
                        fitting: backgroundSettings.fitting,
                        blurRadius: CGFloat(min(max(theme.blurStrength, 0), 30)),
                        tint: theme.chatTintColor ?? theme.blurTintColor,
                        prefersDarkScrim: theme.mainTextColor.relativeLuminance > 0.55,
                        size: proxy.size
                    )
                }
                .ignoresSafeArea()
            }
        }
        .navigationTitle(model.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { showsPersonas = true } label: {
                    Avatar(url: model.app.personaAvatarURL(model.personaAvatar), size: 28,
                           revision: model.app.personaAvatarRevision(model.personaAvatar))
                }
                .accessibilityLabel(Text("Persona"))
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Nuevo chat", systemImage: "square.and.pencil") { model.startNewChat() }
                    Button("Chats", systemImage: "bubble.left.and.bubble.right") { showsChats = true }
                    Button("Buscar", systemImage: "magnifyingglass") { showsSearch = true }
                    Button("Nota del autor", systemImage: "note.text") { showsNote = true }
                    Divider()
                    Button("World Info", systemImage: "book.closed") { showsWorldInfo = true }
                    Button("Regex", systemImage: "text.magnifyingglass") { showsRegex = true }
                    Button("Respuestas rápidas", systemImage: "bolt") { showsQuickReplies = true }
                    Button("Resumen", systemImage: "text.quote") { showsSummarize = true }
                    Button("Data Bank y vectores", systemImage: "books.vertical") { showsDataBank = true }
                    Button("Inspector de prompt", systemImage: "doc.text.magnifyingglass") { showsPromptInspector = true }
                    Button("Apariencia", systemImage: "paintbrush") { showsAppearance = true }
                    Button("Perfiles de conexión", systemImage: "point.3.connected.trianglepath.dotted") { showsProfiles = true }
                    Button("Glosario", systemImage: "character.book.closed") { showsGlossary = true }
                    Divider()
                    if model.isGroup {
                        Button("Editar grupo", systemImage: "person.3") { showsGroupEditor = true }
                            .disabled(model.isGenerating)
                    } else {
                        Button("Editar personaje", systemImage: "person.crop.rectangle") { showsCharacter = true }
                            .disabled(model.isGenerating || model.app.isWritingCharacter)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel(Text("Chat"))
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
                TextEditor(text: $editText)
                    .padding(.horizontal)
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
}

/// One message. Replies sit on the background with the character's picture;
/// the user's own messages are bubbles on the right.
struct MessageRow: View {
    let model: ChatModel
    let index: Int
    let message: ChatMessage
    let theme: ThemeSettings
    let hasBackground: Bool
    let onEdit: () -> Void

    private var isLast: Bool { index == model.messages.count - 1 }
    private var isStreaming: Bool { model.streamingIndex == index }

    var body: some View {
        if message.isUser {
            HStack(alignment: .bottom) {
                Spacer(minLength: 48)
                VStack(alignment: .trailing, spacing: 6) {
                    MessageAttachmentsView(message: message, store: model.app.store)
                    if !message.text.isEmpty {
                        RichMessageView(model.displayText(at: index), theme: theme, hasBackground: hasBackground)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(.tint.opacity(0.18), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                }
                .contextMenu { menu }
                Avatar(url: model.app.personaAvatarURL(model.messagePersonaAvatar(message)), size: 28,
                       revision: model.app.personaAvatarRevision(model.messagePersonaAvatar(message)))
            }
        } else {
            HStack(alignment: .top, spacing: 10) {
                Avatar(url: model.messageCharacterAvatarURL(message), size: 32, revision: model.messageCharacterRevision(message))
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
                        RichMessageView(model.displayText(at: index), theme: theme, hasBackground: hasBackground, isStreaming: isStreaming)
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
        return Int((duration / 1000).rounded())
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
            HStack(spacing: 14) {
                Button { model.swipe(forward: false) } label: { Image(systemName: "chevron.left") }
                    .disabled(current <= 1)
                if count > 1 {
                    Text("\(current)/\(count)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Button { model.swipe(forward: true) } label: { Image(systemName: "chevron.right") }
                    .disabled(index == 0 && current >= count)
            }
            .font(.footnote)
            .buttonStyle(.borderless)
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
                    .font(.title3)
                    .frame(width: 36, height: 36)
            }
            .disabled(model.isGenerating || model.isExecutingScript)

            TextField("", text: $model.draft, axis: .vertical)
                .accessibilityLabel(Text("Mensaje"))
                .accessibilityIdentifier("chat.composer")
                .lineLimit(1...6)
                .focused($focused)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 20, style: .continuous))

            Button {
                if model.isGenerating {
                    model.stop()
                } else {
                    model.send()
                }
            } label: {
                Image(systemName: model.isGenerating ? "stop.circle.fill" : "arrow.up.circle.fill")
                    .font(.system(size: 32))
                    .symbolRenderingMode(.hierarchical)
            }
            .disabled(model.isExecutingScript && !model.isGenerating)
            .accessibilityLabel(Text(model.isGenerating ? "Detener" : "Enviar"))
            .accessibilityIdentifier("chat.send")
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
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

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.chatList()) { info in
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
                            Task { await model.deleteGroupChat(info) }
                        }
                        .disabled(model.isGenerating)
                    }
                }
            }
            .navigationTitle("Chats")
            .navigationBarTitleDisplayMode(.inline)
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
}

private final class ChatBackgroundCache: @unchecked Sendable {
    static let shared = ChatBackgroundCache()
    private let cache = NSCache<NSString, UIImage>()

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
            cache.setObject(image, forKey: key(url, pixels))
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
    let size: CGSize

    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?

    private var scrim: Color {
        if let tint {
            let opacity = min(max(tint.alpha * 0.55, 0.25), 0.72)
            return Color(red: tint.red, green: tint.green, blue: tint.blue, opacity: opacity)
        }
        return prefersDarkScrim ? Color.black.opacity(0.45) : Color.clear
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
