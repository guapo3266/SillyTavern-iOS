import PhotosUI
import STCore
import STPlatform
import SwiftUI
import UIKit

struct PersonaEditorSheet: View {
    let app: AppModel
    let persona: Persona
    let isNew: Bool
    let onSave: (Persona) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Persona
    @State private var imageData: Data?
    @State private var isLoadingImage = false
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var confirmsDiscard = false
    @State private var worlds: [String] = []

    init(app: AppModel, persona: Persona, isNew: Bool, onSave: @escaping (Persona) -> Void) {
        self.app = app; self.persona = persona; self.isNew = isNew; self.onSave = onSave
        _draft = State(initialValue: persona)
    }

    private var hasChanges: Bool { draft != persona || imageData != nil }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 16) {
                        PersonaPhotoPicker(app: app, avatar: isNew ? nil : persona.avatar, data: $imageData,
                                           isLoading: $isLoadingImage, errorMessage: $errorMessage)
                        VStack(alignment: .leading, spacing: 12) {
                            TextField("Nombre", text: $draft.name).font(.title3.weight(.semibold))
                            TextField("Título", text: $draft.title)
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section {
                    TextField("Vacío", text: $draft.description, axis: .vertical)
                        .lineLimit(5...15)
                        .accessibilityLabel(Text("Descripción"))
                } header: {
                    HelpLabel("Descripción", help: .persona)
                }
                Section {
                    Picker(selection: $draft.position) {
                        Text("En el prompt").tag(0)
                        Text("Antes de la nota del autor").tag(2)
                        Text("Después de la nota del autor").tag(3)
                        Text("A profundidad").tag(4)
                        Text("No incluir").tag(9)
                    } label: { HelpLabel("Posición", help: .personaPosition) }
                    if draft.position == 4 {
                        Stepper(value: $draft.depth, in: 0...10_000) { LabeledContent("Profundidad", value: "\(draft.depth)") }
                        Picker("Rol", selection: $draft.role) {
                            Text("Sistema").tag(0)
                            Text("Usuario").tag(1)
                            Text("Asistente").tag(2)
                        }
                    }
                    Picker(selection: $draft.lorebook) {
                        Text("Ninguno").tag("")
                        ForEach(worldChoices, id: \.self) { Text($0).tag($0) }
                    } label: { HelpLabel("World Info", help: .personaWorld) }
                }
            }
            .disabled(isSaving)
            .obsidianFormStyle()
            .navigationTitle(isNew ? "Nueva persona" : "Editar persona")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        if hasChanges { confirmsDiscard = true } else { dismiss() }
                    } label: { Image(systemName: "xmark") }
                    .accessibilityLabel(Text("Cancelar"))
                    .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: save) {
                        if isSaving { ProgressView() } else { Image(systemName: "checkmark") }
                    }
                    .accessibilityLabel(Text("Guardar"))
                    .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving || isLoadingImage || app.isWritingPersona)
                }
            }
        }
        .interactiveDismissDisabled(hasChanges || isSaving || isLoadingImage)
        .confirmationDialog("¿Descartar los cambios?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button("Descartar", role: .destructive) { dismiss() }
            Button("Seguir editando", role: .cancel) {}
        }
        .alert("Error", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
        .task {
            let store = app.store
            worlds = await Task.detached(priority: .utility) { store?.worldNames() ?? [] }.value
        }
    }

    private var worldChoices: [String] {
        Array(Set(worlds + (draft.lorebook.isEmpty ? [] : [draft.lorebook]))).sorted()
    }

    private func save() {
        guard !isSaving, !isLoadingImage else { return }
        isSaving = true
        Task {
            defer { isSaving = false }
            do { try await app.savePersona(draft, image: imageData); onSave(draft); dismiss() }
            catch { errorMessage = error.localizedDescription }
        }
    }
}

private struct PersonaPhotoPicker: View {
    let app: AppModel
    let avatar: String?
    @Binding var data: Data?
    @Binding var isLoading: Bool
    @Binding var errorMessage: String?
    @State private var photo: PhotosPickerItem?
    @State private var preview: UIImage?
    @State private var loading: Task<Void, Never>?

    var body: some View {
        // PhotosPicker builds its label outside the main actor: read the
        // main-actor state here and hand the label plain values.
        let shownPreview = preview
        let avatarURL = avatar.flatMap { app.personaAvatarURL($0) }
        let avatarRevision = avatar.map { app.personaAvatarRevision($0) } ?? 0
        let showsProgress = isLoading
        PhotosPicker(selection: $photo, matching: .images) {
            ZStack(alignment: .bottomTrailing) {
                if let shownPreview {
                    Image(uiImage: shownPreview).resizable().scaledToFill()
                        .frame(width: 80, height: 80).clipShape(Circle())
                } else {
                    Avatar(url: avatarURL, size: 80, revision: avatarRevision)
                }
                Image(systemName: "camera.fill").font(.caption).padding(6).background(.regularMaterial, in: Circle())
            }
            .overlay { if showsProgress { ProgressView() } }
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text("Cambiar avatar"))
        .onChange(of: photo) { _, item in
            guard let item else { return }
            loading?.cancel()
            isLoading = true
            loading = Task {
                defer { if !Task.isCancelled { isLoading = false } }
                do {
                    guard let original = try await item.loadTransferable(type: Data.self) else { throw DataStoreError.invalidFile("imagen") }
                    let png = try await Task.detached(priority: .userInitiated) { try AvatarImage.png(from: original) }.value
                    guard !Task.isCancelled else { return }
                    data = png
                    preview = UIImage(data: png)
                } catch { if !Task.isCancelled { errorMessage = error.localizedDescription } }
            }
        }
        .onDisappear { loading?.cancel(); isLoading = false }
    }
}
