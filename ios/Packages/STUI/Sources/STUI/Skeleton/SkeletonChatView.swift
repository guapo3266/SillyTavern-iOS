import SwiftUI
import STCore

/// Phase-0 walking skeleton: a single streamed conversation.
public struct SkeletonChatView: View {
    @State private var model = SkeletonChatModel()
    @State private var isShowingSettings = false
    @State private var isShowingError = false
    @FocusState private var isComposerFocused: Bool

    public init() {}

    public var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(model.bubbles) { bubble in
                        BubbleRow(bubble: bubble)
                    }
                }
                .padding()
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .overlay {
                if model.bubbles.isEmpty {
                    ContentUnavailableView(
                        "Sin mensajes",
                        systemImage: "bubble.left.and.bubble.right",
                        description: Text("Configura la conexión y escribe para empezar.")
                    )
                }
            }
            .safeAreaInset(edge: .bottom) {
                composer
            }
            .navigationTitle("SillyTavern")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Nuevo chat", systemImage: "square.and.pencil") {
                        model.clear()
                    }
                    .disabled(model.bubbles.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Conexión", systemImage: "gearshape") {
                        isShowingSettings = true
                    }
                }
            }
            .sheet(isPresented: $isShowingSettings) {
                SkeletonSettingsView(model: model)
            }
            .onChange(of: model.errorMessage) { _, message in
                isShowingError = message != nil
            }
            .alert("No se pudo generar", isPresented: $isShowingError) {
                Button("OK", role: .cancel) {
                    model.errorMessage = nil
                }
            } message: {
                Text(model.errorMessage ?? "")
            }
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Mensaje", text: $model.draft, axis: .vertical)
                .lineLimit(1...6)
                .focused($isComposerFocused)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: .rect(cornerRadius: 20))

            Button {
                if model.isGenerating {
                    model.stop()
                } else {
                    model.send()
                }
            } label: {
                Image(systemName: model.isGenerating ? "stop.fill" : "arrow.up")
                    .font(.headline)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.circle)
            .disabled(!model.isGenerating && !model.canSend)
            .accessibilityLabel(model.isGenerating ? "Detener" : "Enviar")
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

private struct BubbleRow: View {
    let bubble: SkeletonChatModel.Bubble

    private var isUser: Bool {
        bubble.role == .user
    }

    var body: some View {
        HStack(alignment: .top) {
            if isUser {
                Spacer(minLength: 48)
            }

            VStack(alignment: .leading, spacing: 8) {
                if !bubble.reasoning.isEmpty {
                    DisclosureGroup("Razonamiento") {
                        Text(bubble.reasoning)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .font(.footnote)
                }

                if !bubble.text.isEmpty {
                    Text(bubble.text)
                        .textSelection(.enabled)
                } else if bubble.reasoning.isEmpty {
                    ProgressView()
                }
            }
            .padding(12)
            .background(
                isUser ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.14),
                in: .rect(cornerRadius: 16)
            )

            if !isUser {
                Spacer(minLength: 48)
            }
        }
    }
}
