import Foundation
import STCore
import SwiftUI
import UniformTypeIdentifiers

/// Full-field editor sheet for a single `WorldInfoEditableEntry`.
public struct WorldInfoEntrySheet: View {
    private static let allTriggers = ["normal", "continue", "impersonate", "swipe", "regenerate", "quiet"]

    let app: AppModel
    let original: WorldInfoEditableEntry
    let onSave: (WorldInfoEditableEntry) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft: WorldInfoEditableEntry
    @State private var primaryKeysText: String
    @State private var secondaryKeysText: String
    @State private var orderText: String
    @State private var groupWeightText: String
    @State private var scanDepthText: String
    @State private var confirmsDiscard = false

    public init(app: AppModel, entry: WorldInfoEditableEntry, onSave: @escaping (WorldInfoEditableEntry) -> Void) {
        self.app = app
        self.original = entry
        self.onSave = onSave
        self._draft = State(initialValue: entry)
        self._primaryKeysText = State(initialValue: entry.key.joined(separator: ", "))
        self._secondaryKeysText = State(initialValue: entry.keysecondary.joined(separator: ", "))
        self._orderText = State(initialValue: String(entry.order))
        self._groupWeightText = State(initialValue: String(entry.groupWeight))
        self._scanDepthText = State(initialValue: entry.scanDepth.map(String.init) ?? "")
    }

    private var currentEntry: WorldInfoEditableEntry {
        var resolved = draft
        resolved.key = WorldInfoBook.splitKeywords(primaryKeysText)
        resolved.keysecondary = WorldInfoBook.splitKeywords(secondaryKeysText)
        if let parsedOrder = Int(orderText.trimmingCharacters(in: .whitespacesAndNewlines)),
           parsedOrder != resolved.order {
            resolved.order = min(max(parsedOrder, 0), 9999)
        }
        if let parsedWeight = Int(groupWeightText.trimmingCharacters(in: .whitespacesAndNewlines)),
           parsedWeight != resolved.groupWeight {
            resolved.groupWeight = min(max(parsedWeight, 1), 10000)
        }
        let trimmedScanDepth = scanDepthText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedScanDepth.isEmpty {
            resolved.scanDepth = nil
        } else if let parsedScanDepth = Int(trimmedScanDepth), parsedScanDepth != resolved.scanDepth {
            resolved.scanDepth = min(max(parsedScanDepth, 0), 1000)
        }
        return resolved
    }

    private var hasChanges: Bool {
        currentEntry != original
    }

    public var body: some View {
        NavigationStack {
            Form {
                headerSection
                keysSection
                contentSection
                positionSection
                recursionSection
                groupSection
                timersSection
                overridesSection
                sourcesSection
                filtersSection
            }
            .obsidianFormStyle()
            .navigationTitle(draft.comment.isEmpty ? "#\(draft.uid)" : draft.comment)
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
                    Button {
                        onSave(currentEntry)
                        dismiss()
                    } label: {
                        Image(systemName: "checkmark")
                    }
                    .accessibilityLabel(Text("Guardar"))
                }
            }
            .onChange(of: draft.position) { _, newPosition in
                if newPosition == WorldInfoPosition.atDepth.rawValue {
                    if draft.role == nil { draft.role = 0 }
                } else {
                    draft.role = nil
                }
            }
        }
        .interactiveDismissDisabled(hasChanges)
        .confirmationDialog("¿Descartar los cambios?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button("Descartar", role: .destructive) { dismiss() }
            Button("Seguir editando", role: .cancel) {}
        }
    }

    private var headerSection: some View {
        Section {
            TextField("Título / Memo", text: $draft.comment)
            Toggle("Activa", isOn: Binding(get: { !draft.disable }, set: { draft.disable = !$0 }))
            Picker(selection: statusBinding) {
                ForEach(WorldEntryStatus.allCases, id: \.self) { option in
                    Label(option.title, systemImage: option.symbol).tag(option)
                }
            } label: { HelpLabel("Estado", help: .wiStatus) }
        }
    }

    private var keysSection: some View {
        Section {
            TextField("Claves principales", text: $primaryKeysText, axis: .vertical)
                .lineLimit(1...5)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Toggle(isOn: $draft.selective) { HelpLabel("Selectiva", help: .wiSelective) }
            if draft.selective {
                Picker("Lógica", selection: $draft.selectiveLogic) {
                    Text("AND ANY").tag(WorldInfoLogic.andAny.rawValue)
                    Text("AND ALL").tag(WorldInfoLogic.andAll.rawValue)
                    Text("NOT ALL").tag(WorldInfoLogic.notAll.rawValue)
                    Text("NOT ANY").tag(WorldInfoLogic.notAny.rawValue)
                }
                TextField("Filtro opcional", text: $secondaryKeysText, axis: .vertical)
                    .lineLimit(1...5)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
        } header: {
            HelpLabel("Claves", help: .wiKeys)
        }
    }

    private var contentSection: some View {
        Section("Contenido") {
            TextField("Vacío", text: $draft.content, axis: .vertical)
                .lineLimit(6...18)
                .accessibilityLabel(Text("Contenido"))
        }
    }

    private var positionSection: some View {
        Section("Posición y orden") {
            Picker(selection: $draft.position) {
                Text("Antes del personaje").tag(WorldInfoPosition.before.rawValue)
                Text("Después del personaje").tag(WorldInfoPosition.after.rawValue)
                Text("Antes de ejemplos").tag(WorldInfoPosition.examplesTop.rawValue)
                Text("Después de ejemplos").tag(WorldInfoPosition.examplesBottom.rawValue)
                Text("Antes de nota del autor").tag(WorldInfoPosition.authorsNoteTop.rawValue)
                Text("Después de nota del autor").tag(WorldInfoPosition.authorsNoteBottom.rawValue)
                Text("A profundidad").tag(WorldInfoPosition.atDepth.rawValue)
                Text("Outlet").tag(WorldInfoPosition.outlet.rawValue)
            } label: { HelpLabel("Posición", help: .wiPosition) }
            if draft.position == WorldInfoPosition.atDepth.rawValue {
                Stepper(value: $draft.depth, in: 0...9999) {
                    LabeledContent("Profundidad", value: "\(draft.depth)")
                }
                Picker("Rol", selection: roleBinding) {
                    Text("Sistema").tag(0)
                    Text("Usuario").tag(1)
                    Text("Asistente").tag(2)
                }
            }
            if draft.position == WorldInfoPosition.outlet.rawValue {
                LabeledContent("Outlet") {
                    TextField("", text: $draft.outletName)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            LabeledContent {
                TextField("100", text: $orderText)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
            } label: { HelpLabel("Orden", help: .wiOrder) }
            Toggle(isOn: $draft.useProbability) { HelpLabel("Probabilidad", help: .wiProbability) }
            if draft.useProbability {
                Stepper(value: $draft.probability, in: 0...100) {
                    LabeledContent("%", value: "\(draft.probability)%")
                }
            }
        }
    }

    private var recursionSection: some View {
        Section {
            Toggle("Excluir de recursión", isOn: $draft.excludeRecursion)
            Toggle("Evitar recursión", isOn: $draft.preventRecursion)
            Toggle("Retrasar hasta recursión", isOn: $draft.delayUntilRecursion)
            if draft.delayUntilRecursion {
                Stepper(value: recursionLevelBinding, in: 1...100) {
                    LabeledContent("Nivel", value: "\(recursionLevelBinding.wrappedValue)")
                }
            }
            Toggle(isOn: $draft.ignoreBudget) { HelpLabel("Ignorar presupuesto", help: .wiIgnoreBudget) }
        } header: {
            HelpLabel("Recursión", help: .wiRecursion)
        }
    }

    private var groupSection: some View {
        Section {
            LabeledContent("Grupo") {
                TextField("", text: $draft.group)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Toggle("Priorizar", isOn: $draft.groupOverride)
            LabeledContent("Peso") {
                TextField("100", text: $groupWeightText)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
            }
        } header: {
            HelpLabel("Grupo de inclusión", help: .wiInclusionGroup)
        }
    }

    private var timersSection: some View {
        Section {
            Stepper(value: $draft.sticky, in: 0...9999) {
                LabeledContent("Sticky", value: "\(draft.sticky)")
            }
            Stepper(value: $draft.cooldown, in: 0...9999) {
                LabeledContent("Cooldown", value: "\(draft.cooldown)")
            }
            Stepper(value: $draft.delay, in: 0...9999) {
                LabeledContent("Retraso", value: "\(draft.delay)")
            }
        } header: {
            HelpLabel("Temporizadores", help: .wiTimers)
        }
    }

    private var overridesSection: some View {
        Section {
            LabeledContent("Profundidad de escaneo") {
                TextField("Global", text: $scanDepthText)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
            }
            Picker("Mayúsculas", selection: triStateBinding(\.caseSensitive)) {
                ForEach(TriStateOverride.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker("Palabras completas", selection: triStateBinding(\.matchWholeWords)) {
                ForEach(TriStateOverride.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker("Puntuación de grupo", selection: triStateBinding(\.useGroupScoring)) {
                ForEach(TriStateOverride.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        } header: {
            HelpLabel("Anulaciones", help: .wiOverrides)
        }
    }

    private var sourcesSection: some View {
        Section {
            Toggle("Descripción del personaje", isOn: $draft.matchCharacterDescription)
            Toggle("Personalidad", isOn: $draft.matchCharacterPersonality)
            Toggle("Escenario", isOn: $draft.matchScenario)
            Toggle("Descripción de persona", isOn: $draft.matchPersonaDescription)
            Toggle("Nota del personaje", isOn: $draft.matchCharacterDepthPrompt)
            Toggle("Notas del creador", isOn: $draft.matchCreatorNotes)
        } header: {
            HelpLabel("Fuentes adicionales", help: .wiSources)
        }
    }

    private var filtersSection: some View {
        Section {
            NavigationLink {
                CharacterFilterEditor(app: app, filter: $draft.characterFilter)
            } label: {
                LabeledContent("Personajes y etiquetas", value: characterFilterSummary)
            }
            NavigationLink {
                TriggersPicker(triggers: $draft.triggers, allTriggers: Self.allTriggers)
            } label: {
                LabeledContent("Disparadores", value: draft.triggers.isEmpty ? "Todos" : "\(draft.triggers.count)")
            }
            LabeledContent("Automatización") {
                TextField("", text: $draft.automationId)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Toggle("Incluir memo", isOn: $draft.addMemo)
            LabeledContent("UID", value: "\(draft.uid)")
        } header: {
            HelpLabel("Filtros", help: .wiFilters)
        }
    }

    private var statusBinding: Binding<WorldEntryStatus> {
        Binding(
            get: { WorldEntryStatus(draft) },
            set: { status in
                switch status {
                case .normal:
                    draft.constant = false
                    draft.vectorized = false
                case .constant:
                    draft.constant = true
                    draft.vectorized = false
                case .vectorized:
                    draft.constant = false
                    draft.vectorized = true
                }
            }
        )
    }

    private var roleBinding: Binding<Int> {
        Binding(
            get: { draft.role ?? 0 },
            set: { draft.role = $0 }
        )
    }

    private var recursionLevelBinding: Binding<Int> {
        Binding(
            get: { draft.delayUntilRecursionLevel ?? 1 },
            set: { draft.delayUntilRecursionLevel = $0 }
        )
    }

    private func triStateBinding(_ keyPath: WritableKeyPath<WorldInfoEditableEntry, Bool?> & Sendable) -> Binding<TriStateOverride> {
        Binding(
            get: { TriStateOverride(draft[keyPath: keyPath]) },
            set: { draft[keyPath: keyPath] = $0.boolValue }
        )
    }

    private var characterFilterSummary: String {
        guard let filter = draft.characterFilter else { return "Ninguno" }
        let count = filter.names.count + filter.tags.count
        if count == 0 {
            return filter.isExclude ? "Excluir" : "Ninguno"
        }
        return filter.isExclude ? "Excluir (\(count))" : "\(count)"
    }
}

struct TriggersPicker: View {
    @Binding var triggers: [String]
    let allTriggers: [String]

    var body: some View {
        List(allTriggers, id: \.self) { trigger in
            Button {
                if let index = triggers.firstIndex(of: trigger) {
                    triggers.remove(at: index)
                } else {
                    triggers.append(trigger)
                }
            } label: {
                HStack {
                    Text(trigger.capitalized).foregroundStyle(.primary)
                    Spacer()
                    if triggers.contains(trigger) {
                        Image(systemName: "checkmark").foregroundStyle(.tint)
                    }
                }
            }
        }
        .navigationTitle("Disparadores")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct CharacterFilterEditor: View {
    let app: AppModel
    @Binding var filter: WorldInfoCharacterFilter?

    private var current: WorldInfoCharacterFilter {
        filter ?? WorldInfoCharacterFilter()
    }

    private var tagItems: [(id: String, name: String)] {
        (app.settings["tags"]?.arrayValue ?? []).compactMap { item in
            guard let idValue = item["id"], !idValue.isNull else { return nil }
            let id = idValue.jsString
            guard !id.isEmpty, let name = item["name"]?.stringValue else { return nil }
            return (id, name)
        }
    }

    var body: some View {
        List {
            Section {
                Toggle("Excluir seleccionados", isOn: Binding(
                    get: { current.isExclude },
                    set: { isExclude in
                        var next = current
                        next.isExclude = isExclude
                        filter = next
                    }
                ))
            }

            Section("Personajes") {
                ForEach(app.characters, id: \.avatar) { character in
                    let fileName = GenerationPlanner.fileName(of: character.avatar)
                    let isSelected = current.names.contains(fileName)
                    Button {
                        var next = current
                        if let index = next.names.firstIndex(of: fileName) {
                            next.names.remove(at: index)
                        } else {
                            next.names.append(fileName)
                        }
                        filter = next
                    } label: {
                        HStack {
                            Text(character.name).foregroundStyle(.primary)
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark").foregroundStyle(.tint)
                            }
                        }
                    }
                }
            }

            if !tagItems.isEmpty {
                Section("Etiquetas") {
                    ForEach(tagItems, id: \.id) { tag in
                        let isSelected = current.tags.contains(tag.id)
                        Button {
                            var next = current
                            if let index = next.tags.firstIndex(of: tag.id) {
                                next.tags.remove(at: index)
                            } else {
                                next.tags.append(tag.id)
                            }
                            filter = next
                        } label: {
                            HStack {
                                Text(tag.name).foregroundStyle(.primary)
                                Spacer()
                                if isSelected {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Personajes y etiquetas")
        .navigationBarTitleDisplayMode(.inline)
    }
}
