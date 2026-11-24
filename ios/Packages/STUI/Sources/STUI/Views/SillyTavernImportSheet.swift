import STCore
import SwiftUI
import UniformTypeIdentifiers

/// Imports a SillyTavern user folder from a zip: characters, chats, lorebooks,
/// personas, backgrounds, presets… Newer files win and API keys never come
/// along (see `SillyTavernImport`). Zips already in the app's folder are offered
/// first, so one copied there from the computer is a single tap away.
struct SillyTavernImportSheet: View {
    let app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var localZips: [URL] = []
    @State private var showsPicker = false
    @State private var sourceName = ""
    @State private var plan: SillyTavernImportPlan?
    @State private var selected: Set<SillyTavernImportCategory> = []
    @State private var isWorking = false
    @State private var summary: SillyTavernImportSummary?
    @State private var embeddedBooks = 0
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if let summary {
                    resultSection(summary)
                } else if let plan {
                    planSection(plan)
                } else {
                    sourceSections
                }
            }
            .obsidianFormStyle()
            .navigationTitle("SillyTavern")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
            .overlay {
                if isWorking { ProgressView() }
            }
            .disabled(isWorking)
            .interactiveDismissDisabled(isWorking)
            .fileImporter(isPresented: $showsPicker, allowedContentTypes: [.zip], allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first { readPlan(from: url, securityScoped: true) }
                case .failure(let error):
                    if (error as NSError).code != NSUserCancelledError {
                        errorMessage = error.localizedDescription
                    }
                }
            }
            .task { await loadLocalZips() }
            .alert("Error", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    // MARK: Sections

    @ViewBuilder private var sourceSections: some View {
        if !localZips.isEmpty {
            Section {
                ForEach(localZips, id: \.self) { url in
                    Button {
                        readPlan(from: url, securityScoped: false)
                    } label: {
                        Label(url.lastPathComponent, systemImage: "doc.zipper")
                    }
                }
            } header: {
                HelpLabel("En la app", help: .sillyTavernImport)
            }
        }
        Section {
            Button {
                showsPicker = true
            } label: {
                Label("Elegir .zip", systemImage: "folder")
            }
        } header: {
            if localZips.isEmpty {
                HelpLabel("Archivo", help: .sillyTavernImport)
            }
        }
    }

    private func planSection(_ plan: SillyTavernImportPlan) -> some View {
        Section {
            ForEach(plan.categories) { category in
                Toggle(isOn: Binding(
                    get: { selected.contains(category) },
                    set: { isOn in
                        if isOn { selected.insert(category) } else { selected.remove(category) }
                    }
                )) {
                    LabeledContent {
                        Text(verbatim: "\(plan.count(category))")
                            .monospacedDigit()
                    } label: {
                        Label(category.title, systemImage: category.symbol)
                    }
                }
            }
        } header: {
            Text(verbatim: sourceName)
        }
    }

    private func resultSection(_ summary: SillyTavernImportSummary) -> some View {
        Section {
            resultRow("Añadidos", symbol: "plus.circle", value: summary.added)
            resultRow("Actualizados", symbol: "arrow.triangle.2.circlepath", value: summary.updated)
            resultRow("Ya estaban", symbol: "equal.circle", value: summary.unchanged)
            if embeddedBooks > 0 {
                resultRow("Lorebooks incrustados", symbol: "book.closed", value: embeddedBooks)
            }
        } header: {
            Text(verbatim: sourceName)
        }
    }

    private func resultRow(_ title: String, symbol: String, value: Int) -> some View {
        LabeledContent {
            Text(verbatim: "\(value)")
                .monospacedDigit()
        } label: {
            Label(title, systemImage: symbol)
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if summary == nil {
            ToolbarItem(placement: .cancellationAction) {
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .accessibilityLabel(Text("Cancelar"))
            }
        }
        ToolbarItem(placement: .confirmationAction) {
            if summary != nil {
                Button { dismiss() } label: { Image(systemName: "checkmark") }
                    .accessibilityLabel(Text("Listo"))
            } else if let plan {
                Button { runImport() } label: { Image(systemName: "square.and.arrow.down") }
                    .accessibilityLabel(Text("Importar"))
                    .disabled(selected.isDisjoint(with: plan.categories))
            }
        }
    }

    // MARK: Work

    /// Zips the user copied into the app's folder (Archivos or the computer).
    private func loadLocalZips() async {
        guard let root = app.store?.directories.root else { return }
        localZips = await Task.detached(priority: .utility) { () -> [URL] in
            let urls = (try? FileManager.default.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )) ?? []
            return urls
                .filter { $0.pathExtension.lowercased() == "zip" }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        }.value
    }

    private func readPlan(from url: URL, securityScoped: Bool) {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                let loaded = try await Task.detached(priority: .userInitiated) { () -> SillyTavernImportPlan in
                    let access = securityScoped && url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let data = try Data(contentsOf: url, options: .mappedIfSafe)
                    return try SillyTavernImport.plan(zip: data)
                }.value
                guard !loaded.isEmpty else {
                    errorMessage = "Este zip no contiene datos de SillyTavern."
                    return
                }
                sourceName = url.lastPathComponent
                selected = Set(loaded.categories)
                plan = loaded
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func runImport() {
        guard let pending = plan, let store = app.store else { return }
        let categories = selected
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                // Pending settings go to disk first, so the merge sees them
                // and a late save cannot overwrite the imported file.
                await app.flushSettings()
                let result = try await Task.detached(priority: .userInitiated) {
                    try store.importSillyTavern(pending, categories: categories)
                }.value
                await app.load()
                await reapplyActivePreset(after: result, store: store)
                embeddedBooks = await importEmbeddedLorebooks(for: result.characterAvatars, store: store)
                summary = result
                plan = nil
            } catch {
                if case .some(.rollbackFailed) = error as? ZipError {
                    await app.load()
                }
                errorMessage = error.localizedDescription
            }
        }
    }

    /// When the import replaced the active preset's file, its prompts and
    /// sampling replace the settings' old copy (`presetToReapply`).
    private func reapplyActivePreset(after result: SillyTavernImportSummary, store: DataStore) async {
        guard let name = result.presetToReapply(activePresetName: app.activePresetName) else { return }
        do {
            let preset = try await Task.detached(priority: .userInitiated) {
                try PresetLibrary.loadPreset(named: name, from: store)
            }.value
            app.updateChatCompletion { PresetLibrary.apply(preset: preset, name: name, to: &$0) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// SillyTavern offers to import a card's embedded lorebook; here it happens
    /// for each imported card whose linked lorebook is missing.
    private func importEmbeddedLorebooks(for avatars: [String], store: DataStore) async -> Int {
        var worldNames = await Task.detached(priority: .utility) { store.worldNames() }.value
        var imported = 0
        for avatar in avatars {
            guard let character = app.characters.first(where: { $0.avatar == avatar }),
                  let embedded = character.characterBook else { continue }
            let linked = character.world ?? ""
            if !linked.isEmpty, worldNames.contains(linked) { continue }
            let base = linked.isEmpty ? (embedded["name"]?.stringValue ?? "\(character.name) Lorebook") : linked
            let sanitized = STFormat.sanitizeFileName(base)
            let name = linked.isEmpty
                ? WorldInfoBook.freeWorldName(basedOn: sanitized.isEmpty ? "Lorebook" : sanitized, existing: worldNames)
                : sanitized
            let serialized = WorldInfoBook.fromCharacterBook(embedded).serialized()
            do {
                try await Task.detached(priority: .userInitiated) {
                    try store.saveWorld(serialized, named: name)
                }.value
                worldNames.append(name)
                if name != linked {
                    var draft = CharacterEditorDraft(character: character)
                    draft.form["world"] = .string(name)
                    _ = try await app.saveCharacter(character, form: draft.form, image: nil)
                }
                imported += 1
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        return imported
    }
}

extension SillyTavernImportCategory {
    var title: String {
        switch self {
        case .characters: "Personajes"
        case .chats: "Chats"
        case .groups: "Grupos"
        case .worlds: "Lorebooks"
        case .personas: "Personas"
        case .backgrounds: "Fondos"
        case .presets: "Presets"
        case .quickReplies: "Respuestas rápidas"
        case .themes: "Temas"
        case .files: "Archivos y adjuntos"
        case .settings: "Ajustes"
        }
    }

    var symbol: String {
        switch self {
        case .characters: "person.crop.rectangle"
        case .chats: "bubble.left.and.bubble.right"
        case .groups: "person.3"
        case .worlds: "book.closed"
        case .personas: "person.crop.circle"
        case .backgrounds: "photo"
        case .presets: "slider.horizontal.3"
        case .quickReplies: "bolt"
        case .themes: "paintpalette"
        case .files: "paperclip"
        case .settings: "gearshape"
        }
    }
}
