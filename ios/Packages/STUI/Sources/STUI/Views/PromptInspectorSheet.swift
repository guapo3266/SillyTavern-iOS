import STCore
import STPlatform
import SwiftUI
import UIKit

/// Live dry-run prompt breakdown: token budget, sections, World Info, extensions, and wire JSON.
public struct PromptInspectorSheet: View {
    public let model: ChatModel

    @Environment(\.dismiss) private var dismiss
    @State private var report: PromptInspectionReport?
    @State private var isLoading = false
    @State private var refreshCount = 0
    @State private var selectedSpeakerAvatar = ""
    @State private var copiedID: String?

    public init(model: ChatModel) {
        self.model = model
    }

    private var groupMembers: [TavernCharacter] {
        guard let group = model.group else { return [] }
        return group.memberCharacters(from: model.app.characters)
    }

    public var body: some View {
        NavigationStack {
            List {
                if model.isGroup, groupMembers.count > 1 {
                    Section {
                        Picker(selection: speakerSelection) {
                            ForEach(groupMembers) { member in
                                Text(member.name).tag(member.avatar)
                            }
                        } label: {
                            Label("Personaje", systemImage: "person.2")
                        }
                    }
                }

                if let report {
                    budgetSection(report)
                    promptSectionsSection(report)

                    if !report.activatedWorldInfo.isEmpty {
                        worldInfoSection(report)
                    }

                    if !report.extensionPrompts.isEmpty {
                        extensionsSection(report)
                    }

                    wireJSONSection(report)
                }
            }
            .obsidianFormStyle()
            .navigationTitle("Inspector de prompt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel(Text("Cerrar"))
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if let report {
                        Button {
                            copyText(report.prettyRequestJSON, id: "wire-json")
                        } label: {
                            Image(systemName: copiedID == "wire-json" ? "checkmark" : "doc.on.doc")
                        }
                        .accessibilityLabel(Text("Copiar JSON"))
                    }
                    Button {
                        refreshCount += 1
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isLoading)
                    .accessibilityLabel(Text("Actualizar"))
                }
            }
            .overlay {
                if isLoading, report == nil {
                    ProgressView()
                } else if !isLoading, report == nil {
                    ContentUnavailableView("Sin datos", systemImage: "doc.text.magnifyingglass")
                }
            }
            .task(id: "\(refreshCount)#\(selectedSpeakerAvatar)") {
                await loadInspection()
            }
        }
        .presentationDetents([.large])
    }

    // MARK: - Sections

    private func budgetSection(_ report: PromptInspectionReport) -> some View {
        let available = max(1, report.availableContextTokens)
        let ratio = Double(report.totalPromptTokens) / Double(available)
        let barColor: Color = (report.remainingBudgetTokens < 0 || report.errorDescription != nil)
            ? .red
            : (ratio > 0.85 ? .orange : .accentColor)

        return Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    if !report.model.isEmpty {
                        Text(report.model)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Text("\(report.totalPromptTokens) / \(report.availableContextTokens) tok")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                }

                ProgressView(
                    value: Double(min(max(0, report.totalPromptTokens), available)),
                    total: Double(available)
                )
                .tint(barColor)

                HStack(spacing: 12) {
                    BudgetMetric(symbol: "arrow.up.circle", value: "\(report.totalPromptTokens)")
                    Spacer()
                    BudgetMetric(symbol: "arrow.down.circle", value: "\(report.maxResponseTokens)")
                    Spacer()
                    BudgetMetric(symbol: "gauge.with.dots.needle.33percent", value: "\(report.remainingBudgetTokens)")
                    HelpMark(.inspectorMetrics)
                }
                .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)

            if let error = report.errorDescription {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
    }

    private func promptSectionsSection(_ report: PromptInspectionReport) -> some View {
        Section {
            ForEach(report.sections) { section in
                ExpandableInspectorRow(
                    id: "section-\(section.id)",
                    symbol: roleSymbol(section.role),
                    title: section.title,
                    badge: section.isImageContent ? "img" : nil,
                    tokens: section.tokens,
                    content: section.content,
                    copiedID: copiedID,
                    onCopy: { copyText(section.content, id: "section-\(section.id)") }
                )
            }
        } header: {
            HStack {
                Text("Prompt")
                Spacer()
                Text("\(report.sections.count)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func worldInfoSection(_ report: PromptInspectionReport) -> some View {
        Section {
            ForEach(report.activatedWorldInfo) { entry in
                let title = entry.comment.isEmpty ? "\(entry.world) #\(entry.uid)" : entry.comment
                let metaParts = [
                    entry.world,
                    entry.uid.isEmpty ? "" : "#\(entry.uid)",
                    entry.keys.joined(separator: ", "),
                ].filter { !$0.isEmpty }

                ExpandableInspectorRow(
                    id: "wi-\(entry.id)",
                    symbol: entry.isConstant ? "pin.fill" : "book.closed",
                    title: title,
                    badge: metaParts.first,
                    tokens: entry.tokens,
                    metadataLine: metaParts.joined(separator: " · "),
                    content: entry.content,
                    copiedID: copiedID,
                    onCopy: { copyText(entry.content, id: "wi-\(entry.id)") }
                )
            }
        } header: {
            HStack {
                Text("World Info")
                Spacer()
                Text("\(report.activatedWorldInfo.count)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func extensionsSection(_ report: PromptInspectionReport) -> some View {
        Section {
            ForEach(report.extensionPrompts) { item in
                let badge = item.position == .inChat ? "@\(item.depth)" : nil
                ExpandableInspectorRow(
                    id: "ext-\(item.id)",
                    symbol: roleSymbol(item.role),
                    title: item.title,
                    badge: badge,
                    tokens: item.tokens,
                    metadataLine: item.key,
                    content: item.content,
                    copiedID: copiedID,
                    onCopy: { copyText(item.content, id: "ext-\(item.id)") }
                )
            }
        } header: {
            HStack {
                Text("Extensiones")
                Spacer()
                Text("\(report.extensionPrompts.count)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func wireJSONSection(_ report: PromptInspectionReport) -> some View {
        Section("JSON") {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 8) {
                    Text(Self.previewText(report.prettyRequestJSON, limit: 16_000))
                        .font(.footnote.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 4)
            } label: {
                HStack {
                    Label("Payload", systemImage: "curlybraces")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Text("\(report.prettyRequestJSON.utf8.count) B")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Helpers

    private var speakerSelection: Binding<String> {
        let fallback = defaultGroupSpeaker()?.avatar ?? ""
        return Binding(
            get: { selectedSpeakerAvatar.isEmpty ? fallback : selectedSpeakerAvatar },
            set: { selectedSpeakerAvatar = $0 }
        )
    }

    private func defaultGroupSpeaker() -> TavernCharacter? {
        guard let group = model.group else { return nil }
        let members = group.memberCharacters(from: model.app.characters)
        return group.enabledMembers(from: members).first ?? members.first
    }

    private func roleSymbol(_ role: String) -> String {
        switch role.lowercased() {
        case "user": "person"
        case "assistant": "sparkles"
        default: "gearshape"
        }
    }

    private func copyText(_ text: String, id: String) {
        UIPasteboard.general.string = text
        copiedID = id
    }

    private static func previewText(_ text: String, limit: Int = 6_000) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(limit)) + "\n…"
    }

    // MARK: - Dry-run execution

    @MainActor
    private func loadInspection() async {
        isLoading = true
        defer { isLoading = false }

        let app = model.app
        let settings = app.chatSettings
        let resolvedCharacter: TavernCharacter
        let isGroupGeneration: Bool
        let groupMembersList: [(name: String, muted: Bool)]?
        let groupOverrides: [String: String]
        let groupMemberNames: [String]
        let groupDepthPrompts: [(prompt: String, depth: Int, role: String)]
        let groupCharacters: [TavernCharacter]

        if model.isGroup, let group = model.group {
            let members = group.memberCharacters(from: app.characters)
            let speaker = members.first { $0.avatar == selectedSpeakerAvatar }
                ?? group.enabledMembers(from: members).first
                ?? members.first
                ?? model.character
            resolvedCharacter = GroupLibrary.makeGenerationCharacter(
                for: speaker,
                group: group,
                members: members,
                userName: app.userName,
                groupNudgePrompt: nil
            )
            isGroupGeneration = true
            groupMembersList = members.map { ($0.name, group.isMemberDisabled($0.avatar)) }
            groupOverrides = GroupLibrary.groupFieldOverrides(
                for: speaker,
                group: group,
                members: members,
                userName: app.userName
            )
            groupMemberNames = members.map(\.name)
            groupCharacters = members
            if group.generationMode == .swap {
                groupDepthPrompts = []
            } else {
                let included = group.generationMode == .appendIncludeDisabled
                    ? members
                    : group.enabledMembers(from: members)
                groupDepthPrompts = GroupLibrary.joinedDepthPrompts(for: speaker, members: included)
            }
        } else {
            resolvedCharacter = model.character
            isGroupGeneration = false
            groupMembersList = nil
            groupOverrides = [:]
            groupMemberNames = []
            groupDepthPrompts = []
            groupCharacters = []
        }

        var input = GenerationInput(
            character: resolvedCharacter,
            chat: model.file.messages,
            chatMetadata: model.chatMetadata,
            userName: app.userName,
            settings: app.settings,
            chatCompletion: settings,
            promptManager: PromptManagerState(settings: settings.raw)
        )
        input.dryRun = true
        input.isGroup = isGroupGeneration
        input.groupMembers = groupMembersList
        input.groupOverrides = groupOverrides
        input.groupMemberNames = groupMemberNames
        input.groupDepthPrompts = groupDepthPrompts
        input.groupCharacters = groupCharacters

        let source = settings.source
        let modelName = app.provider.model(in: settings)
        let extensionSettings = app.settings["extension_settings"]?.objectValue ?? JSONObject()
        let presetName = app.activePresetName
        let presetObject = app.activePresetForRegex
        let store = app.store
        let tokenizers = app.tokenizers
        let job = Handoff(value: (input, extensionSettings, presetName, presetObject, store))

        let counter = await tokenizers.counter(source: source, model: modelName)
        guard !Task.isCancelled else { return }

        let inspected = await Task.detached(priority: .userInitiated) { () -> PromptInspectionReport in
            let (input, extensionSettings, presetName, presetObject, store) = job.value
            let macros = MacroContext(
                engine: MacroEngine.standard(),
                state: MacroState(),
                userName: input.userName,
                characterName: input.character.name,
                cardSource: CharacterCardSource(character: input.character)
            )
            macros.model = modelName
            macros.state.chat = input.chat
            let resolvedPreset = presetObject ?? store.flatMap { try? PresetLibrary.loadPreset(named: presetName, from: $0) }
            let scripts = RegexScriptRunner.collectScripts(
                extensionSettings: extensionSettings,
                presetAPI: RegexLibrary.defaultPresetAPI,
                presetName: presetName,
                preset: resolvedPreset,
                character: input.character
            )
            let regex = RegexScriptRunner(scripts: scripts) { text, characterOverride, postProcess in
                macros.substitute(text, name2Override: characterOverride, postProcess: postProcess)
            }
            var services = GenerationServices(macros: macros, counter: counter, regex: regex) { name in
                try? store?.loadWorld(named: name)
            }
            services.loadImage = { path in
                store?.loadInlineImage(path: path)
            }
            return PromptInspector.inspect(input, services: services)
        }.value

        guard !Task.isCancelled else { return }
        report = inspected
    }
}

private struct BudgetMetric: View {
    let symbol: String
    let value: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.caption)
            Text(value)
                .font(.caption)
                .monospacedDigit()
        }
    }
}

private struct ExpandableInspectorRow: View {
    let id: String
    let symbol: String
    let title: String
    let badge: String?
    let tokens: Int
    var metadataLine: String? = nil
    let content: String
    let copiedID: String?
    let onCopy: () -> Void

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    if let metadataLine, !metadataLine.isEmpty {
                        Text(metadataLine)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer()
                    Button(action: onCopy) {
                        Image(systemName: copiedID == id ? "checkmark" : "doc.on.doc")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text("Copiar"))
                }

                Text(content.count > 6_000 ? String(content.prefix(6_000)) + "\n…" : content)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 4)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                if let badge, !badge.isEmpty {
                    Text(badge)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text("\(tokens)")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }
}
