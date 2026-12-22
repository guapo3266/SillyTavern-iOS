import Foundation

// MARK: - Attachments

/// A pending attachment chosen by the user before sending a message.
public enum ChatAttachment: Sendable, Equatable {
    case image(data: Data, mimeType: String, fileName: String, title: String)
    case file(data: Data, fileName: String, textContent: String)

    public var fileName: String {
        switch self {
        case .image(_, _, let fileName, _): fileName
        case .file(_, let fileName, _): fileName
        }
    }
}

/// An attachment persisted inside the SillyTavern data folder.
public enum StoredAttachment: Sendable, Equatable {
    case image(path: String, mimeType: String = "image/png", title: String = "", appendTitle: Bool = false)
    case file(path: String, fileName: String, size: Int = 0, textContent: String)
}

/// Extracted image entry from a message's `extra` (`extra.media` or legacy `extra.image`).
public struct MessageImageAttachment: Sendable, Equatable, Identifiable {
    public var id: String { "\(index)#\(url)" }
    public var index: Int
    public var url: String
    public var title: String

    public init(index: Int, url: String, title: String = "") {
        self.index = index
        self.url = url
        self.title = title
    }
}

/// Extracted file entry from a message's `extra` (`extra.files` or legacy `extra.file`).
public struct MessageFileAttachment: Sendable, Equatable, Identifiable {
    public var id: String { "\(index)#\(url)#\(name)" }
    public var index: Int
    public var url: String
    public var name: String
    public var size: Int
    public var text: String?

    public init(index: Int, url: String, name: String, size: Int = 0, text: String? = nil) {
        self.index = index
        self.url = url
        self.name = name
        self.size = size
        self.text = text
    }
}

// MARK: - Search & Branching

/// One search match across a character's chat history.
public struct ChatSearchHit: Sendable, Equatable, Identifiable {
    public var id: String { "\(chatID)#\(messageIndex)" }
    public var chatID: String
    public var messageIndex: Int
    public var senderName: String
    public var snippet: String
    public var sendDate: Date?
    public var isUser: Bool

    public init(
        chatID: String,
        messageIndex: Int,
        senderName: String,
        snippet: String,
        sendDate: Date? = nil,
        isUser: Bool = false
    ) {
        self.chatID = chatID
        self.messageIndex = messageIndex
        self.senderName = senderName
        self.snippet = snippet
        self.sendDate = sendDate
        self.isUser = isUser
    }
}

/// Chat branching, searching, transcript export, and attachment inspection helpers.
public enum ChatBranchAndSearch {
    /// Creates a branch chat sliced up to `index` (`0...index`), minting a fresh
    /// `integrity` id and recording `extra["bookmark_link"]` on the source message.
    public static func createBranch(
        from file: ChatFile,
        upToMessageIndex index: Int,
        characterName: String,
        sourceChatName: String? = nil,
        existingNames: [String] = []
    ) -> (branchName: String, branchFile: ChatFile, updatedSource: ChatFile) {
        let baseName: String = {
            if let sourceChatName, !sourceChatName.isEmpty {
                return cleanBranchBase(sourceChatName)
            }
            let trimmed = characterName.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Chat" : trimmed
        }()
        let branchName = uniqueBranchName(base: baseName, existing: existingNames)

        var header = file.header
        var branchMetadata = header["chat_metadata"]?.objectValue ?? JSONObject()
        branchMetadata["integrity"] = .string(UUID().uuidString.lowercased())
        if let sourceChatName, !sourceChatName.isEmpty {
            branchMetadata["main_chat"] = .string(sourceChatName)
        }
        header["chat_metadata"] = .object(branchMetadata)

        guard !file.messages.isEmpty else {
            let branchFile = ChatFile(header: header, messages: [])
            return (branchName, branchFile, file)
        }

        let targetIndex = min(max(0, index), file.messages.count - 1)
        let sliced = Array(file.messages[0...targetIndex])
        let branchFile = ChatFile(header: header, messages: sliced)

        var updatedSource = file
        var extra = updatedSource.messages[targetIndex].extra
        extra["bookmark_link"] = .string(branchName)
        var branches = extra["branches"]?.arrayValue ?? []
        if !branches.contains(.string(branchName)) {
            branches.append(.string(branchName))
        }
        extra["branches"] = .array(branches)
        updatedSource.messages[targetIndex].extra = extra

        return (branchName, branchFile, updatedSource)
    }

    /// Exports visible messages (`!isSystem`) as `"Name: Message\n\n..."`, matching `/api/chats/export`.
    public static func exportPlainText(from file: ChatFile) -> String {
        var chunks: [String] = []
        for message in file.messages where !message.isSystem {
            let display = message.extra["display_text"]?.stringValue
            let rawText = (display?.isEmpty == false ? display! : message.text)
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
            guard !rawText.isEmpty else { continue }
            chunks.append("\(message.name): \(rawText)\n\n")
        }
        return chunks.joined()
    }

    /// Exports the chat as SillyTavern `.jsonl` bytes.
    public static func exportJSONL(from file: ChatFile) -> Data {
        file.serialized()
    }

    /// Searches messages inside a single `ChatFile` using SillyTavern's whitespace-split fragment matching.
    public static func searchMessages(in file: ChatFile, chatID: String, query: String) -> [ChatSearchHit] {
        let fragments = queryFragments(query)
        guard !fragments.isEmpty else { return [] }
        var hits: [ChatSearchHit] = []
        for (index, message) in file.messages.enumerated() {
            let matches = fragments.allSatisfy { fragment in
                message.text.localizedStandardContains(fragment) || message.name.localizedStandardContains(fragment)
            }
            if matches {
                hits.append(ChatSearchHit(
                    chatID: chatID,
                    messageIndex: index,
                    senderName: message.name,
                    snippet: makeSnippet(message.text, matching: fragments.first),
                    sendDate: message.sendDate,
                    isUser: message.isUser
                ))
            }
        }
        return hits.reversed()
    }

    /// Extracts image entries (`extra.media` and legacy `extra.image`) from a message.
    public static func messageImages(in message: ChatMessage) -> [MessageImageAttachment] {
        let extra = message.extra
        var items: [MessageImageAttachment] = []
        var seen: Set<String> = []
        for (index, raw) in (extra["media"]?.arrayValue ?? []).enumerated() {
            guard let obj = raw.objectValue else { continue }
            let type = obj["type"]?.stringValue ?? "image"
            guard type.isEmpty || type == "image" else { continue }
            let url = obj["url"].map { $0.isNull ? "" : $0.jsString } ?? ""
            guard !url.isEmpty else { continue }
            let title = obj["title"]?.stringValue ?? ""
            items.append(MessageImageAttachment(index: index, url: url, title: title))
            seen.insert(url)
        }
        if let legacy = extra["image"]?.stringValue, !legacy.isEmpty, !seen.contains(legacy) {
            let title = extra["title"]?.stringValue ?? ""
            items.append(MessageImageAttachment(index: items.count, url: legacy, title: title))
        }
        return items
    }

    /// Extracts file entries (`extra.files` and legacy `extra.file`) from a message.
    public static func messageFiles(in message: ChatMessage) -> [MessageFileAttachment] {
        let extra = message.extra
        var items: [MessageFileAttachment] = []
        var seen: Set<String> = []
        for (index, raw) in (extra["files"]?.arrayValue ?? []).enumerated() {
            guard let obj = raw.objectValue else { continue }
            let url = obj["url"]?.stringValue ?? ""
            let name = obj["name"]?.stringValue ?? URL(fileURLWithPath: url).lastPathComponent
            let size = obj["size"]?.intValue ?? 0
            let text = obj["text"]?.stringValue
            guard !url.isEmpty || !name.isEmpty else { continue }
            items.append(MessageFileAttachment(index: index, url: url, name: name, size: size, text: text))
            if !url.isEmpty { seen.insert(url) }
        }
        if let legacy = extra["file"]?.objectValue {
            let url = legacy["url"]?.stringValue ?? ""
            let name = legacy["name"]?.stringValue ?? URL(fileURLWithPath: url).lastPathComponent
            let size = legacy["size"]?.intValue ?? 0
            let text = legacy["text"]?.stringValue
            if (!url.isEmpty && !seen.contains(url)) || (url.isEmpty && !name.isEmpty && items.isEmpty) {
                items.append(MessageFileAttachment(index: items.count, url: url, name: name, size: size, text: text))
            }
        }
        return items
    }

    static func queryFragments(_ query: String) -> [String] {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
            .filter { !$0.isEmpty }
    }

    private static func makeSnippet(_ text: String, matching fragment: String?) -> String {
        let singleLine = text.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard singleLine.count > 140 else { return singleLine }
        if let fragment, let range = singleLine.range(of: fragment, options: [.caseInsensitive, .diacriticInsensitive]) {
            let start = singleLine.index(range.lowerBound, offsetBy: -40, limitedBy: singleLine.startIndex) ?? singleLine.startIndex
            let end = singleLine.index(range.upperBound, offsetBy: 90, limitedBy: singleLine.endIndex) ?? singleLine.endIndex
            let prefix = start > singleLine.startIndex ? "…" : ""
            let suffix = end < singleLine.endIndex ? "…" : ""
            return "\(prefix)\(singleLine[start..<end])\(suffix)"
        }
        return String(singleLine.prefix(140)) + "…"
    }

    private static func cleanBranchBase(_ name: String) -> String {
        var clean = name
        if let range = clean.range(of: #" - Branch #\d+$"#, options: .regularExpression) {
            clean.removeSubrange(range)
        }
        if let range = clean.range(of: #"^Branch #\d+ - "#, options: .regularExpression) {
            clean.removeSubrange(range)
        }
        return clean
    }

    private static func uniqueBranchName(base: String, existing: [String]) -> String {
        let existingSet = Set(existing)
        for number in 1..<10_000 {
            let candidate = "\(base) - Branch #\(number)"
            if !existingSet.contains(candidate) {
                return candidate
            }
        }
        return "\(base) - Branch #\(UUID().uuidString.prefix(8))"
    }
}

// MARK: - DataStore attachment, search, branch & import support

extension DataStore {
    /// Saves image bytes under `user/images/<characterFolder>/` and returns the relative path (`user/images/...`).
    public func saveChatImage(_ data: Data, fileName: String, characterFolder: String) throws -> String {
        guard !data.isEmpty else {
            throw DataStoreError.invalidFile(fileName)
        }
        let sanitizedFile = STFormat.sanitizeFileName(fileName)
        guard !sanitizedFile.isEmpty else {
            throw DataStoreError.invalidName(fileName)
        }
        let sanitizedFolder = STFormat.sanitizeFileName(characterFolder)
        let targetDir = sanitizedFolder.isEmpty
            ? directories.userImages
            : directories.userImages.appendingPathComponent(sanitizedFolder, isDirectory: true)
        let uniqueName = uniqueFileName(sanitizedFile, in: targetDir)
        let fileURL = targetDir.appendingPathComponent(uniqueName, isDirectory: false)
        try write(data, to: fileURL)
        return sanitizedFolder.isEmpty
            ? "user/images/\(uniqueName)"
            : "user/images/\(sanitizedFolder)/\(uniqueName)"
    }

    /// Saves a text/document attachment under `user/files/` and returns the relative path (`user/files/...`).
    public func saveUserFile(_ data: Data, fileName: String) throws -> String {
        let sanitizedFile = STFormat.sanitizeFileName(fileName)
        guard !sanitizedFile.isEmpty else {
            throw DataStoreError.invalidName(fileName)
        }
        let uniqueName = uniqueFileName(sanitizedFile, in: directories.files)
        let fileURL = directories.files.appendingPathComponent(uniqueName, isDirectory: false)
        try write(data, to: fileURL)
        return "user/files/\(uniqueName)"
    }

    /// Persists a `ChatAttachment` (`image` or `file`) to the appropriate `user/` directory.
    public func storeAttachment(_ attachment: ChatAttachment, characterFolder: String) throws -> StoredAttachment {
        switch attachment {
        case .image(let data, let mimeType, let fileName, let title):
            let resolvedName = ensuredImageFileName(fileName, mimeType: mimeType)
            let path = try saveChatImage(data, fileName: resolvedName, characterFolder: characterFolder)
            return .image(path: path, mimeType: mimeType, title: title, appendTitle: false)
        case .file(let data, let fileName, let textContent):
            let payload = data.isEmpty ? Data(textContent.utf8) : data
            let path = try saveUserFile(payload, fileName: fileName)
            return .file(path: path, fileName: fileName, size: payload.count, textContent: textContent)
        }
    }

    public func storeAttachments(_ attachments: [ChatAttachment], characterFolder: String) throws -> [StoredAttachment] {
        try attachments.map { try storeAttachment($0, characterFolder: characterFolder) }
    }

    /// Resolves a stored image path (`user/images/...` or relative to `user/images/`) safely within `directories.root`.
    public func imageFileURL(forPath rawPath: String) -> URL? {
        guard let components = safeRelativeComponents(rawPath) else { return nil }
        let rootCandidate = directories.root.appendingPathComponent(components.joined(separator: "/"), isDirectory: false)
        if fileExists(rootCandidate), isUnder(rootCandidate, parent: directories.root) {
            return rootCandidate
        }
        let imagesCandidate = directories.userImages.appendingPathComponent(components.joined(separator: "/"), isDirectory: false)
        if fileExists(imagesCandidate), isUnder(imagesCandidate, parent: directories.userImages) {
            return imagesCandidate
        }
        return nil
    }

    /// Resolves a stored user file path (`user/files/...` or relative to `user/files/`) safely within `directories.files`.
    public func userFileURL(forPath rawPath: String) -> URL? {
        guard let components = safeRelativeComponents(rawPath) else { return nil }
        let rootCandidate = directories.root.appendingPathComponent(components.joined(separator: "/"), isDirectory: false)
        if fileExists(rootCandidate), isUnder(rootCandidate, parent: directories.files) {
            return rootCandidate
        }
        let filesCandidate = directories.files.appendingPathComponent(components.joined(separator: "/"), isDirectory: false)
        if fileExists(filesCandidate), isUnder(filesCandidate, parent: directories.files) {
            return filesCandidate
        }
        return nil
    }

    /// Where a user file is or would be, whether or not it exists. `nil` only
    /// for a path that leaves `directories.files`.
    func userFileLocation(forPath rawPath: String) -> URL? {
        if let existing = userFileURL(forPath: rawPath) { return existing }
        guard let relative = safeRelativeComponents(rawPath)?.joined(separator: "/") else { return nil }
        return [directories.root, directories.files]
            .map { $0.appendingPathComponent(relative, isDirectory: false) }
            .first { isUnder($0, parent: directories.files) }
    }

    /// Reads an image from `user/images/` or `root` and base64-encodes it with MIME type for `GenerationServices.loadImage`.
    public func loadInlineImage(path: String) -> InlineImage? {
        guard let url = imageFileURL(forPath: path),
              let data = try? Data(contentsOf: url),
              !data.isEmpty,
              let mimeType = ImageInspector.mimeType(for: data, pathExtension: url.pathExtension) else {
            return nil
        }
        let size = ImageInspector.dimensions(for: data)
        let dataURL = "data:\(mimeType);base64,\(data.base64EncodedString())"
        return InlineImage(dataURL: dataURL, width: size?.width, height: size?.height)
    }

    /// Attaches stored images and files to `message`, populating `extra["image"]`,
    /// `extra["media"]`, `extra["file"]`, `extra["files"]`, and appending file text.
    public func messageWithAttachments(_ message: ChatMessage, attachments: [StoredAttachment]) -> ChatMessage {
        guard !attachments.isEmpty else { return message }
        var updated = message
        var extra = updated.extra
        var media = extra["media"]?.arrayValue ?? []
        var files = extra["files"]?.arrayValue ?? []
        var appendedFileTexts: [String] = []

        for attachment in attachments {
            switch attachment {
            case .image(let path, _, let title, let appendTitle):
                if extra["image"] == nil {
                    extra["image"] = .string(path)
                }
                if !title.isEmpty, extra["title"] == nil {
                    extra["title"] = .string(title)
                }
                let item: JSONObject = [
                    "url": .string(path),
                    "type": "image",
                    "title": .string(title),
                    "source": "upload",
                    "append_title": .bool(appendTitle),
                ]
                media.append(.object(item))
                extra["media_index"] = .number(Double(media.count - 1))
                extra["inline_image"] = .bool(true)

            case .file(let path, let fileName, let size, let textContent):
                let entry: JSONObject = [
                    "url": .string(path),
                    "name": .string(fileName),
                    "size": .number(Double(size)),
                    "text": .string(textContent),
                ]
                if extra["file"] == nil {
                    extra["file"] = .object([
                        "url": .string(path),
                        "name": .string(fileName),
                        "size": .number(Double(size)),
                    ])
                }
                files.append(.object(entry))
                let trimmedContent = textContent.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedContent.isEmpty {
                    appendedFileTexts.append(textContent)
                }
            }
        }

        if !media.isEmpty {
            extra["media"] = .array(media)
        }
        if !files.isEmpty {
            extra["files"] = .array(files)
        }
        updated.extra = extra

        if !appendedFileTexts.isEmpty {
            let block = appendedFileTexts.joined(separator: "\n\n")
            updated.text = updated.text.isEmpty ? block : "\(updated.text)\n\n\(block)"
        }

        return updated
    }

    /// Searches all chats of a character for messages matching every whitespace-separated fragment in `query`.
    public func searchChats(avatar: String, query: String) -> [ChatSearchHit] {
        guard !ChatBranchAndSearch.queryFragments(query).isEmpty else { return [] }
        let folder = chatFolder(forAvatar: avatar)
        let files = contents(of: folder, withExtension: "jsonl")
            .filter { $0.lastPathComponent.hasSuffix(".jsonl") }
            .sorted {
                (attributes(of: $0).modified ?? .distantPast) > (attributes(of: $1).modified ?? .distantPast)
            }
        var results: [ChatSearchHit] = []
        for url in files {
            guard let data = try? Data(contentsOf: url) else { continue }
            let chatID = String(url.lastPathComponent.dropLast(6))
            let chatFile = ChatFile.parse(data)
            results.append(contentsOf: ChatBranchAndSearch.searchMessages(in: chatFile, chatID: chatID, query: query))
        }
        return results
    }

    /// Imports a `.jsonl` chat file into `chats/<characterFolder>/` with a unique filename, returning its `chatID`.
    public func importChat(_ data: Data, avatar: String, fileName: String) throws -> String {
        let parsedLines = JSON.parseLines(data).compactMap { $0 }.filter(\.isTruthy)
        guard let firstHeader = parsedLines.first?.objectValue,
              firstHeader["chat_metadata"] != nil || firstHeader["user_name"] != nil || firstHeader["name"] != nil || parsedLines.count > 1 else {
            throw DataStoreError.invalidFile(fileName)
        }
        let parsed = ChatFile.parse(data)
        guard !parsed.header.isEmpty || !parsed.messages.isEmpty else {
            throw DataStoreError.invalidFile(fileName)
        }
        let rawBase = fileName.lowercased().hasSuffix(".jsonl") ? String(fileName.dropLast(6)) : fileName
        let sanitizedBase = STFormat.sanitizeFileName(rawBase)
        let base = sanitizedBase.isEmpty ? "Imported Chat" : sanitizedBase
        let folder = chatFolder(forAvatar: avatar)
        let chatID = uniqueChatID(base: base, in: folder)
        try saveChat(parsed, avatar: avatar, chat: chatID, force: true)
        return chatID
    }

    /// Creates and saves a branch chat up to `index`, and updates `sourceChatName` with `bookmark_link`.
    public func createBranch(
        from file: ChatFile,
        avatar: String,
        sourceChatName: String,
        upToMessageIndex index: Int,
        characterName: String
    ) throws -> (branchName: String, branchFile: ChatFile, updatedSource: ChatFile) {
        let existing = listChats(avatar: avatar).map(\.fileID)
        let result = ChatBranchAndSearch.createBranch(
            from: file,
            upToMessageIndex: index,
            characterName: characterName,
            sourceChatName: sourceChatName,
            existingNames: existing
        )
        try saveChat(result.branchFile, avatar: avatar, chat: result.branchName, force: true)
        try saveChat(result.updatedSource, avatar: avatar, chat: sourceChatName, force: true)
        return result
    }

    // MARK: Private helpers

    private func ensuredImageFileName(_ fileName: String, mimeType: String) -> String {
        let trimmed = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed.contains(".") {
            return trimmed
        }
        let ext: String = switch mimeType.lowercased() {
        case "image/jpeg", "image/jpg": "jpg"
        case "image/webp": "webp"
        case "image/gif": "gif"
        case "image/heic": "heic"
        default: "png"
        }
        let base = trimmed.isEmpty ? "image" : trimmed
        return "\(base).\(ext)"
    }

    private func uniqueFileName(_ sanitizedFile: String, in directory: URL) -> String {
        guard fileExists(directory.appendingPathComponent(sanitizedFile, isDirectory: false)) else {
            return sanitizedFile
        }
        let url = URL(fileURLWithPath: sanitizedFile)
        let ext = url.pathExtension
        let stem = ext.isEmpty ? sanitizedFile : String(sanitizedFile.dropLast(ext.count + 1))
        for index in 1..<10_000 {
            let candidate = ext.isEmpty ? "\(stem)-\(index)" : "\(stem)-\(index).\(ext)"
            if !fileExists(directory.appendingPathComponent(candidate, isDirectory: false)) {
                return candidate
            }
        }
        return "\(UUID().uuidString)-\(sanitizedFile)"
    }

    private func uniqueChatID(base: String, in folder: URL) -> String {
        for index in 0..<10_000 {
            let candidate = index == 0 ? base : "\(base) \(index)"
            let url = folder.appendingPathComponent(STFormat.sanitizeFileName(candidate + ".jsonl"))
            if !fileExists(url) {
                return candidate
            }
        }
        return "\(base) \(UUID().uuidString.prefix(8))"
    }

    private func safeRelativeComponents(_ rawPath: String) -> [String]? {
        var cleaned = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if let queryIndex = cleaned.firstIndex(of: "?") {
            cleaned = String(cleaned[..<queryIndex])
        }
        while cleaned.hasPrefix("/") {
            cleaned.removeFirst()
        }
        guard !cleaned.isEmpty, !cleaned.contains("\\") else {
            return nil
        }
        let components = cleaned.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !components.isEmpty, !components.contains(".."), !components.contains(".") else {
            return nil
        }
        return components
    }

    private func isUnder(_ fileURL: URL, parent: URL) -> Bool {
        let filePath = fileURL.standardizedFileURL.path
        let parentPath = parent.standardizedFileURL.path
        let prefix = parentPath.hasSuffix("/") ? parentPath : parentPath + "/"
        return filePath.hasPrefix(prefix)
    }
}

// MARK: - Pure Foundation image inspection

private enum ImageInspector {
    static func mimeType(for data: Data, pathExtension: String) -> String? {
        let bytes = [UInt8](data.prefix(16))
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) {
            return "image/png"
        }
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) {
            return "image/jpeg"
        }
        if bytes.count >= 6,
           bytes[0] == 0x47, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x38,
           (bytes[4] == 0x37 || bytes[4] == 0x39), bytes[5] == 0x61 {
            return "image/gif"
        }
        if bytes.count >= 12,
           bytes[0...3].elementsEqual([0x52, 0x49, 0x46, 0x46]),
           bytes[8...11].elementsEqual([0x57, 0x45, 0x42, 0x50]) {
            return "image/webp"
        }
        if bytes.starts(with: [0x42, 0x4D]) {
            return "image/bmp"
        }
        switch pathExtension.lowercased() {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "bmp": return "image/bmp"
        case "tif", "tiff": return "image/tiff"
        case "avif": return "image/avif"
        case "heic": return "image/heic"
        case "heif": return "image/heif"
        default: return nil
        }
    }

    static func dimensions(for data: Data) -> (width: Int, height: Int)? {
        let bytes = [UInt8](data)
        if bytes.count >= 24,
           bytes.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
           bytes[12...15].elementsEqual([0x49, 0x48, 0x44, 0x52]) {
            let width = (Int(bytes[16]) << 24) | (Int(bytes[17]) << 16) | (Int(bytes[18]) << 8) | Int(bytes[19])
            let height = (Int(bytes[20]) << 24) | (Int(bytes[21]) << 16) | (Int(bytes[22]) << 8) | Int(bytes[23])
            return (width > 0 && height > 0) ? (width, height) : nil
        }
        if bytes.count >= 10,
           bytes[0] == 0x47, bytes[1] == 0x49, bytes[2] == 0x46 {
            let width = Int(bytes[6]) | (Int(bytes[7]) << 8)
            let height = Int(bytes[8]) | (Int(bytes[9]) << 8)
            return (width > 0 && height > 0) ? (width, height) : nil
        }
        if bytes.count >= 4, bytes[0] == 0xFF, bytes[1] == 0xD8 {
            return jpegDimensions(bytes)
        }
        return nil
    }

    private static func jpegDimensions(_ bytes: [UInt8]) -> (width: Int, height: Int)? {
        var index = 2
        while index + 1 < bytes.count {
            if bytes[index] != 0xFF {
                index += 1
                continue
            }
            while index < bytes.count, bytes[index] == 0xFF {
                index += 1
            }
            guard index < bytes.count else { break }
            let marker = bytes[index]
            index += 1
            if marker == 0xD9 || marker == 0xDA {
                break
            }
            if marker == 0x00 || marker == 0x01 || (0xD0...0xD7).contains(marker) {
                continue
            }
            guard index + 1 < bytes.count else { break }
            let length = (Int(bytes[index]) << 8) | Int(bytes[index + 1])
            guard length >= 2, index + length <= bytes.count else { break }
            let isSOF = (0xC0...0xC3).contains(marker) || (0xC5...0xC7).contains(marker)
                || (0xC9...0xCB).contains(marker) || (0xCD...0xCF).contains(marker)
            if isSOF, length >= 7, index + 6 < bytes.count {
                let height = (Int(bytes[index + 3]) << 8) | Int(bytes[index + 4])
                let width = (Int(bytes[index + 5]) << 8) | Int(bytes[index + 6])
                return (width > 0 && height > 0) ? (width, height) : nil
            }
            index += length
        }
        return nil
    }
}
