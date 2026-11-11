import Foundation
import NaturalLanguage
import STCore

/// Generates dense embeddings either on-device via `NaturalLanguage` (`NLEmbedding`
/// with a deterministic hashed n-gram fallback) or remotely via OpenAI-compatible
/// `POST /embeddings`.
public actor EmbeddingClient {
    public static let defaultUserAgent = "SillyTavern-iOS/1.0"

    private let session: URLSession
    private let userAgent: String
    private let timeout: TimeInterval
    private let batchSize: Int

    public init(
        session: URLSession = .shared,
        userAgent: String = EmbeddingClient.defaultUserAgent,
        timeout: TimeInterval = 60,
        batchSize: Int = 64
    ) {
        self.session = session
        self.userAgent = userAgent
        self.timeout = max(5, timeout)
        self.batchSize = max(1, batchSize)
    }

    // MARK: - Unified Entry Points

    public func embed(
        _ texts: [String],
        settings: VectorSettings,
        baseURL: URL?,
        apiKey: String?,
        extraHeaders: [String: String] = [:],
        preferredDimension: Int? = nil,
        forceHashFallback: Bool = false
    ) async throws -> (vectors: [[Double]], modelIdentifier: String) {
        guard !texts.isEmpty else {
            return ([], settings.isOpenAISource ? "openai:\(settings.model)" : "local")
        }

        if settings.isOpenAISource {
            guard let baseURL else {
                throw ChatBackendError.api(message: "Falta la URL base del proveedor para embeddings.")
            }
            let resolvedModel = settings.model.trimmingCharacters(in: .whitespacesAndNewlines)
            let modelName = resolvedModel.isEmpty ? VectorSettings.defaultModel : resolvedModel
            let vectors = try await embedOpenAI(
                texts,
                model: modelName,
                baseURL: baseURL,
                apiKey: apiKey,
                extraHeaders: extraHeaders
            )
            return (vectors, "openai:\(modelName)")
        }

        return embedLocal(
            texts,
            preferredDimension: preferredDimension,
            forceHashFallback: forceHashFallback
        )
    }

    /// Chunks and embeds a set of documents into a ready-to-save `VectorCollection`.
    public func buildCollection(
        id: String,
        sources: [(id: String, name: String, text: String)],
        settings: VectorSettings,
        baseURL: URL? = nil,
        apiKey: String? = nil,
        extraHeaders: [String: String] = [:]
    ) async throws -> VectorCollection {
        var pending: [(sourceID: String, sourceName: String, index: Int, text: String)] = []
        var globalIndex = 0

        for source in sources {
            let slices = VectorIndex.chunkText(
                source.text,
                chunkSize: settings.chunkSize,
                overlap: settings.chunkOverlap
            )
            for slice in slices {
                pending.append((source.id, source.name, globalIndex, slice))
                globalIndex += 1
            }
        }

        guard !pending.isEmpty else {
            let tag = settings.isOpenAISource ? "openai:\(settings.model)" : "local"
            return VectorCollection(id: id, model: tag, chunks: [])
        }

        let (vectors, modelID) = try await embed(
            pending.map(\.text),
            settings: settings,
            baseURL: baseURL,
            apiKey: apiKey,
            extraHeaders: extraHeaders
        )

        let chunks = zip(pending, vectors).map { entry, vector in
            VectorChunk(
                index: entry.index,
                sourceID: entry.sourceID,
                sourceName: entry.sourceName,
                text: entry.text,
                vector: vector
            )
        }

        return VectorCollection(
            id: id,
            model: modelID,
            chunks: chunks,
            updatedAt: Date().timeIntervalSince1970 * 1000.0
        )
    }

    /// Embeds `queryText` consistently with `collection` and runs hybrid cosine + BM25 search.
    public func searchCollection(
        _ collection: VectorCollection,
        queryText: String,
        settings: VectorSettings,
        baseURL: URL? = nil,
        apiKey: String? = nil,
        extraHeaders: [String: String] = [:]
    ) async throws -> [VectorSearchResult] {
        let trimmedQuery = queryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty, !collection.chunks.isEmpty else {
            return []
        }

        let existingDimension = collection.chunks.first(where: { !$0.vector.isEmpty })?.vector.count
        let preferHash = collection.model.hasPrefix("local:hash-")

        let queryVector: [Double]?
        if existingDimension == nil {
            queryVector = nil
        } else {
            let (vectors, _) = try await embed(
                [trimmedQuery],
                settings: settings,
                baseURL: baseURL,
                apiKey: apiKey,
                extraHeaders: extraHeaders,
                preferredDimension: existingDimension,
                forceHashFallback: preferHash
            )
            queryVector = vectors.first
        }

        return VectorIndex.search(
            queryText: trimmedQuery,
            queryVector: queryVector,
            in: collection.chunks,
            topK: settings.topK,
            scoreThreshold: settings.scoreThreshold
        )
    }

    // MARK: - Local (`NaturalLanguage` + Hashed Fallback)

    public func embedLocal(
        _ texts: [String],
        languageCode: String? = nil,
        preferredDimension: Int? = nil,
        forceHashFallback: Bool = false
    ) -> (vectors: [[Double]], modelIdentifier: String) {
        guard !texts.isEmpty else {
            return ([], "local")
        }

        let hashDimension = preferredDimension ?? VectorIndex.defaultFallbackDimension
        if forceHashFallback {
            let vectors = texts.map { VectorIndex.hashedEmbedding(for: $0, dimension: hashDimension) }
            return (vectors, "local:hash-\(hashDimension)")
        }

        let language = resolveLanguage(for: texts, languageCode: languageCode)

        if let sentenceEmbedding = resolveSentenceEmbedding(for: language, preferredDimension: preferredDimension) {
            let dim = sentenceEmbedding.dimension
            let vectors = texts.map { encodeWithSentenceEmbedding($0, using: sentenceEmbedding, dimension: dim) }
            return (vectors, "local:nlsentence:\(language.rawValue)")
        }

        if let wordEmbedding = resolveWordEmbedding(for: language, preferredDimension: preferredDimension) {
            let dim = wordEmbedding.dimension
            let vectors = texts.map { encodeWithWordEmbedding($0, using: wordEmbedding, dimension: dim) }
            return (vectors, "local:nlword:\(language.rawValue)")
        }

        let vectors = texts.map { VectorIndex.hashedEmbedding(for: $0, dimension: hashDimension) }
        return (vectors, "local:hash-\(hashDimension)")
    }

    private func resolveLanguage(for texts: [String], languageCode: String?) -> NLLanguage {
        if let code = languageCode?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty {
            return NLLanguage(rawValue: code)
        }
        let sample = texts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? ""
        if !sample.isEmpty, let detected = NLLanguageRecognizer.dominantLanguage(for: String(sample.prefix(500))) {
            return detected
        }
        return .english
    }

    private func resolveSentenceEmbedding(for language: NLLanguage, preferredDimension: Int?) -> NLEmbedding? {
        if let primary = NLEmbedding.sentenceEmbedding(for: language),
           preferredDimension == nil || primary.dimension == preferredDimension {
            return primary
        }
        if language != .english,
           let english = NLEmbedding.sentenceEmbedding(for: .english),
           preferredDimension == nil || english.dimension == preferredDimension {
            return english
        }
        return nil
    }

    private func resolveWordEmbedding(for language: NLLanguage, preferredDimension: Int?) -> NLEmbedding? {
        if let primary = NLEmbedding.wordEmbedding(for: language),
           preferredDimension == nil || primary.dimension == preferredDimension {
            return primary
        }
        if language != .english,
           let english = NLEmbedding.wordEmbedding(for: .english),
           preferredDimension == nil || english.dimension == preferredDimension {
            return english
        }
        return nil
    }

    private func encodeWithSentenceEmbedding(
        _ text: String,
        using embedding: NLEmbedding,
        dimension: Int
    ) -> [Double] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return [Double](repeating: 0.0, count: dimension)
        }

        // Long chunks average individual sentence vectors so no tail content is truncated.
        if trimmed.count > 400 {
            let sentences = splitSentences(trimmed)
            if sentences.count > 1 {
                var sum = [Double](repeating: 0.0, count: dimension)
                var hits = 0
                for sentence in sentences {
                    if let vec = embedding.vector(for: sentence), vec.count == dimension {
                        for i in 0..<dimension { sum[i] += vec[i] }
                        hits += 1
                    }
                }
                if hits > 0 {
                    return VectorIndex.normalize(sum)
                }
            }
        }

        if let direct = embedding.vector(for: trimmed), direct.count == dimension {
            return VectorIndex.normalize(direct)
        }

        if let prefix = embedding.vector(for: String(trimmed.prefix(350))), prefix.count == dimension {
            return VectorIndex.normalize(prefix)
        }

        return [Double](repeating: 0.0, count: dimension)
    }

    private func encodeWithWordEmbedding(
        _ text: String,
        using embedding: NLEmbedding,
        dimension: Int
    ) -> [Double] {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        var sum = [Double](repeating: 0.0, count: dimension)
        var hits = 0

        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let token = String(text[range])
            let vec = embedding.vector(for: token.lowercased()) ?? embedding.vector(for: token)
            if let vec, vec.count == dimension {
                for i in 0..<dimension { sum[i] += vec[i] }
                hits += 1
            }
            return true
        }

        guard hits > 0 else {
            return [Double](repeating: 0.0, count: dimension)
        }
        return VectorIndex.normalize(sum)
    }

    private func splitSentences(_ text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var sentences: [String] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let piece = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !piece.isEmpty {
                sentences.append(piece)
            }
            return true
        }
        return sentences
    }

    // MARK: - OpenAI-compatible `POST /embeddings`

    public func embedOpenAI(
        _ texts: [String],
        model: String,
        baseURL: URL,
        apiKey: String?,
        extraHeaders: [String: String] = [:]
    ) async throws -> [[Double]] {
        guard !texts.isEmpty else { return [] }

        var allVectors: [[Double]] = []
        allVectors.reserveCapacity(texts.count)

        var start = 0
        while start < texts.count {
            let end = min(texts.count, start + batchSize)
            let batch = Array(texts[start..<end])
            let spec = try VectorIndex.makeOpenAIEmbeddingRequest(
                inputs: batch,
                model: model,
                baseURL: baseURL,
                apiKey: apiKey,
                extraHeaders: extraHeaders
            )
            let request = urlRequest(for: spec)
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw ChatBackendError.invalidResponse
            }
            guard (200..<300).contains(http.statusCode) else {
                let body = String(data: data, encoding: .utf8) ?? ""
                throw ChatBackendError.http(status: http.statusCode, body: body)
            }
            let decoded = try VectorIndex.decodeOpenAIEmbeddings(from: data)
            guard decoded.count == batch.count else {
                throw ChatBackendError.invalidResponse
            }
            allVectors.append(contentsOf: decoded)
            start = end
        }

        return allVectors
    }

    private func urlRequest(for spec: HTTPRequestSpec) -> URLRequest {
        var request = URLRequest(url: spec.url, timeoutInterval: timeout)
        request.httpMethod = spec.method
        request.httpBody = spec.body
        for (field, value) in spec.headers {
            request.setValue(value, forHTTPHeaderField: field)
        }
        if request.value(forHTTPHeaderField: "User-Agent") == nil {
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        }
        return request
    }
}
