import Foundation
import ImageIO
import STCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - ChatSearchSheet

/// Search messages in the active chat or across all chats of the current character.
public struct ChatSearchSheet: View {
    @Bindable var model: ChatModel
    private let onSelectHit: (ChatSearchHit) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var scope: SearchScope = .current
    @State private var query = ""
    @State private var remoteHits: [ChatSearchHit] = []
    @State private var isSearching = false

    public init(model: ChatModel, onSelectHit: @escaping (ChatSearchHit) -> Void = { _ in }) {
        self.model = model
        self.onSelectHit = onSelectHit
    }

    private var currentHits: [ChatSearchHit] {
        ChatBranchAndSearch.searchMessages(in: model.file, chatID: model.chatName, query: query)
    }

    private var displayedHits: [ChatSearchHit] {
        scope == .current ? currentHits : remoteHits
    }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("", selection: $scope) {
                        Text("Este chat").tag(SearchScope.current)
                        Text("Todos").tag(SearchScope.allChats)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }

                if !displayedHits.isEmpty {
                    Section {
                        ForEach(displayedHits) { hit in
                            Button {
                                select(hit)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(hit.senderName.isEmpty ? "…" : hit.senderName)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        Spacer()
                                        if scope == .allChats {
                                            Text(hit.chatID)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    Text(hit.snippet)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(3)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
            }
            .obsidianFormStyle()
            .navigationTitle("Buscar")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(Text("Cerrar"))
                }
            }
            .overlay {
                let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    if isSearching {
                        ProgressView()
                    } else if displayedHits.isEmpty {
                        ContentUnavailableView.search(text: query)
                    }
                }
            }
            .task(id: "\(scope.rawValue)#\(query)") {
                guard scope == .allChats else {
                    isSearching = false
                    remoteHits = []
                    return
                }
                let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, let store = model.app.store else {
                    isSearching = false
                    remoteHits = []
                    return
                }
                isSearching = true
                let avatar = model.character.avatar
                let found = await Task.detached(priority: .userInitiated) {
                    store.searchChats(avatar: avatar, query: trimmed)
                }.value
                guard !Task.isCancelled else { return }
                remoteHits = found
                isSearching = false
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func select(_ hit: ChatSearchHit) {
        if hit.chatID != model.chatName {
            model.open(chatID: hit.chatID)
        }
        onSelectHit(hit)
        dismiss()
    }

    private enum SearchScope: String {
        case current
        case allChats
    }
}

// MARK: - ChatManageSheet

/// Browse, search, rename, import, export (JSONL / TXT), and delete chats for a character.
public struct ChatManageSheet: View {
    @Bindable var model: ChatModel

    @Environment(\.dismiss) private var dismiss
    @State private var chats: [ChatInfo] = []
    @State private var isLoading = true
    @State private var search = ""
    @State private var renaming: ChatInfo?
    @State private var renameText = ""
    @State private var deleting: ChatInfo?
    @State private var showsImporter = false
    @State private var showsExporter = false
    @State private var exportDocument: ChatExportDocument?
    @State private var exportContentType: UTType = .plainText
    @State private var exportFileName = "chat.txt"
    @State private var errorMessage: String?

    public init(model: ChatModel) {
        self.model = model
    }

    private var filteredChats: [ChatInfo] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return chats }
        return chats.filter { info in
            info.fileID.localizedStandardContains(query) || info.lastMessage.localizedStandardContains(query)
        }
    }

    private var importTypes: [UTType] {
        [UTType(filenameExtension: "jsonl"), .json, .plainText, .data].compactMap { $0 }
    }

    public var body: some View {
        NavigationStack {
            List {
                ForEach(filteredChats) { info in
                    let isActive = info.fileID == model.chatName
                    let lockedActive = isActive && model.isGenerating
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
                                Spacer()
                                Text("\(info.messageCount) · \(info.formattedSize)")
                                    .font(.caption)
                                    .foregroundStyle(ObsidianTheme.mutedText)
                                    .monospacedDigit()
                            }
                            Text(info.lastMessage)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    .disabled(model.isGenerating && !isActive)
                    .contextMenu {
                        Button("Renombrar", systemImage: "pencil") {
                            renameText = info.fileID
                            renaming = info
                        }
                        .disabled(lockedActive)
                        Button("Exportar TXT", systemImage: "doc.text") {
                            exportChat(info, asJSONL: false)
                        }
                        Button("Exportar JSONL", systemImage: "square.and.arrow.up") {
                            exportChat(info, asJSONL: true)
                        }
                        Button("Borrar", systemImage: "trash", role: .destructive) {
                            deleting = info
                        }
                        .disabled(lockedActive)
                    }
                    .swipeActions(edge: .trailing) {
                        Button("Borrar", systemImage: "trash", role: .destructive) {
                            deleting = info
                        }
                        .disabled(lockedActive)
                    }
                    .swipeActions(edge: .leading) {
                        Button("Renombrar", systemImage: "pencil") {
                            renameText = info.fileID
                            renaming = info
                        }
                        .tint(.blue)
                        .disabled(lockedActive)
                    }
                }
            }
            .obsidianFormStyle()
            .navigationTitle("Chats")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(Text("Cerrar"))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showsImporter = true } label: { Image(systemName: "square.and.arrow.down") }
                        .accessibilityLabel(Text("Importar"))
                        .disabled(model.isGenerating)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        model.startNewChat()
                        dismiss()
                    } label: { Image(systemName: "square.and.pencil") }
                        .accessibilityLabel(Text("Nuevo chat"))
                        .disabled(model.isGenerating)
                }
            }
            .overlay {
                if isLoading {
                    ProgressView()
                } else if filteredChats.isEmpty {
                    if search.isEmpty {
                        ContentUnavailableView("Chats", systemImage: "bubble.left.and.bubble.right")
                    } else {
                        ContentUnavailableView.search(text: search)
                    }
                }
            }
            .task {
                await reloadChats()
            }
            .alert("Renombrar", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("", text: $renameText)
                Button("Guardar") {
                    if let target = renaming {
                        rename(target, to: renameText)
                    }
                    renaming = nil
                }
                Button("Cancelar", role: .cancel) { renaming = nil }
            }
            .confirmationDialog(
                "¿Borrar «\(deleting?.fileID ?? "")»?",
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                titleVisibility: .visible
            ) {
                Button("Borrar", role: .destructive) {
                    if let target = deleting {
                        delete(target)
                    }
                    deleting = nil
                }
                Button("Cancelar", role: .cancel) { deleting = nil }
            }
            .fileImporter(isPresented: $showsImporter, allowedContentTypes: importTypes, allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first {
                        importChatFile(url)
                    }
                case .failure(let error):
                    if (error as NSError).code != NSUserCancelledError {
                        errorMessage = error.localizedDescription
                    }
                }
            }
            .fileExporter(
                isPresented: $showsExporter,
                document: exportDocument,
                contentType: exportContentType,
                defaultFilename: exportFileName
            ) { result in
                if case .failure(let error) = result, (error as NSError).code != NSUserCancelledError {
                    errorMessage = error.localizedDescription
                }
                exportDocument = nil
            }
            .alert("Error", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func reloadChats() async {
        defer { isLoading = false }
        guard let store = model.app.store else {
            chats = []
            return
        }
        let avatar = model.character.avatar
        let loaded = await Task.detached(priority: .userInitiated) {
            store.listChats(avatar: avatar).sorted { lhs, rhs in
                let lDate = STFormat.date(from: lhs.lastMessageDate) ?? .distantPast
                let rDate = STFormat.date(from: rhs.lastMessageDate) ?? .distantPast
                return lDate > rDate
            }
        }.value
        chats = loaded
    }

    private func rename(_ info: ChatInfo, to rawName: String) {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != info.fileID, let store = model.app.store else { return }
        let avatar = model.character.avatar
        let oldID = info.fileID
        let wasActive = oldID == model.chatName
        Task {
            do {
                let newID = try await Task.detached(priority: .userInitiated) {
                    try store.renameChat(avatar: avatar, from: oldID, to: trimmed)
                }.value
                await reloadChats()
                if wasActive, let updated = chats.first(where: { $0.fileID == newID }) {
                    model.open(updated)
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func delete(_ info: ChatInfo) {
        guard let store = model.app.store else { return }
        let avatar = model.character.avatar
        let targetID = info.fileID
        let wasActive = targetID == model.chatName
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try store.deleteChat(avatar: avatar, chat: targetID)
                }.value
                await reloadChats()
                if wasActive {
                    if let next = chats.first {
                        model.open(next)
                    } else {
                        model.startNewChat()
                    }
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func exportChat(_ info: ChatInfo, asJSONL: Bool) {
        guard let store = model.app.store else { return }
        let avatar = model.character.avatar
        let chatID = info.fileID
        let activeFile = chatID == model.chatName ? model.file : nil
        Task {
            do {
                let data = try await Task.detached(priority: .userInitiated) { () -> Data in
                    let file = try activeFile ?? store.loadChat(avatar: avatar, chat: chatID)
                    if asJSONL {
                        return ChatBranchAndSearch.exportJSONL(from: file)
                    }
                    return Data(ChatBranchAndSearch.exportPlainText(from: file).utf8)
                }.value
                exportDocument = ChatExportDocument(data: data)
                exportContentType = asJSONL ? .data : .plainText
                exportFileName = "\(chatID).\(asJSONL ? "jsonl" : "txt")"
                showsExporter = true
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func importChatFile(_ url: URL) {
        guard let store = model.app.store else { return }
        let avatar = model.character.avatar
        Task {
            do {
                let newID = try await Task.detached(priority: .userInitiated) { () -> String in
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let data = try Data(contentsOf: url)
                    return try store.importChat(data, avatar: avatar, fileName: url.lastPathComponent)
                }.value
                await reloadChats()
                if let imported = chats.first(where: { $0.fileID == newID }) {
                    model.open(imported)
                    dismiss()
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

// MARK: - PendingAttachmentsStrip

/// Horizontal strip of pending image and file attachments shown above the composer.
public struct PendingAttachmentsStrip: View {
    private let attachments: [ChatAttachment]
    private let onRemove: (Int) -> Void

    public init(attachments: [ChatAttachment], onRemove: @escaping (Int) -> Void) {
        self.attachments = attachments
        self.onRemove = onRemove
    }

    public var body: some View {
        if !attachments.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(attachments.enumerated()), id: \.offset) { index, item in
                        chip(for: item, at: index)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 2)
            }
            .scrollClipDisabled()
            .padding(.bottom, 6)
        }
    }

    @ViewBuilder
    private func chip(for item: ChatAttachment, at index: Int) -> some View {
        switch item {
        case .image(let data, _, _, let title):
            ZStack(alignment: .topTrailing) {
                if let uiImage = UIImage(data: data) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(ObsidianTheme.surfaceRaised)
                        .frame(width: 56, height: 56)
                        .overlay {
                            Image(systemName: "photo")
                                .foregroundStyle(ObsidianTheme.mutedText)
                        }
                }
                removeButton(at: index)
            }
            .accessibilityLabel(Text(title.isEmpty ? "Imagen" : title))

        case .file(_, let fileName, _):
            HStack(spacing: 4) {
                Image(systemName: "doc.text")
                    .font(.footnote)
                    .foregroundStyle(ObsidianTheme.mutedText)
                Text(fileName)
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .frame(maxWidth: 160)
                removeButton(at: index)
            }
            .padding(.leading, 10)
            .padding(.trailing, 4)
            .padding(.vertical, 4)
            .background(ObsidianTheme.surfaceRaised, in: Capsule())
        }
    }

    private func removeButton(at index: Int) -> some View {
        Button {
            onRemove(index)
        } label: {
            Image(systemName: "xmark.circle.fill")
                .font(.caption)
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .black.opacity(0.6))
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Quitar"))
    }
}

// MARK: - MessageAttachmentsView

/// Renders attached images and file badges inside a `MessageRow`.
public struct MessageAttachmentsView: View {
    private let message: ChatMessage
    private let store: DataStore?

    @State private var previewImage: ImagePreviewTarget?
    @State private var previewFile: MessageFileAttachment?

    public init(message: ChatMessage, store: DataStore?) {
        self.message = message
        self.store = store
    }

    private var images: [MessageImageAttachment] {
        ChatBranchAndSearch.messageImages(in: message)
    }

    private var files: [MessageFileAttachment] {
        ChatBranchAndSearch.messageFiles(in: message)
    }

    public var body: some View {
        if !images.isEmpty || !files.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if !images.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(images) { item in
                                let url = store?.imageFileURL(forPath: item.url)
                                Button {
                                    if let url {
                                        previewImage = ImagePreviewTarget(url: url)
                                    }
                                } label: {
                                    AttachmentImageThumbnail(url: url, size: 120)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(Text(item.title.isEmpty ? "Imagen" : item.title))
                            }
                        }
                    }
                }

                if !files.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(files) { file in
                                Button {
                                    previewFile = file
                                } label: {
                                    Label(file.name, systemImage: "doc.text")
                                        .font(.footnote)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(ObsidianTheme.surfaceRaised, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .sheet(item: $previewImage) { target in
                ImageViewerSheet(url: target.url)
            }
            .sheet(item: $previewFile) { file in
                FileViewerSheet(file: file, store: store)
            }
        }
    }
}

// MARK: - Supporting Views & Caches

private final class MessageImageCache: @unchecked Sendable {
    static let shared = MessageImageCache()
    /// Weighed by decoded bytes: without a limit, scrolling hundreds of
    /// images attached to messages keeps them all in memory until iOS stops the app.
    private let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 48 * 1024 * 1024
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
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
                return Handoff(value: nil)
            }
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

private struct AttachmentImageThumbnail: View {
    let url: URL?
    let size: CGFloat

    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(ObsidianTheme.surfaceRaised)
                    .overlay {
                        Image(systemName: "photo")
                            .foregroundStyle(ObsidianTheme.mutedText)
                    }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .task(id: "\(url?.path ?? "")#\(size)#\(scale)") {
            image = nil
            guard let url else { return }
            let pixels = Int(size * scale * 1.5)
            image = MessageImageCache.shared.cached(url, pixels: pixels)
            if image == nil {
                let loaded = await MessageImageCache.shared.load(url, pixels: pixels)
                guard !Task.isCancelled else { return }
                image = loaded
            }
        }
    }
}

private struct ImageViewerSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?

    var body: some View {
        NavigationStack {
            ZStack {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .padding()
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(Text("Cerrar"))
                }
            }
            .task(id: url) {
                let loaded = await MessageImageCache.shared.load(url, pixels: 2400)
                if !Task.isCancelled {
                    image = loaded
                }
            }
        }
    }
}

private struct FileViewerSheet: View {
    let file: MessageFileAttachment
    let store: DataStore?
    @Environment(\.dismiss) private var dismiss
    @State private var content = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(content)
                    .font(.body.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .navigationTitle(file.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(Text("Cerrar"))
                }
            }
            .task(id: file.id) {
                if let text = file.text, !text.isEmpty {
                    content = text
                    return
                }
                guard let store, let url = store.userFileURL(forPath: file.url) else { return }
                let loaded = await Task.detached(priority: .userInitiated) {
                    (try? String(contentsOf: url, encoding: .utf8)) ?? ""
                }.value
                if !Task.isCancelled {
                    content = loaded
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct ImagePreviewTarget: Identifiable {
    let id = UUID()
    let url: URL
}

private struct ChatExportDocument: FileDocument, Sendable {
    static var readableContentTypes: [UTType] { [.plainText, .data] }
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
