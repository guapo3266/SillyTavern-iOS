import Foundation
import STCore
import SwiftUI
import UniformTypeIdentifiers

/// Manage global, preset, and character-scoped regex scripts.
public struct RegexScriptsScreen: View {
    @Bindable var app: AppModel
    var chat: ChatModel?

    @State private var editor: EditorTarget?
    @State private var showsImporter = false
    @State private var importScope: ScriptScope = .global
    @State private var showsExporter = false
    @State private var exportDocument: JSONExportDocument?
    @State private var exportFileName = "regex.json"
    @State private var errorMessage: String?
    @State private var isSavingCharacter = false
    @State private var activePreset: JSONObject?
    @State private var loadedPresetName: String?
    @State private var isSavingPreset = false

    public init(app: AppModel, chat: ChatModel? = nil) {
        self.app = app
        self.chat = chat
    }

    private var globalScripts: [RegexScript] {
        RegexLibrary.globalScripts(in: app.settings)
    }

    private var characterScripts: [RegexScript] {
        guard let chat else { return [] }
        return RegexLibrary.characterScripts(in: chat.character)
    }

    private var activePresetName: String {
        app.chatSettings.value("preset_settings_openai").stringValue ?? ""
    }

    private var presetScripts: [RegexScript] {
        if let activePreset {
            return RegexLibrary.presetScripts(in: activePreset)
        }
        if let oaiExt = app.settings["oai_settings"]?["extensions"]?.objectValue,
           oaiExt["regex_scripts"] != nil {
            return RegexLibrary.presetScripts(in: ["extensions": .object(oaiExt)])
        }
        return []
    }

    private var hasPresetSection: Bool {
        !activePresetName.isEmpty && (activePreset != nil || !presetScripts.isEmpty)
    }

    private var characterDisabled: Bool {
        guard let chat else { return true }
        return chat.isGenerating || app.isWritingCharacter || isSavingCharacter
    }

    public var body: some View {
        List {
            Section {
                if globalScripts.isEmpty {
                    Button("Nuevo script", systemImage: "plus") {
                        editor = EditorTarget(scope: .global, index: nil, script: nil)
                    }
                } else {
                    ForEach(rowItems(for: globalScripts)) { item in
                        scriptRow(item, scope: .global, disabled: false)
                    }
                    .onMove { offsets, destination in
                        var scripts = globalScripts
                        RegexLibrary.move(&scripts, fromOffsets: offsets, toOffset: destination)
                        saveGlobalScripts(scripts)
                    }
                }
            } header: {
                HelpLabel("Globales", help: .regexScopes)
            }

            if hasPresetSection {
                Section(activePresetName) {
                    Toggle("Scripts del preset", isOn: Binding(
                        get: { RegexLibrary.isPresetScriptsAllowed(presetName: activePresetName, in: app.settings) },
                        set: { allowed in
                            app.updateSettings { RegexLibrary.setPresetScriptsAllowed(allowed, for: activePresetName, in: &$0) }
                        }
                    ))
                    if presetScripts.isEmpty {
                        Button("Nuevo script", systemImage: "plus") {
                            editor = EditorTarget(scope: .preset, index: nil, script: nil)
                        }
                        .disabled(isSavingPreset)
                    } else {
                        ForEach(rowItems(for: presetScripts)) { item in
                            scriptRow(item, scope: .preset, disabled: isSavingPreset)
                        }
                        .onMove { offsets, destination in
                            var scripts = presetScripts
                            RegexLibrary.move(&scripts, fromOffsets: offsets, toOffset: destination)
                            savePresetScripts(scripts)
                        }
                    }
                }
            }

            if let chat {
                Section(chat.character.name) {
                    Toggle("Scripts del personaje", isOn: Binding(
                        get: { RegexLibrary.isCharacterScriptsAllowed(avatar: chat.character.avatar, in: app.settings) },
                        set: { allowed in
                            app.updateSettings { RegexLibrary.setCharacterScriptsAllowed(allowed, for: chat.character.avatar, in: &$0) }
                        }
                    ))
                    .disabled(characterDisabled)

                    if characterScripts.isEmpty {
                        Button("Nuevo script", systemImage: "plus") {
                            editor = EditorTarget(scope: .character, index: nil, script: nil)
                        }
                        .disabled(characterDisabled)
                    } else {
                        ForEach(rowItems(for: characterScripts)) { item in
                            scriptRow(item, scope: .character, disabled: characterDisabled)
                        }
                        .onMove { offsets, destination in
                            var scripts = characterScripts
                            RegexLibrary.move(&scripts, fromOffsets: offsets, toOffset: destination)
                            saveCharacterScripts(scripts, for: chat)
                        }
                    }
                }
            }
        }
        .obsidianFormStyle()
        .navigationTitle("Regex")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                EditButton()
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Nuevo global", systemImage: "plus") {
                        editor = EditorTarget(scope: .global, index: nil, script: nil)
                    }
                    if hasPresetSection {
                        Button("Nuevo de preset", systemImage: "slider.horizontal.3") {
                            editor = EditorTarget(scope: .preset, index: nil, script: nil)
                        }
                        .disabled(isSavingPreset)
                    }
                    if chat != nil {
                        Button("Nuevo de personaje", systemImage: "person.crop.rectangle.badge.plus") {
                            editor = EditorTarget(scope: .character, index: nil, script: nil)
                        }
                        .disabled(characterDisabled)
                    }
                    Divider()
                    Button("Importar", systemImage: "square.and.arrow.down") {
                        importScope = .global
                        showsImporter = true
                    }
                    if chat != nil {
                        Button("Importar en personaje", systemImage: "square.and.arrow.down") {
                            importScope = .character
                            showsImporter = true
                        }
                        .disabled(characterDisabled)
                    }
                    if !globalScripts.isEmpty {
                        Button("Exportar globales", systemImage: "square.and.arrow.up") {
                            exportScripts(globalScripts, fileName: "regex-global.json")
                        }
                    }
                } label: {
                    if isSavingCharacter || isSavingPreset {
                        ProgressView()
                    } else {
                        Image(systemName: "plus")
                    }
                }
                .accessibilityLabel(Text("Añadir script"))
            }
        }
        .task(id: activePresetName) {
            await loadActivePreset()
        }
        .sheet(item: $editor) { target in
            RegexScriptEditorSheet(
                script: target.script,
                userName: app.userName,
                characterName: chat?.character.name ?? "Character"
            ) { saved in
                applyEditedScript(saved, target: target)
            }
        }
        .fileImporter(isPresented: $showsImporter, allowedContentTypes: [.json], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                importFiles(urls, scope: importScope)
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError {
                    errorMessage = error.localizedDescription
                }
            }
        }
        .fileExporter(
            isPresented: $showsExporter,
            document: exportDocument,
            contentType: .json,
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

    // MARK: Rows

    private func rowItems(for scripts: [RegexScript]) -> [ScriptRowItem] {
        var seen: Set<String> = []
        return scripts.enumerated().map { index, script in
            let candidate = script.id
            let rowID: String
            if !candidate.isEmpty, seen.insert(candidate).inserted {
                rowID = candidate
            } else {
                rowID = "\(candidate)#\(index)"
            }
            return ScriptRowItem(id: rowID, index: index, script: script)
        }
    }

    private func scriptRow(_ item: ScriptRowItem, scope: ScriptScope, disabled: Bool) -> some View {
        HStack(spacing: 12) {
            Button {
                editor = EditorTarget(scope: scope, index: item.index, script: item.script)
            } label: {
                Text(item.script.name.isEmpty ? "…" : item.script.name)
                    .foregroundStyle(item.script.isDisabled ? .secondary : .primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(disabled)

            Toggle("", isOn: Binding(
                get: { !item.script.isDisabled },
                set: { enabled in
                    setScriptDisabled(!enabled, at: item.index, scope: scope)
                }
            ))
            .labelsHidden()
            .disabled(disabled)
        }
        .swipeActions(edge: .trailing) {
            Button("Borrar", systemImage: "trash", role: .destructive) {
                deleteScript(at: item.index, scope: scope)
            }
            .disabled(disabled)
        }
        .swipeActions(edge: .leading) {
            Button("Duplicar", systemImage: "plus.square.on.square") {
                duplicateScript(at: item.index, scope: scope)
            }
            .tint(.blue)
            .disabled(disabled)
        }
        .contextMenu {
            Button("Editar", systemImage: "pencil") {
                editor = EditorTarget(scope: scope, index: item.index, script: item.script)
            }
            .disabled(disabled)
            Button("Duplicar", systemImage: "plus.square.on.square") {
                duplicateScript(at: item.index, scope: scope)
            }
            .disabled(disabled)
            Button("Exportar", systemImage: "square.and.arrow.up") {
                exportScript(item.script)
            }
            Button("Borrar", systemImage: "trash", role: .destructive) {
                deleteScript(at: item.index, scope: scope)
            }
            .disabled(disabled)
        }
    }

    // MARK: Mutations

    private func scripts(for scope: ScriptScope) -> [RegexScript] {
        switch scope {
        case .global: globalScripts
        case .preset: presetScripts
        case .character: characterScripts
        }
    }

    private func saveScripts(_ scripts: [RegexScript], for scope: ScriptScope) {
        switch scope {
        case .global:
            saveGlobalScripts(scripts)
        case .preset:
            savePresetScripts(scripts)
        case .character:
            if let chat {
                saveCharacterScripts(scripts, for: chat)
            }
        }
    }

    private func saveGlobalScripts(_ scripts: [RegexScript]) {
        app.updateSettings { RegexLibrary.setGlobalScripts(scripts, in: &$0) }
    }

    private func setScriptDisabled(_ isDisabled: Bool, at index: Int, scope: ScriptScope) {
        var list = scripts(for: scope)
        guard list.indices.contains(index) else { return }
        var draft = list[index].draft
        draft.isDisabled = isDisabled
        if draft.id.isEmpty {
            draft.id = UUID().uuidString.lowercased()
        }
        list[index] = draft.script
        saveScripts(list, for: scope)
    }

    private func duplicateScript(at index: Int, scope: ScriptScope) {
        var list = scripts(for: scope)
        guard list.indices.contains(index) else { return }
        let copy = RegexLibrary.duplicate(list[index], suffix: " (copia)")
        list.insert(copy, at: index + 1)
        saveScripts(list, for: scope)
    }

    private func deleteScript(at index: Int, scope: ScriptScope) {
        var list = scripts(for: scope)
        guard list.indices.contains(index) else { return }
        list.remove(at: index)
        saveScripts(list, for: scope)
    }

    private func applyEditedScript(_ saved: RegexScript, target: EditorTarget) {
        var list = scripts(for: target.scope)
        if let index = target.index, list.indices.contains(index) {
            list[index] = saved
        } else {
            RegexLibrary.upsert(saved, in: &list)
        }
        saveScripts(list, for: target.scope)
    }

    private func saveCharacterScripts(_ scripts: [RegexScript], for chat: ChatModel) {
        guard !characterDisabled else { return }
        isSavingCharacter = true
        let targetCharacter = chat.character
        let form = RegexLibrary.characterForm(for: targetCharacter, scripts: scripts)
        Task {
            defer { isSavingCharacter = false }
            do {
                let updated = try await app.saveCharacter(targetCharacter, form: form, image: nil)
                chat.updateCharacter(updated)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func loadActivePreset() async {
        let name = activePresetName
        guard !name.isEmpty, let store = app.store else {
            loadedPresetName = nil
            activePreset = nil
            return
        }
        let loaded = await Task.detached(priority: .utility) {
            try? store.load(name, from: .chatCompletionPresets)
        }.value
        guard name == activePresetName else { return }
        loadedPresetName = name
        activePreset = loaded
    }

    private func savePresetScripts(_ scripts: [RegexScript]) {
        let name = loadedPresetName ?? activePresetName
        guard !name.isEmpty else { return }

        if var preset = activePreset {
            RegexLibrary.setPresetScripts(scripts, in: &preset)
            activePreset = preset
            if let store = app.store {
                isSavingPreset = true
                let presetCopy = preset
                Task {
                    defer { isSavingPreset = false }
                    do {
                        try await Task.detached(priority: .userInitiated) {
                            try store.save(presetCopy, named: name, in: .chatCompletionPresets)
                        }.value
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            }
        }

        if app.settings["oai_settings"]?["extensions"] != nil || activePreset != nil {
            app.updateChatCompletion { oai in
                var extensions = oai["extensions"]?.objectValue ?? JSONObject()
                extensions["regex_scripts"] = .array(scripts.map { .object($0.raw) })
                oai["extensions"] = .object(extensions)
            }
        }
    }

    // MARK: Import / Export

    private func importFiles(_ urls: [URL], scope: ScriptScope) {
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> ([RegexScript], [String]) in
                var imported: [RegexScript] = []
                var failures: [String] = []
                for url in urls {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    do {
                        let data = try Data(contentsOf: url)
                        imported.append(contentsOf: try RegexLibrary.importScripts(from: data))
                    } catch {
                        failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
                    }
                }
                return (imported, failures)
            }.value

            if !result.0.isEmpty {
                var list = scripts(for: scope)
                list.append(contentsOf: result.0)
                saveScripts(list, for: scope)
            }
            if !result.1.isEmpty {
                errorMessage = result.1.joined(separator: "\n")
            }
        }
    }

    private func exportScript(_ script: RegexScript) {
        exportDocument = JSONExportDocument(data: RegexLibrary.exportJSON(script))
        exportFileName = RegexLibrary.exportFileName(for: script)
        showsExporter = true
    }

    private func exportScripts(_ scripts: [RegexScript], fileName: String) {
        exportDocument = JSONExportDocument(data: RegexLibrary.exportJSON(scripts))
        exportFileName = fileName
        showsExporter = true
    }
}

// MARK: - RegexScriptEditorSheet

/// Edit or create a single regex script with an inline live preview.
public struct RegexScriptEditorSheet: View {
    private let initialDraft: RegexScriptDraft
    private let isNew: Bool
    private let userName: String
    private let characterName: String
    private let onSave: (RegexScript) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft: RegexScriptDraft
    @State private var trimText: String
    @State private var minDepthText: String
    @State private var maxDepthText: String
    @State private var sampleText = ""
    @State private var confirmsDiscard = false

    public init(
        script: RegexScript? = nil,
        userName: String = "User",
        characterName: String = "Character",
        onSave: @escaping (RegexScript) -> Void
    ) {
        let initial = script.map(RegexScriptDraft.init(script:)) ?? RegexScriptDraft()
        self.initialDraft = initial
        self.isNew = script == nil
        self.userName = userName
        self.characterName = characterName
        self.onSave = onSave
        _draft = State(initialValue: initial)
        _trimText = State(initialValue: initial.trimStrings.joined(separator: "\n"))
        _minDepthText = State(initialValue: initial.minDepth.map(String.init) ?? "")
        _maxDepthText = State(initialValue: initial.maxDepth.map(String.init) ?? "")
    }

    private var parsedTrimStrings: [String] {
        RegexLibrary.parseTrimStrings(trimText)
    }

    private var parsedMinDepth: Int? {
        RegexLibrary.parseDepth(minDepthText)
    }

    private var parsedMaxDepth: Int? {
        RegexLibrary.parseDepth(maxDepthText)
    }

    private var hasChanges: Bool {
        draft != initialDraft
            || parsedTrimStrings != initialDraft.trimStrings
            || parsedMinDepth != initialDraft.minDepth
            || parsedMaxDepth != initialDraft.maxDepth
    }

    private var canSave: Bool {
        !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var hasInvalidPattern: Bool {
        !draft.findRegex.isEmpty && draft.substituteRegex == 0 && JSRegex(fromString: draft.findRegex) == nil
    }

    private var previewScript: RegexScript {
        var copy = draft
        copy.trimStrings = parsedTrimStrings
        copy.minDepth = parsedMinDepth
        copy.maxDepth = parsedMaxDepth
        return copy.script
    }

    private var previewOutput: String {
        RegexLibrary.preview(
            script: previewScript,
            sampleText: sampleText,
            userName: userName,
            characterName: characterName
        )
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Nombre", text: $draft.name)
                    HStack {
                        TextField("Buscar (regex)", text: $draft.findRegex)
                            .font(.body.monospaced())
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        if hasInvalidPattern {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .accessibilityLabel(Text("Regex no válida"))
                        }
                        HelpMark(.regexScript)
                    }
                    HStack(alignment: .firstTextBaseline) {
                        TextField("Reemplazar", text: $draft.replaceString, axis: .vertical)
                            .lineLimit(2...6)
                            .font(.body.monospaced())
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        HelpMark(.regexReplace)
                    }
                    HStack(alignment: .firstTextBaseline) {
                        TextField("Recortar", text: $trimText, axis: .vertical)
                            .lineLimit(2...6)
                            .font(.body.monospaced())
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        HelpMark(.regexTrim)
                    }
                }

                Section {
                    Toggle("Entrada de usuario", isOn: placementBinding(.userInput))
                    Toggle("Salida de IA", isOn: placementBinding(.aiOutput))
                    Toggle("Comandos", isOn: placementBinding(.slashCommand))
                    Toggle("World Info", isOn: placementBinding(.worldInfo))
                    Toggle("Razonamiento", isOn: placementBinding(.reasoning))
                    Toggle("Markdown", isOn: placementBinding(.markdownDisplay))
                } header: {
                    HelpLabel("Afecta a", help: .regexPlacement)
                }

                Section("Opciones") {
                    Toggle("Desactivado", isOn: $draft.isDisabled)
                    Toggle(isOn: $draft.markdownOnly) { HelpLabel("Solo visualización", help: .regexDisplayOnly) }
                    Toggle(isOn: $draft.promptOnly) { HelpLabel("Solo prompt", help: .regexPromptOnly) }
                    Toggle(isOn: $draft.runOnEdit) { HelpLabel("Ejecutar al editar", help: .regexRunOnEdit) }
                    Picker(selection: $draft.substituteRegex) {
                        Text("No sustituir").tag(0)
                        Text("Sin escapar").tag(1)
                        Text("Escapado").tag(2)
                    } label: { HelpLabel("Macros", help: .regexMacros) }
                    LabeledContent {
                        TextField("∞", text: $minDepthText)
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.numbersAndPunctuation)
                    } label: { HelpLabel("Profundidad mín.", help: .regexDepth) }
                    LabeledContent("Profundidad máx.") {
                        TextField("∞", text: $maxDepthText)
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.numberPad)
                    }
                }

                Section {
                    TextField("Entrada", text: $sampleText, axis: .vertical)
                        .lineLimit(2...6)
                    Text(sampleText.isEmpty ? "…" : previewOutput)
                        .foregroundStyle(sampleText.isEmpty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } header: {
                    HelpLabel("Prueba", help: .regexTest)
                }
            }
            .navigationTitle(isNew ? "Nuevo script" : (draft.name.isEmpty ? "Regex" : draft.name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        if hasChanges { confirmsDiscard = true } else { dismiss() }
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel(Text("Cancelar"))
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: save) {
                        Image(systemName: "checkmark")
                    }
                    .accessibilityLabel(Text("Guardar"))
                    .disabled(!canSave)
                }
            }
        }
        .interactiveDismissDisabled(hasChanges)
        .confirmationDialog("¿Descartar los cambios?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button("Descartar", role: .destructive) { dismiss() }
            Button("Seguir editando", role: .cancel) {}
        }
    }

    private func placementBinding(_ placement: RegexPlacement) -> Binding<Bool> {
        Binding(
            get: { draft.hasPlacement(placement) },
            set: { enabled in draft.setPlacement(placement, enabled: enabled) }
        )
    }

    private func save() {
        guard canSave else { return }
        var result = draft
        if isNew || result.raw["trimStrings"] != nil || parsedTrimStrings != initialDraft.trimStrings {
            result.trimStrings = parsedTrimStrings
        }
        if isNew || result.raw["minDepth"] != nil || parsedMinDepth != initialDraft.minDepth {
            result.minDepth = parsedMinDepth
        }
        if isNew || result.raw["maxDepth"] != nil || parsedMaxDepth != initialDraft.maxDepth {
            result.maxDepth = parsedMaxDepth
        }
        if result.id.isEmpty {
            result.id = UUID().uuidString.lowercased()
        }
        onSave(result.script)
        dismiss()
    }
}

// MARK: - Supporting types

private enum ScriptScope: Sendable {
    case global
    case preset
    case character
}

private struct ScriptRowItem: Identifiable {
    let id: String
    let index: Int
    let script: RegexScript
}

private struct EditorTarget: Identifiable {
    let id = UUID()
    let scope: ScriptScope
    let index: Int?
    let script: RegexScript?
}

private struct JSONExportDocument: FileDocument, Sendable {
    static var readableContentTypes: [UTType] { [.json] }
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
