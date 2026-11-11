import PhotosUI
import STCore
import STPlatform
import SwiftUI
import UIKit

/// A local draft: cancel never writes a card, and saving retains unknown JSON.
struct CharacterEditorSheet: View {
    let app: AppModel
    let character: TavernCharacter?
    let onSave: (TavernCharacter) -> Void
    private let initialDraft: CharacterEditorDraft

    @Environment(\.dismiss) private var dismiss
    @State private var draft: CharacterEditorDraft
    @State private var greetings: [GreetingDraft]
    @State private var tagsText: String
    @State private var photo: PhotosPickerItem?
    @State private var imageData: Data?
    @State private var preview: UIImage?
    @State private var imageTask: Task<Void, Never>?
    @State private var isLoadingImage = false
    @State private var isSaving = false
    @State private var confirmsDiscard = false
    @State private var errorMessage: String?
    @State private var worlds: [String] = []

    init(app: AppModel, character: TavernCharacter? = nil, onSave: @escaping (TavernCharacter) -> Void = { _ in }) {
        self.app = app
        self.character = character
        self.onSave = onSave
        let draft = CharacterEditorDraft(character: character)
        initialDraft = draft
        _draft = State(initialValue: draft)
        _greetings = State(initialValue: (character?.alternateGreetings ?? []).map { GreetingDraft(text: $0) })
        _tagsText = State(initialValue: (character?.tags ?? []).joined(separator: ", "))
    }

    private var hasChanges: Bool {
        draft != initialDraft || imageData != nil || greetings.map(\.text) != (character?.alternateGreetings ?? [])
            || tagsText != (character?.tags ?? []).joined(separator: ", ")
    }

    private var canSave: Bool {
        let name = draft.form["ch_name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !name.isEmpty && name != "." && !isLoadingImage && !isSaving && !app.isWritingCharacter
    }

    var body: some View {
        // PhotosPicker builds its label outside the main actor: read the
        // main-actor state here and hand the label plain values.
        let shownPreview = preview
        let avatarURL = character.flatMap { app.avatarURL(for: $0) }
        let avatarRevision = character.map { app.avatarRevisions[$0.avatar, default: 0] } ?? 0
        let showsImageProgress = isLoadingImage
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 16) {
                        PhotosPicker(selection: $photo, matching: .images) {
                            ZStack(alignment: .bottomTrailing) {
                                if let shownPreview {
                                    Image(uiImage: shownPreview)
                                        .resizable().scaledToFill()
                                        .frame(width: 80, height: 80)
                                        .clipShape(RoundedRectangle(cornerRadius: 20))
                                } else {
                                    Avatar(url: avatarURL, size: 80, cornerRadius: 20, revision: avatarRevision)
                                }
                                Image(systemName: "camera.fill")
                                    .font(.caption)
                                    .padding(6)
                                    .background(.regularMaterial, in: Circle())
                            }
                            .overlay { if showsImageProgress { ProgressView() } }
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text("Cambiar avatar"))
                        TextField("Nombre", text: text("ch_name"))
                            .font(.title3.weight(.semibold))
                        Button {
                            draft.form["fav"] = .string(draft.form["fav"] == "true" ? "false" : "true")
                        } label: {
                            Image(systemName: draft.form["fav"] == "true" ? "star.fill" : "star")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text("Favorito"))
                        .accessibilityValue(Text(draft.form["fav"] == "true" ? "Sí" : "No"))
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    field("Descripción", key: "description", help: .charDescription)
                    field("Personalidad", key: "personality", help: .charPersonality)
                    field("Escenario", key: "scenario", help: .charScenario)
                }

                Section {
                    field("Primer mensaje", key: "first_mes", help: .charFirstMessage)
                    NavigationLink {
                        GreetingsEditor(greetings: $greetings)
                    } label: {
                        LabeledContent("Saludos alternativos", value: "\(greetings.count)")
                    }
                    field("Ejemplos de diálogo", key: "mes_example", help: .charExamples)
                }

                Section("Prompt") {
                    field("Sistema", key: "system_prompt", help: .charSystem)
                    field("Instrucciones finales", key: "post_history_instructions", help: .charPostHistory)
                    NavigationLink {
                        Form {
                            TextField("Nota", text: text("depth_prompt_prompt"), axis: .vertical)
                                .lineLimit(5...15)
                            Stepper(value: depth, in: 0...10_000) {
                                LabeledContent("Profundidad", value: "\(depth.wrappedValue)")
                            }
                            Picker("Rol", selection: text("depth_prompt_role")) {
                                Text("Sistema").tag("system")
                                Text("Usuario").tag("user")
                                Text("Asistente").tag("assistant")
                            }
                        }
                        .navigationTitle("Nota del personaje")
                    } label: {
                        HelpLabel("Nota del personaje", help: .charNote)
                    }
                    Picker(selection: text("world")) {
                        Text("Ninguno").tag("")
                        ForEach(worldChoices, id: \.self) { Text($0).tag($0) }
                    } label: { HelpLabel("World Info", help: .charWorld) }
                }

                Section {
                    TextField("Etiquetas", text: $tagsText)
                    LabeledContent("Autor") { TextField("", text: text("creator")) }
                    LabeledContent("Versión") { TextField("", text: text("character_version")) }
                    field("Notas del creador", key: "creator_notes", help: .charCreatorNotes)
                }
            }
            .disabled(isSaving)
            .navigationTitle(character == nil ? "Nuevo personaje" : "Editar personaje")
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
                    .disabled(!canSave)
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
        } message: {
            Text(errorMessage ?? "")
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            loadPhoto(item)
        }
        .task {
            let store = app.store
            worlds = await Task.detached(priority: .utility) { store?.worldNames() ?? [] }.value
        }
        .onDisappear { imageTask?.cancel() }
    }

    private var worldChoices: [String] {
        let current = draft.form["world"]?.stringValue ?? ""
        return Array(Set(worlds + (current.isEmpty ? [] : [current]))).sorted()
    }

    private func field(_ title: String, key: String, help: GlossaryKey) -> some View {
        NavigationLink {
            TextEditor(text: text(key))
                .padding(.horizontal)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .accessibilityLabel(Text(title))
        } label: {
            HelpLabel(title, help: help)
        }
    }

    private func text(_ key: String) -> Binding<String> {
        Binding(get: { draft.form[key]?.stringValue ?? "" }, set: { draft.form[key] = .string($0) })
    }

    private var depth: Binding<Int> {
        Binding(get: { draft.form["depth_prompt_depth"]?.intValue ?? 4 }, set: { draft.form["depth_prompt_depth"] = .number(Double($0)) })
    }

    private func loadPhoto(_ item: PhotosPickerItem) {
        imageTask?.cancel()
        isLoadingImage = true
        imageTask = Task {
            defer { if !Task.isCancelled { isLoadingImage = false } }
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { throw DataStoreError.invalidFile("imagen") }
                let png = try await Task.detached(priority: .userInitiated) { try AvatarImage.png(from: data) }.value
                guard !Task.isCancelled else { return }
                imageData = png
                preview = UIImage(data: png)
            } catch {
                if !Task.isCancelled { errorMessage = error.localizedDescription }
            }
        }
    }

    private func save() {
        guard canSave else { return }
        isSaving = true
        var form = draft.form
        form["alternate_greetings"] = .array(greetings.map { .string($0.text) })
        if tagsText != (character?.tags ?? []).joined(separator: ", ") {
            form["tags"] = .string(tagsText)
        }
        Task {
            defer { isSaving = false }
            do {
                let saved = try await app.saveCharacter(character, form: form, image: imageData)
                onSave(saved)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct GreetingDraft: Identifiable {
    let id = UUID()
    var text: String
}

private struct GreetingsEditor: View {
    @Binding var greetings: [GreetingDraft]

    var body: some View {
        List {
            ForEach($greetings) { $greeting in
                NavigationLink {
                    TextEditor(text: $greeting.text)
                        .padding(.horizontal)
                        .navigationTitle("Saludo")
                        .accessibilityLabel(Text("Saludo"))
                } label: {
                    Text(greeting.text.isEmpty ? "…" : greeting.text)
                        .lineLimit(2)
                }
            }
            .onDelete { greetings.remove(atOffsets: $0) }
            .onMove { greetings.move(fromOffsets: $0, toOffset: $1) }
            Button("Añadir saludo", systemImage: "plus") { greetings.append(GreetingDraft(text: "")) }
        }
        .navigationTitle("Saludos alternativos")
        .toolbar { EditButton() }
    }
}
