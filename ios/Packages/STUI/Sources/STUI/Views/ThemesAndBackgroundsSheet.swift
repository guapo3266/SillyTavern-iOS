import ImageIO
import PhotosUI
import STCore
import STPlatform
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Theme presets, text/quote/narration colors, typography/blur sliders, and chat backgrounds.
public struct ThemesAndBackgroundsSheet: View {
    @Bindable var app: AppModel
    var chat: ChatModel?

    @State private var themeNames: [String] = []
    @State private var backgrounds: [String] = []
    @State private var bgRevisions: [String: Int] = [:]

    @State private var showsSaveThemeAs = false
    @State private var newThemeName = ""
    @State private var themeToDelete: String?
    @State private var backgroundToDelete: String?

    @State private var importMode: ImportMode = .theme
    @State private var showsImporter = false
    @State private var exportDocument: JSONDataDocument?
    @State private var exportFileName = "theme.json"
    @State private var showsExporter = false
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var isImportingPhoto = false
    @State private var errorMessage: String?
    @State private var liveFontScale: Double?
    @State private var liveBlur: Double?

    private enum ImportMode {
        case theme
        case background
    }

    public init(app: AppModel, chat: ChatModel? = nil) {
        self.app = app
        self.chat = chat
    }

    private var themeSettings: ThemeSettings {
        ThemeSettings(settings: app.settings)
    }

    private var backgroundSettings: BackgroundSettings {
        BackgroundSettings(settings: app.settings)
    }

    private var activeThemeName: String {
        themeSettings.themeName
    }

    private var themeChoices: [String] {
        var set = Set(themeNames)
        if !activeThemeName.isEmpty {
            set.insert(activeThemeName)
        }
        return set.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var globalBackground: String? {
        backgroundSettings.globalBackground
    }

    private var lockedChatBackground: String? {
        guard let chat else { return nil }
        return BackgroundSettings.chatBackground(in: chat.chatMetadata)
    }

    private var effectiveBackground: String? {
        backgroundSettings.effectiveBackground(chatMetadata: chat?.chatMetadata)
    }

    public var body: some View {
        Form {
            appAppearanceSection
            themeSection
            sampleSection
            colorsSection
            slidersAndLayoutSection
            backgroundsSection
            shadeSection
        }
        .obsidianFormStyle()
        .navigationTitle("Apariencia")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                themeMenu
            }
        }
        .task {
            await reloadFiles()
        }
        .onChange(of: selectedPhoto) { _, item in
            guard let item else { return }
            importBackgroundPhoto(item)
        }
        .fileImporter(
            isPresented: $showsImporter,
            allowedContentTypes: importMode == .theme ? [.json] : [.image],
            allowsMultipleSelection: importMode == .background
        ) { result in
            switch result {
            case .success(let urls):
                handleImportedFiles(urls, mode: importMode)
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
        .alert("Guardar tema", isPresented: $showsSaveThemeAs) {
            TextField("Nombre", text: $newThemeName)
            Button("Guardar") {
                saveTheme(named: newThemeName)
            }
            Button("Cancelar", role: .cancel) {}
        }
        .confirmationDialog(
            "¿Borrar «\(themeToDelete ?? "")»?",
            isPresented: Binding(get: { themeToDelete != nil }, set: { if !$0 { themeToDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Borrar", role: .destructive) {
                if let name = themeToDelete {
                    themeToDelete = nil
                    deleteTheme(named: name)
                }
            }
            Button("Cancelar", role: .cancel) { themeToDelete = nil }
        }
        .confirmationDialog(
            "¿Borrar «\(backgroundToDelete ?? "")»?",
            isPresented: Binding(get: { backgroundToDelete != nil }, set: { if !$0 { backgroundToDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Borrar", role: .destructive) {
                if let name = backgroundToDelete {
                    backgroundToDelete = nil
                    deleteBackground(named: name)
                }
            }
            Button("Cancelar", role: .cancel) { backgroundToDelete = nil }
        }
        .alert("Error", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var themeMenu: some View {
        Menu {
            Button("Guardar tema", systemImage: "square.and.arrow.down") {
                if activeThemeName.isEmpty {
                    newThemeName = ""
                    showsSaveThemeAs = true
                } else {
                    saveTheme(named: activeThemeName)
                }
            }
            Button("Guardar como…", systemImage: "doc.badge.plus") {
                newThemeName = activeThemeName
                showsSaveThemeAs = true
            }
            Divider()
            Button("Importar tema", systemImage: "square.and.arrow.down.on.square") {
                importMode = .theme
                showsImporter = true
            }
            Button("Exportar tema", systemImage: "square.and.arrow.up") {
                let name = activeThemeName.isEmpty ? "Theme" : activeThemeName
                let json = themeSettings.extractTheme(named: name)
                exportDocument = JSONDataDocument(data: JSON.stringifyData(.object(json), indent: 4))
                exportFileName = "\(STFormat.sanitizeFileName(name)).json"
                showsExporter = true
            }
            if !activeThemeName.isEmpty, themeNames.contains(activeThemeName) {
                Divider()
                Button("Borrar tema", systemImage: "trash", role: .destructive) {
                    themeToDelete = activeThemeName
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel(Text("Opciones de tema"))
    }

    /// The shade over the chat background (or portrait mode), so text stays readable.
    @ViewBuilder private var shadeSection: some View {
        if effectiveBackground != nil || themeSettings.waifuMode {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label("Oscurecer", systemImage: "circle.lefthalf.filled")
                        Spacer()
                        Text(verbatim: "\((app.backgroundDim * 100).rounded().clampedInt ?? 0)%")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    // The chat behind the sheet follows the thumb; settings.json
                    // is written once, on release.
                    DeferredSlider(
                        value: Binding(get: { app.backgroundDim }, set: { app.setBackgroundDim($0) }),
                        range: 0...0.9,
                        step: 0.05
                    ) { app.previewBackgroundDim = $0 }
                }
            }
            .listRowBackground(ObsidianTheme.surface)
        }
    }

    // MARK: Sections

    private var appAppearanceSection: some View {
        Section {
            Picker(selection: Binding(
                get: { app.appColorScheme },
                set: { app.setAppColorScheme($0) }
            )) {
                ForEach(AppColorScheme.allCases) { scheme in
                    Text(scheme.title).tag(scheme)
                }
            } label: {
                Label("Aspecto", systemImage: "moon.stars")
            }

            Picker(selection: Binding(
                get: { app.appFontFamily },
                set: { app.setAppFontFamily($0) }
            )) {
                ForEach(AppFontFamily.allCases) { family in
                    Text(family.title).tag(family)
                }
            } label: {
                Label("Fuente", systemImage: "textformat.alt")
            }
        }
        .listRowBackground(ObsidianTheme.surface)
    }

    private var themeSection: some View {
        Section {
            Picker(selection: Binding(
                get: { activeThemeName },
                set: { selectTheme(named: $0) }
            )) {
                if activeThemeName.isEmpty {
                    Text("—").tag("")
                }
                ForEach(themeChoices, id: \.self) { name in
                    Text(name).tag(name)
                }
            } label: {
                HelpLabel("Tema", systemImage: "paintpalette", help: .theme)
            }
        }
        .listRowBackground(ObsidianTheme.surface)
    }

    /// The theme with the size being dragged.
    private var sampleTheme: ThemeSettings {
        var theme = themeSettings
        if let liveFontScale { theme.fontScale = liveFontScale }
        return theme
    }

    /// What the colors, the font and the size below look like in a message.
    private var sampleSection: some View {
        Section {
            RichMessageView(
                "*Se asoma a la ventana y sonríe.*\n\"¿Vienes conmigo?\"\nTe espera en la puerta.",
                theme: sampleTheme,
                fontDesign: app.appFontFamily.fontDesign
            )
            .padding(.vertical, 6)
        }
        .listRowBackground(ObsidianTheme.surface)
    }

    private var colorsSection: some View {
        Section {
            ColorPicker(
                selection: colorBinding(key: "quote_text_color", fallback: ThemeSettings.defaultQuoteTextColor),
                supportsOpacity: true
            ) {
                Label("Diálogo", systemImage: "text.quote")
            }
            ColorPicker(
                selection: colorBinding(key: "italics_text_color", fallback: ThemeSettings.defaultItalicsTextColor),
                supportsOpacity: true
            ) {
                Label("Narración", systemImage: "italic")
            }
            ColorPicker(
                selection: colorBinding(key: "main_text_color", fallback: ThemeSettings.defaultMainTextColor),
                supportsOpacity: true
            ) {
                Label("Texto", systemImage: "textformat")
            }
        }
        .listRowBackground(ObsidianTheme.surface)
    }

    private var slidersAndLayoutSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Tamaño", systemImage: "textformat.size")
                    Spacer()
                    Text(verbatim: "\(((liveFontScale ?? themeSettings.fontScale) * 100).rounded().clampedInt ?? 100)%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                DeferredSlider(
                    value: Binding(
                        get: { themeSettings.fontScale },
                        set: { value in app.updatePowerUser { $0["font_scale"] = .number(value) } }
                    ),
                    range: 0.7...1.6,
                    step: 0.05
                ) { liveFontScale = $0 }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Desenfoque", systemImage: "aqi.medium")
                    Spacer()
                    Text(verbatim: "\((liveBlur ?? themeSettings.blurStrength).rounded().clampedInt ?? 0)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                DeferredSlider(
                    value: Binding(
                        get: { themeSettings.blurStrength },
                        set: { value in app.updatePowerUser { $0["blur_strength"] = .number(value) } }
                    ),
                    range: 0...30,
                    step: 1
                ) { liveBlur = $0 }
            }

            Picker(selection: Binding(
                get: { themeSettings.chatDisplay },
                set: { value in app.updatePowerUser { $0["chat_display"] = .number(Double(value)) } }
            )) {
                Text("Burbujas").tag(0)
                Text("Con foto").tag(1)
                Text("Documento").tag(2)
            } label: {
                Label("Mensajes", systemImage: "bubble.left.and.bubble.right")
            }

            Picker(selection: Binding(
                get: { backgroundSettings.fitting },
                set: { fitting in
                    app.updateSettings { settings in
                        var bg = BackgroundSettings(settings: settings)
                        bg.fitting = fitting
                        settings = bg.settings
                    }
                }
            )) {
                Text("Clásico").tag(BackgroundFitting.classic)
                Text("Cubrir").tag(BackgroundFitting.cover)
                Text("Contener").tag(BackgroundFitting.contain)
                Text("Estirar").tag(BackgroundFitting.stretch)
                Text("Centrar").tag(BackgroundFitting.center)
            } label: {
                Label("Ajuste", systemImage: "rectangle.arrowtriangle.2.outward")
            }

            Toggle(isOn: Binding(
                get: { themeSettings.waifuMode },
                set: { value in app.updatePowerUser { $0["waifuMode"] = .bool(value) } }
            )) {
                HelpLabel("Modo retrato", systemImage: "person.crop.rectangle", help: .portraitMode)
            }
        }
        .listRowBackground(ObsidianTheme.surface)
    }

    private var backgroundsSection: some View {
        // PhotosPicker's label closure is Sendable: give it a plain value, not @State.
        let importing = isImportingPhoto
        return Section {
            HStack(spacing: 12) {
                PhotosPicker(selection: $selectedPhoto, matching: .images) {
                    if importing {
                        ProgressView()
                    } else {
                        Label("Fotos", systemImage: "photo.badge.plus")
                    }
                }
                .buttonStyle(.borderless)
                .disabled(isImportingPhoto)

                Spacer()

                Button {
                    importMode = .background
                    showsImporter = true
                } label: {
                    Label("Archivos", systemImage: "folder")
                }
                .buttonStyle(.borderless)

                if effectiveBackground != nil {
                    Spacer()
                    Button(role: .destructive) {
                        clearActiveBackground()
                    } label: {
                        Image(systemName: "nosign")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text("Quitar fondo"))
                }
            }

            if let chat {
                Toggle(isOn: Binding(
                    get: { lockedChatBackground != nil },
                    set: { lock in
                        if lock {
                            let target = lockedChatBackground ?? globalBackground ?? backgrounds.first
                            if let target {
                                setChatBackground(target, on: chat)
                            }
                        } else {
                            setChatBackground(nil, on: chat)
                        }
                    }
                )) {
                    HelpLabel("Fijar al chat", systemImage: "pin", help: .backgroundPin)
                }
                .disabled(lockedChatBackground == nil && globalBackground == nil && backgrounds.isEmpty)
            }

            if !backgrounds.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 10)], spacing: 10) {
                    ForEach(backgrounds, id: \.self) { bg in
                        backgroundTile(bg)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .listRowBackground(ObsidianTheme.surface)
    }

    private func backgroundTile(_ bg: String) -> some View {
        let isGlobal = globalBackground == bg
        let isLocked = lockedChatBackground == bg
        let isActive = effectiveBackground == bg

        return Button {
            selectBackground(bg)
        } label: {
            ZStack(alignment: .topTrailing) {
                BackgroundThumbnail(
                    url: app.store?.backgroundURL(named: bg),
                    revision: bgRevisions[bg, default: 0]
                )
                .frame(height: 108)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    if isActive {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.white, lineWidth: 2.5)
                            .shadow(color: .black.opacity(0.65), radius: 2)
                    } else {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(ObsidianTheme.hairlineStrong, lineWidth: 1)
                    }
                }

                if isLocked || isGlobal {
                    Image(systemName: isLocked ? "pin.fill" : "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(isLocked ? Color.orange : Color.white)
                        .padding(5)
                        .background(.black.opacity(0.5), in: Circle())
                        .padding(5)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(bg))
        .contextMenu {
            Button("Usar global", systemImage: "globe") {
                setGlobalBackground(bg)
            }
            if let chat {
                if isLocked {
                    Button("Desfijar del chat", systemImage: "pin.slash") {
                        setChatBackground(nil, on: chat)
                    }
                } else {
                    Button("Fijar al chat", systemImage: "pin") {
                        setChatBackground(bg, on: chat)
                    }
                }
            }
            Button("Borrar", systemImage: "trash", role: .destructive) {
                backgroundToDelete = bg
            }
        }
    }

    // MARK: Actions

    private func colorBinding(key: String, fallback: ThemeColor) -> Binding<Color> {
        Binding(
            get: {
                let raw = app.settings["power_user"]?[key]?.stringValue
                let parsed = raw.flatMap(ThemeColor.init(cssString:)) ?? fallback
                return Color(parsed)
            },
            set: { newColor in
                let rgba = ThemeColor(newColor).cssRGBA
                app.updatePowerUser { $0[key] = .string(rgba) }
            }
        )
    }

    private func reloadFiles() async {
        let store = app.store
        let loaded = await Task.detached(priority: .utility) { () -> ([String], [String]) in
            guard let store else { return ([], []) }
            return (store.names(in: .themes), store.backgroundNames())
        }.value
        themeNames = loaded.0
        backgrounds = BackgroundOrder.sorted(loaded.1)
    }

    private func selectTheme(named name: String) {
        guard !name.isEmpty, let store = app.store else { return }
        Task {
            do {
                let theme = try await Task.detached(priority: .userInitiated) {
                    try store.load(name, from: .themes)
                }.value
                app.updatePowerUser { power in
                    ThemeSettings.apply(theme: theme, named: name, to: &power)
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func saveTheme(named name: String) {
        let trimmed = STFormat.sanitizeFileName(name.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !trimmed.isEmpty, let store = app.store else { return }
        let themeJSON = themeSettings.extractTheme(named: trimmed)
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try store.save(themeJSON, named: trimmed, in: .themes)
                }.value
                app.updatePowerUser { $0["theme"] = .string(trimmed) }
                await reloadFiles()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func deleteTheme(named name: String) {
        guard let store = app.store else { return }
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try store.delete(name, from: .themes)
                }.value
                await reloadFiles()
                if activeThemeName == name {
                    if let next = themeNames.first {
                        selectTheme(named: next)
                    } else {
                        app.updatePowerUser { $0["theme"] = .string("") }
                    }
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func selectBackground(_ bg: String) {
        if let chat, lockedChatBackground != nil {
            setChatBackground(bg, on: chat)
        } else {
            setGlobalBackground(bg)
        }
    }

    private func setGlobalBackground(_ bg: String?) {
        app.updateSettings { settings in
            var copy = BackgroundSettings(settings: settings)
            copy.globalBackground = bg
            settings = copy.settings
        }
    }

    private func setChatBackground(_ bg: String?, on chat: ChatModel) {
        if let bg, !bg.isEmpty {
            chat.setMetadata("custom_background", .string(BackgroundSettings.cssURL(for: bg)))
        } else {
            chat.setMetadata("custom_background", .null)
        }
    }

    private func clearActiveBackground() {
        if let chat, lockedChatBackground != nil {
            setChatBackground(nil, on: chat)
        } else {
            setGlobalBackground(nil)
        }
    }

    private func deleteBackground(named name: String) {
        guard let store = app.store else { return }
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try store.deleteBackground(named: name)
                }.value
                if globalBackground == name {
                    setGlobalBackground(nil)
                }
                if let chat, lockedChatBackground == name {
                    setChatBackground(nil, on: chat)
                }
                await reloadFiles()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func importBackgroundPhoto(_ item: PhotosPickerItem) {
        guard let store = app.store else { return }
        isImportingPhoto = true
        Task {
            defer {
                isImportingPhoto = false
                selectedPhoto = nil
            }
            do {
                guard let raw = try await item.loadTransferable(type: Data.self) else {
                    throw DataStoreError.invalidFile("imagen")
                }
                let savedName = try await Task.detached(priority: .userInitiated) { () -> String in
                    let png = try AvatarImage.png(from: raw)
                    let name = "bg_\(Int(Date().timeIntervalSince1970))_\(UUID().uuidString.prefix(4)).png"
                    return try store.saveBackground(png, named: name)
                }.value
                bgRevisions[savedName, default: 0] += 1
                await reloadFiles()
                selectBackground(savedName)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func handleImportedFiles(_ urls: [URL], mode: ImportMode) {
        guard let store = app.store else { return }
        Task {
            switch mode {
            case .theme:
                guard let url = urls.first else { return }
                do {
                    let loaded = try await Task.detached(priority: .userInitiated) { () -> (String, JSONObject) in
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        let data = try Data(contentsOf: url)
                        guard case .object(let json) = try JSON.parse(data) else {
                            throw DataStoreError.invalidFile(url.lastPathComponent)
                        }
                        let rawName = json["name"]?.stringValue ?? url.deletingPathExtension().lastPathComponent
                        let name = STFormat.sanitizeFileName(rawName)
                        guard !name.isEmpty else { throw DataStoreError.invalidName(rawName) }
                        try store.save(json, named: name, in: .themes)
                        return (name, json)
                    }.value
                    app.updatePowerUser { power in
                        ThemeSettings.apply(theme: loaded.1, named: loaded.0, to: &power)
                    }
                    await reloadFiles()
                } catch {
                    errorMessage = error.localizedDescription
                }

            case .background:
                let imported = await Task.detached(priority: .userInitiated) { () -> ([String], [String]) in
                    var saved: [String] = []
                    var failures: [String] = []
                    for url in urls {
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        do {
                            let data = try Data(contentsOf: url)
                            let name = try store.saveBackground(data, named: url.lastPathComponent)
                            saved.append(name)
                        } catch {
                            failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
                        }
                    }
                    return (saved, failures)
                }.value
                for name in imported.0 {
                    bgRevisions[name, default: 0] += 1
                }
                await reloadFiles()
                if let last = imported.0.last {
                    selectBackground(last)
                }
                if !imported.1.isEmpty {
                    errorMessage = imported.1.joined(separator: "\n")
                }
            }
        }
    }
}

// MARK: - TagManagerSheet

/// Create, rename, color, delete, and assign character tags (`settings["tags"]` + `settings["tag_map"]`).
public struct TagManagerSheet: View {
    @Bindable var app: AppModel
    var character: TavernCharacter?

    @Environment(\.dismiss) private var dismiss
    @State private var newTagName = ""
    @State private var renamingTag: TavernTag?
    @State private var renameText = ""
    @State private var deletingTag: TavernTag?

    public init(app: AppModel, character: TavernCharacter? = nil) {
        self.app = app
        self.character = character
    }

    private var library: TagLibrary {
        TagLibrary(settings: app.settings)
    }

    private var tags: [TavernTag] {
        library.allTagsSorted()
    }

    public var body: some View {
        List {
            Section {
                HStack(spacing: 10) {
                    TextField("Nueva etiqueta", text: $newTagName)
                        .submitLabel(.done)
                        .onSubmit(createTag)
                    Button(action: createTag) {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                    }
                    .buttonStyle(.borderless)
                    .disabled(newTagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel(Text("Añadir etiqueta"))
                }
            }

            Section {
                ForEach(tags) { tag in
                    tagRow(tag)
                }
            }
        }
        .navigationTitle(character?.name ?? "Etiquetas")
        .navigationBarTitleDisplayMode(.inline)
        .obsidianFormStyle()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Sincronizar tarjetas", systemImage: "arrow.triangle.2.circlepath") {
                        app.updateSettings { settings in
                            var lib = TagLibrary(settings: settings)
                            lib.syncAllCharacters(app.characters)
                            settings = lib.settings
                        }
                    }
                    Button("Limpiar sin usar", systemImage: "trash.slash", role: .destructive) {
                        let avatars = Set(app.characters.map(\.avatar))
                        app.updateSettings { settings in
                            var lib = TagLibrary(settings: settings)
                            lib.pruneUnused(validAvatars: avatars)
                            settings = lib.settings
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel(Text("Opciones de etiquetas"))
            }
            ToolbarItem(placement: .confirmationAction) {
                Button { dismiss() } label: {
                    Image(systemName: "checkmark")
                }
                .accessibilityLabel(Text("Listo"))
            }
        }
        .overlay {
            if tags.isEmpty {
                ContentUnavailableView("Etiquetas", systemImage: "tag")
            }
        }
        .alert("Renombrar", isPresented: Binding(get: { renamingTag != nil }, set: { if !$0 { renamingTag = nil } })) {
            TextField("Nombre", text: $renameText)
            Button("Guardar") {
                if let tag = renamingTag {
                    app.updateSettings { settings in
                        var lib = TagLibrary(settings: settings)
                        _ = lib.renameTag(id: tag.id, to: renameText)
                        settings = lib.settings
                    }
                }
                renamingTag = nil
            }
            Button("Cancelar", role: .cancel) { renamingTag = nil }
        }
        .confirmationDialog(
            "¿Borrar «\(deletingTag?.name ?? "")»?",
            isPresented: Binding(get: { deletingTag != nil }, set: { if !$0 { deletingTag = nil } }),
            titleVisibility: .visible
        ) {
            Button("Borrar", role: .destructive) {
                if let tag = deletingTag {
                    app.updateSettings { settings in
                        var lib = TagLibrary(settings: settings)
                        lib.deleteTag(id: tag.id)
                        settings = lib.settings
                    }
                }
                deletingTag = nil
            }
            Button("Cancelar", role: .cancel) { deletingTag = nil }
        }
    }

    @ViewBuilder
    private func tagRow(_ tag: TavernTag) -> some View {
        let count = library.characterCount(for: tag.id, characters: app.characters)
        let isAssigned = character.map { library.hasTag(tag.id, on: $0.avatar) } ?? false

        HStack(spacing: 10) {
            ColorPicker(
                "",
                selection: Binding(
                    get: {
                        tag.color.flatMap(ThemeColor.init(cssString:)).map(Color.init) ?? ObsidianTheme.mutedText
                    },
                    set: { newColor in
                        let css = ThemeColor(newColor).cssRGBA
                        app.updateSettings { settings in
                            var lib = TagLibrary(settings: settings)
                            lib.setTagColor(id: tag.id, color: css)
                            settings = lib.settings
                        }
                    }
                ),
                supportsOpacity: true
            )
            .labelsHidden()
            .frame(width: 28)

            if let character {
                Button {
                    app.updateSettings { settings in
                        var lib = TagLibrary(settings: settings)
                        lib.toggleTag(tag.id, for: character.avatar)
                        settings = lib.settings
                    }
                } label: {
                    HStack {
                        Text(tag.name)
                            .foregroundStyle(.primary)
                        Spacer()
                        Text("\(count)")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Image(systemName: isAssigned ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(isAssigned ? Color.accentColor : Color.secondary)
                    }
                }
                .buttonStyle(.plain)
            } else {
                Text(tag.name)
                Spacer()
                Text("\(count)")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .swipeActions(edge: .leading) {
            Button("Renombrar", systemImage: "pencil") {
                renameText = tag.name
                renamingTag = tag
            }
            .tint(.blue)
        }
        .swipeActions {
            Button("Borrar", systemImage: "trash", role: .destructive) {
                deletingTag = tag
            }
        }
        .contextMenu {
            Button("Renombrar", systemImage: "pencil") {
                renameText = tag.name
                renamingTag = tag
            }
            if tag.color != nil {
                Button("Quitar color", systemImage: "eraser") {
                    app.updateSettings { settings in
                        var lib = TagLibrary(settings: settings)
                        lib.setTagColor(id: tag.id, color: nil)
                        settings = lib.settings
                    }
                }
            }
            Button("Borrar", systemImage: "trash", role: .destructive) {
                deletingTag = tag
            }
        }
    }

    private func createTag() {
        let trimmed = newTagName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let avatar = character?.avatar
        app.updateSettings { settings in
            var lib = TagLibrary(settings: settings)
            if let created = lib.createTag(named: trimmed), let avatar {
                lib.setTag(created.id, assigned: true, for: avatar)
            }
            settings = lib.settings
        }
        newTagName = ""
    }
}

// MARK: - Helpers

private struct JSONDataDocument: FileDocument {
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

private final class BackgroundThumbnailCache: @unchecked Sendable {
    static let shared = BackgroundThumbnailCache()
    /// Weighed by decoded bytes: without a limit, scrolling hundreds of
    /// background thumbnails keeps them all in memory until iOS stops the app.
    private let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    func cached(_ url: URL, pixels: Int, revision: Int) -> UIImage? {
        cache.object(forKey: key(url, pixels, revision))
    }

    func load(_ url: URL, pixels: Int, revision: Int) async -> UIImage? {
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

private struct BackgroundThumbnail: View {
    let url: URL?
    let revision: Int

    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle().fill(.quaternary)
            }
        }
        .task(id: "\(url?.path ?? "")#\(scale)#\(revision)") {
            image = nil
            guard let url else { return }
            let pixels = Int(160 * scale)
            image = BackgroundThumbnailCache.shared.cached(url, pixels: pixels, revision: revision)
            if image == nil {
                let loaded = await BackgroundThumbnailCache.shared.load(url, pixels: pixels, revision: revision)
                guard !Task.isCancelled else { return }
                image = loaded
            }
        }
    }
}
