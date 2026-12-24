import CoreTransferable
import STCore
import SwiftUI
import UniformTypeIdentifiers

/// Full-folder `.zip` backup/restore and `.jsonl` chat backups browser.
public struct BackupSheet: View {
    @Bindable var app: AppModel
    var chat: ChatModel?

    @State private var chatBackups: [ChatBackupInfo] = []
    @State private var scope: BackupScope = .all
    @State private var isWorking = false

    @State private var showsZipImporter = false
    @State private var pendingZipData: Data?
    @State private var showsRestoreModeDialog = false

    @State private var zipExport: BackupZipFile?
    @State private var showsZipExporter = false
    @State private var exportDocument: BinaryDocument?
    @State private var exportContentType: UTType = .plainText
    @State private var exportFileName = "chat.jsonl"
    @State private var showsExporter = false

    @State private var backupToRestore: ChatBackupInfo?
    @State private var backupToDelete: ChatBackupInfo?
    @State private var noticeTitle = ""
    @State private var noticeMessage: String?
    @State private var errorMessage: String?

    private enum BackupScope: Hashable {
        case current
        case all
    }

    public init(app: AppModel, chat: ChatModel? = nil) {
        self.app = app
        self.chat = chat
        _scope = State(initialValue: chat == nil ? .all : .current)
    }

    private var filteredAvatar: String? {
        guard let chat, scope == .current else { return nil }
        return chat.character.avatar
    }

    public var body: some View {
        List {
            Section {
                Button {
                    exportFullZip()
                } label: {
                    HStack {
                        Label("Exportar (.zip)", systemImage: "square.and.arrow.up")
                        Spacer()
                        if isWorking { ProgressView() }
                    }
                }
                .disabled(isWorking || app.store == nil)

                Button {
                    showsZipImporter = true
                } label: {
                    Label("Restaurar (.zip)", systemImage: "square.and.arrow.down")
                }
                .disabled(isWorking || app.store == nil || chat?.isGenerating == true)
            } header: {
                HelpLabel("Copia completa", help: .backupZip)
            }

            Section {
                if chat != nil {
                    Picker("", selection: $scope) {
                        Text("Este chat").tag(BackupScope.current)
                        Text("Todos").tag(BackupScope.all)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }

                if chatBackups.isEmpty {
                    ContentUnavailableView("Sin copias de chat", systemImage: "clock.arrow.circlepath")
                } else {
                    ForEach(chatBackups) { info in
                        backupRow(info)
                    }
                }
            } header: {
                HelpLabel("Copias de chat", help: .chatBackups)
            }
        }
        .obsidianFormStyle()
        .navigationTitle("Copias de seguridad")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: scope) {
            await reloadChatBackups()
        }
        .background {
            Color.clear.fileExporter(
                isPresented: $showsZipExporter,
                item: zipExport,
                defaultFilename: zipExport?.url.lastPathComponent,
                onCompletion: { result in
                    zipExport = nil
                    if case .failure(let error) = result, (error as NSError).code != NSUserCancelledError {
                        errorMessage = error.localizedDescription
                    }
                },
                onCancellation: { zipExport = nil }
            )
        }
        .fileImporter(
            isPresented: $showsZipImporter,
            allowedContentTypes: [.zip],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                readPendingZip(from: url)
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
        }
        .confirmationDialog(
            "Restaurar copia",
            isPresented: $showsRestoreModeDialog,
            titleVisibility: .visible
        ) {
            Button("Combinar") {
                if let data = pendingZipData {
                    pendingZipData = nil
                    restoreZip(data, replaceExisting: false)
                }
            }
            Button("Reemplazar todo", role: .destructive) {
                if let data = pendingZipData {
                    pendingZipData = nil
                    restoreZip(data, replaceExisting: true)
                }
            }
            Button("Cancelar", role: .cancel) {
                pendingZipData = nil
            }
        }
        .confirmationDialog(
            "¿Restaurar «\(backupToRestore?.fileName ?? "")»?",
            isPresented: Binding(get: { backupToRestore != nil }, set: { if !$0 { backupToRestore = nil } }),
            titleVisibility: .visible
        ) {
            Button("Restaurar en nuevo chat") {
                if let info = backupToRestore {
                    backupToRestore = nil
                    restoreChatBackup(info)
                }
            }
            Button("Cancelar", role: .cancel) { backupToRestore = nil }
        }
        .confirmationDialog(
            "¿Borrar «\(backupToDelete?.fileName ?? "")»?",
            isPresented: Binding(get: { backupToDelete != nil }, set: { if !$0 { backupToDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Borrar", role: .destructive) {
                if let info = backupToDelete {
                    backupToDelete = nil
                    deleteChatBackup(info)
                }
            }
            Button("Cancelar", role: .cancel) { backupToDelete = nil }
        }
        .alert(noticeTitle, isPresented: Binding(get: { noticeMessage != nil }, set: { if !$0 { noticeMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(noticeMessage ?? "")
        }
        .alert("Error", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    @ViewBuilder
    private func backupRow(_ info: ChatBackupInfo) -> some View {
        let canRestore = matchingCharacter(for: info) != nil
        Button {
            if canRestore {
                backupToRestore = info
            } else {
                exportChatBackup(info)
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(info.backupKey)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer()
                    Text("\(info.messageCount) · \(info.formattedSize)")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Text(info.modifiedDate.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if !info.lastMessage.isEmpty {
                    Text(info.lastMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
        .swipeActions {
            Button("Borrar", systemImage: "trash", role: .destructive) {
                backupToDelete = info
            }
        }
        .contextMenu {
            if canRestore {
                Button("Restaurar en nuevo chat", systemImage: "arrow.uturn.backward") {
                    backupToRestore = info
                }
            }
            Button("Exportar (.jsonl)", systemImage: "square.and.arrow.up") {
                exportChatBackup(info)
            }
            Button("Borrar", systemImage: "trash", role: .destructive) {
                backupToDelete = info
            }
        }
    }

    // MARK: Actions

    private func reloadChatBackups() async {
        let store = app.store
        let avatar = filteredAvatar
        let list = await Task.detached(priority: .utility) { () -> [ChatBackupInfo] in
            store?.listChatBackups(avatar: avatar) ?? []
        }.value
        chatBackups = list
    }

    private func exportFullZip() {
        guard let store = app.store, !isWorking else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                await app.flushSettings()
                let file = try await Task.detached(priority: .userInitiated) {
                    let manager = FileManager.default
                    let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                    try manager.createDirectory(at: folder, withIntermediateDirectories: false)
                    let url = folder.appendingPathComponent("SillyTavern_\(STFormat.timestamp()).zip")
                    do {
                        try store.exportBackupZip(to: url)
                        return BackupZipFile(url: url)
                    } catch {
                        try? manager.removeItem(at: folder)
                        throw error
                    }
                }.value
                zipExport = file
                showsZipExporter = true
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func readPendingZip(from url: URL) {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                let data = try await Task.detached(priority: .userInitiated) { () -> Data in
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    return try Data(contentsOf: url, options: .mappedIfSafe)
                }.value
                pendingZipData = data
                showsRestoreModeDialog = true
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func restoreZip(_ data: Data, replaceExisting: Bool) {
        guard let store = app.store else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                await app.flushSettings()
                let summary = try await Task.detached(priority: .userInitiated) {
                    try store.importBackupZip(data, replaceExisting: replaceExisting)
                }.value
                await app.load()
                if let chat, let updated = app.characters.first(where: { $0.avatar == chat.character.avatar }) {
                    chat.updateCharacter(updated)
                }
                await reloadChatBackups()
                noticeTitle = "Copia restaurada"
                noticeMessage = "\(summary.restoredFiles) restaurados, \(summary.skippedFiles) omitidos (\(summary.characters) personajes, \(summary.chats) chats, \(summary.worlds) mundos)"
            } catch {
                if case .some(.rollbackFailed) = error as? ZipError {
                    await app.load()
                    await reloadChatBackups()
                }
                errorMessage = error.localizedDescription
            }
        }
    }

    private func matchingCharacter(for info: ChatBackupInfo) -> TavernCharacter? {
        if let chat, STFormat.backupKey(for: chat.character.chatFolderName) == info.backupKey {
            return chat.character
        }
        return app.characters.first {
            STFormat.backupKey(for: $0.chatFolderName) == info.backupKey
        }
    }

    private func restoreChatBackup(_ info: ChatBackupInfo) {
        guard let store = app.store, let character = matchingCharacter(for: info) else { return }
        let fileName = info.fileName
        let avatar = character.avatar
        let baseName = character.name.isEmpty ? character.chatFolderName : character.name
        let baseChatID = STFormat.sanitizeFileName("\(baseName) - Backup \(STFormat.timestamp())")
        Task {
            do {
                let restored = try await Task.detached(priority: .userInitiated) { () -> (String, ChatInfo?) in
                    let chatFile = try store.loadChatBackup(named: fileName)
                    let existing = Set(store.listChats(avatar: avatar).map(\.fileID))
                    var targetID = baseChatID.isEmpty ? "Backup" : baseChatID
                    if existing.contains(targetID) {
                        var suffix = 1
                        while existing.contains("\(targetID) \(suffix)") { suffix += 1 }
                        targetID = "\(targetID) \(suffix)"
                    }
                    try store.saveChat(chatFile, avatar: avatar, chat: targetID, force: true)
                    let info = store.listChats(avatar: avatar).first { $0.fileID == targetID }
                    return (targetID, info)
                }.value
                if let chat, chat.character.avatar == avatar, let savedInfo = restored.1 {
                    chat.open(savedInfo)
                }
                noticeTitle = "Chat restaurado"
                noticeMessage = restored.0
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func exportChatBackup(_ info: ChatBackupInfo) {
        guard let store = app.store else { return }
        let fileName = info.fileName
        Task {
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    try store.loadChatBackup(named: fileName).serialized()
                }.value
                exportDocument = BinaryDocument(data: data)
                exportContentType = UTType(filenameExtension: "jsonl") ?? .plainText
                exportFileName = fileName
                showsExporter = true
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func deleteChatBackup(_ info: ChatBackupInfo) {
        guard let store = app.store else { return }
        let fileName = info.fileName
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try store.deleteChatBackup(named: fileName)
                }.value
                await reloadChatBackups()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private final class BackupZipFile: Transferable, Sendable {
    let url: URL

    init(url: URL) {
        self.url = url
    }

    deinit {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .zip) { (file: BackupZipFile) in
            SentTransferredFile(file.url)
        }
        // fileExporter crashes without it, even with a defaultFilename.
        .suggestedFileName { $0.url.lastPathComponent }
    }
}

private struct BinaryDocument: FileDocument {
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
