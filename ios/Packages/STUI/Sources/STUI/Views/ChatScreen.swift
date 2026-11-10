import STCore
import SwiftUI
import UIKit

/// A chat: messages, swipes, reasoning and the composer.
struct ChatScreen: View {
    @Bindable var model: ChatModel
    @State private var editingIndex: Int?
    @State private var editText = ""
    @State private var showsChats = false
    @State private var showsNote = false
    @State private var showsCharacter = false
    @State private var showsPersonas = false

    var body: some View {
        let messages = model.messages
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(messages.indices, id: \.self) { index in
                    // Retiring rows may render after a failed stream removes
                    // its placeholder. Read the row's snapshot, not a live index.
                    MessageRow(model: model, index: index, message: messages[index]) {
                        guard model.messages.indices.contains(index) else { return }
                        editText = model.messages[index].text
                        editingIndex = index
                    }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 12)
        }
        .defaultScrollAnchor(.bottom)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            Composer(model: model)
        }
        .navigationTitle(model.character.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { showsPersonas = true } label: {
                    Avatar(url: model.app.personaAvatarURL(model.personaAvatar), size: 28,
                           revision: model.app.personaAvatarRevision(model.personaAvatar))
                }
                .accessibilityLabel(Text("Persona"))
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Nuevo chat", systemImage: "square.and.pencil") { model.startNewChat() }
                    Button("Chats", systemImage: "bubble.left.and.bubble.right") { showsChats = true }
                    Button("Nota del autor", systemImage: "note.text") { showsNote = true }
                    Button("Editar personaje", systemImage: "person.crop.rectangle") { showsCharacter = true }
                        .disabled(model.isGenerating || model.app.isWritingCharacter)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel(Text("Chat"))
            }
        }
        .sheet(isPresented: $showsChats) {
            ChatListSheet(model: model)
        }
        .sheet(isPresented: $showsNote) {
            AuthorsNoteSheet(model: model)
        }
        .sheet(isPresented: $showsCharacter) {
            CharacterEditorSheet(app: model.app, character: model.character) { model.updateCharacter($0) }
        }
        .sheet(isPresented: $showsPersonas) {
            NavigationStack { PersonasScreen(app: model.app, chat: model) { showsPersonas = false } }
        }
        .confirmationDialog("Persona", isPresented: Binding(get: { !model.personaChoices.isEmpty }, set: { if !$0 { model.personaChoices = [] } }), titleVisibility: .visible) {
            ForEach(model.personaChoices, id: \.self) { avatar in
                Button(model.app.personas.first { $0.avatar == avatar }?.name ?? avatar) { model.selectPersona(avatar) }
            }
            Button("Cancelar", role: .cancel) { model.personaChoices = [] }
        }
        .sheet(isPresented: Binding(get: { editingIndex != nil }, set: { if !$0 { editingIndex = nil } })) {
            NavigationStack {
                TextEditor(text: $editText)
                    .padding(.horizontal)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button { editingIndex = nil } label: { Image(systemName: "xmark") }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button {
                                if let index = editingIndex { model.edit(at: index, text: editText) }
                                editingIndex = nil
                            } label: { Image(systemName: "checkmark") }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        }
        .alert(Text("Error"), isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}

/// One message. Replies sit on the background with the character's picture;
/// the user's own messages are bubbles on the right.
struct MessageRow: View {
    let model: ChatModel
    let index: Int
    let message: ChatMessage
    let onEdit: () -> Void

    private var isLast: Bool { index == model.messages.count - 1 }
    private var isStreaming: Bool { model.streamingIndex == index }

    var body: some View {
        if message.isUser {
            HStack(alignment: .bottom) {
                Spacer(minLength: 48)
                Text(MessageStyle.attributed(model.displayText(at: index)))
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.tint.opacity(0.18), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .contextMenu { menu }
                Avatar(url: model.app.personaAvatarURL(model.messagePersonaAvatar(message)), size: 28,
                       revision: model.app.personaAvatarRevision(model.messagePersonaAvatar(message)))
            }
        } else {
            HStack(alignment: .top, spacing: 10) {
                Avatar(url: model.app.avatarURL(for: model.character), size: 32, revision: model.app.avatarRevisions[model.character.avatar, default: 0])
                VStack(alignment: .leading, spacing: 8) {
                    ReasoningBlock(message: message, isThinking: isStreaming && model.reasoningPhase == .thinking)
                    if isStreaming, message.text.isEmpty || message.text == "..." {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(MessageStyle.attributed(model.displayText(at: index)))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if isLast, !model.isGenerating {
                        SwipeBar(model: model, message: message, index: index)
                    }
                }
            }
            .contextMenu { menu }
        }
    }

    @ViewBuilder private var menu: some View {
        Button("Copiar", systemImage: "doc.on.doc") { UIPasteboard.general.string = message.text }
        Button("Editar", systemImage: "pencil", action: onEdit)
        if isLast, !message.isUser {
            Button("Regenerar", systemImage: "arrow.clockwise") { model.regenerate() }
            Button("Continuar", systemImage: "text.append") { model.continueLast() }
        }
        Button("Borrar", systemImage: "trash", role: .destructive) { model.delete(at: index) }
    }
}

/// Reasoning, folded away: a pulsing symbol while thinking, its text on tap.
struct ReasoningBlock: View {
    let message: ChatMessage
    let isThinking: Bool
    @State private var expanded = false

    private var reasoning: String { message.extra["reasoning"]?.stringValue ?? "" }
    private var seconds: Int? {
        guard let duration = message.extra["reasoning_duration"]?.doubleValue, duration > 0 else { return nil }
        return Int((duration / 1000).rounded())
    }

    var body: some View {
        if isThinking || !reasoning.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    withAnimation(.snappy) { expanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "brain")
                            .symbolEffect(.pulse, isActive: isThinking)
                        if let seconds {
                            Text("\(seconds) s").monospacedDigit()
                        }
                        Image(systemName: "chevron.right")
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                            .imageScale(.small)
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Razonamiento"))
                if expanded {
                    Text(reasoning)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        }
    }
}

/// Swipes of the last reply: previous, position, next (next past the end generates).
struct SwipeBar: View {
    let model: ChatModel
    let message: ChatMessage
    let index: Int

    var body: some View {
        let count = message.swipes?.count ?? 1
        let current = (message.swipeID ?? 0) + 1
        if count > 1 || index > 0 {
            HStack(spacing: 14) {
                Button { model.swipe(forward: false) } label: { Image(systemName: "chevron.left") }
                    .disabled(current <= 1)
                if count > 1 {
                    Text("\(current)/\(count)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Button { model.swipe(forward: true) } label: { Image(systemName: "chevron.right") }
                    .disabled(index == 0 && current >= count)
            }
            .font(.footnote)
            .buttonStyle(.borderless)
        }
    }
}

/// The input bar: actions, text, send or stop.
struct Composer: View {
    @Bindable var model: ChatModel
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            Menu {
                Button("Continuar", systemImage: "text.append") { model.continueLast() }
                Button("Hablar por mí", systemImage: "person.wave.2") { model.impersonate() }
                Button("Regenerar", systemImage: "arrow.clockwise") { model.regenerate() }
            } label: {
                Image(systemName: "plus")
                    .font(.title3)
                    .frame(width: 36, height: 36)
            }
            .disabled(model.isGenerating)

            TextField("", text: $model.draft, axis: .vertical)
                .accessibilityLabel(Text("Mensaje"))
                .accessibilityIdentifier("chat.composer")
                .lineLimit(1...6)
                .focused($focused)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 20, style: .continuous))

            Button {
                if model.isGenerating {
                    model.stop()
                } else {
                    model.send()
                }
            } label: {
                Image(systemName: model.isGenerating ? "stop.circle.fill" : "arrow.up.circle.fill")
                    .font(.system(size: 32))
                    .symbolRenderingMode(.hierarchical)
            }
            .accessibilityLabel(Text(model.isGenerating ? "Detener" : "Enviar"))
            .accessibilityIdentifier("chat.send")
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

/// The character's chats, newest first.
struct ChatListSheet: View {
    let model: ChatModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(model.chatList()) { info in
                Button {
                    model.open(info)
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(info.fileID)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(info.fileID == model.chatName ? Color.accentColor : .primary)
                        Text(info.lastMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        model.startNewChat()
                        dismiss()
                    } label: { Image(systemName: "square.and.pencil") }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
