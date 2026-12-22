import Foundation

// MARK: - Data Bank

/// Storage scope of a Data Bank document.
public enum DataBankScope: String, Codable, Sendable, CaseIterable, Hashable {
    case global
    case character
    case chat
}

/// Metadata for a text document stored in `user/files/` and attached to Data Bank.
///
/// Follows SillyTavern's `FileAttachment` JSON shape (`url`, `name`, `size`, `created`)
/// while preserving any extra keys in `raw`.
public struct DataBankAttachment: Identifiable, Hashable, Sendable {
    public var id: String { url }
    public var url: String
    public var name: String
    public var size: Int
    /// Creation timestamp in milliseconds since Unix epoch (`Date.now()` in ST).
    public var created: Double
    /// Runtime disabled state, resolved from `extension_settings.disabled_attachments`.
    public var isDisabled: Bool
    public var raw: JSONObject

    public var createdDate: Date {
        Date(timeIntervalSince1970: created / 1000.0)
    }

    public init(
        url: String,
        name: String,
        size: Int = 0,
        created: Double = Date().timeIntervalSince1970 * 1000.0,
        isDisabled: Bool = false,
        raw: JSONObject = [:]
    ) {
        self.url = url
        self.name = name
        self.size = size
        self.created = created
        self.isDisabled = isDisabled
        self.raw = raw
    }

    public init?(json: JSONObject, disabledURLs: Set<String> = []) {
        guard let rawURL = json["url"]?.stringValue, !rawURL.isEmpty else {
            return nil
        }
        let fallbackName = URL(fileURLWithPath: rawURL).lastPathComponent
        let resolvedName = json["name"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 } ?? fallbackName
        let resolvedSize = json["size"]?.intValue ?? 0
        let resolvedCreated = json["created"]?.doubleValue ?? (Date().timeIntervalSince1970 * 1000.0)
        let disabled = disabledURLs.contains(rawURL) || (json["disabled"]?.boolValue ?? false)

        self.url = rawURL
        self.name = resolvedName
        self.size = max(0, resolvedSize)
        self.created = resolvedCreated
        self.isDisabled = disabled
        self.raw = json
    }

    public func toJSON() -> JSONObject {
        var object = raw
        object["url"] = .string(url)
        object["name"] = .string(name)
        object["size"] = .number(Double(max(0, size)))
        object["created"] = .number(created)
        object.removeValue(forKey: "disabled")
        return object
    }

    // `JSONObject` is not Hashable, so hash the fields that identify the file.
    public func hash(into hasher: inout Hasher) {
        hasher.combine(url)
        hasher.combine(name)
        hasher.combine(size)
        hasher.combine(created)
        hasher.combine(isDisabled)
    }
}

/// Pure helpers for reading and mutating Data Bank attachments across global,
/// character, and chat scopes without losing SillyTavern schema compatibility.
public enum DataBankLibrary {
    // MARK: Disabled list (`extension_settings.disabled_attachments`)

    public static func disabledURLs(in settings: JSONObject) -> Set<String> {
        let array = settings["extension_settings"]?.objectValue?["disabled_attachments"]?.arrayValue ?? []
        return Set(array.compactMap(\.stringValue).filter { !$0.isEmpty })
    }

    public static func isAttachmentDisabled(_ url: String, in settings: JSONObject) -> Bool {
        disabledURLs(in: settings).contains(url)
    }

    public static func setAttachmentDisabled(_ disabled: Bool, url: String, in settings: inout JSONObject) {
        var current = disabledURLs(in: settings)
        if disabled {
            current.insert(url)
        } else {
            current.remove(url)
        }
        let sorted = current.sorted().map(JSONValue.string)
        settings.setValue(.array(sorted), atPath: "extension_settings.disabled_attachments")
    }

    @discardableResult
    public static func toggleAttachmentDisabled(url: String, in settings: inout JSONObject) -> Bool {
        let next = !isAttachmentDisabled(url, in: settings)
        setAttachmentDisabled(next, url: url, in: &settings)
        return next
    }

    // MARK: Global (`extension_settings.databank` & `extension_settings.attachments`)

    public static func globalAttachments(
        in settings: JSONObject,
        includeDisabled: Bool = true
    ) -> [DataBankAttachment] {
        let disabled = disabledURLs(in: settings)
        let ext = settings["extension_settings"]?.objectValue ?? [:]
        let items: [JSONValue]
        if let databank = ext["databank"] {
            if let arr = databank.arrayValue {
                items = arr
            } else if let obj = databank.objectValue {
                items = obj["attachments"]?.arrayValue ?? obj["files"]?.arrayValue ?? []
            } else {
                items = ext["attachments"]?.arrayValue ?? []
            }
        } else {
            items = ext["attachments"]?.arrayValue ?? []
        }

        let parsed = decodeAttachments(from: items, disabledURLs: disabled)
        return includeDisabled ? parsed : parsed.filter { !$0.isDisabled }
    }

    public static func setGlobalAttachments(
        _ attachments: [DataBankAttachment],
        in settings: inout JSONObject
    ) {
        let encoded = JSONValue.array(attachments.map { .object($0.toJSON()) })
        settings.setValue(encoded, atPath: "extension_settings.databank")
        settings.setValue(encoded, atPath: "extension_settings.attachments")
    }

    public static func addGlobalAttachment(
        _ attachment: DataBankAttachment,
        in settings: inout JSONObject
    ) {
        var list = globalAttachments(in: settings, includeDisabled: true)
        upsert(attachment, into: &list)
        setGlobalAttachments(list, in: &settings)
        setAttachmentDisabled(attachment.isDisabled, url: attachment.url, in: &settings)
    }

    public static func removeGlobalAttachment(
        url: String,
        in settings: inout JSONObject
    ) {
        var list = globalAttachments(in: settings, includeDisabled: true)
        list.removeAll { $0.url == url }
        setGlobalAttachments(list, in: &settings)
        setAttachmentDisabled(false, url: url, in: &settings)
    }

    // MARK: Character (`data.extensions.files` + compat `extension_settings.character_attachments`)

    public static func characterAttachments(
        from character: TavernCharacter,
        settings: JSONObject? = nil,
        includeDisabled: Bool = true
    ) -> [DataBankAttachment] {
        let disabled = settings.map(disabledURLs(in:)) ?? []
        let cardFiles =
            character.card["data"]?.objectValue?["extensions"]?.objectValue?["files"]?.arrayValue
            ?? character.card["extensions"]?.objectValue?["files"]?.arrayValue
            ?? []
        let settingsFiles =
            settings?["extension_settings"]?.objectValue?["character_attachments"]?.objectValue?[character.avatar]?.arrayValue
            ?? []

        var merged = decodeAttachments(from: cardFiles, disabledURLs: disabled)
        if !settingsFiles.isEmpty {
            let extra = decodeAttachments(from: settingsFiles, disabledURLs: disabled)
            for item in extra where !merged.contains(where: { $0.url == item.url }) {
                merged.append(item)
            }
        }
        return includeDisabled ? merged : merged.filter { !$0.isDisabled }
    }

    /// Builds a `form` payload compatible with `AppModel.saveCharacter(_:form:image:)`
    /// storing attachments under `data.extensions.files`.
    public static func characterForm(
        for character: TavernCharacter,
        attachments: [DataBankAttachment]
    ) -> JSONObject {
        var draft = CharacterEditorDraft(character: character)
        let encoded = JSONValue.array(attachments.map { .object($0.toJSON()) })
        draft.form["extensions"] = .string(JSON.stringify(.object(["files": encoded])))
        return draft.form
    }

    /// Pure in-memory card update helper (used in tests and optimistic UI updates).
    public static func updatingCharacterCard(
        _ character: TavernCharacter,
        attachments: [DataBankAttachment]
    ) -> TavernCharacter {
        var card = character.card
        let encoded = JSONValue.array(attachments.map { .object($0.toJSON()) })
        card.setValue(encoded, atPath: "data.extensions.files")
        if card["extensions"]?.objectValue?["files"] != nil {
            card.setValue(encoded, atPath: "extensions.files")
        }
        return TavernCharacter(avatar: character.avatar, card: card, rawJSON: JSON.stringify(.object(card)))
    }

    public static func syncCharacterAttachmentsSetting(
        _ attachments: [DataBankAttachment],
        forAvatar avatar: String,
        in settings: inout JSONObject
    ) {
        guard !avatar.isEmpty else { return }
        if attachments.isEmpty {
            guard var ext = settings["extension_settings"]?.objectValue,
                  var charMap = ext["character_attachments"]?.objectValue else { return }
            charMap.removeValue(forKey: avatar)
            if charMap.isEmpty {
                ext.removeValue(forKey: "character_attachments")
            } else {
                ext["character_attachments"] = .object(charMap)
            }
            settings["extension_settings"] = .object(ext)
            return
        }

        var ext = settings["extension_settings"]?.objectValue ?? [:]
        var charMap = ext["character_attachments"]?.objectValue ?? [:]
        charMap[avatar] = .array(attachments.map { .object($0.toJSON()) })
        ext["character_attachments"] = .object(charMap)
        settings["extension_settings"] = .object(ext)
    }

    // MARK: Chat (`chat_metadata.attachments`)

    public static func chatAttachments(
        in metadata: JSONObject,
        settings: JSONObject? = nil,
        includeDisabled: Bool = true
    ) -> [DataBankAttachment] {
        let disabled = settings.map(disabledURLs(in:)) ?? []
        let items = metadata["attachments"]?.arrayValue ?? []
        let parsed = decodeAttachments(from: items, disabledURLs: disabled)
        return includeDisabled ? parsed : parsed.filter { !$0.isDisabled }
    }

    public static func setChatAttachments(
        _ attachments: [DataBankAttachment],
        in metadata: inout JSONObject
    ) {
        metadata["attachments"] = .array(attachments.map { .object($0.toJSON()) })
    }

    public static func addChatAttachment(
        _ attachment: DataBankAttachment,
        in metadata: inout JSONObject
    ) {
        var list = chatAttachments(in: metadata, settings: nil, includeDisabled: true)
        upsert(attachment, into: &list)
        setChatAttachments(list, in: &metadata)
    }

    public static func removeChatAttachment(
        url: String,
        in metadata: inout JSONObject,
        settings: inout JSONObject
    ) {
        var list = chatAttachments(in: metadata, settings: settings, includeDisabled: true)
        list.removeAll { $0.url == url }
        setChatAttachments(list, in: &metadata)
        setAttachmentDisabled(false, url: url, in: &settings)
    }

    // MARK: Combined

    public static func activeAttachments(
        settings: JSONObject,
        character: TavernCharacter? = nil,
        chatMetadata: JSONObject = [:]
    ) -> [(scope: DataBankScope, attachment: DataBankAttachment)] {
        var results: [(scope: DataBankScope, attachment: DataBankAttachment)] = []
        var seen = Set<String>()

        func append(_ list: [DataBankAttachment], scope: DataBankScope) {
            for item in list where !item.isDisabled && seen.insert(item.url).inserted {
                results.append((scope, item))
            }
        }

        append(globalAttachments(in: settings, includeDisabled: false), scope: .global)
        if let character {
            append(characterAttachments(from: character, settings: settings, includeDisabled: false), scope: .character)
        }
        append(chatAttachments(in: chatMetadata, settings: settings, includeDisabled: false), scope: .chat)
        return results
    }

    private static func decodeAttachments(
        from values: [JSONValue],
        disabledURLs: Set<String>
    ) -> [DataBankAttachment] {
        var seen = Set<String>()
        var result: [DataBankAttachment] = []
        for value in values {
            guard let object = value.objectValue,
                  let parsed = DataBankAttachment(json: object, disabledURLs: disabledURLs),
                  seen.insert(parsed.url).inserted else {
                continue
            }
            result.append(parsed)
        }
        return result
    }

    private static func upsert(_ attachment: DataBankAttachment, into list: inout [DataBankAttachment]) {
        if let index = list.firstIndex(where: { $0.url == attachment.url }) {
            list[index] = attachment
        } else {
            list.append(attachment)
        }
    }
}

// MARK: - Vector Settings

/// Persistent configuration under `extension_settings.vectors`.
public struct VectorSettings: Equatable, Sendable {
    public static let defaultTemplate = "Related information:\n{{text}}"
    public static let defaultModel = "text-embedding-3-small"

    public var enabled: Bool
    /// `"local"` (on-device `NLEmbedding` / hashed fallback) or `"openai"`.
    public var source: String
    public var model: String
    public var endpointURL: String
    public var chunkSize: Int
    public var chunkOverlap: Int
    public var topK: Int
    public var scoreThreshold: Double
    public var template: String
    public var position: ExtensionPromptPosition
    public var depth: Int
    public var role: ExtensionPromptRole
    public var scan: Int
    public var includeDataBank: Bool
    public var includeChat: Bool
    public var includeWorldInfo: Bool
    public var raw: JSONObject

    public var isOpenAISource: Bool {
        source.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "openai"
    }

    public init(
        enabled: Bool = false,
        source: String = "local",
        model: String = VectorSettings.defaultModel,
        endpointURL: String = "",
        chunkSize: Int = 1200,
        chunkOverlap: Int = 200,
        topK: Int = 5,
        scoreThreshold: Double = 0.25,
        template: String = VectorSettings.defaultTemplate,
        position: ExtensionPromptPosition = .inPrompt,
        depth: Int = 4,
        role: ExtensionPromptRole = .system,
        scan: Int = 2,
        includeDataBank: Bool = true,
        includeChat: Bool = false,
        includeWorldInfo: Bool = false,
        raw: JSONObject = [:]
    ) {
        self.enabled = enabled
        self.source = source
        self.model = model
        self.endpointURL = endpointURL
        self.chunkSize = chunkSize
        self.chunkOverlap = chunkOverlap
        self.topK = topK
        self.scoreThreshold = scoreThreshold
        self.template = template
        self.position = position
        self.depth = depth
        self.role = role
        self.scan = scan
        self.includeDataBank = includeDataBank
        self.includeChat = includeChat
        self.includeWorldInfo = includeWorldInfo
        self.raw = raw
    }

    public static func load(from settings: JSONObject) -> VectorSettings {
        let obj = settings["extension_settings"]?.objectValue?["vectors"]?.objectValue ?? [:]

        let includeDB = obj["includeDataBank"]?.boolValue
            ?? obj["enabled_files"]?.boolValue
            ?? true
        let includeChat = obj["includeChat"]?.boolValue
            ?? obj["enabled_chats"]?.boolValue
            ?? false
        let includeWI = obj["includeWorldInfo"]?.boolValue
            ?? obj["enabled_world_info"]?.boolValue
            ?? obj["include_wi"]?.boolValue
            ?? false
        let enabled = obj["enabled"]?.boolValue
            ?? ((obj["enabled_files"]?.boolValue ?? false)
                || (obj["enabled_chats"]?.boolValue ?? false)
                || (obj["enabled_world_info"]?.boolValue ?? false))

        let rawSource = obj["source"]?.stringValue ?? "local"
        let normalizedSource = rawSource.lowercased() == "openai" ? "openai" : "local"
        let model = obj["model"]?.stringValue
            ?? obj["openai_model"]?.stringValue
            ?? defaultModel
        // SillyTavern keeps the alternate URL while it is switched off: only
        // `use_alt_endpoint` says whether chats and documents may go there.
        let typedEndpoint = obj["endpointURL"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
            ?? obj["alt_endpoint_url"]?.stringValue
            ?? ""
        let endpointURL = obj["use_alt_endpoint"]?.boolValue == true ? typedEndpoint : ""

        let chunkSize = max(64, obj["chunkSize"]?.intValue ?? obj["chunk_size_db"]?.intValue ?? 1200)
        let overlap: Int
        if let explicitOverlap = obj["chunkOverlap"]?.intValue {
            overlap = max(0, min(explicitOverlap, chunkSize - 16))
        } else if let overlapPercent = obj["overlap_percent_db"]?.intValue, overlapPercent > 0 {
            overlap = max(0, min((chunkSize * overlapPercent) / 100, chunkSize - 16))
        } else {
            overlap = min(200, max(0, chunkSize / 6))
        }

        let topK = max(1, obj["topK"]?.intValue ?? obj["chunk_count_db"]?.intValue ?? 5)
        let threshold = obj["scoreThreshold"]?.doubleValue ?? obj["score_threshold"]?.doubleValue ?? 0.25
        let template = obj["template"]?.stringValue ?? obj["file_template_db"]?.stringValue ?? defaultTemplate
        let posRaw = obj["position"]?.intValue ?? obj["file_position_db"]?.intValue ?? ExtensionPromptPosition.inPrompt.rawValue
        let depth = max(0, obj["depth"]?.intValue ?? obj["file_depth_db"]?.intValue ?? 4)
        let roleRaw = obj["role"]?.intValue ?? obj["file_depth_role_db"]?.intValue ?? ExtensionPromptRole.system.rawValue
        let scan = max(1, obj["scan"]?.intValue ?? obj["query"]?.intValue ?? 2)

        return VectorSettings(
            enabled: enabled,
            source: normalizedSource,
            model: model,
            endpointURL: endpointURL,
            chunkSize: chunkSize,
            chunkOverlap: overlap,
            topK: topK,
            scoreThreshold: max(0.0, min(1.0, threshold)),
            template: template,
            position: ExtensionPromptPosition(rawValue: posRaw) ?? .inPrompt,
            depth: depth,
            role: ExtensionPromptRole(rawValue: roleRaw) ?? .system,
            scan: scan,
            includeDataBank: includeDB,
            includeChat: includeChat,
            includeWorldInfo: includeWI,
            raw: obj
        )
    }

    public func toJSON() -> JSONObject {
        var object = raw
        let clampedSize = max(64, chunkSize)
        let clampedOverlap = max(0, min(chunkOverlap, clampedSize - 16))
        let normalizedSource = isOpenAISource ? "openai" : "local"
        let clampedThreshold = max(0.0, min(1.0, scoreThreshold))
        let trimmedEndpoint = endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)

        object["enabled"] = .bool(enabled)
        object["source"] = .string(normalizedSource)
        object["model"] = .string(model)
        object["openai_model"] = .string(model)
        object["endpointURL"] = .string(trimmedEndpoint)
        // Without an endpoint the switch goes off; the URL SillyTavern kept stays.
        if !trimmedEndpoint.isEmpty {
            object["alt_endpoint_url"] = .string(trimmedEndpoint)
        }
        object["use_alt_endpoint"] = .bool(!trimmedEndpoint.isEmpty)
        object["chunkSize"] = .number(Double(clampedSize))
        object["chunk_size_db"] = .number(Double(clampedSize))
        object["chunkOverlap"] = .number(Double(clampedOverlap))
        object["topK"] = .number(Double(max(1, topK)))
        object["chunk_count_db"] = .number(Double(max(1, topK)))
        object["scoreThreshold"] = .number(clampedThreshold)
        object["score_threshold"] = .number(clampedThreshold)
        object["template"] = .string(template)
        object["file_template_db"] = .string(template)
        object["position"] = .number(Double(position.rawValue))
        object["file_position_db"] = .number(Double(position.rawValue))
        object["depth"] = .number(Double(max(0, depth)))
        object["file_depth_db"] = .number(Double(max(0, depth)))
        object["role"] = .number(Double(role.rawValue))
        object["file_depth_role_db"] = .number(Double(role.rawValue))
        object["scan"] = .number(Double(max(1, scan)))
        object["query"] = .number(Double(max(1, scan)))
        object["includeDataBank"] = .bool(includeDataBank)
        object["enabled_files"] = .bool(includeDataBank)
        object["includeChat"] = .bool(includeChat)
        object["enabled_chats"] = .bool(includeChat)
        object["includeWorldInfo"] = .bool(includeWorldInfo)
        object["enabled_world_info"] = .bool(includeWorldInfo)
        object["include_wi"] = .bool(includeWorldInfo)
        return object
    }

    public static func save(_ vectorSettings: VectorSettings, to settings: inout JSONObject) {
        settings.setValue(.object(vectorSettings.toJSON()), atPath: "extension_settings.vectors")
    }
}

// MARK: - Vector Index & Search

public struct VectorChunk: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var hash: Int64
    public var index: Int
    public var sourceID: String
    public var sourceName: String
    public var text: String
    public var vector: [Double]

    public init(
        id: String? = nil,
        hash: Int64? = nil,
        index: Int,
        sourceID: String,
        sourceName: String = "",
        text: String,
        vector: [Double] = []
    ) {
        self.id = id ?? "\(sourceID)#\(index)"
        self.hash = hash ?? STHash.stringHash(text)
        self.index = index
        self.sourceID = sourceID
        self.sourceName = sourceName
        self.text = text
        self.vector = vector
    }
}

public struct VectorCollection: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var model: String
    public var chunks: [VectorChunk]
    public var updatedAt: Double

    public init(
        id: String,
        model: String = "local",
        chunks: [VectorChunk] = [],
        updatedAt: Double = Date().timeIntervalSince1970 * 1000.0
    ) {
        self.id = id
        self.model = model
        self.chunks = chunks
        self.updatedAt = updatedAt
    }
}

public struct VectorSearchResult: Equatable, Sendable {
    public var chunk: VectorChunk
    public var score: Double
    public var semanticScore: Double
    public var lexicalScore: Double

    public init(chunk: VectorChunk, score: Double, semanticScore: Double, lexicalScore: Double) {
        self.chunk = chunk
        self.score = score
        self.semanticScore = semanticScore
        self.lexicalScore = lexicalScore
    }
}

/// Text chunking, deterministic fallback vectors, hybrid cosine + BM25 search,
/// OpenAI `/embeddings` wire serialization, and DataStore collection persistence.
public enum VectorIndex {
    public static let defaultFallbackDimension = 256
    public static let dataBankCollectionID = "databank"

    // MARK: Chunking

    /// Splits `text` into overlapping slices bounded by `chunkSize`, preferring
    /// paragraph, line, sentence, and word boundaries when present.
    public static func chunkText(
        _ text: String,
        chunkSize: Int = 1200,
        overlap: Int = 200,
        delimiter: String = ""
    ) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let size = max(64, chunkSize)
        let effectiveOverlap = max(0, min(overlap, size - 16))
        if trimmed.count <= size && delimiter.isEmpty {
            return [trimmed]
        }

        if !delimiter.isEmpty {
            let parts = trimmed.components(separatedBy: delimiter)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return packSegments(parts, maxSize: size, overlap: effectiveOverlap)
        }

        let slices = recursiveSplit(trimmed, maxSize: size, separators: ["\n\n", "\n", ". ", " "])
        return packSegments(slices, maxSize: size, overlap: effectiveOverlap)
    }

    private static func recursiveSplit(_ text: String, maxSize: Int, separators: [String]) -> [String] {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }
        guard cleaned.count > maxSize else { return [cleaned] }

        guard let separator = separators.first else {
            return [cleaned]
        }

        let parts = cleaned.components(separatedBy: separator)
        if parts.count <= 1 {
            return recursiveSplit(cleaned, maxSize: maxSize, separators: Array(separators.dropFirst()))
        }

        var output: [String] = []
        var buffer = ""
        for rawPart in parts {
            let piece = rawPart.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !piece.isEmpty else { continue }
            let candidate = buffer.isEmpty ? piece : buffer + separator + piece
            if candidate.count <= maxSize {
                buffer = candidate
            } else {
                if !buffer.isEmpty {
                    output.append(buffer)
                    buffer = ""
                }
                if piece.count <= maxSize {
                    buffer = piece
                } else {
                    output.append(contentsOf: recursiveSplit(piece, maxSize: maxSize, separators: Array(separators.dropFirst())))
                }
            }
        }
        if !buffer.isEmpty {
            output.append(buffer)
        }
        return output
    }

    private static func hardSplit(_ text: String, maxSize: Int) -> [String] {
        var result: [String] = []
        var start = text.startIndex
        while start < text.endIndex {
            let end = text.index(start, offsetBy: maxSize, limitedBy: text.endIndex) ?? text.endIndex
            result.append(String(text[start..<end]))
            start = end
        }
        return result
    }

    private static func packSegments(_ segments: [String], maxSize: Int, overlap: Int) -> [String] {
        guard !segments.isEmpty else { return [] }
        if overlap <= 0 {
            var chunks: [String] = []
            var current = ""
            for seg in segments {
                let joined = current.isEmpty ? seg : current + "\n" + seg
                if joined.count <= maxSize {
                    current = joined
                } else {
                    if !current.isEmpty { chunks.append(current) }
                    if seg.count <= maxSize {
                        current = seg
                    } else {
                        chunks.append(contentsOf: hardSplit(seg, maxSize: maxSize))
                        current = ""
                    }
                }
            }
            if !current.isEmpty { chunks.append(current) }
            return chunks
        }

        var chunks: [String] = []
        var current = ""

        func flushAndCarry(_ text: String) -> String {
            chunks.append(text)
            guard text.count > overlap else { return "" }
            let tailStart = text.index(text.endIndex, offsetBy: -overlap)
            var sliceStart = tailStart
            if let spaceIndex = text[tailStart...].firstIndex(where: { $0.isWhitespace }) {
                let after = text.index(after: spaceIndex)
                if after < text.endIndex {
                    sliceStart = after
                }
            }
            return String(text[sliceStart...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        for seg in segments {
            if seg.count > maxSize {
                if !current.isEmpty {
                    _ = flushAndCarry(current)
                    current = ""
                }
                let step = max(16, maxSize - overlap)
                var pos = seg.startIndex
                while pos < seg.endIndex {
                    let end = seg.index(pos, offsetBy: maxSize, limitedBy: seg.endIndex) ?? seg.endIndex
                    chunks.append(String(seg[pos..<end]))
                    if end == seg.endIndex { break }
                    pos = seg.index(pos, offsetBy: step, limitedBy: seg.endIndex) ?? seg.endIndex
                }
                continue
            }

            let joined = current.isEmpty ? seg : current + "\n" + seg
            if joined.count <= maxSize {
                current = joined
            } else {
                let carry = flushAndCarry(current)
                let withCarry = carry.isEmpty ? seg : carry + "\n" + seg
                if withCarry.count <= maxSize {
                    current = withCarry
                } else {
                    current = seg
                }
            }
        }
        if !current.isEmpty {
            chunks.append(current)
        }
        return chunks
    }

    // MARK: Deterministic Hashed Embedding & Cosine Math

    /// Pure-Foundation deterministic unit embedding using signed feature hashing over
    /// word tokens and character trigrams. Serves as an offline fallback when OS
    /// `NLEmbedding` assets are unavailable and lets `STCore` run vector search unit tests.
    public static func hashedEmbedding(
        for text: String,
        dimension: Int = defaultFallbackDimension
    ) -> [Double] {
        let dim = max(16, dimension)
        var vector = [Double](repeating: 0.0, count: dim)
        let tokens = tokenize(text)
        guard !tokens.isEmpty else { return vector }

        var counts: [String: Int] = [:]
        for token in tokens {
            counts["w:\(token)", default: 0] += 1
            let chars = Array(token)
            if chars.count >= 3 {
                for i in 0...(chars.count - 3) {
                    let gram = String(chars[i..<(i + 3)])
                    counts["g:\(gram)", default: 0] += 1
                }
            }
        }

        for (feature, freq) in counts {
            let h1 = UInt64(bitPattern: STHash.stringHash(feature, seed: 17))
            let h2 = UInt64(bitPattern: STHash.stringHash(feature, seed: 97))
            let bucket = Int(h1 % UInt64(dim))
            let sign: Double = (h2 & 1) == 0 ? 1.0 : -1.0
            let weight = (1.0 + log(Double(freq))) * (feature.hasPrefix("w:") ? 1.6 : 0.8)
            vector[bucket] += sign * weight
        }

        return normalize(vector)
    }

    public static func normalize(_ vector: [Double]) -> [Double] {
        guard !vector.isEmpty else { return [] }
        var sumSq = 0.0
        for v in vector { sumSq += v * v }
        let norm = sqrt(sumSq)
        guard norm > 1e-12 else { return vector }
        return vector.map { $0 / norm }
    }

    public static func cosineSimilarity(_ a: [Double], _ b: [Double]) -> Double {
        guard !a.isEmpty, a.count == b.count else { return 0.0 }
        var dot = 0.0
        var normA = 0.0
        var normB = 0.0
        for i in 0..<a.count {
            let va = a[i]
            let vb = b[i]
            dot += va * vb
            normA += va * va
            normB += vb * vb
        }
        let denom = sqrt(normA) * sqrt(normB)
        guard denom > 1e-12 else { return 0.0 }
        return max(-1.0, min(1.0, dot / denom))
    }

    // MARK: BM25 & Hybrid Search

    public static func bm25Scores(
        query: String,
        documents: [String],
        k1: Double = 1.5,
        b: Double = 0.75
    ) -> [Double] {
        guard !documents.isEmpty else { return [] }
        let queryTerms = Array(Set(tokenize(query)))
        guard !queryTerms.isEmpty else {
            return [Double](repeating: 0.0, count: documents.count)
        }

        var tokenizedDocs: [[String: Int]] = []
        var docLengths: [Int] = []
        tokenizedDocs.reserveCapacity(documents.count)
        docLengths.reserveCapacity(documents.count)

        var totalLength = 0
        var df: [String: Int] = [:]

        for doc in documents {
            let terms = tokenize(doc)
            docLengths.append(terms.count)
            totalLength += terms.count
            var tf: [String: Int] = [:]
            for t in terms {
                tf[t, default: 0] += 1
            }
            for term in queryTerms where tf[term] != nil {
                df[term, default: 0] += 1
            }
            tokenizedDocs.append(tf)
        }

        let count = Double(documents.count)
        let avgLen = max(1.0, Double(totalLength) / count)
        var scores = [Double](repeating: 0.0, count: documents.count)

        for i in 0..<documents.count {
            let tfMap = tokenizedDocs[i]
            let dl = Double(docLengths[i])
            var raw = 0.0
            for term in queryTerms {
                guard let tf = tfMap[term], tf > 0 else { continue }
                let docFreq = Double(df[term] ?? 0)
                let idf = log(1.0 + (count - docFreq + 0.5) / (docFreq + 0.5))
                let tfDouble = Double(tf)
                let num = tfDouble * (k1 + 1.0)
                let den = tfDouble + k1 * (1.0 - b + b * (dl / avgLen))
                raw += idf * (num / max(1e-9, den))
            }
            scores[i] = raw > 0 ? raw / (raw + 1.5) : 0.0
        }

        return scores
    }

    public static func search(
        queryText: String,
        queryVector: [Double]?,
        in chunks: [VectorChunk],
        topK: Int,
        scoreThreshold: Double = 0.0,
        semanticWeight: Double = 0.65
    ) -> [VectorSearchResult] {
        guard !chunks.isEmpty, topK > 0 else { return [] }
        let lexicalScores = bm25Scores(query: queryText, documents: chunks.map(\.text))
        let clampedWeight = max(0.0, min(1.0, semanticWeight))

        let usableQueryVector: [Double]?
        if let qv = queryVector, !qv.isEmpty, chunks.contains(where: { $0.vector.count == qv.count }) {
            usableQueryVector = qv
        } else {
            usableQueryVector = nil
        }

        var results: [VectorSearchResult] = []
        results.reserveCapacity(chunks.count)

        for (index, chunk) in chunks.enumerated() {
            let lexical = lexicalScores[index]
            let semantic: Double
            let combined: Double
            if let qv = usableQueryVector, chunk.vector.count == qv.count {
                semantic = max(0.0, cosineSimilarity(qv, chunk.vector))
                combined = clampedWeight * semantic + (1.0 - clampedWeight) * lexical
            } else {
                semantic = 0.0
                combined = lexical
            }

            if combined >= scoreThreshold {
                results.append(VectorSearchResult(
                    chunk: chunk,
                    score: combined,
                    semanticScore: semantic,
                    lexicalScore: lexical
                ))
            }
        }

        results.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.semanticScore != rhs.semanticScore { return lhs.semanticScore > rhs.semanticScore }
            return lhs.chunk.index < rhs.chunk.index
        }

        return Array(results.prefix(topK))
    }

    public static func tokenize(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 2 }
    }

    // MARK: Query & Prompt Assembly

    public static func buildQueryText(from messages: [ChatMessage], scanDepth: Int) -> String {
        let count = max(1, scanDepth)
        let recent = messages
            .filter { !$0.isSystem }
            .suffix(count)
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return recent.joined(separator: "\n")
    }

    public static func formatChunks(
        _ results: [VectorSearchResult],
        template: String = VectorSettings.defaultTemplate,
        includeSourceNames: Bool = false
    ) -> String {
        guard !results.isEmpty else { return "" }
        let body = results.map { item in
            let text = item.chunk.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if includeSourceNames, !item.chunk.sourceName.isEmpty {
                return "[\(item.chunk.sourceName)]\n\(text)"
            }
            return text
        }.joined(separator: "\n\n")

        let tmpl = template.isEmpty ? VectorSettings.defaultTemplate : template
        if tmpl.contains("{{text}}") {
            return tmpl.replacingOccurrences(of: "{{text}}", with: body)
        }
        return "\(tmpl)\n\(body)"
    }

    public static func buildExtensionPrompt(
        results: [VectorSearchResult],
        settings: VectorSettings,
        includeSourceNames: Bool = false
    ) -> ExtensionPrompt? {
        guard settings.enabled, !results.isEmpty else { return nil }
        let value = formatChunks(results, template: settings.template, includeSourceNames: includeSourceNames)
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return ExtensionPrompt(
            value: value,
            position: settings.position.rawValue,
            depth: Double(settings.depth),
            scan: true,
            role: settings.role.rawValue
        )
    }

    // MARK: OpenAI `/embeddings` Wire Serialization

    private struct OpenAIEmbeddingsRequestBody: Encodable {
        let model: String
        let input: [String]
    }

    private struct OpenAIEmbeddingsResponseBody: Decodable {
        struct Item: Decodable {
            let index: Int?
            let embedding: [Double]
        }
        let data: [Item]?
        let error: APIErrorPayload?

        struct APIErrorPayload: Decodable {
            let message: String?
        }
    }

    public static func embeddingsEndpointURL(from baseURL: URL) -> URL {
        if baseURL.lastPathComponent.lowercased() == "embeddings" {
            return baseURL
        }
        if baseURL.path.isEmpty || baseURL.path == "/" {
            return baseURL.appendingPathComponent("v1").appendingPathComponent("embeddings")
        }
        return baseURL.appendingPathComponent("embeddings")
    }

    public static func makeOpenAIEmbeddingRequest(
        inputs: [String],
        model: String,
        baseURL: URL,
        apiKey: String?,
        extraHeaders: [String: String] = [:]
    ) throws -> HTTPRequestSpec {
        let sanitizedInputs = inputs.map { item -> String in
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? " " : item
        }
        let body = OpenAIEmbeddingsRequestBody(model: model, input: sanitizedInputs)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]

        var headers = extraHeaders
        headers["Content-Type"] = "application/json"
        if let apiKey, !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            headers["Authorization"] = "Bearer \(apiKey.trimmingCharacters(in: .whitespacesAndNewlines))"
        }

        return HTTPRequestSpec(
            url: embeddingsEndpointURL(from: baseURL),
            method: "POST",
            headers: headers,
            body: try encoder.encode(body)
        )
    }

    public static func decodeOpenAIEmbeddings(from data: Data) throws -> [[Double]] {
        let decoded: OpenAIEmbeddingsResponseBody
        do {
            decoded = try JSONDecoder().decode(OpenAIEmbeddingsResponseBody.self, from: data)
        } catch {
            throw ChatBackendError.invalidResponse
        }

        if let message = decoded.error?.message, !message.isEmpty {
            throw ChatBackendError.api(message: message)
        }

        guard let items = decoded.data, !items.isEmpty else {
            throw ChatBackendError.invalidResponse
        }

        let ordered = items.enumerated()
            .sorted { ($0.element.index ?? $0.offset) < ($1.element.index ?? $1.offset) }
            .map { normalize($0.element.embedding) }
        return ordered
    }

    // MARK: Persistence Helpers

    public static func collectionFileName(for id: String) -> String {
        let safe = STFormat.sanitizeFileName(id)
        let base = safe.isEmpty ? "collection" : safe
        return base.hasSuffix(".json") ? base : "\(base).json"
    }
}

// MARK: - DataStore Extensions (Data Bank Files & Vector Collections)

extension DataStore {
    public func saveDataBankText(_ text: String, fileName: String) throws -> DataBankAttachment {
        try saveDataBankFile(Data(text.utf8), fileName: fileName)
    }

    public func saveDataBankFile(_ data: Data, fileName: String) throws -> DataBankAttachment {
        let resolvedName = fileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "document.txt" : fileName
        let url = try saveUserFile(data, fileName: resolvedName)
        return DataBankAttachment(
            url: url,
            name: resolvedName,
            size: data.count,
            created: Date().timeIntervalSince1970 * 1000.0
        )
    }

    public func readDataBankText(for attachment: DataBankAttachment) throws -> String {
        guard let url = userFileLocation(forPath: attachment.url) else {
            throw DataStoreError.invalidFile(attachment.url)
        }
        guard fileExists(url) else {
            throw DataStoreError.notFound(attachment.url)
        }
        let data = try Data(contentsOf: url)
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        return String(decoding: data, as: UTF8.self)
    }

    public func updateDataBankText(_ text: String, for attachment: inout DataBankAttachment) throws {
        guard let url = userFileLocation(forPath: attachment.url) else {
            throw DataStoreError.invalidFile(attachment.url)
        }
        let data = Data(text.utf8)
        try write(data, to: url)
        attachment.size = data.count
    }

    public func deleteDataBankFile(forPath path: String) throws {
        guard let url = userFileLocation(forPath: path) else {
            throw DataStoreError.invalidFile(path)
        }
        if fileExists(url) {
            try FileManager.default.removeItem(at: url)
        }
    }

    public func vectorCollectionURL(id: String) -> URL {
        directories.vectors.appendingPathComponent(VectorIndex.collectionFileName(for: id))
    }

    public func loadVectorCollection(id: String) -> VectorCollection? {
        let url = vectorCollectionURL(id: id)
        guard fileExists(url), let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try? JSONDecoder().decode(VectorCollection.self, from: data)
    }

    public func saveVectorCollection(_ collection: VectorCollection) throws {
        try FileManager.default.createDirectory(at: directories.vectors, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(collection)
        try write(data, to: vectorCollectionURL(id: collection.id))
    }

    public func deleteVectorCollection(id: String) throws {
        let url = vectorCollectionURL(id: id)
        if fileExists(url) {
            try FileManager.default.removeItem(at: url)
        }
    }

    public func listVectorCollectionIDs() -> [String] {
        contents(of: directories.vectors, withExtension: "json")
            .map { $0.deletingPathExtension().lastPathComponent }
            .sorted()
    }

    public func purgeAllVectorCollections() throws {
        for url in contents(of: directories.vectors, withExtension: "json") {
            try FileManager.default.removeItem(at: url)
        }
    }
}
