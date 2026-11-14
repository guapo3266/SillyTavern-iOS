import Foundation

/// Settings, World Info, presets and other JSON files of the data folder.
extension DataStore {
    // MARK: Settings

    /// `settings.json`, or `nil` before the first save.
    public func loadSettings() throws -> JSONObject? {
        guard fileExists(directories.settingsFile) else {
            return nil
        }
        return try readJSONObject(at: directories.settingsFile)
    }

    public func saveSettings(_ settings: JSONObject) throws {
        try writePrettyJSON(settings, to: directories.settingsFile)
    }

    // MARK: World Info

    public func worldNames() -> [String] {
        jsonFileNames(in: directories.worlds)
    }

    public func loadWorld(named name: String) throws -> JSONObject {
        try readJSONObject(at: worldURL(name))
    }

    /// Like `/api/worldinfo/edit`: the file must contain an `entries` object.
    public func saveWorld(_ world: JSONObject, named name: String) throws {
        guard !name.isEmpty else {
            throw DataStoreError.invalidName(name)
        }
        guard world.contains("entries") else {
            throw DataStoreError.invalidFile(name)
        }
        try writePrettyJSON(world, to: worldURL(name))
    }

    public func deleteWorld(named name: String) throws {
        let url = worldURL(name)
        guard fileExists(url) else {
            throw DataStoreError.notFound(name)
        }
        try FileManager.default.removeItem(at: url)
    }

    private func worldURL(_ name: String) -> URL {
        directories.worlds.appendingPathComponent(STFormat.sanitizeFileName(name + ".json"))
    }

    // MARK: Generic JSON folders

    /// The JSON-file folders the app manages, each holding one object per file.
    public enum JSONFolder: Sendable, CaseIterable {
        /// Chat Completion presets (`OpenAI Settings/`).
        case chatCompletionPresets
        case themes
        case quickReplies
        case reasoningTemplates
        case groups

        func url(in directories: UserDirectories) -> URL {
            switch self {
            case .chatCompletionPresets: directories.openAISettings
            case .themes: directories.themes
            case .quickReplies: directories.quickReplies
            case .reasoningTemplates: directories.reasoning
            case .groups: directories.groups
            }
        }
    }

    public func names(in folder: JSONFolder) -> [String] {
        jsonFileNames(in: folder.url(in: directories))
    }

    public func load(_ name: String, from folder: JSONFolder) throws -> JSONObject {
        try readJSONObject(at: url(name, in: folder))
    }

    public func save(_ object: JSONObject, named name: String, in folder: JSONFolder) throws {
        let sanitized = STFormat.sanitizeFileName(name)
        guard !sanitized.isEmpty else {
            throw DataStoreError.invalidName(name)
        }
        try writePrettyJSON(object, to: url(sanitized, in: folder))
    }

    public func delete(_ name: String, from folder: JSONFolder) throws {
        let fileURL = url(name, in: folder)
        guard fileExists(fileURL) else {
            throw DataStoreError.notFound(name)
        }
        try FileManager.default.removeItem(at: fileURL)
    }

    private func url(_ name: String, in folder: JSONFolder) -> URL {
        folder.url(in: directories).appendingPathComponent(STFormat.sanitizeFileName(name + ".json"))
    }

    // MARK: Images

    /// File names of the chat backgrounds, sorted by name.
    public func backgroundNames() -> [String] {
        imageNames(in: directories.backgrounds)
    }

    /// File names of the persona avatars.
    public func personaAvatarNames() -> [String] {
        imageNames(in: directories.avatars)
    }

    private func imageNames(in folder: URL) -> [String] {
        let extensions: Set<String> = ["png", "jpg", "jpeg", "webp", "gif", "bmp", "avif", "heic"]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return urls
            .filter { extensions.contains($0.pathExtension.lowercased()) }
            .map(\.lastPathComponent)
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

/// Copies SillyTavern's default content into a new data folder
/// (`checkForNewContent` in `src/endpoints/content-manager.js`).
public struct ContentSeeder: Sendable {
    /// Content types the port uses. Presets and templates of the left-out Text
    /// Completion, Kobold and NovelAI APIs are not copied.
    public static let seededTypes: Set<String> = [
        "settings", "character", "background", "world", "avatar", "theme", "openai_preset", "quick_replies", "reasoning",
    ]

    /// `default/content`, bundled with the app.
    public let contentRoot: URL
    public let directories: UserDirectories

    public init(contentRoot: URL, directories: UserDirectories) {
        self.contentRoot = contentRoot
        self.directories = directories
    }

    /// Copies every item not yet recorded in `content.log` and records it, so content
    /// the user deleted is not brought back. Existing files are never overwritten.
    ///
    /// An item may carry `target`, the file name to copy it as. The port's own
    /// content uses it for names with accents («Rol Rápido.json»): the bundled
    /// file keeps an ASCII name, because a non-ASCII one did not survive the IPA's
    /// trip through Codemagic's zip and Sideloadly (build #30 never found it), and
    /// the accented name comes from `index.json`, decoded here as UTF-8.
    /// - Returns: the content items that were copied.
    @discardableResult
    public func seed() throws -> [String] {
        let fileManager = FileManager.default
        let indexURL = contentRoot.appendingPathComponent("index.json")
        guard case .array(let index) = try JSON.parse(Data(contentsOf: indexURL)) else {
            throw DataStoreError.invalidFile("index.json")
        }

        let logURL = directories.root.appendingPathComponent("content.log")
        var log = (try? String(contentsOf: logURL, encoding: .utf8))?.components(separatedBy: "\n") ?? []
        var logged = Set(log)
        var added: [String] = []

        for item in index {
            guard let fileName = item["filename"]?.stringValue, let type = item["type"]?.stringValue,
                  !logged.contains(fileName), Self.seededTypes.contains(type),
                  let target = targetFolder(for: type) else {
                continue
            }
            let source = contentRoot.appendingPathComponent(fileName)
            guard fileManager.fileExists(atPath: source.path) else {
                continue
            }
            let destination = target.appendingPathComponent(Self.targetName(of: item) ?? source.lastPathComponent)
            log.append(fileName)
            logged.insert(fileName)
            if fileManager.fileExists(atPath: destination.path) {
                continue
            }
            try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
            try fileManager.copyItem(at: source, to: destination)
            added.append(fileName)
        }

        try Data(log.filter { !$0.isEmpty }.joined(separator: "\n").utf8).write(to: logURL, options: .atomic)
        return added
    }

    /// The `target` file name of an index item, if it is a plain file name.
    static func targetName(of item: JSONValue) -> String? {
        guard let name = item["target"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty, !name.contains("/"), !name.contains("\\"), !name.hasPrefix(".") else {
            return nil
        }
        return name
    }

    private func targetFolder(for type: String) -> URL? {
        switch type {
        case "settings": directories.root
        case "character": directories.characters
        case "background": directories.backgrounds
        case "world": directories.worlds
        case "avatar": directories.avatars
        case "theme": directories.themes
        case "openai_preset": directories.openAISettings
        case "quick_replies": directories.quickReplies
        case "reasoning": directories.reasoning
        default: nil
        }
    }
}
