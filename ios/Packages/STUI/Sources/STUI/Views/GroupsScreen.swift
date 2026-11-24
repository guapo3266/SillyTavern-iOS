import STCore
import SwiftUI

/// Groups browser for creating, editing, duplicating, filtering, and opening group chats.
public struct GroupsScreen: View {
    @Bindable var app: AppModel
    private let onSelectGroup: ((TavernGroup) -> Void)?

    @State private var groups: [TavernGroup] = []
    @State private var searchText = ""
    @State private var showFavoritesOnly = false
    @State private var isCreatingGroup = false
    @State private var editingGroup: TavernGroup?
    @State private var deletingGroup: TavernGroup?

    public init(app: AppModel, onSelectGroup: ((TavernGroup) -> Void)? = nil) {
        self.app = app
        self.onSelectGroup = onSelectGroup
    }

    public var body: some View {
        Group {
            if filteredGroups.isEmpty {
                ContentUnavailableView("Sin grupos", systemImage: "person.3")
            } else {
                List {
                    ForEach(filteredGroups) { group in
                        Button {
                            if let onSelectGroup {
                                onSelectGroup(group)
                            } else {
                                editingGroup = group
                            }
                        } label: {
                            groupRow(for: group)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            rowActions(for: group)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                deletingGroup = group
                            } label: {
                                Label("Eliminar", systemImage: "trash")
                            }
                            Button {
                                editingGroup = group
                            } label: {
                                Label("Editar", systemImage: "pencil")
                            }
                            .tint(.orange)
                        }
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            Button {
                                toggleFavorite(group)
                            } label: {
                                Label(
                                    group.isFavorite ? "Quitar favorito" : "Favorito",
                                    systemImage: group.isFavorite ? "star.slash" : "star.fill"
                                )
                            }
                            .tint(.yellow)
                        }
                    }
                }
                .obsidianFormStyle()
            }
        }
        .navigationTitle("Grupos")
        .searchable(text: $searchText, prompt: "Grupos")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    showFavoritesOnly.toggle()
                } label: {
                    Image(systemName: showFavoritesOnly ? "star.fill" : "star")
                }
                Button {
                    isCreatingGroup = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .task {
            await reloadGroups()
        }
        .sheet(isPresented: $isCreatingGroup) {
            GroupEditorSheet(app: app, group: nil) { _ in
                Task { await reloadGroups() }
            }
        }
        .sheet(item: $editingGroup) { group in
            GroupEditorSheet(app: app, group: group) { _ in
                Task { await reloadGroups() }
            }
        }
        .confirmationDialog(
            deletingGroup?.name ?? "",
            isPresented: Binding(
                get: { deletingGroup != nil },
                set: { if !$0 { deletingGroup = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let target = deletingGroup {
                Button("Eliminar grupo y chats", role: .destructive) {
                    deleteGroup(target, deleteChats: true)
                    deletingGroup = nil
                }
                Button("Eliminar solo grupo", role: .destructive) {
                    deleteGroup(target, deleteChats: false)
                    deletingGroup = nil
                }
                Button("Cancelar", role: .cancel) {
                    deletingGroup = nil
                }
            }
        }
    }

    private var filteredGroups: [TavernGroup] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let charactersByAvatar = Dictionary(
            app.characters.map { ($0.avatar, $0.name) },
            uniquingKeysWith: { first, _ in first }
        )
        return groups.filter { group in
            if showFavoritesOnly && !group.isFavorite {
                return false
            }
            guard !query.isEmpty else { return true }
            if group.name.localizedCaseInsensitiveContains(query) {
                return true
            }
            return group.members.contains { avatar in
                (charactersByAvatar[avatar] ?? avatar).localizedCaseInsensitiveContains(query)
            }
        }
    }

    @ViewBuilder
    private func groupRow(for group: TavernGroup) -> some View {
        let resolvedMembers = group.memberCharacters(from: app.characters)
        HStack(spacing: 12) {
            GroupAvatarCollage(app: app, members: resolvedMembers, size: 46)
            Text(group.name.isEmpty ? "Grupo" : group.name)
                .font(.body.weight(.medium))
                .lineLimit(1)
            Spacer()
            if group.isFavorite {
                Image(systemName: "star.fill")
                    .font(.caption)
                    .foregroundStyle(.yellow)
            }
            HStack(spacing: 4) {
                Image(systemName: "person.2")
                Text("\(group.members.count)")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func rowActions(for group: TavernGroup) -> some View {
        Button {
            toggleFavorite(group)
        } label: {
            Label(
                group.isFavorite ? "Quitar favorito" : "Favorito",
                systemImage: group.isFavorite ? "star.slash" : "star.fill"
            )
        }
        Button {
            editingGroup = group
        } label: {
            Label("Editar", systemImage: "pencil")
        }
        Button {
            duplicateGroup(group)
        } label: {
            Label("Duplicar", systemImage: "plus.square.on.square")
        }
        Button(role: .destructive) {
            deletingGroup = group
        } label: {
            Label("Eliminar", systemImage: "trash")
        }
    }

    private func reloadGroups() async {
        guard let store = app.store else { return }
        let loaded = await Task.detached {
            store.loadGroups()
        }.value
        groups = loaded
    }

    private func toggleFavorite(_ group: TavernGroup) {
        let favorite = !group.isFavorite
        Task {
            do {
                _ = try await app.updateGroup(group) { $0.isFavorite = favorite }
                await reloadGroups()
            } catch {
                app.errorMessage = error.localizedDescription
            }
        }
    }

    private func duplicateGroup(_ group: TavernGroup) {
        guard let store = app.store else { return }
        let copy = GroupLibrary.duplicateGroup(group)
        Task {
            do {
                _ = try await Task.detached { try store.saveGroup(copy) }.value
                await reloadGroups()
            } catch {
                app.errorMessage = error.localizedDescription
            }
        }
    }

    private func deleteGroup(_ group: TavernGroup, deleteChats: Bool) {
        Task {
            do {
                try await app.deleteGroup(group, deleteChats: deleteChats)
            } catch {
                app.errorMessage = error.localizedDescription
            }
            await reloadGroups()
        }
    }
}

/// Sheet for creating or editing a `TavernGroup`.
public struct GroupEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var app: AppModel
    private let existingGroup: TavernGroup?
    private let onSave: ((TavernGroup) -> Void)?

    @State private var name: String
    @State private var members: [String]
    @State private var disabledMembers: Set<String>
    @State private var activationStrategy: GroupActivationStrategy
    @State private var generationMode: GroupGenerationMode
    @State private var allowSelfResponses: Bool
    @State private var autoModeDelay: Int
    @State private var joinPrefix: String
    @State private var joinSuffix: String
    @State private var isFavorite: Bool
    @State private var showingMemberPicker = false
    @State private var isSaving = false

    public init(
        app: AppModel,
        group: TavernGroup? = nil,
        onSave: ((TavernGroup) -> Void)? = nil
    ) {
        self.app = app
        self.existingGroup = group
        self.onSave = onSave
        _name = State(initialValue: group?.name ?? "")
        _members = State(initialValue: group?.members ?? [])
        _disabledMembers = State(initialValue: Set(group?.disabledMembers ?? []))
        _activationStrategy = State(initialValue: group?.activationStrategy ?? .natural)
        _generationMode = State(initialValue: group?.generationMode ?? .swap)
        _allowSelfResponses = State(initialValue: group?.allowSelfResponses ?? false)
        _autoModeDelay = State(initialValue: max(1, group?.autoModeDelay ?? 5))
        _joinPrefix = State(initialValue: group?.generationModeJoinPrefix ?? "")
        _joinSuffix = State(initialValue: group?.generationModeJoinSuffix ?? "")
        _isFavorite = State(initialValue: group?.isFavorite ?? false)
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Nombre", text: $name)
                    Toggle(isOn: $isFavorite) {
                        Label("Favorito", systemImage: isFavorite ? "star.fill" : "star")
                    }
                }

                Section {
                    ForEach(members, id: \.self) { avatar in
                        memberRow(for: avatar)
                    }
                    .onMove(perform: moveMembers)
                    .onDelete(perform: removeMembers)

                    Button {
                        showingMemberPicker = true
                    } label: {
                        Label("Añadir miembros", systemImage: "person.badge.plus")
                    }
                } header: {
                    HStack {
                        Text("Miembros")
                        Spacer()
                        if members.count > 1 {
                            EditButton()
                                .font(.caption)
                                .textCase(nil)
                        }
                    }
                }

                Section("Estrategia") {
                    Picker(selection: $activationStrategy) {
                        Text("Natural").tag(GroupActivationStrategy.natural)
                        Text("Lista").tag(GroupActivationStrategy.list)
                        Text("Manual").tag(GroupActivationStrategy.manual)
                        Text("Rotación").tag(GroupActivationStrategy.pooled)
                    } label: { HelpLabel("Activación", help: .groupActivation) }
                    Toggle(isOn: $allowSelfResponses) { HelpLabel("Auto-respuestas", help: .groupSelfResponses) }
                    Stepper(value: $autoModeDelay, in: 1...60) { HelpLabel("Retraso: \(autoModeDelay) s", help: .groupAutoDelay) }
                }

                Section {
                    Picker(selection: $generationMode) {
                        Text("Intercambiar").tag(GroupGenerationMode.swap)
                        Text("Unir (activos)").tag(GroupGenerationMode.append)
                        Text("Unir (todos)").tag(GroupGenerationMode.appendIncludeDisabled)
                    } label: { HelpLabel("Generación", help: .groupGeneration) }
                    if generationMode != .swap {
                        TextField("Prefijo", text: $joinPrefix, axis: .vertical)
                            .lineLimit(1...4)
                        TextField("Sufijo", text: $joinSuffix, axis: .vertical)
                            .lineLimit(1...4)
                    }
                } header: {
                    HelpLabel("Tarjetas", help: .groupJoinAffixes)
                }
            }
            .obsidianFormStyle()
            .navigationTitle(existingGroup == nil ? "Nuevo grupo" : "Editar grupo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar") {
                        saveGroup()
                    }
                    .disabled(trimmedName.isEmpty || isSaving)
                }
            }
            .sheet(isPresented: $showingMemberPicker) {
                GroupMemberPickerSheet(app: app, selectedAvatars: $members)
            }
        }
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @ViewBuilder
    private func memberRow(for avatar: String) -> some View {
        let character = app.characters.first(where: { $0.avatar == avatar })
        let displayName = character?.name ?? avatar.replacingOccurrences(of: ".png", with: "")
        let isMuted = disabledMembers.contains(avatar)

        HStack(spacing: 10) {
            Avatar(
                url: character.flatMap { app.avatarURL(for: $0) },
                size: 32,
                revision: app.avatarRevisions[avatar, default: 0]
            )
            .opacity(isMuted ? 0.45 : 1)

            Text(displayName)
                .lineLimit(1)
                .foregroundStyle(isMuted ? .secondary : .primary)

            Spacer()

            Button {
                if isMuted {
                    disabledMembers.remove(avatar)
                } else {
                    disabledMembers.insert(avatar)
                }
            } label: {
                Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2")
                    .foregroundStyle(isMuted ? .red : .secondary)
            }
            .buttonStyle(.borderless)
        }
    }

    private func moveMembers(fromOffsets source: IndexSet, toOffset destination: Int) {
        members.move(fromOffsets: source, toOffset: destination)
    }

    private func removeMembers(at offsets: IndexSet) {
        let removed = offsets.compactMap { $0 < members.count ? members[$0] : nil }
        members.remove(atOffsets: offsets)
        for avatar in removed {
            disabledMembers.remove(avatar)
        }
    }

    private func saveGroup() {
        guard let store = app.store, !trimmedName.isEmpty else { return }
        isSaving = true

        var group = existingGroup ?? GroupLibrary.makeGroup(
            name: trimmedName,
            members: members,
            activationStrategy: activationStrategy,
            generationMode: generationMode,
            allowSelfResponses: allowSelfResponses
        )
        group.name = trimmedName
        group.members = members
        group.disabledMembers = members.filter { disabledMembers.contains($0) }
        group.activationStrategy = activationStrategy
        group.generationMode = generationMode
        group.allowSelfResponses = allowSelfResponses
        group.autoModeDelay = autoModeDelay
        group.generationModeJoinPrefix = joinPrefix
        group.generationModeJoinSuffix = joinSuffix
        group.isFavorite = isFavorite
        let groupToSave = group
        let existing = existingGroup

        Task {
            do {
                let saved: TavernGroup
                if let existing {
                    // The editor's fields only: chats created while it was open stay.
                    saved = try await app.updateGroup(existing) { current in
                        current.name = groupToSave.name
                        current.members = groupToSave.members
                        current.disabledMembers = groupToSave.disabledMembers
                        current.activationStrategy = groupToSave.activationStrategy
                        current.generationMode = groupToSave.generationMode
                        current.allowSelfResponses = groupToSave.allowSelfResponses
                        current.autoModeDelay = groupToSave.autoModeDelay
                        current.generationModeJoinPrefix = groupToSave.generationModeJoinPrefix
                        current.generationModeJoinSuffix = groupToSave.generationModeJoinSuffix
                        current.isFavorite = groupToSave.isFavorite
                    }
                } else {
                    saved = try await Task.detached {
                        try store.saveGroup(groupToSave)
                    }.value
                }
                isSaving = false
                onSave?(saved)
                dismiss()
            } catch {
                isSaving = false
                app.errorMessage = error.localizedDescription
            }
        }
    }
}

/// Compact bar shown inside group chats to trigger individual speakers or mute/unmute members.
public struct GroupMemberBar: View {
    @Bindable var app: AppModel
    private let group: TavernGroup
    private let activeSpeakerAvatar: String?
    private let isGenerating: Bool
    private let onTriggerSpeaker: (TavernCharacter) -> Void
    private let onToggleMute: (TavernCharacter) -> Void
    private let onAutoTurn: (() -> Void)?

    public init(
        app: AppModel,
        group: TavernGroup,
        activeSpeakerAvatar: String? = nil,
        isGenerating: Bool = false,
        onTriggerSpeaker: @escaping (TavernCharacter) -> Void,
        onToggleMute: @escaping (TavernCharacter) -> Void,
        onAutoTurn: (() -> Void)? = nil
    ) {
        self.app = app
        self.group = group
        self.activeSpeakerAvatar = activeSpeakerAvatar
        self.isGenerating = isGenerating
        self.onTriggerSpeaker = onTriggerSpeaker
        self.onToggleMute = onToggleMute
        self.onAutoTurn = onAutoTurn
    }

    public var body: some View {
        let members = group.memberCharacters(from: app.characters)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(members) { member in
                    let isMuted = group.isMemberDisabled(member.avatar)
                    let isActive = activeSpeakerAvatar == member.avatar

                    Button {
                        onTriggerSpeaker(member)
                    } label: {
                        VStack(spacing: 3) {
                            ZStack(alignment: .bottomTrailing) {
                                Avatar(
                                    url: app.avatarURL(for: member),
                                    size: 34,
                                    cornerRadius: 17,
                                    revision: app.avatarRevisions[member.avatar, default: 0]
                                )
                                .opacity(isMuted ? 0.4 : 1)
                                .overlay(
                                    Circle()
                                        .stroke(isActive ? Color.accentColor : .clear, lineWidth: 2)
                                )

                                if isMuted {
                                    Image(systemName: "speaker.slash.fill")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(3)
                                        .background(Color.red, in: Circle())
                                        .offset(x: 3, y: 3)
                                }
                            }
                            Text(member.name)
                                .font(.caption2.weight(isActive ? .semibold : .regular))
                                .foregroundStyle(isMuted ? .secondary : .primary)
                                .lineLimit(1)
                        }
                        .frame(width: 56)
                    }
                    .buttonStyle(.plain)
                    .disabled(isGenerating)
                    .contextMenu {
                        Button {
                            onTriggerSpeaker(member)
                        } label: {
                            Label("Hablar", systemImage: "bubble.left")
                        }
                        .disabled(isGenerating)

                        Button {
                            onToggleMute(member)
                        } label: {
                            Label(
                                isMuted ? "Activar" : "Silenciar",
                                systemImage: isMuted ? "speaker.wave.2" : "speaker.slash"
                            )
                        }
                    }
                }

                if let onAutoTurn {
                    Button {
                        onAutoTurn()
                    } label: {
                        Image(systemName: "sparkles")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: 40, height: 40)
                            .background(Color.secondary.opacity(0.15), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isGenerating || group.enabledMembers(from: app.characters).isEmpty)
                    .accessibilityLabel(Text("Siguiente turno"))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }
}

// MARK: - Private UI helpers

private struct GroupMemberPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var app: AppModel
    @Binding var selectedAvatars: [String]
    @State private var searchText = ""

    var body: some View {
        NavigationStack {
            List(filteredCharacters) { character in
                let isSelected = selectedAvatars.contains(character.avatar)
                Button {
                    toggle(character.avatar)
                } label: {
                    HStack(spacing: 10) {
                        Avatar(
                            url: app.avatarURL(for: character),
                            size: 36,
                            revision: app.avatarRevisions[character.avatar, default: 0]
                        )
                        Text(character.name)
                            .lineLimit(1)
                        Spacer()
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .obsidianFormStyle()
            .navigationTitle("Personajes")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Personajes")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo") {
                        dismiss()
                    }
                }
            }
        }
    }

    private var filteredCharacters: [TavernCharacter] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return app.characters }
        return app.characters.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    private func toggle(_ avatar: String) {
        if let index = selectedAvatars.firstIndex(of: avatar) {
            selectedAvatars.remove(at: index)
        } else {
            selectedAvatars.append(avatar)
        }
    }
}

struct GroupAvatarCollage: View {
    let app: AppModel
    let members: [TavernCharacter]
    let size: CGFloat

    private var cornerRadius: CGFloat {
        max(6, (size * 0.22).rounded())
    }

    var body: some View {
        let preview = Array(members.prefix(4))
        let radius = cornerRadius
        Group {
            if preview.isEmpty {
                Image(systemName: "person.3.fill")
                    .font(.system(size: size * 0.4))
                    .foregroundStyle(.secondary)
                    .frame(width: size, height: size)
                    .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            } else if preview.count == 1 {
                let single = preview[0]
                Avatar(
                    url: app.avatarURL(for: single),
                    size: size,
                    cornerRadius: radius,
                    revision: app.avatarRevisions[single.avatar, default: 0]
                )
            } else {
                let cell = (size - 2) / 2
                let innerRadius = max(2, (cell * 0.16).rounded())
                VStack(spacing: 2) {
                    HStack(spacing: 2) {
                        collageCell(at: 0, in: preview, size: cell, radius: innerRadius)
                        collageCell(at: 1, in: preview, size: cell, radius: innerRadius)
                    }
                    HStack(spacing: 2) {
                        collageCell(at: 2, in: preview, size: cell, radius: innerRadius)
                        collageCell(at: 3, in: preview, size: cell, radius: innerRadius)
                    }
                }
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            }
        }
    }

    @ViewBuilder
    private func collageCell(at index: Int, in preview: [TavernCharacter], size: CGFloat, radius: CGFloat) -> some View {
        if index < preview.count {
            let member = preview[index]
            Avatar(
                url: app.avatarURL(for: member),
                size: size,
                cornerRadius: radius,
                revision: app.avatarRevisions[member.avatar, default: 0]
            )
        } else {
            Color.secondary.opacity(0.12)
                .frame(width: size, height: size)
        }
    }
}
