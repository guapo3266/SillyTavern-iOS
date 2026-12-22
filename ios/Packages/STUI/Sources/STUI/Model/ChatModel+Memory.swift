import Foundation
import Observation
import STCore
import STPlatform

// ChatModel: Summarize and Data Bank / vector retrieval.

@MainActor
extension ChatModel {
    // MARK: - Summarize

    func maybeAutoSummarize(atMessageIndex checkpointIndex: Int, connection: GenerationConnection) async {
        // Another chat may have changed the active connection while this one
        // replied, or replaced this model's chat during its post-generation hook.
        guard !Task.isCancelled, chatName == connection.chatID,
              app.reloadGeneration == openedAtReload else { return }
        let rootSettings = effectiveRootSettings(for: connection)
        let settings = SummarizeSettings(settings: rootSettings)
        guard SummarizeLibrary.shouldAutoSummarize(chat: file.messages, settings: settings) else { return }
        await runSummarize(quiet: false, isAutomatic: true, checkpointIndex: checkpointIndex, connection: connection)
    }

    @discardableResult
    public func runSummarize(
        customText: String? = nil,
        quiet: Bool = false,
        promptOverride: String? = nil,
        isAutomatic: Bool = false,
        checkpointIndex: Int? = nil
    ) async -> String? {
        guard !isSummarizing, let connection = generationConnection(reportValidationError: !isAutomatic) else { return nil }
        return await runSummarize(
            customText: customText, quiet: quiet, promptOverride: promptOverride, isAutomatic: isAutomatic,
            checkpointIndex: checkpointIndex, connection: connection
        )
    }

    @discardableResult
    private func runSummarize(
        customText: String? = nil,
        quiet: Bool,
        promptOverride: String? = nil,
        isAutomatic: Bool,
        checkpointIndex: Int?,
        connection: GenerationConnection
    ) async -> String? {
        guard !isSummarizing, chatName == connection.chatID, app.reloadGeneration == openedAtReload else { return nil }
        isSummarizing = true
        let time = BackgroundTime("Summary")
        defer {
            isSummarizing = false
            time.end()
        }
        let rootSettings = effectiveRootSettings(for: connection)
        let chatSettings = connection.settings

        var memSettings = SummarizeSettings(settings: rootSettings)
        if let promptOverride, !jsTrim(promptOverride).isEmpty {
            memSettings.prompt = promptOverride
        }

        let turns: [ChatTurn]
        if let customText, !jsTrim(customText).isEmpty {
            let sysPrompt = jsTrim(memSettings.prompt).isEmpty ? SummarizeSettings.defaultPrompt : memSettings.prompt
            let resolvedSys = substituteMacros(
                sysPrompt.replacingOccurrences(of: "{{words}}", with: String(max(1, memSettings.maxWords)), options: .caseInsensitive),
                settings: rootSettings,
                chatSettings: chatSettings
            )
            var explicitTurns: [ChatTurn] = []
            if !jsTrim(resolvedSys).isEmpty {
                explicitTurns.append(ChatTurn(role: .system, content: jsTrim(resolvedSys)))
            }
            explicitTurns.append(ChatTurn(role: .user, content: substituteMacros(customText, settings: rootSettings, chatSettings: chatSettings)))
            turns = explicitTurns
        } else {
            let existingSummary = SummarizeLibrary.currentSummary(in: file.metadata, chat: file.messages)
            turns = SummarizeLibrary.buildSummarizationMessages(
                chat: file.messages,
                existingSummary: existingSummary,
                settings: memSettings,
                substitute: { self.substituteMacros($0, settings: rootSettings, chatSettings: chatSettings) },
                maxContextTokens: max(512, chatSettings.maxContext - chatSettings.maxTokens)
            )
        }
        guard !turns.isEmpty else { return nil }

        let request = ChatGenerationRequest(
            messages: turns,
            model: connection.model,
            temperature: chatSettings.temperature,
            maxTokens: memSettings.overrideResponseLength > 0 ? memSettings.overrideResponseLength : nil,
            stream: false
        )
        let spec: HTTPRequestSpec
        do {
            spec = try connection.wire.makeRequest(request, apiKey: connection.apiKey)
        } catch {
            if !isAutomatic { errorMessage = error.localizedDescription }
            return nil
        }

        do {
            let result = try await app.client.complete(spec, source: chatSettings.source)
            let cleaned = SummarizeLibrary.cleanSummarizedResponse(result.text)
            guard !cleaned.isEmpty else {
                if !isAutomatic { errorMessage = SummarizeSheet.emptyMessage }
                return nil
            }
            if !quiet, chatName == connection.chatID, app.reloadGeneration == openedAtReload {
                var metadata = file.metadata
                if customText == nil {
                    var messages = file.messages
                    let targetIndex = checkpointIndex.flatMap { messages.indices.contains($0) ? $0 : nil }
                    SummarizeLibrary.recordSummary(cleaned, in: &metadata, chat: &messages, atMessageIndex: targetIndex)
                    file.messages = messages
                } else {
                    SummarizeLibrary.setSummary(cleaned, in: &metadata)
                }
                file.metadata = metadata
                save()
            }
            return cleaned
        } catch {
            if !isAutomatic { errorMessage = error.localizedDescription }
            return nil
        }
    }

    // MARK: - Vectors & Data Bank RAG

    func buildVectorPrompts(
        for chat: [ChatMessage],
        character: TavernCharacter,
        metadata: JSONObject,
        vectorSettings: VectorSettings,
        settings: JSONObject,
        chatSettings: ChatCompletionSettings
    ) async -> (chatPrompt: ExtensionPrompt?, dataBankPrompt: ExtensionPrompt?) {
        guard vectorSettings.enabled, let store = app.store else { return (nil, nil) }
        let queryText = VectorIndex.buildQueryText(from: chat, scanDepth: vectorSettings.scan)
        guard !queryText.isEmpty else { return (nil, nil) }

        let credentials = app.resolvedEmbeddingCredentials(for: vectorSettings, chatSettings: chatSettings)
        var dataBankPrompt: ExtensionPrompt?
        var chatPrompt: ExtensionPrompt?

        do {
            if vectorSettings.includeDataBank {
                dataBankPrompt = try await queryDataBankVectorPrompt(
                    queryText: queryText,
                    character: character,
                    metadata: metadata,
                    vectorSettings: vectorSettings,
                    settings: settings,
                    store: store,
                    credentials: credentials
                )
            }
            if vectorSettings.includeChat || vectorSettings.includeWorldInfo {
                chatPrompt = try await queryChatAndWorldVectorPrompt(
                    queryText: queryText,
                    chat: chat,
                    character: character,
                    metadata: metadata,
                    vectorSettings: vectorSettings,
                    settings: settings,
                    store: store,
                    credentials: credentials
                )
            }
        } catch {
            if vectorSettings.isOpenAISource {
                scriptBanner = STScriptEcho(text: error.localizedDescription, severity: "warning")
            }
        }
        return (chatPrompt, dataBankPrompt)
    }

    func queryDataBankVectorPrompt(
        queryText: String,
        character: TavernCharacter,
        metadata: JSONObject,
        vectorSettings: VectorSettings,
        settings: JSONObject,
        store: DataStore,
        credentials: (baseURL: URL?, apiKey: String?)
    ) async throws -> ExtensionPrompt? {
        let activeItems = DataBankLibrary.activeAttachments(settings: settings, character: character, chatMetadata: metadata)
            .map(\.attachment)
        guard !activeItems.isEmpty else { return nil }

        let sources: [(id: String, name: String, text: String)] = await Task.detached(priority: .userInitiated) {
            var loaded: [(id: String, name: String, text: String)] = []
            for item in activeItems {
                if let text = try? store.readDataBankText(for: item),
                   !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    loaded.append((item.url, item.name, text))
                }
            }
            return loaded
        }.value
        guard !sources.isEmpty else { return nil }

        let saved = await Task.detached(priority: .userInitiated) {
            store.loadVectorCollection(id: VectorIndex.dataBankCollectionID)
        }.value
        let existingChatChunks = (saved?.chunks ?? []).filter { $0.sourceID.hasPrefix("chat#") }
        let existingDBChunks = (saved?.chunks ?? []).filter { !$0.sourceID.hasPrefix("chat#") }
        let cachedDBCollection = saved.map { VectorCollection(id: $0.id, model: $0.model, chunks: existingDBChunks, updatedAt: $0.updatedAt) }

        let (collection, changed) = try await reconcileVectorCollection(
            id: VectorIndex.dataBankCollectionID,
            sources: sources,
            cached: cachedDBCollection,
            settings: vectorSettings,
            credentials: credentials
        )
        if changed {
            var toPersist = collection
            if vectorSettings.includeChat, !existingChatChunks.isEmpty {
                toPersist.chunks.append(contentsOf: existingChatChunks)
            }
            let snapshot = toPersist
            try? await Task.detached(priority: .userInitiated) {
                try store.saveVectorCollection(snapshot)
            }.value
        }

        let results = try await app.embeddings.searchCollection(
            collection,
            queryText: queryText,
            settings: vectorSettings,
            baseURL: credentials.baseURL,
            apiKey: credentials.apiKey
        )
        return VectorIndex.buildExtensionPrompt(results: results, settings: vectorSettings, includeSourceNames: true)
    }

    func queryChatAndWorldVectorPrompt(
        queryText: String,
        chat: [ChatMessage],
        character: TavernCharacter,
        metadata: JSONObject,
        vectorSettings: VectorSettings,
        settings: JSONObject,
        store: DataStore,
        credentials: (baseURL: URL?, apiKey: String?)
    ) async throws -> ExtensionPrompt? {
        var sources: [(id: String, name: String, text: String)] = []

        if vectorSettings.includeChat {
            let nonSystem = chat.enumerated().filter { !$0.element.isSystem }
            let retain = max(1, vectorSettings.scan)
            let older = nonSystem.dropLast(min(nonSystem.count, retain))
            for (index, msg) in older {
                let trimmed = msg.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let speaker = msg.name.isEmpty ? (msg.isUser ? "Usuario" : "Asistente") : msg.name
                sources.append(("chat#\(index)", speaker, trimmed))
            }
        }

        if vectorSettings.includeWorldInfo {
            let worldSettings = WorldInfoSettings(settings: settings)
            let persona = PersonaSettings(settings: settings)
            let loreCharacters = (isGroup && !groupMembers.isEmpty) ? groupMembers : [character]
            var characterWorlds: [String] = []
            for member in loreCharacters {
                if let world = member.world, !world.isEmpty, !characterWorlds.contains(world) {
                    characterWorlds.append(world)
                }
                for extra in worldSettings.characterLore[GenerationPlanner.fileName(of: member.avatar)] ?? [] where !characterWorlds.contains(extra) {
                    characterWorlds.append(extra)
                }
            }
            let resolvedCharacterWorlds = characterWorlds
            let chatWorld = metadata["world_info"]?.stringValue
            let resolvedChatWorld = chatWorld?.isEmpty == true ? nil : chatWorld
            let personaLorebook = persona.lorebook.isEmpty ? nil : persona.lorebook
            let worldSources: [(id: String, name: String, text: String)] = await Task.detached(priority: .userInitiated) {
                let entries = WorldInfoLibrary.sortedEntries(
                    settings: worldSettings,
                    characterWorlds: resolvedCharacterWorlds,
                    chatWorld: resolvedChatWorld,
                    personaWorld: personaLorebook,
                    load: { try? store.loadWorld(named: $0) }
                )
                var mapped: [(id: String, name: String, text: String)] = []
                for (idx, entry) in entries.enumerated() where !entry.isDisabled {
                    let trimmed = entry.content.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { continue }
                    let label = entry.comment.isEmpty ? entry.world : entry.comment
                    mapped.append(("wi#\(entry.uid.jsString)#\(idx)", label, trimmed))
                }
                return mapped
            }.value
            sources.append(contentsOf: worldSources)
        }

        guard !sources.isEmpty else { return nil }
        let collectionID = "memory_\(STFormat.sanitizeFileName(chatName))"
        let cached = await Task.detached(priority: .userInitiated) {
            store.loadVectorCollection(id: collectionID)
        }.value
        let (collection, changed) = try await reconcileVectorCollection(
            id: collectionID,
            sources: sources,
            cached: cached,
            settings: vectorSettings,
            credentials: credentials
        )
        if changed {
            try? await Task.detached(priority: .userInitiated) {
                try store.saveVectorCollection(collection)
            }.value
        }

        let results = try await app.embeddings.searchCollection(
            collection,
            queryText: queryText,
            settings: vectorSettings,
            baseURL: credentials.baseURL,
            apiKey: credentials.apiKey
        )
        return VectorIndex.buildExtensionPrompt(results: results, settings: vectorSettings, includeSourceNames: true)
    }

    func reconcileVectorCollection(
        id: String,
        sources: [(id: String, name: String, text: String)],
        cached: VectorCollection?,
        settings: VectorSettings,
        credentials: (baseURL: URL?, apiKey: String?)
    ) async throws -> (collection: VectorCollection, changed: Bool) {
        let modelCompatible: Bool = {
            guard let cached, !cached.chunks.isEmpty else { return false }
            if settings.isOpenAISource {
                let resolved = settings.model.trimmingCharacters(in: .whitespacesAndNewlines)
                let expected = resolved.isEmpty ? VectorSettings.defaultModel : resolved
                return cached.model == "openai:\(expected)"
            }
            return cached.model.hasPrefix("local")
        }()

        guard modelCompatible, let cached else {
            let built = try await app.embeddings.buildCollection(
                id: id,
                sources: sources,
                settings: settings,
                baseURL: credentials.baseURL,
                apiKey: credentials.apiKey
            )
            return (built, true)
        }

        var cachedByHash: [Int64: [Double]] = [:]
        for chunk in cached.chunks where !chunk.vector.isEmpty {
            cachedByHash[chunk.hash] = chunk.vector
        }
        let existingDimension = cached.chunks.first(where: { !$0.vector.isEmpty })?.vector.count
        let forceHash = cached.model.hasPrefix("local:hash-")

        var assembled: [VectorChunk] = []
        var missingIndices: [Int] = []
        var missingTexts: [String] = []
        var globalIndex = 0

        for source in sources {
            for slice in VectorIndex.chunkText(source.text, chunkSize: settings.chunkSize, overlap: settings.chunkOverlap) {
                let hash = STHash.stringHash(slice)
                if let cachedVector = cachedByHash[hash],
                   existingDimension == nil || cachedVector.count == existingDimension {
                    assembled.append(VectorChunk(index: globalIndex, sourceID: source.id, sourceName: source.name, text: slice, vector: cachedVector))
                } else {
                    missingIndices.append(assembled.count)
                    missingTexts.append(slice)
                    assembled.append(VectorChunk(index: globalIndex, sourceID: source.id, sourceName: source.name, text: slice, vector: []))
                }
                globalIndex += 1
            }
        }

        var finalModel = cached.model
        var changed = assembled.count != cached.chunks.count
        if !missingTexts.isEmpty {
            let (vectors, modelID) = try await app.embeddings.embed(
                missingTexts,
                settings: settings,
                baseURL: credentials.baseURL,
                apiKey: credentials.apiKey,
                preferredDimension: existingDimension,
                forceHashFallback: forceHash
            )
            for (offset, targetIdx) in missingIndices.enumerated() where vectors.indices.contains(offset) {
                assembled[targetIdx].vector = vectors[offset]
            }
            if cached.chunks.isEmpty { finalModel = modelID }
            changed = true
        }

        return (VectorCollection(id: id, model: finalModel, chunks: assembled), changed)
    }
}
