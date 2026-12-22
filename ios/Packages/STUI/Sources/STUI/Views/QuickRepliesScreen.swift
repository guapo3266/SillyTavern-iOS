import Combine
import STCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private extension Notification.Name {
    static let quickReplySetsDidChange = Notification.Name("QuickReplySetsDidChange")
}

/// Manages Quick Reply global/chat/character sets and edits individual `QuickReplies/*.json` libraries.
public struct QuickRepliesScreen: View {
    @Bindable public var app: AppModel
    public var chat: ChatModel?

    @State private var sets: [QuickReplySet] = []
    @State private var showsCreateAlert = false
    @State private var newSetName = ""
    @State private var showsImporter = false
    @State private var exportItem: QuickReplyExportPayload?
    @State private var deleteTarget: QuickReplySet?
    @State private var localError: String?

    public init(app: AppModel, chat: ChatModel? = nil) {
        self.app = app
        self.chat = chat
    }

    private var library: QuickReplyLibrary {
        QuickReplyLibrary(settings: app.settings)
    }

    private var availableSetNames: [String] {
        sets.map(\.name)
    }

    public var body: some View {
        let lib = library
        Form {
            Section {
                Toggle(isOn: Binding(
                    get: { lib.isEnabled },
                    set: { enabled in
                        updateLibrary { $0.isEnabled = enabled }
                    }
                )) {
                    Label("Activar", systemImage: "bolt.circle")
                }

                Toggle(isOn: Binding(
                    get: { lib.isCombined },
                    set: { combined in
                        updateLibrary { $0.isCombined = combined }
                    }
                )) {
                    HelpLabel("Combinar conjuntos", systemImage: "square.stack", help: .qrCombineSets)
                }
            }

            Section {
                scopeSetRows(
                    links: lib.globalConfig.setList,
                    onToggleVisibility: { name, visible in
                        updateLibrary {
                            var cfg = $0.globalConfig
                            cfg.setVisibility(visible, for: name)
                            $0.globalConfig = cfg
                        }
                    },
                    onRemove: { offsets in
                        updateLibrary {
                            var cfg = $0.globalConfig
                            cfg.setList.remove(atOffsets: offsets)
                            $0.globalConfig = cfg
                        }
                    },
                    onMove: { offsets, dest in
                        updateLibrary {
                            var cfg = $0.globalConfig
                            cfg.setList.move(fromOffsets: offsets, toOffset: dest)
                            $0.globalConfig = cfg
                        }
                    },
                    onAdd: { name in
                        updateLibrary { $0.applyGlobalSet(name, visible: true, enable: true) }
                    }
                )
            } header: {
                HelpLabel("Globales", help: .quickReplySet)
            }

            if let chat {
                let chatConfig = QuickReplyLibrary.chatConfig(in: chat.chatMetadata)
                Section {
                    scopeSetRows(
                        links: chatConfig.setList,
                        onToggleVisibility: { name, visible in
                            var meta = chat.chatMetadata
                            var cfg = QuickReplyLibrary.chatConfig(in: meta)
                            cfg.setVisibility(visible, for: name)
                            QuickReplyLibrary.setChatConfig(cfg, in: &meta)
                            if let value = meta["quickReply"] {
                                chat.setMetadata("quickReply", value)
                            }
                        },
                        onRemove: { offsets in
                            var meta = chat.chatMetadata
                            var cfg = QuickReplyLibrary.chatConfig(in: meta)
                            cfg.setList.remove(atOffsets: offsets)
                            QuickReplyLibrary.setChatConfig(cfg, in: &meta)
                            if let value = meta["quickReply"] {
                                chat.setMetadata("quickReply", value)
                            }
                        },
                        onMove: { offsets, dest in
                            var meta = chat.chatMetadata
                            var cfg = QuickReplyLibrary.chatConfig(in: meta)
                            cfg.setList.move(fromOffsets: offsets, toOffset: dest)
                            QuickReplyLibrary.setChatConfig(cfg, in: &meta)
                            if let value = meta["quickReply"] {
                                chat.setMetadata("quickReply", value)
                            }
                        },
                        onAdd: { name in
                            var meta = chat.chatMetadata
                            QuickReplyLibrary.applyChatSet(name, visible: true, enable: true, in: &meta)
                            if let value = meta["quickReply"] {
                                chat.setMetadata("quickReply", value)
                            }
                        }
                    )
                } header: {
                    Text("Chat actual")
                }

                if !chat.isGroup {
                    let avatar = chat.character.avatar
                    let charConfig = lib.characterConfig(for: avatar)
                    Section {
                        scopeSetRows(
                            links: charConfig.setList,
                            onToggleVisibility: { name, visible in
                                updateLibrary {
                                    var cfg = $0.characterConfig(for: avatar)
                                    cfg.setVisibility(visible, for: name)
                                    $0.setCharacterConfig(cfg, for: avatar)
                                }
                            },
                            onRemove: { offsets in
                                updateLibrary {
                                    var cfg = $0.characterConfig(for: avatar)
                                    cfg.setList.remove(atOffsets: offsets)
                                    $0.setCharacterConfig(cfg, for: avatar)
                                }
                            },
                            onMove: { offsets, dest in
                                updateLibrary {
                                    var cfg = $0.characterConfig(for: avatar)
                                    cfg.setList.move(fromOffsets: offsets, toOffset: dest)
                                    $0.setCharacterConfig(cfg, for: avatar)
                                }
                            },
                            onAdd: { name in
                                updateLibrary {
                                    var cfg = $0.characterConfig(for: avatar)
                                    cfg.addSet(named: name, isVisible: true)
                                    $0.setCharacterConfig(cfg, for: avatar)
                                }
                            }
                        )
                    } header: {
                        Text("Personaje")
                    }
                }
            }

            Section {
                ForEach(sets) { set in
                    NavigationLink {
                        QuickReplySetDetailView(initialSet: set) { updated in
                            saveSet(updated)
                        }
                        .coversTabBar()
                    } label: {
                        LabeledContent {
                            Text("\(set.qrList.count)")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        } label: {
                            Label(set.name, systemImage: "bolt.square")
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            deleteTarget = set
                        } label: {
                            Label("Borrar", systemImage: "trash")
                        }
                    }
                    .contextMenu {
                        Button("Duplicar", systemImage: "plus.square.on.square") {
                            duplicateSet(set)
                        }
                        Button("Exportar", systemImage: "square.and.arrow.up") {
                            exportItem = QuickReplyExportPayload(set: set)
                        }
                        Divider()
                        Button("Borrar", systemImage: "trash", role: .destructive) {
                            deleteTarget = set
                        }
                    }
                }
            } header: {
                HelpLabel("Conjuntos", help: .quickReply)
            }
        }
        .obsidianFormStyle()
        .navigationTitle("Respuestas rápidas")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                EditButton()
                Menu {
                    Button("Nuevo conjunto", systemImage: "plus") {
                        newSetName = QuickReplyLibrary.uniqueSetName(base: "Conjunto", existing: availableSetNames)
                        showsCreateAlert = true
                    }
                    Button("Importar", systemImage: "square.and.arrow.down") {
                        showsImporter = true
                    }
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .task(id: app.reloadGeneration) {
            await reloadSets()
        }
        .onReceive(NotificationCenter.default.publisher(for: .quickReplySetsDidChange)) { _ in
            Task { await reloadSets() }
        }
        .alert("Nuevo conjunto", isPresented: $showsCreateAlert) {
            TextField("Nombre", text: $newSetName)
            Button("Cancelar", role: .cancel) {}
            Button("Crear") {
                createSet(named: newSetName)
            }
        }
        .alert(
            "Borrar «\(deleteTarget?.name ?? "")»",
            isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } })
        ) {
            Button("Cancelar", role: .cancel) { deleteTarget = nil }
            Button("Borrar", role: .destructive) {
                if let target = deleteTarget {
                    deleteSet(target)
                }
                deleteTarget = nil
            }
        }
        .alert(
            "Error",
            isPresented: Binding(get: { localError != nil }, set: { if !$0 { localError = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(localError ?? "")
        }
        .fileImporter(
            isPresented: $showsImporter,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    importSet(from: url)
                }
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError {
                    localError = error.localizedDescription
                }
            }
        }
        .fileExporter(
            isPresented: Binding(get: { exportItem != nil }, set: { if !$0 { exportItem = nil } }),
            document: exportItem.map { QuickReplySetDocument(set: $0.set) },
            contentType: .json,
            defaultFilename: exportItem?.fileName ?? "QuickReplies.json"
        ) { result in
            exportItem = nil
            if case .failure(let error) = result, (error as NSError).code != NSUserCancelledError {
                localError = error.localizedDescription
            }
        }
    }

    @ViewBuilder
    private func scopeSetRows(
        links: [QuickReplySetLink],
        onToggleVisibility: @escaping (String, Bool) -> Void,
        onRemove: @escaping (IndexSet) -> Void,
        onMove: @escaping (IndexSet, Int) -> Void,
        onAdd: @escaping (String) -> Void
    ) -> some View {
        ForEach(links) { link in
            HStack {
                Text(link.set)
                Spacer()
                Button {
                    onToggleVisibility(link.set, !link.isVisible)
                } label: {
                    Image(systemName: link.isVisible ? "eye" : "eye.slash")
                        .foregroundStyle(link.isVisible ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.borderless)
            }
        }
        .onDelete(perform: onRemove)
        .onMove(perform: onMove)

        let existing = Set(links.map(\.set))
        let candidates = availableSetNames.filter { !existing.contains($0) }
        if !candidates.isEmpty {
            Menu {
                ForEach(candidates, id: \.self) { name in
                    Button(name) { onAdd(name) }
                }
            } label: {
                Label("Añadir conjunto", systemImage: "plus.circle")
            }
        }
    }

    private func updateLibrary(_ change: (inout QuickReplyLibrary) -> Void) {
        app.updateSettings { raw in
            var copy = QuickReplyLibrary(settings: raw)
            change(&copy)
            raw = copy.settings
        }
    }

    private func reloadSets() async {
        guard let store = app.store else {
            sets = []
            return
        }
        let loaded = await Task.detached(priority: .userInitiated) {
            QuickReplyLibrary.loadAllSets(from: store)
        }.value
        sets = loaded
    }

    private func createSet(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let unique = QuickReplyLibrary.uniqueSetName(base: trimmed, existing: availableSetNames)
        let newSet = QuickReplySet(name: unique)
        saveSet(newSet)
    }

    private func duplicateSet(_ set: QuickReplySet) {
        var copy = set
        copy.name = QuickReplyLibrary.uniqueSetName(base: "\(set.name) copia", existing: availableSetNames)
        saveSet(copy)
    }

    private func saveSet(_ set: QuickReplySet) {
        guard let store = app.store else { return }
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try QuickReplyLibrary.saveSet(set, to: store)
                }.value
                await reloadSets()
                NotificationCenter.default.post(name: .quickReplySetsDidChange, object: nil)
            } catch {
                localError = error.localizedDescription
            }
        }
    }

    private func deleteSet(_ set: QuickReplySet) {
        guard let store = app.store else { return }
        let name = set.name
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try QuickReplyLibrary.deleteSet(named: name, from: store)
                }.value
                updateLibrary { lib in
                    var global = lib.globalConfig
                    global.removeSet(named: name)
                    lib.globalConfig = global
                    var charMap = lib.characterConfigs
                    for (avatar, var cfg) in charMap {
                        cfg.removeSet(named: name)
                        charMap[avatar] = cfg
                    }
                    lib.characterConfigs = charMap
                }
                if let chat {
                    var meta = chat.chatMetadata
                    QuickReplyLibrary.applyChatSet(name, enable: false, in: &meta)
                    if let value = meta["quickReply"] {
                        chat.setMetadata("quickReply", value)
                    }
                }
                await reloadSets()
                NotificationCenter.default.post(name: .quickReplySetsDidChange, object: nil)
            } catch {
                localError = error.localizedDescription
            }
        }
    }

    private func importSet(from url: URL) {
        guard let store = app.store else { return }
        let existing = availableSetNames
        Task {
            do {
                let imported = try await Task.detached(priority: .userInitiated) { () -> QuickReplySet in
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let data = try Data(contentsOf: url)
                    let fallback = url.deletingPathExtension().lastPathComponent
                    var parsed = try QuickReplyLibrary.importSet(from: data, fallbackName: fallback)
                    parsed.name = QuickReplyLibrary.uniqueSetName(base: parsed.name, existing: existing)
                    try QuickReplyLibrary.saveSet(parsed, to: store)
                    return parsed
                }.value
                sets.append(imported)
                sets.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                NotificationCenter.default.post(name: .quickReplySetsDidChange, object: nil)
            } catch {
                localError = error.localizedDescription
            }
        }
    }
}

// MARK: - Set Detail & Item Editor

private struct QuickReplySetDetailView: View {
    @State private var set: QuickReplySet
    let onSave: (QuickReplySet) -> Void

    @State private var editingItem: QuickReplyItem?
    @State private var isNewItem = false

    init(initialSet: QuickReplySet, onSave: @escaping (QuickReplySet) -> Void) {
        self._set = State(initialValue: initialSet)
        self.onSave = onSave
    }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $set.disableSend) {
                    HelpLabel("Solo rellenar", systemImage: "square.and.pencil", help: .qrFillOnly)
                }

                Toggle(isOn: $set.injectInput) {
                    HelpLabel("Combinar entrada", systemImage: "text.insert", help: .qrInjectInput)
                }

                if set.injectInput {
                    Toggle(isOn: $set.placeBeforeInput) {
                        HelpLabel("Colocar delante", systemImage: "arrow.left.to.line", help: .qrPlaceBefore)
                    }
                }
            }

            Section {
                ForEach(set.qrList) { item in
                    Button {
                        isNewItem = false
                        editingItem = item
                    } label: {
                        HStack(spacing: 10) {
                            QuickReplySymbol(icon: item.icon, fallback: "bolt")
                                .foregroundStyle(item.isHidden ? .secondary : Color.accentColor)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.label.isEmpty ? "#\(item.id)" : item.label)
                                    .foregroundStyle(.primary)
                                if !item.message.isEmpty {
                                    Text(item.message)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            if item.isHidden {
                                Image(systemName: "eye.slash")
                                    .foregroundStyle(.secondary)
                                    .font(.caption)
                            }
                            if item.executeOnStartup || item.executeOnUser || item.executeOnAi
                                || item.executeOnChatChange || item.executeOnNewChat || item.executeBeforeGeneration {
                                Image(systemName: "bolt.badge.automatic")
                                    .foregroundStyle(.secondary)
                                    .font(.caption)
                            }
                        }
                    }
                }
                .onDelete { offsets in
                    let ids = offsets.compactMap { set.qrList.indices.contains($0) ? set.qrList[$0].id : nil }
                    for id in ids {
                        set.removeItem(id: id)
                    }
                }
                .onMove { offsets, dest in
                    set.moveItems(fromOffsets: offsets, toOffset: dest)
                }
            }
        }
        .navigationTitle(set.name)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: set) { _, newValue in
            onSave(newValue)
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                EditButton()
                Button {
                    isNewItem = true
                    editingItem = QuickReplyItem(id: 0, label: "", message: "")
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(isPresented: Binding(get: { editingItem != nil }, set: { if !$0 { editingItem = nil } })) {
            if let item = editingItem {
                QuickReplyEditorSheet(item: item, isNew: isNewItem) { saved in
                    if isNewItem {
                        _ = set.addItem(saved)
                    } else {
                        set.updateItem(saved)
                    }
                    editingItem = nil
                }
            }
        }
    }
}

private struct QuickReplyEditorSheet: View {
    @State private var item: QuickReplyItem
    let isNew: Bool
    let onSave: (QuickReplyItem) -> Void
    @Environment(\.dismiss) private var dismiss

    init(item: QuickReplyItem, isNew: Bool, onSave: @escaping (QuickReplyItem) -> Void) {
        self._item = State(initialValue: item)
        self.isNew = isNew
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent {
                        TextField("Etiqueta", text: $item.label)
                    } label: {
                        Image(systemName: "tag")
                    }

                    LabeledContent {
                        TextField("Icono", text: $item.icon)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } label: {
                        QuickReplySymbol(icon: item.icon, fallback: "sparkles")
                    }

                    Toggle(isOn: $item.showLabel) {
                        HelpLabel("Mostrar etiqueta", systemImage: "textformat", help: .qrShowLabel)
                    }

                    LabeledContent {
                        TextField("Título", text: $item.title)
                    } label: {
                        Image(systemName: "text.bubble")
                    }
                }

                Section {
                    TextEditor(text: $item.message)
                        .font(.body.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .editorPlaceholder(isShown: item.message.isEmpty)
                        .frame(minHeight: 130)
                } header: {
                    HStack {
                        HelpLabel("Comando", help: .stscript)
                        Spacer()
                        if item.message.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("/") {
                            let valid = (try? STScriptEngine.parse(item.message)) != nil
                            Image(systemName: valid ? "checkmark.circle" : "exclamationmark.triangle")
                                .foregroundStyle(valid ? Color.green : Color.orange)
                                .font(.caption)
                        }
                    }
                }

                Section {
                    Toggle(isOn: $item.isHidden) {
                        HelpLabel("Ocultar botón", systemImage: "eye.slash", help: .qrHidden)
                    }
                    Toggle(isOn: $item.preventAutoExecute) {
                        HelpLabel("Evitar cascada", systemImage: "hand.raised", help: .qrPreventCascade)
                    }
                }

                Section {
                    Toggle("Al iniciar", isOn: $item.executeOnStartup)
                    Toggle("Al cambiar chat", isOn: $item.executeOnChatChange)
                    Toggle("Chat nuevo", isOn: $item.executeOnNewChat)
                    Toggle("Mensaje de usuario", isOn: $item.executeOnUser)
                    Toggle("Respuesta de IA", isOn: $item.executeOnAi)
                    Toggle("Antes de generar", isOn: $item.executeBeforeGeneration)
                    LabeledContent {
                        TextField("ID", text: $item.automationId)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } label: {
                        Image(systemName: "link")
                    }
                } header: {
                    HelpLabel("Auto-ejecución", help: .qrAutoRun)
                }
            }
            .navigationTitle(isNew ? "Nueva acción" : (item.label.isEmpty ? "Editar acción" : item.label))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        onSave(item)
                        dismiss()
                    } label: { Image(systemName: "checkmark") }
                }
            }
        }
    }
}

// MARK: - Chat Composer Quick Reply Bar

/// Horizontal strip of active Quick Reply pills rendered above the chat composer.
public struct QuickReplyBar: View {
    @Bindable public var model: ChatModel
    private let onTrigger: (@MainActor (QuickReplyLibrary.ActiveQuickReply) -> Void)?

    @State private var setsByName: [String: QuickReplySet] = [:]
    @State private var isExecutingScript = false
    @State private var echoBanner: String?
    @State private var reloadTick = 0

    public init(
        model: ChatModel,
        onTrigger: (@MainActor (QuickReplyLibrary.ActiveQuickReply) -> Void)? = nil
    ) {
        self.model = model
        self.onTrigger = onTrigger
    }

    private var library: QuickReplyLibrary {
        QuickReplyLibrary(settings: model.app.settings)
    }

    private var visibleEntries: [QuickReplyLibrary.ActiveQuickReply] {
        let avatar = model.isGroup ? nil : model.character.avatar
        return library.visibleButtons(
            setsByName: setsByName,
            chatMetadata: model.chatMetadata,
            characterAvatar: avatar
        )
    }

    private var reloadSignature: String {
        let ext = model.app.settings["extension_settings"]?["quickReplyV2"]?.description
            ?? model.app.settings["extension_settings"]?["quickReply"]?.description
            ?? ""
        let chatQR = model.chatMetadata["quickReply"]?.description ?? ""
        return "\(model.app.reloadGeneration)#\(model.character.avatar)#\(reloadTick)#\(ext.hashValue)#\(chatQR.hashValue)"
    }

    public var body: some View {
        let entries = visibleEntries
        // A stack, not a Group: with no buttons yet a Group has no view to run
        // `.task` on, and the sets would never load.
        VStack(spacing: 0) {
            if !entries.isEmpty || echoBanner != nil {
                VStack(alignment: .leading, spacing: 6) {
                    if let echoBanner, !echoBanner.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "text.bubble")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(echoBanner)
                                .font(.caption)
                                .lineLimit(2)
                            Spacer(minLength: 4)
                            Button {
                                self.echoBanner = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2)
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .padding(.horizontal, 12)
                    }

                    if !entries.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(entries) { entry in
                                    Button {
                                        if let onTrigger {
                                            onTrigger(entry)
                                        } else {
                                            triggerDefault(entry)
                                        }
                                    } label: {
                                        HStack(spacing: 5) {
                                            if !entry.item.icon.isEmpty {
                                                QuickReplySymbol(icon: entry.item.icon, fallback: nil)
                                            }
                                            if entry.item.showLabel || entry.item.icon.isEmpty || Self.isFontAwesomeName(entry.item.icon) {
                                                Text(entry.item.label.isEmpty ? "#\(entry.item.id)" : entry.item.label)
                                            }
                                        }
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .glassEffect(.regular.interactive(), in: .capsule)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(model.isGenerating || isExecutingScript)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 2)
                        }
                        .scrollClipDisabled()
                    }
                }
                .padding(.bottom, 6)
            }
        }
        .task(id: reloadSignature) {
            await loadSets()
        }
        .onReceive(NotificationCenter.default.publisher(for: .quickReplySetsDidChange)) { _ in
            reloadTick += 1
        }
    }

    private func loadSets() async {
        guard let store = model.app.store else {
            setsByName = [:]
            return
        }
        let loaded = await Task.detached(priority: .userInitiated) {
            QuickReplyLibrary.loadSetsDictionary(from: store)
        }.value
        setsByName = loaded
    }

    private func triggerDefault(_ entry: QuickReplyLibrary.ActiveQuickReply) {
        let action = QuickReplyLibrary.resolveAction(
            for: entry.item,
            in: entry.set,
            currentDraft: model.draft
        )
        switch action {
        case .fillDraft(let text, let shouldSend):
            let substituted = substituteText(text)
            model.draft = substituted
            if shouldSend && !model.isGenerating {
                model.send()
            }
        case .executeScript(let script):
            runScript(script)
        }
    }

    private func substituteText(_ text: String) -> String {
        let state = MacroState(
            localVariables: VariableScope(values: STScriptEngine.localVariables(in: model.chatMetadata)),
            globalVariables: VariableScope(values: STScriptEngine.globalVariables(in: model.app.settings))
        )
        state.chat = model.messages
        state.chatMetadata = model.chatMetadata
        state.chatID = model.chatName
        state.inputText = model.draft
        state.powerUser = model.app.settings["power_user"]?.objectValue ?? JSONObject()
        var cardSource = CharacterCardSource(character: model.character, chatMetadata: model.chatMetadata)
        cardSource.personaDescription = PersonaSettings(settings: model.app.settings).description
        let macros = MacroContext(
            engine: model.app.engine,
            state: state,
            userName: model.app.userName,
            characterName: model.character.name,
            cardSource: cardSource
        )
        return macros.substitute(text)
    }

    private func runScript(_ script: String) {
        guard !isExecutingScript else { return }
        isExecutingScript = true
        let chat = model
        Task { @MainActor in
            defer { isExecutingScript = false }
            var context = STScriptContext(
                settings: chat.app.settings,
                chatMetadata: chat.chatMetadata,
                character: chat.character,
                chat: chat.messages,
                chatID: chat.chatName,
                userName: chat.app.userName,
                characterName: chat.character.name,
                inputText: chat.draft
            )
            let actions = STScriptActions(
                send: { text, _, _, _ in
                    await MainActor.run {
                        chat.draft = text
                        chat.send()
                    }
                    return text
                },
                trigger: { _, _ in
                    await MainActor.run {
                        if chat.isGroup { chat.triggerGroupAutoTurn() }
                        else { chat.send() }
                    }
                },
                continueGeneration: { _, _ in
                    await MainActor.run { chat.continueLast() }
                },
                swipe: { dir, _ in
                    await MainActor.run { chat.swipe(forward: dir != "left") }
                },
                regenerate: { _ in
                    await MainActor.run { chat.regenerate() }
                },
                impersonate: { _, _ in
                    await MainActor.run { chat.impersonate() }
                },
                deleteMessages: { count in
                    await MainActor.run {
                        let total = chat.messages.count
                        let n = min(max(0, count ?? 1), total)
                        for _ in 0..<n {
                            chat.delete(at: chat.messages.count - 1)
                        }
                    }
                    return ""
                },
                editMessage: { index, text in
                    await MainActor.run {
                        let target: Int? = {
                            guard let idx = index else { return chat.messages.indices.last }
                            return idx < 0 ? chat.messages.count + idx : idx
                        }()
                        if let target, chat.messages.indices.contains(target) {
                            chat.edit(at: target, text: text)
                        }
                    }
                    return text
                },
                selectPersona: { name, _ in
                    await MainActor.run {
                        if let match = chat.app.personas.first(where: {
                            $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame || $0.avatar == name
                        }) {
                            chat.app.selectPersona(match.avatar)
                        }
                    }
                    return name
                },
                toggleQuickReplySet: { name, scope, visible, enable in
                    await MainActor.run {
                        switch scope {
                        case .global:
                            chat.app.updateSettings { raw in
                                var lib = QuickReplyLibrary(settings: raw)
                                lib.applyGlobalSet(name, visible: visible, enable: enable)
                                raw = lib.settings
                            }
                        case .chat:
                            var meta = chat.chatMetadata
                            QuickReplyLibrary.applyChatSet(name, visible: visible, enable: enable, in: &meta)
                            if let value = meta["quickReply"] {
                                chat.setMetadata("quickReply", value)
                            }
                        }
                    }
                },
                onLocalVariablesChanged: { vars in
                    await MainActor.run {
                        chat.setMetadata("variables", .object(vars))
                    }
                },
                onGlobalVariablesChanged: { vars in
                    await MainActor.run {
                        chat.app.updateSettings { raw in
                            STScriptEngine.setGlobalVariables(vars, in: &raw)
                        }
                    }
                }
            )
            do {
                let result = try await STScriptEngine.execute(script, context: &context, actions: actions)
                if context.chatMetadata != chat.chatMetadata {
                    for key in [AuthorsNote.Key.prompt, AuthorsNote.Key.depth, AuthorsNote.Key.role, AuthorsNote.Key.interval] {
                        if let value = context.chatMetadata[key], value != chat.chatMetadata[key] {
                            chat.setMetadata(key, value)
                        }
                    }
                }
                if let lastEcho = result.echoMessages.last {
                    echoBanner = lastEcho.text
                }
            } catch {
                chat.errorMessage = error.localizedDescription
            }
        }
    }

    fileprivate static func isFontAwesomeName(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasPrefix("fa-") || lower.contains(" fa-")
    }
}

private struct QuickReplySymbol: View {
    let icon: String
    let fallback: String?

    @ViewBuilder
    var body: some View {
        if let mapped = resolvedSystemName(icon) {
            Image(systemName: mapped)
        } else if !icon.isEmpty, !QuickReplyBar.isFontAwesomeName(icon) {
            Text(icon)
        } else if let fallback {
            Image(systemName: fallback)
        }
    }

    private func resolvedSystemName(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !QuickReplyBar.isFontAwesomeName(trimmed), UIImage(systemName: trimmed) != nil {
            return trimmed
        }
        let lower = trimmed.lowercased()
        let mapping: [(String, String)] = [
            ("fa-dice", "dice"),
            ("fa-bolt", "bolt"),
            ("fa-wand", "wand.and.stars"),
            ("fa-sparkles", "sparkles"),
            ("fa-book", "book"),
            ("fa-play", "play"),
            ("fa-forward", "forward"),
            ("fa-rotate", "arrow.clockwise"),
            ("fa-pen", "pencil"),
            ("fa-trash", "trash"),
            ("fa-eye", "eye"),
            ("fa-star", "star"),
            ("fa-heart", "heart"),
            ("fa-comment", "bubble.left"),
            ("fa-user", "person"),
            ("fa-robot", "cpu"),
            ("fa-gear", "gearshape"),
        ]
        return mapping.first(where: { lower.contains($0.0) })?.1
    }
}

// MARK: - Import / Export Helpers

private struct QuickReplyExportPayload: Identifiable, Sendable {
    let id = UUID()
    let set: QuickReplySet
    var fileName: String { "\(STFormat.sanitizeFileName(set.name)).json" }
}

private struct QuickReplySetDocument: FileDocument, Sendable {
    static let readableContentTypes: [UTType] = [.json]
    let data: Data

    init(set: QuickReplySet) {
        self.data = QuickReplyLibrary.exportSetData(set)
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
