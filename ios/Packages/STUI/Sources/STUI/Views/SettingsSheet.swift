import STCore
import SwiftUI
import UIKit

/// The Profile tab: the active persona's cover, what answers and how, and the
/// way into SillyTavern's tools.
struct ProfileScreen: View {
    @Bindable var app: AppModel
    var chat: ChatModel? = nil
    @Environment(\.scenePhase) private var scenePhase
    @State private var key = ""
    @State private var editedKeySlot: String?
    @State private var showsSillyTavernImport = false
    @State private var showsModelPicker = false
    @State private var showsPersonas = false
    @State private var liveTemperature: Double?

    private var settings: ChatCompletionSettings { app.chatSettings }

    var body: some View {
        Form {
            personaSection
            connectionSection
            replySection

            Section {
                NavigationLink {
                    PresetsScreen(app: app).coversTabBar()
                } label: { row("Prompts", "slider.horizontal.3", value: app.activePresetName) }
                NavigationLink {
                    ConnectionProfilesScreen(app: app, chat: chat).coversTabBar()
                } label: { row("Conexiones", "point.3.connected.trianglepath.dotted", value: app.connectionProfileLibrary.selectedProfile?.name) }
                NavigationLink {
                    WorldInfoScreen(app: app, chat: chat).coversTabBar()
                } label: { row("World Info", "book.closed", value: activeWorlds) }
                NavigationLink {
                    SummarizeSheet(app: app, chat: chat).coversTabBar()
                } label: { row("Resumen", "text.quote") }
                NavigationLink {
                    DataBankScreen(app: app, chat: chat).coversTabBar()
                } label: { row("Data Bank", "books.vertical") }
                NavigationLink {
                    RegexScriptsScreen(app: app, chat: chat).coversTabBar()
                } label: { row("Regex", "asterisk") }
                NavigationLink {
                    QuickRepliesScreen(app: app, chat: chat).coversTabBar()
                } label: { row("Respuestas rápidas", "bolt") }
            }
            .listRowBackground(ObsidianTheme.surface)

            Section {
                NavigationLink {
                    ThemesAndBackgroundsSheet(app: app, chat: chat).coversTabBar()
                } label: { row("Apariencia", "paintbrush") }
                NavigationLink {
                    CoverLabScreen(app: app).coversTabBar()
                } label: { row("Probar portada", "person.and.background.dotted") }
                NavigationLink {
                    BackupSheet(app: app, chat: chat).coversTabBar()
                } label: { row("Copias de seguridad", "archivebox") }
                Button {
                    showsSillyTavernImport = true
                } label: { row("Importar de SillyTavern", "square.and.arrow.down") }
                NavigationLink {
                    GlossaryList().coversTabBar()
                } label: { row("Glosario", "character.book.closed") }
            }
            .listRowBackground(ObsidianTheme.surface)
        }
        .listSectionSpacing(14)
        .contentMargins(.top, 8, for: .scrollContent)
        .obsidianFormStyle()
        .navigationDestination(isPresented: $showsPersonas) {
            PersonasScreen(app: app, chat: chat).coversTabBar()
        }
        .topBarCover()
        .navigationTitle("Perfil")
        // Nothing to put in it, and the cover starts higher.
        .toolbar(.hidden, for: .navigationBar)
        .toolbar {
            // The number pad has no return key.
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                } label: {
                    Image(systemName: "keyboard.chevron.compact.down")
                }
                .accessibilityLabel(Text("Ocultar teclado"))
            }
        }
        .sheet(isPresented: $showsSillyTavernImport) {
            SillyTavernImportSheet(app: app)
        }
        .sheet(isPresented: $showsModelPicker) {
            ModelPickerSheet(app: app)
        }
        .onAppear { loadKey(for: app.keySlot) }
        .task(id: "\(app.provider.rawValue)#\(app.connectionCheck == .unknown)") {
            // As the chat does: the dot says something without being asked.
            if app.connectionCheck == .unknown, !app.isLoadingModels {
                await app.loadModels(quiet: true)
            }
        }
        .onChange(of: app.keySlot) { _, newSlot in
            saveKey()
            loadKey(for: newSlot)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { saveKey() }
        }
        .onDisappear { saveKey() }
    }

    private func loadKey(for slot: String?) {
        editedKeySlot = slot
        key = app.apiKey(inSlot: slot)
    }

    private func saveKey() {
        app.setAPIKey(key, inSlot: editedKeySlot)
    }

    // MARK: Sections

    /// A tool, with what it has active at the other end of the row.
    private func row(_ title: String, _ icon: String, value: String? = nil) -> some View {
        LabeledContent {
            if let value, !value.isEmpty {
                Text(verbatim: value).lineLimit(1).truncationMode(.middle)
            }
        } label: {
            Label { Text(title).lineLimit(1) } icon: { RowIcon(icon) }
                .foregroundStyle(.primary)
        }
    }

    private var activeWorlds: String? {
        let names = app.worldInfoSettings.globalSelect
        return names.count > 1 ? "\(names.count)" : names.first
    }

    private var personaSection: some View {
        let avatar = app.currentPersona?.avatar ?? app.personaLibrary.selectedAvatar
        return Section {
            // A button, not a link: no chevron over the drawing.
            Button { showsPersonas = true } label: {
                CoverView(
                    picture: app.personaAvatarURL(avatar),
                    revision: app.personaAvatarRevision(avatar),
                    name: app.currentPersona?.name ?? app.userName,
                    style: .banner
                )
                .frame(height: 172)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets())
        }
        .listRowBackground(ObsidianTheme.surface)
    }

    /// What answers: provider, key, model and its numbers.
    private var connectionSection: some View {
        Section {
            Label {
                HStack {
                    Picker(selection: Binding(get: { app.provider }, set: { app.setProvider($0) })) {
                        ForEach(Provider.allCases) { Text($0.title).tag($0) }
                    } label: {
                        EmptyView()
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(.primary)
                    // The menu pads its text; the row already aligns it.
                    .padding(.leading, -12)
                    .accessibilityLabel(Text("Proveedor"))
                    .accessibilityIdentifier("connection.provider")
                    Spacer(minLength: 0)
                    if app.connectionCheck == .unknown, app.isLoadingModels {
                        ProgressView().controlSize(.mini)
                    } else {
                        ConnectionDot(check: app.connectionCheck)
                    }
                }
            } icon: { RowIcon("network", help: .provider) }

            if app.provider == .custom {
                Label {
                    TextField("https://…/v1", text: oaiText("custom_url"))
                        .accessibilityLabel(Text("URL"))
                        .accessibilityIdentifier("connection.url")
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } icon: { RowIcon("link", help: .customURL) }
            }
            Label {
                HStack {
                    SecureField("API key", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { saveKey() }
                    if !key.isEmpty {
                        Image(systemName: "checkmark")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityLabel(Text("Clave guardada"))
                    }
                }
            } icon: { RowIcon("key", help: .apiKey) }
            Label { modelField } icon: { RowIcon("cpu", help: .model) }
            if app.provider == .nanoGPT, !app.currentModel.isEmpty {
                ModelProviderRow(app: app)
            }
            Label {
                HStack(spacing: 14) {
                    DeferredSlider(value: oaiNumber("temp_openai"), range: 0...2, step: 0.05) { liveTemperature = $0 }
                        .accessibilityLabel(Text("Temperatura"))
                    Text(verbatim: (liveTemperature ?? oaiNumber("temp_openai").wrappedValue).formatted(.number.precision(.fractionLength(0...2))))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 36, alignment: .trailing)
                }
            } icon: { RowIcon("thermometer.medium", help: .temperature) }
            IntegerRow(title: "Contexto", symbol: "text.word.spacing", value: oaiNumber("openai_max_context"), range: 1024...1_000_000, help: .maxContext)
            IntegerRow(title: "Respuesta", symbol: "text.append", value: oaiNumber("openai_max_tokens"), range: 16...65_536, help: .maxTokens)
        }
        .listRowBackground(ObsidianTheme.surface)
    }

    @ViewBuilder
    private var modelField: some View {
        if app.models.isEmpty {
            HStack {
                TextField("model", text: oaiText(app.provider.modelKey))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button {
                    saveKey()
                    Task { await app.loadModels() }
                } label: {
                    if app.isLoadingModels { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("Cargar modelos"))
            }
        } else {
            Button {
                saveKey()
                showsModelPicker = true
            } label: {
                HStack(spacing: 6) {
                    Text(verbatim: app.currentModel.isEmpty ? "Elegir modelo" : app.currentModel)
                        .foregroundStyle(app.currentModel.isEmpty ? .secondary : .primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    /// How the messages go out and come back.
    private var replySection: some View {
        Section {
            Toggle(isOn: oaiFlag("stream_openai")) { toggleLabel("Streaming", "dot.radiowaves.left.and.right") }
            Toggle(isOn: oaiFlag("show_thoughts")) { toggleLabel("Razonamiento", "brain", help: .showThoughts) }
            if app.provider == .deepSeek, settings.showThoughts {
                Picker(selection: oaiText("reasoning_effort")) {
                    ForEach(["auto", "low", "medium", "high", "max"], id: \.self) { Text($0).tag($0) }
                } label: {
                    toggleLabel("Esfuerzo", "gauge.with.dots.needle.67percent", help: .reasoningEffort)
                }
            }
            Toggle(isOn: oaiFlag("examples_as_turns")) { toggleLabel("Ejemplos como turnos", "text.bubble", help: .examplesAsTurns) }
                .accessibilityIdentifier("connection.examplesAsTurns")
            Picker(selection: oaiText("custom_prompt_post_processing")) {
                ForEach(PromptProcessingChoice.values(including: settings.promptPostProcessing), id: \.self) {
                    Text(PromptProcessingChoice.title($0)).tag($0)
                }
            } label: {
                toggleLabel("Post-procesado", "arrow.triangle.merge", help: .promptPostProcessing)
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("connection.postProcessing")
        }
        .listRowBackground(ObsidianTheme.surface)
    }

    @ViewBuilder
    private func toggleLabel(_ title: String, _ icon: String, help: GlossaryKey? = nil) -> some View {
        let label = Label { Text(title) } icon: { RowIcon(icon) }
        if let help { label.explains(help) } else { label }
    }

    // MARK: Bindings into settings.json

    private func oaiText(_ key: String) -> Binding<String> {
        Binding(
            get: {
                let value = app.chatSettings.value(key)
                return value.isNull ? "" : value.jsString
            },
            set: { newValue in
                app.updateChatCompletion { $0[key] = .string(newValue) }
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
}

/// Prompt Post-Processing options as the connection pickers show them. Values
/// are `custom_prompt_post_processing` settings ("" for none).
enum PromptProcessingChoice {
    /// The selectable values, plus the current one when a setting or an import
    /// holds another (a `_tools` variant, say), so the picker never shows blank.
    static func values(including current: String) -> [String] {
        let values = PromptProcessing.selectable.map(\.rawValue)
        return values.contains(current) ? values : values + [current]
    }

    static func title(_ value: String) -> String {
        guard let type = PromptProcessing(rawValue: value) else { return value }
        switch type {
        case .none: return "Ninguno"
        case .merge, .claude: return "Unir roles"
        case .semi: return "Semiestricto"
        case .strict: return "Estricto"
        case .single: return "Un solo mensaje"
        case .mergeTools: return "Unir roles (herramientas)"
        case .semiTools: return "Semiestricto (herramientas)"
        case .strictTools: return "Estricto (herramientas)"
        }
    }
}

/// Searchable picker for providers that return large model catalogs (e.g. NanoGPT).
struct ModelPickerSheet: View {
    let app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredModels: [String] {
        let needle = trimmedQuery
        guard !needle.isEmpty else { return app.modelChoices }
        return app.modelChoices.filter { $0.localizedCaseInsensitiveContains(needle) }
    }

    var body: some View {
        NavigationStack {
            List {
                if !trimmedQuery.isEmpty, !app.modelChoices.contains(trimmedQuery) {
                    Section {
                        Button {
                            app.setModel(trimmedQuery)
                            dismiss()
                        } label: {
                            Label("Usar «\(trimmedQuery)»", systemImage: "plus.circle")
                        }
                    }
                }
                Section {
                    ForEach(filteredModels, id: \.self) { model in
                        Button {
                            app.setModel(model)
                            dismiss()
                        } label: {
                            HStack {
                                Text(verbatim: model)
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                                Spacer(minLength: 8)
                                if model == app.currentModel {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.tint)
                                }
                            }
                        }
                    }
                }
            }
            .obsidianFormStyle()
            .navigationTitle("Modelos")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Buscar modelo")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(Text("Cerrar"))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await app.loadModels() }
                    } label: {
                        if app.isLoadingModels {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .accessibilityLabel(Text("Recargar modelos"))
                }
            }
        }
    }
}

/// Who runs the NanoGPT model, in the connection card.
private struct ModelProviderRow: View {
    let app: AppModel
    @State private var showsPicker = false

    var body: some View {
        Label {
            Button { showsPicker = true } label: {
                HStack(spacing: 6) {
                    Text(verbatim: app.modelProviderName ?? "Automático")
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if app.isModelProviderMissing {
                        ProviderMissingMark()
                    }
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("connection.modelProvider")
        } icon: { RowIcon("server.rack", help: .modelProvider) }
        .task(id: app.currentModel) { await app.loadModelProviders() }
        .sheet(isPresented: $showsPicker) { ModelProviderSheet(app: app) }
    }
}

/// The chosen provider no longer serves the model; NanoGPT uses another.
private struct ProviderMissingMark: View {
    var body: some View {
        Image(systemName: "exclamationmark.triangle.fill")
            .font(.footnote)
            .foregroundStyle(.orange)
            .accessibilityLabel(Text("No disponible"))
    }
}

/// Picks who runs the current NanoGPT model, with how each one is doing.
struct ModelProviderSheet: View {
    let app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var isLoading = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    choice(nil) { Text("Automático") }
                    if app.isModelProviderMissing, let id = app.modelProvider {
                        choice(id) {
                            HStack(spacing: 8) {
                                Text(verbatim: id)
                                ProviderMissingMark()
                            }
                        }
                    }
                    ForEach(app.modelProviders ?? []) { provider in
                        providerRow(provider)
                    }
                }
                .listRowBackground(ObsidianTheme.surface)
                if failed {
                    Section {
                        Label("Sin conexión con NanoGPT", systemImage: "wifi.slash")
                            .foregroundStyle(.secondary)
                    }
                    .listRowBackground(ObsidianTheme.surface)
                }
            }
            .obsidianFormStyle()
            .navigationTitle("Proveedor")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(Text("Cerrar"))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { Task { await load(force: true) } } label: {
                        if isLoading { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                    }
                    .disabled(isLoading)
                    .accessibilityLabel(Text("Actualizar"))
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task { await load(force: false) }
    }

    /// Tap to choose it, swipe or hold to never use it.
    private func providerRow(_ provider: NanoGPTProvider) -> some View {
        let avoided = app.avoidedModelProviders
        let isAvoided = avoided.contains(provider.id)
        // With every provider avoided nobody could answer.
        let isLastAllowed = !isAvoided && (app.modelProviders ?? []).allSatisfy { $0.id == provider.id || avoided.contains($0.id) }
        return choice(provider.id) {
            HStack(spacing: 8) {
                ProviderSummary(provider: provider)
                    .opacity(isAvoided ? 0.45 : 1)
                if isAvoided {
                    Spacer(minLength: 0)
                    Image(systemName: "nosign")
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(Text("Evitado"))
                }
            }
        }
        .swipeActions(edge: .trailing) {
            if !isLastAllowed { avoidButton(provider.id, isAvoided: isAvoided) }
        }
        .contextMenu {
            if !isLastAllowed { avoidButton(provider.id, isAvoided: isAvoided) }
        }
    }

    private func avoidButton(_ id: String, isAvoided: Bool) -> some View {
        Button(isAvoided ? "Permitir" : "Evitar", systemImage: isAvoided ? "checkmark" : "nosign") {
            app.setModelProviderAvoided(!isAvoided, id)
        }
        .tint(isAvoided ? .green : .red)
    }

    private func load(force: Bool) async {
        isLoading = true
        failed = !(await app.loadModelProviders(force: force))
        isLoading = false
    }

    private func choice(_ id: String?, @ViewBuilder label: () -> some View) -> some View {
        let isChosen = app.modelProvider == id
        return Button {
            app.setModelProvider(id)
            dismiss()
        } label: {
            HStack {
                label().foregroundStyle(.primary)
                Spacer(minLength: 8)
                if isChosen {
                    Image(systemName: "checkmark").foregroundStyle(.tint)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// A provider's name over its averages: first word, speed and answered requests.
private struct ProviderSummary: View {
    let provider: NanoGPTProvider

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: provider.name)
            HStack(spacing: 14) {
                if let seconds = provider.firstWordSeconds {
                    let value = seconds.formatted(.number.precision(.fractionLength(1)))
                    figure("timer", "\(value) s", spoken: "Empieza en \(value) segundos")
                }
                if let speed = provider.tokensPerSecond {
                    let value = speed.formatted(.number.precision(.fractionLength(0)))
                    figure("hare", "\(value)/s", spoken: "\(value) tokens por segundo")
                }
                if let uptime = provider.uptimePercent {
                    let value = uptime.formatted(.number.precision(.fractionLength(0)))
                    figure("checkmark.circle", "\(value) %", spoken: "Responde el \(value) por ciento")
                }
            }
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
    }

    private func figure(_ symbol: String, _ text: String, spoken: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
            Text(verbatim: text)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spoken))
    }
}

/// A row's icon: plain, in the text's color, all on one axis.
struct RowIcon: View {
    let name: String
    let help: GlossaryKey?

    init(_ name: String, help: GlossaryKey? = nil) {
        self.name = name
        self.help = help
    }

    var body: some View {
        let image = Image(systemName: name)
            .font(.system(size: 17, weight: .regular))
            .foregroundStyle(Color.primary)
            .frame(width: 28)
        if let help {
            image.accessibilityLabel(Text(verbatim: help.entry.term)).explains(help)
        } else {
            image
        }
    }
}

/// Green when the provider answered, red when it failed, grey before asking.
struct ConnectionDot: View {
    let check: ConnectionCheck

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .accessibilityLabel(Text(label))
    }

    private var color: Color {
        switch check {
        case .ok: .green
        case .failed: .red
        case .unknown: Color.secondary.opacity(0.4)
        }
    }

    private var label: String {
        switch check {
        case .ok: "Conectado"
        case .failed: "Sin conexión"
        case .unknown: "Sin comprobar"
        }
    }
}

/// The label of a numeric row.
private struct RowTitle: View {
    let title: String?
    let symbol: String
    let help: GlossaryKey?

    var body: some View {
        if let help { label.explains(help) } else { label }
    }

    @ViewBuilder
    private var label: some View {
        if let title {
            Label { Text(title) } icon: { RowIcon(symbol) }
        } else {
            Image(systemName: symbol)
        }
    }
}

/// A continuous setting: label, slider, value.
struct SliderRow: View {
    var title: String? = nil
    let symbol: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    var help: GlossaryKey? = nil
    @State private var live: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                RowTitle(title: title, symbol: symbol, help: help)
                Spacer()
                Text(verbatim: String(format: "%.2f", live ?? value))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            DeferredSlider(value: $value, range: range, step: step) { live = $0 }
        }
    }
}

/// A whole-number setting typed in directly (context sizes are too far apart for a stepper).
struct IntegerRow: View {
    var title: String? = nil
    let symbol: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var help: GlossaryKey? = nil

    var body: some View {
        LabeledContent {
            TextField("", value: Binding(
                get: { value.isFinite ? Int(min(max(value, range.lowerBound), range.upperBound)) : Int(range.lowerBound) },
                set: { value = min(max(Double($0), range.lowerBound), range.upperBound) }
            ), format: .number.grouping(.never))
            .keyboardType(.numberPad)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
        } label: {
            RowTitle(title: title, symbol: symbol, help: help)
        }
    }
}

/// A slider that saves when released, not on every step: each write to the
/// settings re-renders every view that reads them, the open chat included.
/// `onDrag` gets the value while it moves (nil on release), for a live label.
struct DeferredSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    var onDrag: ((Double?) -> Void)? = nil

    @State private var draft: Double?
    @State private var isEditing = false

    var body: some View {
        Slider(
            value: Binding(
                get: { draft ?? min(max(value, range.lowerBound), range.upperBound) },
                set: { newValue in
                    if isEditing {
                        draft = newValue
                        onDrag?(newValue)
                    } else {
                        // VoiceOver adjusts without a drag: save at once.
                        value = newValue
                    }
                }
            ),
            in: range,
            step: step,
            onEditingChanged: { editing in
                isEditing = editing
                if !editing, let pending = draft {
                    value = pending
                    draft = nil
                    onDrag?(nil)
                }
            }
        )
    }
}
