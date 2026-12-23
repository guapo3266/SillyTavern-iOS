import Foundation
import Testing
@testable import STCore

@Suite("Data Bank scoping, Vector settings, chunking, hybrid search, and collection storage")
struct VectorAndDataBankTests {
    private func makeTempStore() throws -> (DataStore, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("stcore-vectors-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = DataStore(root: root)
        try store.directories.createMissing()
        return (store, root)
    }

    @Test func dataBankGlobalCharacterAndChatCRUD() {
        var settings = JSONObject()
        let globalDoc = DataBankAttachment(url: "user/files/lore.txt", name: "lore.txt", size: 120, created: 1000)
        DataBankLibrary.addGlobalAttachment(globalDoc, in: &settings)

        #expect(DataBankLibrary.globalAttachments(in: settings).count == 1)
        #expect(settings["extension_settings"]?["databank"]?.arrayValue?.count == 1)
        #expect(settings["extension_settings"]?["attachments"]?.arrayValue?.count == 1)

        // SillyTavern upstream compatibility: reading `extension_settings.attachments` when `databank` is absent.
        let upstreamSettings: JSONObject = [
            "extension_settings": [
                "attachments": [
                    ["url": "user/files/st.txt", "name": "st.txt", "size": 42, "created": 500],
                ],
            ],
        ]
        let upstreamDocs = DataBankLibrary.globalAttachments(in: upstreamSettings)
        #expect(upstreamDocs.map(\.url) == ["user/files/st.txt"])

        // Character scope stored in `data.extensions.files` and emitted in character save form.
        let baseCard: JSONObject = [
            "name": "Seraphina",
            "data": [
                "name": "Seraphina",
                "extensions": [
                    "keepMe": true,
                ],
            ],
        ]
        let character = TavernCharacter(avatar: "Seraphina.png", card: baseCard, rawJSON: "{}")
        let charDoc = DataBankAttachment(url: "user/files/bio.txt", name: "bio.txt", size: 80, created: 2000)
        var card = character.card
        card.setValue(.array([.object(charDoc.toJSON())]), atPath: "data.extensions.files")
        let updatedCharacter = TavernCharacter(avatar: character.avatar, card: card, rawJSON: "{}")

        let readBack = DataBankLibrary.characterAttachments(from: updatedCharacter)
        #expect(readBack.map(\.url) == ["user/files/bio.txt"])
        #expect(updatedCharacter.card["data"]?["extensions"]?["keepMe"]?.boolValue == true)

        let form = DataBankLibrary.characterForm(for: updatedCharacter, attachments: [charDoc])
        let extString = form["extensions"]?.stringValue ?? ""
        #expect(extString.contains("user/files/bio.txt"))

        // Dotted avatar filenames like `Seraphina.png` stay under `character_attachments["Seraphina.png"]`.
        DataBankLibrary.syncCharacterAttachmentsSetting([charDoc], forAvatar: "Seraphina.png", in: &settings)
        #expect(settings["extension_settings"]?["character_attachments"]?["Seraphina.png"]?.arrayValue?.count == 1)
        DataBankLibrary.syncCharacterAttachmentsSetting([], forAvatar: "Seraphina.png", in: &settings)
        #expect(settings["extension_settings"]?["character_attachments"] == nil)

        // Chat scope in `chat_metadata.attachments`.
        var metadata = JSONObject()
        let chatDoc = DataBankAttachment(url: "user/files/session.txt", name: "session.txt", size: 60, created: 3000)
        DataBankLibrary.addChatAttachment(chatDoc, in: &metadata)
        #expect(DataBankLibrary.chatAttachments(in: metadata).map(\.name) == ["session.txt"])

        DataBankLibrary.removeGlobalAttachment(url: globalDoc.url, in: &settings)
        #expect(DataBankLibrary.globalAttachments(in: settings).isEmpty)

        DataBankLibrary.removeChatAttachment(url: chatDoc.url, in: &metadata, settings: &settings)
        #expect(DataBankLibrary.chatAttachments(in: metadata).isEmpty)
    }

    @Test func dataBankDisabledToggleAndActiveDeduplication() {
        var settings = JSONObject()
        let shared = DataBankAttachment(url: "user/files/shared.txt", name: "shared.txt", size: 10, created: 1)
        let extra = DataBankAttachment(url: "user/files/extra.txt", name: "extra.txt", size: 20, created: 2)
        DataBankLibrary.addGlobalAttachment(shared, in: &settings)
        DataBankLibrary.addGlobalAttachment(extra, in: &settings)

        let card: JSONObject = [
            "name": "Test",
            "data": [
                "extensions": [
                    "files": [
                        .object(shared.toJSON()),
                    ],
                ],
            ],
        ]
        let character = TavernCharacter(avatar: "Test.png", card: card, rawJSON: "{}")

        let disabledNow = DataBankLibrary.toggleAttachmentDisabled(url: extra.url, in: &settings)
        #expect(disabledNow)
        #expect(DataBankLibrary.isAttachmentDisabled(extra.url, in: settings))

        let enabledOnly = DataBankLibrary.globalAttachments(in: settings, includeDisabled: false)
        #expect(enabledOnly.map(\.url) == [shared.url])

        // `shared.txt` appears in both global and character scopes but is deduplicated.
        let active = DataBankLibrary.activeAttachments(settings: settings, character: character, chatMetadata: [:])
        #expect(active.count == 1)
        #expect(active.first?.attachment.url == shared.url)
    }

    @Test func vectorSettingsRoundTripPreservesUnknownKeys() {
        var settings: JSONObject = [
            "extension_settings": [
                "vectors": [
                    "enabled_files": true,
                    "chunk_count_db": 4,
                    "score_threshold": 0.4,
                    "openai_model": "text-embedding-3-large",
                    "customExtraFlag": "preserve-me",
                ],
            ],
        ]

        var loaded = VectorSettings.load(from: settings)
        #expect(loaded.enabled)
        #expect(loaded.includeDataBank)
        #expect(loaded.topK == 4)
        #expect(abs(loaded.scoreThreshold - 0.4) < 0.0001)
        #expect(loaded.model == "text-embedding-3-large")
        #expect(loaded.source == "local")

        loaded.source = "openai"
        loaded.chunkSize = 900
        loaded.chunkOverlap = 150
        loaded.scan = 3
        loaded.position = .inChat
        loaded.depth = 2
        loaded.role = .user
        loaded.includeChat = true
        loaded.includeWorldInfo = true
        loaded.template = "Context:\n{{text}}"
        VectorSettings.save(loaded, to: &settings)

        let reloaded = VectorSettings.load(from: settings)
        #expect(reloaded.isOpenAISource)
        #expect(reloaded.chunkSize == 900)
        #expect(reloaded.chunkOverlap == 150)
        #expect(reloaded.scan == 3)
        #expect(reloaded.position == .inChat)
        #expect(reloaded.depth == 2)
        #expect(reloaded.role == .user)
        #expect(reloaded.includeChat)
        #expect(reloaded.includeWorldInfo)
        #expect(reloaded.template == "Context:\n{{text}}")
        #expect(settings["extension_settings"]?["vectors"]?["customExtraFlag"]?.stringValue == "preserve-me")
    }

    @Test func overlappingTextChunkerSplitsRespectingBoundsAndOverlap() {
        let paragraph1 = "Alpha knight guarded the silver gate during winter storms and spoke only to travellers bearing lanterns."
        let paragraph2 = "Beta scholar deciphered ancient runes beneath the sunken obsidian library near the northern fjord."
        let paragraph3 = "Gamma merchant traded saffron spices and amber astrolabes across the caravan routes at dawn."
        let fullText = [paragraph1, paragraph2, paragraph3].joined(separator: "\n\n")

        let chunks = VectorIndex.chunkText(fullText, chunkSize: 130, overlap: 30)
        #expect(chunks.count >= 3)
        for chunk in chunks {
            #expect(chunk.count <= 130)
        }

        // Giant unspaced token still splits smoothly with sliding overlap without hanging.
        let unspaced = String(repeating: "x", count: 220)
        let unspacedChunks = VectorIndex.chunkText(unspaced, chunkSize: 100, overlap: 20)
        #expect(unspacedChunks.count == 3)
        #expect(unspacedChunks[0].count == 100)
        #expect(unspacedChunks[1].count == 100)

        let custom = VectorIndex.chunkText("one---two---three", chunkSize: 100, overlap: 0, delimiter: "---")
        #expect(custom.count == 1) // Fits within chunkSize once packed cleanly.
    }

    @Test func hybridSearchFindsMatchingChunksAndAppliesThresholdAndTopK() {
        let texts = [
            "The sapphire dragon slumbers beneath the eastern volcano crater.",
            "Fresh sourdough loaves require slow fermentation and a hot dutch oven.",
            "Clockwork airships dock at Nimbus Harbor every Tuesday at midnight.",
            "Silver compasses always spin wildly near magnetic lodestone cliffs.",
        ]

        let chunks = texts.enumerated().map { idx, text in
            VectorChunk(
                index: idx,
                sourceID: "user/files/lore.txt",
                sourceName: "lore.txt",
                text: text,
                vector: VectorIndex.hashedEmbedding(for: text)
            )
        }

        let query = "Where does the sapphire dragon sleep inside the volcano?"
        let queryVec = VectorIndex.hashedEmbedding(for: query)
        let hits = VectorIndex.search(
            queryText: query,
            queryVector: queryVec,
            in: chunks,
            topK: 2,
            scoreThreshold: 0.15
        )

        #expect(!hits.isEmpty)
        #expect(hits.count <= 2)
        #expect(hits.first?.chunk.index == 0)

        // Pure BM25 mode (when queryVector is nil) still surfaces exact keyword matches.
        let lexicalHits = VectorIndex.search(
            queryText: "clockwork airships",
            queryVector: nil,
            in: chunks,
            topK: 2,
            scoreThreshold: 0.1
        )
        #expect(lexicalHits.first?.chunk.index == 2)
        #expect(lexicalHits.first?.semanticScore == 0.0)
    }

    @Test func openAIEmbeddingsRequestAndResponseDecoding() throws {
        let baseURL = URL(string: "https://api.example.com")!
        let spec = try VectorIndex.makeOpenAIEmbeddingRequest(
            inputs: ["first chunk", "   "],
            model: "text-embedding-3-small",
            baseURL: baseURL,
            apiKey: "sk-test"
        )

        #expect(spec.url.absoluteString == "https://api.example.com/v1/embeddings")
        #expect(spec.method == "POST")
        #expect(spec.headers["Authorization"] == "Bearer sk-test")
        let sentBody = try JSON.parse(spec.body ?? Data())
        #expect(sentBody["model"]?.stringValue == "text-embedding-3-small")
        #expect(sentBody["input"]?.arrayValue?.map(\.jsString) == ["first chunk", " "])

        // Response items out of index order must be sorted by `index` and L2-normalized.
        let responseJSON = """
        {
          "data": [
            { "index": 1, "embedding": [0.0, 5.0] },
            { "index": 0, "embedding": [3.0, 4.0] }
          ]
        }
        """
        let decoded = try VectorIndex.decodeOpenAIEmbeddings(from: Data(responseJSON.utf8))
        #expect(decoded.count == 2)
        #expect(abs(decoded[0][0] - 0.6) < 0.0001)
        #expect(abs(decoded[0][1] - 0.8) < 0.0001)
        #expect(abs(decoded[1][1] - 1.0) < 0.0001)

        let errorJSON = #"{"error":{"message":"Invalid model"}}"#
        #expect(throws: ChatBackendError.api(message: "Invalid model")) {
            try VectorIndex.decodeOpenAIEmbeddings(from: Data(errorJSON.utf8))
        }
    }

    @Test func dataStorePersistsDataBankFilesAndVectorCollections() throws {
        let (store, root) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        var doc = try store.saveDataBankText("Initial lore notes", fileName: "world.txt")
        #expect(doc.url.hasPrefix("user/files/"))
        #expect(try store.readDataBankText(for: doc) == "Initial lore notes")

        try store.updateDataBankText("Updated chronicle", for: &doc)
        #expect(try store.readDataBankText(for: doc) == "Updated chronicle")
        #expect(doc.size == Data("Updated chronicle".utf8).count)

        let chunk = VectorChunk(
            index: 0,
            sourceID: doc.url,
            sourceName: doc.name,
            text: "Updated chronicle",
            vector: VectorIndex.hashedEmbedding(for: "Updated chronicle")
        )
        let collection = VectorCollection(id: VectorIndex.dataBankCollectionID, model: "local:hash-256", chunks: [chunk])
        try store.saveVectorCollection(collection)

        let loaded = store.loadVectorCollection(id: VectorIndex.dataBankCollectionID)
        #expect(loaded?.chunks.count == 1)
        #expect(loaded?.chunks.first?.text == "Updated chronicle")

        try store.purgeAllVectorCollections()
        #expect(store.loadVectorCollection(id: VectorIndex.dataBankCollectionID) == nil)

        try store.deleteDataBankFile(forPath: doc.url)
        #expect(throws: DataStoreError.notFound(doc.url)) {
            try store.readDataBankText(for: doc)
        }
    }

    @Test func queryTextAndExtensionPromptRespectScanAndSettings() {
        let messages = [
            ChatMessage(name: "System", isUser: false, text: "Hidden system prompt"),
            ChatMessage(name: "User", isUser: true, text: "First question"),
            ChatMessage(name: "Char", isUser: false, text: "Answer"),
            ChatMessage(name: "User", isUser: true, text: "Tell me about the tower"),
        ]
        var sysMsg = messages[0]
        sysMsg.isSystem = true
        let list = [sysMsg, messages[1], messages[2], messages[3]]

        let query = VectorIndex.buildQueryText(from: list, scanDepth: 2)
        #expect(query == "Answer\nTell me about the tower")

        let chunk = VectorChunk(index: 0, sourceID: "doc", sourceName: "Guide", text: "The tower stands in Mistfall.", vector: [])
        let result = VectorSearchResult(chunk: chunk, score: 0.8, semanticScore: 0.0, lexicalScore: 0.8)

        var settings = VectorSettings(
            enabled: false,
            template: "Lore:\n{{text}}",
            position: .inChat,
            depth: 3,
            role: .assistant
        )
        #expect(VectorIndex.buildExtensionPrompt(results: [result], settings: settings) == nil)

        settings.enabled = true
        let prompt = VectorIndex.buildExtensionPrompt(results: [result], settings: settings, includeSourceNames: true)
        #expect(prompt?.value == "Lore:\n[Guide]\nThe tower stands in Mistfall.")
        #expect(prompt?.position == ExtensionPromptPosition.inChat.rawValue)
        #expect(prompt?.depth == 3.0)
        #expect(prompt?.role == ExtensionPromptRole.assistant.rawValue)
        #expect(prompt?.scan == true)
    }

    @Test func disabledAlternateEndpointIsNotUsed() {
        let imported: JSONObject = ["extension_settings": ["vectors": [
            "source": "openai",
            "alt_endpoint_url": "https://other.example/v1",
            "use_alt_endpoint": false,
        ]]]
        let off = VectorSettings.load(from: imported)
        #expect(off.endpointURL.isEmpty)
        // Saving keeps SillyTavern's URL but leaves it switched off.
        let saved = off.toJSON()
        #expect(saved["alt_endpoint_url"]?.stringValue == "https://other.example/v1")
        #expect(saved["use_alt_endpoint"]?.boolValue == false)

        var on = imported
        on.setValue(true, atPath: "extension_settings.vectors.use_alt_endpoint")
        #expect(VectorSettings.load(from: on).endpointURL == "https://other.example/v1")
    }
}
