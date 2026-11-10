import Foundation
import Observation
import STCore
import STPlatform

/// State of the phase-0 walking skeleton: one in-memory conversation streamed
/// straight from the provider. It exists to prove the build, sideload, networking
/// and Keychain chain end to end; the real chat engine replaces it in later phases.
@MainActor
@Observable
public final class SkeletonChatModel {
    public struct Bubble: Identifiable, Equatable, Sendable {
        public let id: UUID
        public var role: ChatRole
        public var text: String
        public var reasoning: String
    }

    public private(set) var bubbles: [Bubble] = []
    public var draft: String = ""
    public private(set) var isGenerating: Bool = false
    /// Failure of the last generation, shown as an alert over the chat.
    public var errorMessage: String?

    public var connection: SkeletonConnection
    public var apiKey: String
    public private(set) var availableModels: [String] = []
    public private(set) var isLoadingModels: Bool = false
    /// Failure while editing the connection, shown inline in the settings sheet.
    public var settingsError: String?

    @ObservationIgnored private let secrets = KeychainSecretStore()
    @ObservationIgnored private let client = ChatHTTPClient()
    @ObservationIgnored private var generation: Task<Void, Never>?
    /// Stays the same for the whole conversation and changes when a new one starts.
    @ObservationIgnored private var sessionID = UUID().uuidString

    /// What was found in the data folder, shown in the connection sheet until the real
    /// screens exist.
    public private(set) var dataSummary = "Preparando la carpeta de datos…"

    public init() {
        let stored = SkeletonConnection.load()
        connection = stored
        apiKey = (try? KeychainSecretStore().read(stored.provider.secretKey)) ?? ""
        Task {
            await prepareData()
        }
    }

    private func prepareData() async {
        let result = await Task.detached(priority: .utility) { () -> String in
            do {
                let store = try AppDataBootstrap.prepare()
                let loaded = store.loadCharacters()
                let chatCount = loaded.characters.reduce(0) { total, character in
                    total + store.listChats(avatar: character.avatar).count
                }
                var summary = "\(loaded.characters.count) personajes, \(chatCount) chats, "
                    + "\(store.worldNames().count) lorebooks, \(store.names(in: .chatCompletionPresets).count) presets"
                if !loaded.failures.isEmpty {
                    summary += ". No se pudieron leer: " + loaded.failures.map(\.avatar).joined(separator: ", ")
                }
                return summary
            } catch {
                return "Error al preparar los datos: \(error.localizedDescription)"
            }
        }.value
        dataSummary = result
    }

    public var canSend: Bool {
        !isGenerating && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: Chat

    public func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isGenerating else {
            return
        }
        draft = ""
        bubbles.append(Bubble(id: UUID(), role: .user, text: text, reasoning: ""))
        generate()
    }

    public func stop() {
        generation?.cancel()
    }

    public func clear() {
        stop()
        bubbles.removeAll()
        sessionID = UUID().uuidString
    }

    private func generate() {
        guard let wire = connection.makeWire(sessionID: sessionID) else {
            errorMessage = "La URL base no es válida. Revísala en Conexión."
            return
        }
        guard !connection.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "Falta elegir un modelo en Conexión."
            return
        }

        var turns: [ChatTurn] = []
        let systemPrompt = connection.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !systemPrompt.isEmpty {
            turns.append(ChatTurn(role: .system, content: systemPrompt))
        }
        turns += bubbles.map { ChatTurn(role: $0.role, content: $0.text) }

        let showReasoning = connection.showReasoning
        let request = ChatGenerationRequest(
            messages: turns,
            model: connection.model.trimmingCharacters(in: .whitespacesAndNewlines),
            stream: true,
            includeReasoning: showReasoning
        )

        let spec: HTTPRequestSpec
        do {
            spec = try wire.makeRequest(request, apiKey: apiKey)
        } catch {
            errorMessage = error.localizedDescription
            return
        }

        let replyID = UUID()
        bubbles.append(Bubble(id: replyID, role: .assistant, text: "", reasoning: ""))
        isGenerating = true
        errorMessage = nil

        let stream = client.stream(spec, wire: wire)
        generation = Task { [weak self] in
            // Tokens can arrive far faster than the screen refreshes. Collect them and
            // publish at most once per frame-ish interval so the UI never falls behind.
            var pending = ChatStreamDelta()
            var lastFlush = ContinuousClock.now
            do {
                for try await delta in stream {
                    pending.content += delta.content
                    if showReasoning {
                        pending.reasoning += delta.reasoning
                    }
                    let now = ContinuousClock.now
                    if lastFlush.duration(to: now) >= .milliseconds(33) {
                        self?.append(pending, to: replyID)
                        pending = ChatStreamDelta()
                        lastFlush = now
                    }
                }
            } catch {
                if !Task.isCancelled {
                    self?.errorMessage = error.localizedDescription
                }
            }
            self?.append(pending, to: replyID)
            self?.finishGeneration(of: replyID)
        }
    }

    private func append(_ delta: ChatStreamDelta, to id: UUID) {
        guard !delta.content.isEmpty || !delta.reasoning.isEmpty,
              let index = bubbles.lastIndex(where: { $0.id == id }) else {
            return
        }
        bubbles[index].text += delta.content
        bubbles[index].reasoning += delta.reasoning
    }

    private func finishGeneration(of id: UUID) {
        if let index = bubbles.lastIndex(where: { $0.id == id }),
           bubbles[index].text.isEmpty, bubbles[index].reasoning.isEmpty {
            bubbles.remove(at: index) // nothing arrived: do not leave an empty reply behind
        }
        isGenerating = false
        generation = nil
    }

    // MARK: Connection

    /// Called after the provider picker changed `connection.provider`.
    public func providerChanged(from oldProvider: SkeletonConnection.Provider, to newProvider: SkeletonConnection.Provider) {
        saveKey(apiKey, for: oldProvider)
        // The picker already wrote the new provider; `select` additionally remembers
        // the endpoint being left and restores the one of the new provider.
        connection.select(newProvider, leaving: oldProvider)
        apiKey = (try? secrets.read(newProvider.secretKey)) ?? ""
        availableModels = []
        settingsError = nil
    }

    public func loadModels() async {
        guard let wire = connection.makeWire(sessionID: sessionID) else {
            settingsError = "La URL base no es válida."
            return
        }
        isLoadingModels = true
        settingsError = nil
        defer { isLoadingModels = false }
        do {
            let models = try await client.models(wire: wire, apiKey: apiKey)
            availableModels = models
            if connection.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let first = models.first {
                connection.model = first
            }
            if models.isEmpty {
                settingsError = "El servidor no devolvió ningún modelo."
            }
        } catch {
            settingsError = error.localizedDescription
        }
    }

    /// Saves the connection and the API key of the current provider.
    public func persist() {
        connection.save()
        saveKey(apiKey, for: connection.provider)
    }

    private func saveKey(_ key: String, for provider: SkeletonConnection.Provider) {
        do {
            try secrets.write(key.trimmingCharacters(in: .whitespacesAndNewlines), for: provider.secretKey)
        } catch {
            settingsError = error.localizedDescription
        }
    }
}
