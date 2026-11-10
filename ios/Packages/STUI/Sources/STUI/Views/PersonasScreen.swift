import STCore
import SwiftUI

struct PersonasScreen: View {
    let app: AppModel
    var chat: ChatModel? = nil
    var onSelect: (() -> Void)? = nil
    @State private var search = ""
    @State private var editor: PersonaEditorTarget?
    @State private var deleting: Persona?
    @State private var errorMessage: String?

    private var personas: [Persona] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return app.personas.filter { query.isEmpty || $0.name.localizedStandardContains(query) || $0.title.localizedStandardContains(query) }
    }

    var body: some View {
        List {
            if let chat {
                Section {
                    Toggle("Fijar en este chat", isOn: Binding(
                        get: { chat.metadataValue("persona") == .string(app.personaLibrary.selectedAvatar) },
                        set: { chat.setPersonaLock($0) }
                    ))
                    .disabled(chat.isGenerating || !app.personaAvatars.contains(app.personaLibrary.selectedAvatar))
                }
            }
            Section {
                ForEach(personas) { persona in
                    Button {
                        if let chat { chat.selectPersona(persona.avatar) } else { app.selectPersona(persona.avatar) }
                        onSelect?()
                    } label: {
                        row(persona)
                    }
                    .disabled(chat?.isGenerating == true || app.isWritingPersona)
                    .contextMenu { actions(persona) }
                    .swipeActions(edge: .leading) {
                        Button("Editar", systemImage: "pencil") { editor = PersonaEditorTarget(persona: persona) }.tint(.blue)
                    }
                    .swipeActions {
                        Button("Borrar", systemImage: "trash", role: .destructive) { deleting = persona }
                    }
                }
            }
        }
        .disabled(app.isWritingPersona)
        .navigationTitle("Personas")
        .searchable(text: $search)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Toggle("Fijar al elegir", isOn: powerFlag("persona_auto_lock"))
                    Toggle("Varias personas por personaje", isOn: powerFlag("persona_allow_multi_connections"))
                } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel(Text("Opciones de personas"))
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    editor = PersonaEditorTarget(persona: Persona(avatar: UUID().uuidString + ".png", name: ""), isNew: true)
                } label: {
                    if app.isWritingPersona { ProgressView() } else { Image(systemName: "plus") }
                }
                .disabled(app.isWritingPersona)
                .accessibilityLabel(Text("Nueva persona"))
            }
        }
        .overlay {
            if personas.isEmpty {
                if search.isEmpty { ContentUnavailableView("Personas", systemImage: "person.2") }
                else { ContentUnavailableView.search(text: search) }
            }
        }
        .sheet(item: $editor) { target in
            PersonaEditorSheet(app: app, persona: target.persona, isNew: target.isNew) { saved in
                if target.isNew {
                    if let chat { chat.selectPersona(saved.avatar) } else { app.selectPersona(saved.avatar) }
                }
                chat?.refreshPersonaDisplay()
            }
        }
        .confirmationDialog("¿Borrar «\(deleting?.name ?? "")»?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Borrar persona", role: .destructive) {
                guard let persona = deleting else { return }
                deleting = nil
                Task {
                    do { try await app.deletePersona(persona.avatar); chat?.activatePersona() }
                    catch { errorMessage = error.localizedDescription }
                }
            }
            Button("Cancelar", role: .cancel) { deleting = nil }
        }
        .alert("Error", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
    }

    private func row(_ persona: Persona) -> some View {
        HStack(spacing: 12) {
            Avatar(url: app.personaAvatarURL(persona.avatar), size: 48, revision: app.personaAvatarRevision(persona.avatar))
            VStack(alignment: .leading, spacing: 3) {
                Text(persona.name).foregroundStyle(.primary)
                if !persona.title.isEmpty { Text(persona.title).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            if app.personaLibrary.defaultAvatar == persona.avatar {
                Image(systemName: "star.fill").foregroundStyle(.secondary).accessibilityLabel(Text("Predeterminada"))
            }
            if chat?.metadataValue("persona") == .string(persona.avatar) {
                Image(systemName: "pin.fill").foregroundStyle(.secondary).accessibilityLabel(Text("Fijada a este chat"))
            }
            if app.personaLibrary.selectedAvatar == persona.avatar { Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityHidden(true) }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(app.personaLibrary.selectedAvatar == persona.avatar ? "Seleccionada" : ""))
    }

    @ViewBuilder private func actions(_ persona: Persona) -> some View {
        Button("Editar", systemImage: "pencil") { editor = PersonaEditorTarget(persona: persona) }
        Button(app.personaLibrary.defaultAvatar == persona.avatar ? "Quitar predeterminada" : "Predeterminada", systemImage: "star") {
            app.toggleDefaultPersona(persona.avatar)
        }
        if let chat {
            Button(chat.metadataValue("persona") == .string(persona.avatar) ? "Desfijar del chat" : "Fijar al chat", systemImage: "pin") {
                if chat.metadataValue("persona") == .string(persona.avatar) { chat.setPersonaLock(false) }
                else { chat.selectPersona(persona.avatar); chat.setPersonaLock(true) }
            }
            .disabled(chat.isGenerating)
            let connected = app.personaLibrary.connectedAvatars(to: chat.character.avatar).contains(persona.avatar)
            Button(connected ? "Desvincular del personaje" : "Vincular al personaje", systemImage: "person.crop.rectangle") {
                app.setPersonaConnection(persona.avatar, character: chat.character.avatar, enabled: !connected)
            }
        }
        Button("Borrar", systemImage: "trash", role: .destructive) { deleting = persona }
    }

    private func powerFlag(_ key: String) -> Binding<Bool> {
        Binding(get: { (app.settings["power_user"]?[key]).isTruthy }, set: { value in app.updatePowerUser { $0[key] = .bool(value) } })
    }
}

private struct PersonaEditorTarget: Identifiable {
    let persona: Persona
    var isNew = false
    var id: String { persona.avatar }
}
