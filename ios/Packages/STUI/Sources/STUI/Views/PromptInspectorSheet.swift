import STCore
import STPlatform
import SwiftUI
import UIKit

/// What would be sent right now, part by part, with its tokens and the exact JSON.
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
                    if let error = report.errorDescription {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .listRowBackground(ObsidianTheme.surface)
                    }
                    ForEach(PartGroup.split(report.sections)) { group in
                        Section {
                            ForEach(group.parts) { part in
                                row(
                                    "section-\(part.id)",
                                    title: part.isChatHistory ? Self.speaker(part.title) : part.title,
                                    icon: part.isImageContent ? "photo" : nil,
                                    tokens: part.tokens,
                                    content: part.content
                                )
                            }
                        }
                    }
                    if !report.activatedWorldInfo.isEmpty {
                        Section("World Info") {
                            ForEach(report.activatedWorldInfo) { entry in
                                row(
                                    "wi-\(entry.id)",
                                    title: entry.comment.isEmpty ? "\(entry.world) #\(entry.uid)" : entry.comment,
                                    icon: entry.isConstant ? "pin.fill" : nil,
                                    tokens: entry.tokens,
                                    detail: ([entry.world] + entry.keys).filter { !$0.isEmpty }.joined(separator: " · "),
                                    content: entry.content
                                )
                            }
                        }
                    }
                    if !report.extensionPrompts.isEmpty {
                        Section("Extensiones") {
                            ForEach(report.extensionPrompts) { item in
                                row(
                                    "ext-\(item.id)",
                                    title: item.position == .inChat ? "\(item.title) @\(item.depth)" : item.title,
                                    tokens: item.tokens,
                                    detail: item.key,
                                    content: item.content
                                )
                            }
                        }
                    }
                    Section {
                        DisclosureGroup("JSON") {
                            Text(Self.previewText(report.prettyRequestJSON, limit: 16_000))
                                .font(.footnote.monospaced())
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .font(.subheadline.weight(.semibold))
                        .listRowBackground(ObsidianTheme.surface)
                    }
                }
            }
            .listSectionSpacing(14)
            .contentMargins(.top, 8, for: .scrollContent)
            .topBarCover()
            .obsidianFormStyle()
            .navigationTitle("Inspector de prompt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    if let report { budget(report) }
                }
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

    /// Tokens used over tokens available: red once it does not fit.
    private func budget(_ report: PromptInspectionReport) -> some View {
        let isOver = report.remainingBudgetTokens < 0 || report.errorDescription != nil
        let used = Text(verbatim: report.totalPromptTokens.formatted()).fontWeight(.bold)
            .foregroundStyle(isOver ? Color.red : Color.primary)
        let room = Text(verbatim: " / " + report.availableContextTokens.formatted())
            .foregroundStyle(Color.secondary)
        return Text("\(used)\(room)")
            .monospacedDigit()
            .explains(.inspectorMetrics)
    }

    /// What a part says; tapping shows all of it.
    private func row(
        _ id: String,
        title: String,
        icon: String? = nil,
        tokens: Int,
        detail: String? = nil,
        content: String
    ) -> some View {
        InspectorRow(
            title: title,
            icon: icon,
            tokens: tokens,
            detail: detail,
            content: content,
            isCopied: copiedID == id,
            onCopy: { copyText(content, id: id) }
        )
        .listRowBackground(ObsidianTheme.surface)
    }

    /// Parts that belong together share a card: what the preset says, who the
    /// character is, and the conversation.
    private struct PartGroup: Identifiable {
        let id: Int
        var parts: [PromptSectionReport]

        private static let card: Set<String> = [
            "charDescription", "charPersonality", "scenario", "personaDescription", "worldInfoBefore", "worldInfoAfter",
        ]

        private static func kind(_ part: PromptSectionReport) -> Int {
            if part.isChatHistory { return 2 }
            if card.contains(part.identifier) { return 1 }
            if part.identifier.hasPrefix("dialogueExamples") || part.collectionIdentifier == "dialogueExamples" { return 3 }
            return 0
        }

        static func split(_ parts: [PromptSectionReport]) -> [PartGroup] {
            var groups: [PartGroup] = []
            var last: Int?
            for part in parts {
                let kind = Self.kind(part)
                if kind == last {
                    groups[groups.count - 1].parts.append(part)
                } else {
                    groups.append(PartGroup(id: groups.count, parts: [part]))
                    last = kind
                }
            }
            return groups
        }
    }

    /// "#3 · User" is how the report tells turns apart; here their order does.
    private static func speaker(_ title: String) -> String {
        guard title.hasPrefix("#"), let range = title.range(of: " · ") else { return title }
        return String(title[range.upperBound...])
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

private struct InspectorRow: View {
    let title: String
    let icon: String?
    let tokens: Int
    let detail: String?
    let content: String
    let isCopied: Bool
    let onCopy: () -> Void

    @State private var isOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button {
                withAnimation(.snappy(duration: 0.25)) { isOpen.toggle() }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(verbatim: title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(isOpen ? 3 : 1)
                        if let icon {
                            Image(systemName: icon).font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Text(verbatim: tokens.formatted())
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    if !isOpen {
                        // A few lines are enough to recognize it, and cheap to lay out.
                        Text(verbatim: String(content.prefix(240)).replacingOccurrences(of: "\n", with: " "))
                            .font(.system(.subheadline, design: .serif))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text(isOpen ? "Contraer" : "Mostrar completo"))

            if isOpen {
                if let detail, !detail.isEmpty {
                    Text(verbatim: detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(verbatim: content.count > 6_000 ? String(content.prefix(6_000)) + "\n…" : content)
                    .font(.system(.subheadline, design: .serif))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: onCopy) {
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc").font(.footnote)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("Copiar"))
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(.vertical, 3)
    }
}
