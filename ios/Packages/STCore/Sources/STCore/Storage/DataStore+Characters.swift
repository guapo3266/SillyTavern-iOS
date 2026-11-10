import Foundation

/// A character file that could not be read, with the reason.
public struct CharacterLoadFailure: Sendable, Equatable {
    public var avatar: String
    public var reason: String
}

extension DataStore {
    // MARK: Reading

    /// All characters, like `/api/characters/all`. Files that cannot be read are
    /// reported instead of stopping the listing.
    public func loadCharacters() -> (characters: [TavernCharacter], failures: [CharacterLoadFailure]) {
        let files = contents(of: directories.characters, withExtension: "png")
            .filter { $0.lastPathComponent.hasSuffix(".png") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var characters: [TavernCharacter] = []
        var failures: [CharacterLoadFailure] = []
        characters.reserveCapacity(files.count)
        for file in files {
            do {
                characters.append(try loadCharacter(at: file))
            } catch {
                failures.append(CharacterLoadFailure(avatar: file.lastPathComponent, reason: String(describing: error)))
            }
        }
        return (characters, failures)
    }

    /// One character, like `/api/characters/get`.
    public func loadCharacter(avatar: String) throws -> TavernCharacter {
        let url = directories.characters.appendingPathComponent(avatar)
        guard fileExists(url) else {
            throw DataStoreError.notFound(avatar)
        }
        return try loadCharacter(at: url)
    }

    private func loadCharacter(at url: URL) throws -> TavernCharacter {
        let avatar = url.lastPathComponent
        let rawJSON = try CharacterCardPNG.read(fileAt: url)
        guard case .object(let parsed) = try JSON.parse(rawJSON) else {
            throw DataStoreError.invalidFile(avatar)
        }
        var card = CharacterCardFormat.normalize(parsed, humanizedNow: humanizedNow)
        card["avatar"] = .string(avatar)

        let fileAttributes = attributes(of: url)
        if !card["create_date"].isTruthy {
            card["create_date"] = .string(STFormat.isoString(fileAttributes.created ?? now()))
        }

        var character = TavernCharacter(avatar: avatar, card: card, rawJSON: rawJSON)
        character.dateAdded = fileAttributes.created
        let chats = chatFolderStatistics(for: avatar)
        character.chatSize = chats.size
        character.dateLastChat = chats.lastModified
        return character
    }

    /// `calculateChatSize`: total size and latest change of a character's chats.
    func chatFolderStatistics(for avatar: String) -> (size: Int, lastModified: Date?) {
        let folder = directories.chats.appendingPathComponent(TavernCharacter.chatFolderName(forAvatar: avatar), isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var size = 0
        var lastModified: Date?
        for file in files {
            let fileAttributes = attributes(of: file)
            size += fileAttributes.size
            if let modified = fileAttributes.modified, modified > (lastModified ?? .distantPast) {
                lastModified = modified
            }
        }
        return (size, lastModified)
    }

    // MARK: Writing

    /// Writes a card into a character's PNG, keeping the image.
    /// - Parameter image: new PNG image data; `nil` keeps the current image.
    public func writeCard(_ cardJSON: String, avatar: String, image: Data? = nil) throws {
        let url = directories.characters.appendingPathComponent(avatar)
        let source: Data
        if let image {
            source = image
        } else {
            guard fileExists(url) else {
                throw DataStoreError.notFound(avatar)
            }
            source = try Data(contentsOf: url)
        }
        try write(try CharacterCardPNG.write(source, cardJSON: cardJSON), to: url)
    }

    /// Saves the character editor's fields, like `/api/characters/edit`.
    ///
    /// `form` uses the editor's field names (see `CharacterCardFormat.formatData`).
    /// The card's previous JSON is passed along so unknown keys survive.
    public func saveCharacter(_ character: TavernCharacter, form: JSONObject, image: Data? = nil) throws -> TavernCharacter {
        var form = form
        form["json_data"] = .string(character.rawJSON)
        guard let name = form["ch_name"]?.stringValue, !name.isEmpty, name != "." else {
            throw DataStoreError.invalidName(form["ch_name"].jsString)
        }
        var card = CharacterCardFormat.formatData(form, humanizedNow: humanizedNow) { world in
            embeddedBook(forWorld: world)
        }
        card["chat"] = form["chat"] ?? character.card["chat"]
        card["create_date"] = form["create_date"] ?? character.card["create_date"]
        let json = JSON.stringify(.object(card))
        try writeCard(json, avatar: character.avatar, image: image)
        return try loadCharacter(avatar: character.avatar)
    }

    /// Creates a character, like `/api/characters/create`. Returns the new avatar file name.
    /// - Parameter image: PNG data for the avatar.
    public func createCharacter(form: JSONObject, image: Data) throws -> TavernCharacter {
        var form = form
        let name = STFormat.sanitizeFileName(form["ch_name"].jsString)
        guard !name.isEmpty else {
            throw DataStoreError.invalidName(form["ch_name"].jsString)
        }
        form["ch_name"] = .string(name)
        let card = CharacterCardFormat.formatData(form, humanizedNow: humanizedNow) { world in
            embeddedBook(forWorld: world)
        }
        let internalName = uniqueCharacterFileName(for: name)
        let avatar = internalName + ".png"
        let chatFolder = directories.chats.appendingPathComponent(internalName, isDirectory: true)
        if !fileExists(chatFolder) {
            try FileManager.default.createDirectory(at: chatFolder, withIntermediateDirectories: true)
        }
        try writeCard(JSON.stringify(.object(card)), avatar: avatar, image: image)
        return try loadCharacter(avatar: avatar)
    }

    /// Imports a card file (PNG with embedded data, or JSON), like `/api/characters/import`.
    /// - Parameter defaultImage: PNG used for JSON cards, which carry no image.
    public func importCharacter(data: Data, fileName: String, defaultImage: Data) throws -> TavernCharacter {
        let isPNG = data.starts(with: PNGChunks.signature)
        let rawJSON = isPNG ? try CharacterCardPNG.read(data) : String(decoding: data, as: UTF8.self)
        guard case .object(let parsed) = try JSON.parse(rawJSON),
              let card = CharacterImport.prepare(parsed, isPNG: isPNG, humanizedNow: humanizedNow, nowISO: STFormat.isoString(now())) else {
            throw DataStoreError.invalidFile(fileName)
        }
        let name = card["name"].jsString
        let internalName = uniqueCharacterFileName(for: name.isEmpty ? "character" : name)
        let avatar = internalName + ".png"
        try writeCard(JSON.stringify(.object(card)), avatar: avatar, image: isPNG ? data : defaultImage)
        return try loadCharacter(avatar: avatar)
    }

    /// `getPngName`: the name itself, or the name followed by 1, 2, ... when taken.
    func uniqueCharacterFileName(for name: String) -> String {
        let base = STFormat.sanitizeFileName(name)
        for index in 0..<10_000 {
            let candidate = index == 0 ? base : "\(base)\(index)"
            if !fileExists(directories.characters.appendingPathComponent(candidate + ".png")) {
                return candidate
            }
        }
        return base
    }

    /// Renames a character and its chat folder, like `/api/characters/rename`.
    public func renameCharacter(_ character: TavernCharacter, to newName: String) throws -> TavernCharacter {
        let name = STFormat.sanitizeFileName(newName)
        guard !name.isEmpty else {
            throw DataStoreError.invalidName(newName)
        }
        let newInternalName = uniqueCharacterFileName(for: name)
        let newAvatar = newInternalName + ".png"
        let oldURL = directories.characters.appendingPathComponent(character.avatar)

        guard case .object(let parsed) = try JSON.parse(character.rawJSON) else {
            throw DataStoreError.invalidFile(character.avatar)
        }
        var card = CharacterCardFormat.normalize(parsed, humanizedNow: humanizedNow, hoistDateISO: STFormat.isoString(now()))
        card.setValue(.string(name), atPath: "data.name")
        card.setValue(.string(name), atPath: "name")

        let image = try Data(contentsOf: oldURL)
        try writeCard(JSON.stringify(.object(card)), avatar: newAvatar, image: image)

        let oldChats = directories.chats.appendingPathComponent(character.chatFolderName, isDirectory: true)
        let newChats = directories.chats.appendingPathComponent(newInternalName, isDirectory: true)
        if fileExists(oldChats), !fileExists(newChats) {
            try FileManager.default.moveItem(at: oldChats, to: newChats)
        }
        try FileManager.default.removeItem(at: oldURL)
        return try loadCharacter(avatar: newAvatar)
    }

    /// Deletes a character, like `/api/characters/delete`.
    public func deleteCharacter(avatar: String, deleteChats: Bool) throws {
        guard avatar == STFormat.sanitizeFileName(avatar) else {
            throw DataStoreError.invalidName(avatar)
        }
        let url = directories.characters.appendingPathComponent(avatar)
        guard fileExists(url) else {
            throw DataStoreError.notFound(avatar)
        }
        try FileManager.default.removeItem(at: url)
        let folderName = TavernCharacter.chatFolderName(forAvatar: avatar)
        if deleteChats, !folderName.isEmpty {
            let folder = directories.chats.appendingPathComponent(STFormat.sanitizeFileName(folderName), isDirectory: true)
            if fileExists(folder) {
                try FileManager.default.removeItem(at: folder)
            }
        }
    }

    /// The `character_book` embedded when a card is linked to a World Info file.
    ///
    /// `charaFormatData` first takes the book as it was imported (`originalData`) and
    /// then, when the file has entries (it always does), replaces it with the
    /// converted entries, so the entries win.
    func embeddedBook(forWorld name: String) -> JSONValue? {
        guard let world = try? loadWorld(named: name) else {
            return nil
        }
        if let entries = world["entries"]?.objectValue {
            return .object(WorldInfoConversion.characterBook(name: name, entries: entries))
        }
        if let original = world["originalData"], original.isTruthy {
            return original
        }
        return nil
    }
}
