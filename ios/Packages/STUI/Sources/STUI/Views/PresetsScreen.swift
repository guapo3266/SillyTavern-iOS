import Foundation
import STCore
import SwiftUI
import UniformTypeIdentifiers

/// Chat Completion presets, sampling/formatting parameters, and Prompt Manager.
public struct PresetsScreen: View {
    @Bindable public var app: AppModel

    @State private var presetNames: [String] = []
    @State private var isBusy = false
    @State private var showsSaveAs = false
    @State private var saveAsName = ""
    @State private var showsDeleteConfirm = false
    @State private var showsImporter = false
    @State private var showsExporter = false
    @State private var exportDocument = PresetJSONDocument()
    @State private var exportFileName = "Preset.json"
    @State private var pendingImport: PendingPresetImport?
    @State private var editorTarget: PromptEditorTarget?
    @State private var errorMessage: String?

    public init(app: AppModel) {
        _app = Bindable(wrappedValue: app)
    }

    private var activePresetName: String {
        PresetLibrary.activePresetName(in: app.chatSettings.raw)
    }

    private var availablePresets: [String] {
        var choices = Set(presetNames)
        if !activePresetName.isEmpty {
            choices.insert(activePresetName)
        }
        return choices.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var promptState: PromptManagerState {
        PromptManagerState(settings: app.chatSettings.raw)
    }

    private var uniqueOrderEntries: [PromptOrderEntry] {
        var seen = Set<String>()
        var unique: [PromptOrderEntry] = []
        for entry in promptState.order where !seen.contains(entry.identifier) {
            seen.insert(entry.identifier)
            unique.append(entry)
        }
        return unique
    }

    public var body: some View {
        let state = promptState
        List {
            Section {
                Picker(selection: presetSelectionBinding) {
                    ForEach(availablePresets, id: \.self) { name in
                        Text(name).tag(name)
                    }
                } label: {
                    HelpLabel("Preset", systemImage: "slider.horizontal.3", help: .preset)
                }
                .disabled(isBusy)
            }

            Section {
                ForEach(uniqueOrderEntries, id: \.identifier) { entry in
                    let prompt = state.prompt(withIdentifier: entry.identifier) ?? [:]
                    let isMarker = PromptManagerState.isMarker(prompt)
                    let canDelete = PromptManagerState.isDeletable(prompt)
                    PromptManagerRow(
                        prompt: prompt,
                        entry: entry,
                        isMarker: isMarker,
                        onToggle: { enabled in
                            app.updatePromptManager { $0.setEnabled(enabled, for: entry.identifier) }
                        },
                        onTap: {
                            guard !isMarker else { return }
                            editorTarget = PromptEditorTarget(prompt: prompt, isNew: false)
                        }
                    )
                    .deleteDisabled(true)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if canDelete {
                            Button("Borrar", systemImage: "trash", role: .destructive) {
                                app.updatePromptManager { _ = $0.deletePrompt(withIdentifier: entry.identifier) }
                            }
                        }
                    }
                }
                .onMove { source, destination in
                    app.updatePromptManager { $0.move(fromOffsets: source, toOffset: destination) }
                }

                Button("Añadir prompt", systemImage: "plus") {
                    editorTarget = PromptEditorTarget(
                        prompt: PromptManagerState.newCustomPromptTemplate(),
                        isNew: true
                    )
                }
            } header: {
                HelpLabel("Prompts", help: .promptList)
            }

            Section("Muestreo") {
                PresetNumberRow(title: "Top P", symbol: "chart.bar", value: oaiNumber("top_p_openai"), range: 0...1, step: 0.05, help: .topP)
                // As in SillyTavern, only the sources that take these show them.
                if app.provider == .nanoGPT {
                    PresetNumberRow(title: "Top K", symbol: "list.number", value: oaiNumber("top_k_openai"), range: 0...500, step: 1, integer: true, help: .topK)
                    PresetNumberRow(title: "Min P", symbol: "chart.bar.xaxis", value: oaiNumber("min_p_openai"), range: 0...1, step: 0.01, help: .minP)
                    PresetNumberRow(title: "Top A", symbol: "chart.line.downtrend.xyaxis", value: oaiNumber("top_a_openai"), range: 0...1, step: 0.01, help: .topA)
                    PresetNumberRow(title: "Repetición", symbol: "repeat", value: oaiNumber("repetition_penalty_openai"), range: 1...2, step: 0.01, help: .repetitionPenalty)
                }
                PresetNumberRow(title: "Frecuencia", symbol: "waveform.path.ecg", value: oaiNumber("freq_pen_openai"), range: -2...2, step: 0.05, help: .frequencyPenalty)
                PresetNumberRow(title: "Presencia", symbol: "waveform.path", value: oaiNumber("pres_pen_openai"), range: -2...2, step: 0.05, help: .presencePenalty)
                LabeledContent {
                    TextField("-1", value: oaiSeed(), format: .number)
                        .keyboardType(.numbersAndPunctuation)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                } label: {
                    HelpLabel("Seed", systemImage: "number", help: .seed)
                }
            }

            Section("Formato") {
                Picker(selection: oaiInt("names_behavior", fallback: 0)) {
                    Text("Ninguno").tag(-1)
                    Text("Predeterminado").tag(0)
                    Text("Completado").tag(1)
                    Text("Contenido").tag(2)
                } label: {
                    HelpLabel("Nombres", systemImage: "person.text.rectangle", help: .namesBehavior)
                }
                Toggle(isOn: oaiFlag("wrap_in_quotes")) {
                    HelpLabel("Comillas", systemImage: "text.quote", help: .wrapInQuotes)
                }
                Toggle(isOn: oaiFlag("squash_system_messages")) {
                    HelpLabel("Combinar sistema", systemImage: "rectangle.compress.vertical", help: .squashSystem)
                }
                Toggle(isOn: oaiFlag("continue_prefill")) {
                    HelpLabel("Prefill al continuar", systemImage: "arrow.right.to.line", help: .continuePrefill)
                }
                Picker(selection: continuePostfixBinding) {
                    Text("Ninguno").tag("")
                    Text("Espacio").tag(" ")
                    Text("Salto").tag("\n")
                    Text("Doble salto").tag("\n\n")
                } label: {
                    HelpLabel("Sufijo al continuar", systemImage: "text.append", help: .continuePostfix)
                }
                templateField("World Info", key: "wi_format")
                templateField("Escenario", key: "scenario_format")
                templateField("Personalidad", key: "personality_format")
                templateField("Nuevo chat", key: "new_chat_prompt")
                templateField("Continuar", key: "continue_nudge_prompt")
                templateField("Hablar por mí", key: "impersonation_prompt")
            }

            Section("Petición") {
                templateField("Incluir en body", key: "custom_include_body", code: true)
                templateField("Excluir del body", key: "custom_exclude_body", code: true)
                templateField("Cabeceras extra", key: "custom_include_headers", code: true)
            }
        }
        .obsidianFormStyle()
        .navigationTitle("Presets")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                EditButton()
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Guardar", systemImage: "square.and.arrow.down") { saveCurrentPreset() }
                        .disabled(activePresetName.isEmpty || app.store == nil || isBusy)
                    Button("Guardar como…", systemImage: "doc.badge.plus") {
                        saveAsName = activePresetName
                        showsSaveAs = true
                    }
                    .disabled(app.store == nil || isBusy)
                    Button("Duplicar", systemImage: "plus.square.on.square") { duplicateCurrentPreset() }
                        .disabled(app.store == nil || isBusy)
                    Divider()
                    Button("Importar", systemImage: "tray.and.arrow.down") { showsImporter = true }
                        .disabled(app.store == nil || isBusy)
                    Button("Exportar", systemImage: "tray.and.arrow.up") { prepareExport() }
                        .disabled(isBusy)
                    Divider()
                    Button("Borrar", systemImage: "trash", role: .destructive) { showsDeleteConfirm = true }
                        .disabled(activePresetName.isEmpty || !presetNames.contains(activePresetName) || app.store == nil || isBusy)
                } label: {
                    if isBusy {
                        ProgressView()
                    } else {
                        Image(systemName: "ellipsis.circle")
                    }
                }
                .accessibilityLabel(Text("Opciones de preset"))
            }
        }
        .task {
            await reloadPresetNames()
        }
        .sheet(item: $editorTarget) { target in
            PromptEditorSheet(prompt: target.prompt, isNew: target.isNew) { updated in
                app.updatePromptManager { state in
                    if target.isNew {
                        state.upsertPrompt(updated, enabled: true)
                    } else {
                        state.upsertPrompt(updated, enabled: nil)
                    }
                }
            }
        }
        .alert("Guardar preset como", isPresented: $showsSaveAs) {
            TextField("Nombre", text: $saveAsName)
            Button("Guardar") { savePresetAs(saveAsName) }
            Button("Cancelar", role: .cancel) {}
        }
        .confirmationDialog(
            "¿Borrar «\(activePresetName)»?",
            isPresented: $showsDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("Borrar preset", role: .destructive) { deleteCurrentPreset() }
            Button("Cancelar", role: .cancel) {}
        }
        .confirmationDialog(
            "Ya existe «\(pendingImport?.name ?? "")»",
            isPresented: Binding(get: { pendingImport != nil }, set: { if !$0 { pendingImport = nil } }),
            titleVisibility: .visible
        ) {
            Button("Sobrescribir") {
                guard let pending = pendingImport else { return }
                pendingImport = nil
                commitImportedPreset(pending.preset, named: pending.name)
            }
            Button("Guardar copia") {
                guard let pending = pendingImport else { return }
                pendingImport = nil
                let copyName = PresetLibrary.uniquePresetName(base: pending.name, existing: presetNames)
                commitImportedPreset(pending.preset, named: copyName)
            }
            Button("Cancelar", role: .cancel) { pendingImport = nil }
        }
        .fileImporter(isPresented: $showsImporter, allowedContentTypes: [.json], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                importPreset(from: url)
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
        }
        .alert("Error", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: - Bindings & helpers

    private var presetSelectionBinding: Binding<String> {
        Binding(
            get: { activePresetName },
            set: { newValue in
                guard newValue != activePresetName else { return }
                selectPreset(named: newValue)
            }
        )
    }

    private var continuePostfixBinding: Binding<String> {
        Binding(
            get: { app.chatSettings.continuePostfix },
            set: { newValue in app.updateChatCompletion { $0["continue_postfix"] = .string(newValue) } }
        )
    }

    private func oaiText(_ key: String) -> Binding<String> {
        Binding(
            get: {
                let value = app.chatSettings.value(key)
                return value.isNull ? "" : value.jsString
            },
            set: { newValue in
                app.updateChatCompletion { raw in
                    raw[key] = .string(newValue)
                    // Headers written now are for the server in use now.
                    if key == "custom_include_headers" {
                        ChatCompletionSettings.bindIncludeHeaders(in: &raw)
                    }
                }
            }
        )
    }

    private func oaiFlag(_ key: String) -> Binding<Bool> {
        Binding(
            get: { app.chatSettings.value(key).isTruthy },
            set: { newValue in app.updateChatCompletion { $0[key] = .bool(newValue) } }
        )
    }

    private func oaiNumber(_ key: String) -> Binding<Double> {
        Binding(
            get: {
                let number = app.chatSettings.value(key).jsNumber
                return number.isFinite ? number : 0
            },
            set: { newValue in app.updateChatCompletion { $0[key] = .number(newValue) } }
        )
    }

    private func oaiInt(_ key: String, fallback: Int) -> Binding<Int> {
        Binding(
            get: {
                let value = app.chatSettings.value(key)
                guard !value.isNull else { return fallback }
                let number = value.jsNumber
                return number.isFinite ? (number.clampedInt ?? fallback) : fallback
            },
            set: { newValue in app.updateChatCompletion { $0[key] = .number(Double(newValue)) } }
        )
    }

    private func oaiSeed() -> Binding<Int> {
        Binding(
            get: {
                let number = app.chatSettings.seed
                guard number.isFinite else { return -1 }
                return min(2_147_483_647, max(-1, number.clampedInt ?? -1))
            },
            set: { newValue in
                let clamped = min(2_147_483_647, max(-1, newValue))
                app.updateChatCompletion { $0["seed"] = .number(Double(clamped)) }
            }
        )
    }

    private func templateField(_ title: String, key: String, code: Bool = false) -> some View {
        let preview = oaiText(key).wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return NavigationLink {
            LongTextEditor(title: title, text: oaiText(key), isCode: code)
                .coversTabBar()
        } label: {
            LabeledContent(title) {
                if !preview.isEmpty {
                    Text(preview)
                        .lineLimit(1)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Preset file actions

    private func reloadPresetNames() async {
        guard let store = app.store else { return }
        let names = await Task.detached(priority: .utility) {
            PresetLibrary.presetNames(in: store)
        }.value
        presetNames = names
    }

    private func selectPreset(named name: String) {
        guard let store = app.store, !isBusy else { return }
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                let preset = try await Task.detached(priority: .userInitiated) {
                    try PresetLibrary.loadPreset(named: name, from: store)
                }.value
                app.applyChatCompletionPreset(preset, named: name)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func saveCurrentPreset() {
        savePreset(named: activePresetName)
    }

    private func savePresetAs(_ rawName: String) {
        savePreset(named: rawName)
    }

    private func duplicateCurrentPreset() {
        let copyName = PresetLibrary.uniquePresetName(base: activePresetName, existing: presetNames)
        savePreset(named: copyName)
    }

    private func savePreset(named rawName: String) {
        guard let store = app.store, !isBusy else { return }
        let preset = PresetLibrary.extractPreset(from: app.chatSettings.raw)
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                let (savedName, names) = try await Task.detached(priority: .userInitiated) {
                    let saved = try PresetLibrary.savePreset(preset, named: rawName, to: store)
                    return (saved, PresetLibrary.presetNames(in: store))
                }.value
                presetNames = names
                app.updateChatCompletion { $0["preset_settings_openai"] = .string(savedName) }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func importPreset(from url: URL) {
        guard !isBusy else { return }
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                let (rawName, preset) = try await Task.detached(priority: .userInitiated) { () -> (String, JSONObject) in
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let data = try Data(contentsOf: url)
                    guard case .object(let parsed) = try JSON.parse(data) else {
                        throw DataStoreError.invalidFile(url.lastPathComponent)
                    }
                    let base = STFormat.sanitizeFileName(url.deletingPathExtension().lastPathComponent)
                    let name = base.isEmpty ? "Preset" : base
                    return (name, parsed)
                }.value

                if presetNames.contains(rawName) {
                    pendingImport = PendingPresetImport(name: rawName, preset: preset)
                } else {
                    commitImportedPreset(preset, named: rawName)
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func commitImportedPreset(_ preset: JSONObject, named name: String) {
        guard let store = app.store, !isBusy else { return }
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                let (savedName, names) = try await Task.detached(priority: .userInitiated) {
                    let saved = try PresetLibrary.savePreset(preset, named: name, to: store)
                    return (saved, PresetLibrary.presetNames(in: store))
                }.value
                presetNames = names
                app.applyChatCompletionPreset(preset, named: savedName)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func prepareExport() {
        let preset = PresetLibrary.extractPreset(from: app.chatSettings.raw)
        let data = JSON.stringifyData(.object(preset), indent: 4)
        exportDocument = PresetJSONDocument(data: data)
        let stem = STFormat.sanitizeFileName(activePresetName)
        exportFileName = (stem.isEmpty ? "Preset" : stem) + ".json"
        showsExporter = true
    }

    private func deleteCurrentPreset() {
        guard let store = app.store, !isBusy else { return }
        let target = activePresetName
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                let (names, nextPreset): ([String], (String, JSONObject)?) = try await Task.detached(priority: .userInitiated) {
                    try PresetLibrary.deletePreset(named: target, from: store)
                    let remaining = PresetLibrary.presetNames(in: store)
                    if let first = remaining.first, let loaded = try? PresetLibrary.loadPreset(named: first, from: store) {
                        return (remaining, (first, loaded))
                    }
                    return (remaining, nil)
                }.value
                presetNames = names
                if let next = nextPreset {
                    app.applyChatCompletionPreset(next.1, named: next.0)
                } else {
                    app.updateChatCompletion { $0["preset_settings_openai"] = .string(names.first ?? "") }
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

// MARK: - AppModel helpers

fileprivate extension AppModel {
    func applyChatCompletionPreset(_ preset: JSONObject, named name: String) {
        updateChatCompletion { PresetLibrary.apply(preset: preset, name: name, to: &$0) }
    }

    func updatePromptManager(_ change: (inout PromptManagerState) -> Void) {
        updateChatCompletion { oai in
            var state = PromptManagerState(settings: oai)
            change(&state)
            state.write(to: &oai)
        }
    }
}

// MARK: - Prompt Manager Row & Editor

private struct PromptManagerRow: View {
    let prompt: JSONObject
    let entry: PromptOrderEntry
    let isMarker: Bool
    let onToggle: (Bool) -> Void
    let onTap: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(isMarker ? .secondary : .primary)
                .frame(width: 20)
            Text(displayName)
                .foregroundStyle(entry.enabled ? .primary : .secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            if prompt["injection_position"]?.intValue == PromptInjectionPosition.absolute.rawValue {
                let depth = (prompt["injection_depth"]?.doubleValue ?? 4).clampedInt ?? 4
                Text("@\(depth)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Toggle("", isOn: Binding(get: { entry.enabled }, set: { onToggle($0) }))
                .labelsHidden()
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
    }

    private var displayName: String {
        let name = prompt["name"]?.stringValue ?? ""
        return name.isEmpty ? entry.identifier : name
    }

    private var symbol: String {
        if isMarker {
            return "pin.fill"
        }
        if prompt["injection_position"]?.intValue == PromptInjectionPosition.absolute.rawValue {
            return "syringe"
        }
        switch prompt["role"]?.stringValue {
        case "user": return "person"
        case "assistant": return "sparkles"
        default:
            if prompt["forbid_overrides"] == .bool(true) { return "star.fill" }
            if prompt["system_prompt"].isTruthy { return "gearshape" }
            return "text.bubble"
        }
    }
}

/// Editor sheet for a non-marker Prompt Manager entry.
public struct PromptEditorSheet: View {
    private static let triggerChoices = ["normal", "continue", "impersonate", "swipe", "regenerate", "quiet"]

    private let originalPrompt: JSONObject
    private let isNew: Bool
    private let onSave: (JSONObject) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var role: String
    @State private var content: String
    @State private var injectionPosition: Int
    @State private var injectionDepth: Int
    @State private var injectionOrder: Int
    @State private var forbidOverrides: Bool
    @State private var triggers: Set<String>
    @State private var confirmsDiscard = false

    private let initialName: String
    private let initialRole: String
    private let initialContent: String
    private let initialInjectionPosition: Int
    private let initialInjectionDepth: Int
    private let initialInjectionOrder: Int
    private let initialForbidOverrides: Bool
    private let initialTriggers: Set<String>

    public init(prompt: JSONObject, isNew: Bool = false, onSave: @escaping (JSONObject) -> Void) {
        self.originalPrompt = prompt
        self.isNew = isNew
        self.onSave = onSave

        let nameValue = prompt["name"]?.stringValue ?? ""
        let rawRole = prompt["role"]?.stringValue ?? "system"
        let roleValue = ["system", "user", "assistant"].contains(rawRole) ? rawRole : "system"
        let contentValue = prompt["content"]?.stringValue ?? ""
        let positionValue = prompt["injection_position"]?.intValue == PromptInjectionPosition.absolute.rawValue
            ? PromptInjectionPosition.absolute.rawValue
            : PromptInjectionPosition.relative.rawValue
        let rawDepth = prompt["injection_depth"]?.doubleValue ?? 4
        let depthValue = max(0, rawDepth.boundedInt ?? 4)
        let rawOrder = prompt["injection_order"]?.doubleValue ?? 100
        let orderValue = max(0, rawOrder.boundedInt ?? 100)
        let forbidValue = prompt["forbid_overrides"] == .bool(true)
        let triggerSet = Set(prompt["injection_trigger"]?.arrayValue?.map(\.jsString) ?? [])

        initialName = nameValue
        initialRole = roleValue
        initialContent = contentValue
        initialInjectionPosition = positionValue
        initialInjectionDepth = depthValue
        initialInjectionOrder = orderValue
        initialForbidOverrides = forbidValue
        initialTriggers = triggerSet

        _name = State(initialValue: nameValue)
        _role = State(initialValue: roleValue)
        _content = State(initialValue: contentValue)
        _injectionPosition = State(initialValue: positionValue)
        _injectionDepth = State(initialValue: depthValue)
        _injectionOrder = State(initialValue: orderValue)
        _forbidOverrides = State(initialValue: forbidValue)
        _triggers = State(initialValue: triggerSet)
    }

    private var identifier: String {
        originalPrompt["identifier"]?.stringValue ?? ""
    }

    private var isSystemPrompt: Bool {
        PromptManagerState.isSystem(originalPrompt)
    }

    private var canReset: Bool {
        isSystemPrompt && PromptManagerState.defaultPrompts.contains { $0["identifier"].jsString == identifier }
    }

    private var hasChanges: Bool {
        name != initialName
            || role != initialRole
            || content != initialContent
            || injectionPosition != initialInjectionPosition
            || injectionDepth != initialInjectionDepth
            || injectionOrder != initialInjectionOrder
            || forbidOverrides != initialForbidOverrides
            || triggers != initialTriggers
    }

    private var canSave: Bool {
        if isNew {
            return !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return true
    }

    private var triggersSummary: String {
        let active = Self.triggerChoices.filter { triggers.contains($0) }
        return active.isEmpty ? "Todos" : active.joined(separator: ", ")
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Nombre", text: $name)
                    Picker("Rol", selection: $role) {
                        Text("Sistema").tag("system")
                        Text("Usuario").tag("user")
                        Text("Asistente").tag("assistant")
                    }
                    // Segmented pickers hide their label, so the "!" goes beside it.
                    HStack {
                        Picker(selection: $injectionPosition) {
                            Text("Relativa").tag(PromptInjectionPosition.relative.rawValue)
                            Text("En chat").tag(PromptInjectionPosition.absolute.rawValue)
                        } label: { Text("Posición") }
                        .pickerStyle(.segmented)
                        HelpMark(.promptPosition)
                    }
                    if injectionPosition == PromptInjectionPosition.absolute.rawValue {
                        Stepper(value: $injectionDepth, in: 0...10_000) {
                            LabeledContent {
                                Text(verbatim: "\(injectionDepth)")
                            } label: {
                                HelpLabel("Profundidad", help: .promptDepth)
                            }
                        }
                        Stepper(value: $injectionOrder, in: 0...10_000) {
                            LabeledContent("Orden", value: "\(injectionOrder)")
                        }
                    }
                    Toggle(isOn: $forbidOverrides) { HelpLabel("Bloquear sobrescrituras", help: .forbidOverrides) }
                    NavigationLink {
                        triggerPicker.coversTabBar()
                    } label: {
                        LabeledContent("Disparadores", value: triggersSummary)
                    }
                }

                Section("Prompt") {
                    TextField("Vacío", text: $content, axis: .vertical)
                        .lineLimit(6...16)
                        .accessibilityLabel(Text("Prompt"))
                }

                if canReset {
                    Section {
                        Button("Restablecer", systemImage: "arrow.counterclockwise") {
                            resetToDefault()
                        }
                    }
                }
            }
            .navigationTitle(isNew ? "Nuevo prompt" : (name.isEmpty ? "Editar prompt" : name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        if hasChanges { confirmsDiscard = true } else { dismiss() }
                    } label: { Image(systemName: "xmark") }
                    .accessibilityLabel(Text("Cancelar"))
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        onSave(builtPrompt())
                        dismiss()
                    } label: { Image(systemName: "checkmark") }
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

    private var triggerPicker: some View {
        List {
            ForEach(Self.triggerChoices, id: \.self) { trigger in
                Button {
                    if triggers.contains(trigger) {
                        triggers.remove(trigger)
                    } else {
                        triggers.insert(trigger)
                    }
                } label: {
                    HStack {
                        Text(triggerLabel(trigger)).foregroundStyle(.primary)
                        Spacer()
                        if triggers.contains(trigger) {
                            Image(systemName: "checkmark").foregroundStyle(.tint)
                        }
                    }
                }
            }
            if !triggers.isEmpty {
                Section {
                    Button("Todos") { triggers.removeAll() }
                }
            }
        }
        .navigationTitle("Disparadores")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func triggerLabel(_ trigger: String) -> String {
        switch trigger {
        case "normal": "Normal"
        case "continue": "Continuar"
        case "impersonate": "Hablar por mí"
        case "swipe": "Swipe"
        case "regenerate": "Regenerar"
        case "quiet": "Silencioso"
        default: trigger
        }
    }

    private func resetToDefault() {
        guard let defaults = PromptManagerState.defaultPrompts.first(where: { $0["identifier"].jsString == identifier }) else {
            return
        }
        name = defaults["name"]?.stringValue ?? ""
        role = defaults["role"]?.stringValue ?? "system"
        content = defaults["content"]?.stringValue ?? ""
        injectionPosition = PromptInjectionPosition.relative.rawValue
        injectionDepth = 4
        injectionOrder = 100
        forbidOverrides = false
        triggers = []
    }

    private func builtPrompt() -> JSONObject {
        var updated = originalPrompt
        let resolvedID = identifier.isEmpty ? UUID().uuidString.lowercased() : identifier
        updated["identifier"] = .string(resolvedID)
        updated["name"] = .string(name)
        updated["role"] = .string(role)
        updated["content"] = .string(content)
        if updated["system_prompt"] == nil {
            updated["system_prompt"] = .bool(PromptManagerState.isSystem(originalPrompt))
        }
        if updated["marker"] == nil {
            updated["marker"] = .bool(false)
        }
        updated["injection_position"] = .number(Double(injectionPosition))
        updated["injection_depth"] = .number(Double(injectionDepth))
        updated["injection_order"] = .number(Double(injectionOrder))
        updated["forbid_overrides"] = .bool(forbidOverrides)
        let orderedTriggers = Self.triggerChoices.filter { triggers.contains($0) }
        updated["injection_trigger"] = .array(orderedTriggers.map(JSONValue.string))
        return updated
    }
}

// MARK: - Supporting views & documents

private struct PresetNumberRow: View {
    let title: String
    let symbol: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    var integer = false
    let help: GlossaryKey

    var body: some View {
        Stepper(value: $value, in: range, step: step) {
            HStack {
                HelpLabel(title, systemImage: symbol, help: help)
                Spacer()
                Text(integer ? String(value.clampedInt ?? 0) : String(format: "%.2f", value))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct PromptEditorTarget: Identifiable {
    let id: String
    let prompt: JSONObject
    let isNew: Bool

    init(prompt: JSONObject, isNew: Bool) {
        self.prompt = prompt
        self.isNew = isNew
        self.id = prompt["identifier"]?.stringValue ?? UUID().uuidString.lowercased()
    }
}

private struct PendingPresetImport {
    let name: String
    let preset: JSONObject
}

private struct PresetJSONDocument: FileDocument, Sendable {
    static let readableContentTypes: [UTType] = [.json]

    let data: Data

    init(data: Data = Data()) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
