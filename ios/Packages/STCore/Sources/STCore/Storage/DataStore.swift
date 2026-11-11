import Foundation

public enum DataStoreError: Error, Equatable, Sendable, LocalizedError {
    case notFound(String)
    case alreadyExists(String)
    case invalidName(String)
    /// The chat on disk was changed by someone else since it was loaded.
    case integrityMismatch(chat: String)
    case invalidFile(String)

    public var errorDescription: String? {
        switch self {
        case .notFound(let name): "No se encontró «\(name)»."
        case .alreadyExists(let name): "Ya existe «\(name)»."
        case .invalidName(let name): "El nombre «\(name)» no es válido."
        case .integrityMismatch(let chat):
            "El chat «\(chat)» cambió en el disco desde que se abrió. Se guardó sin sobrescribirlo."
        case .invalidFile(let name): "El archivo «\(name)» no tiene un formato válido."
        }
    }
}

/// Reads and writes the SillyTavern data folder.
///
/// This replaces the file endpoints of the Node server (`src/endpoints/*.js`). It is a
/// value type with no shared state; callers serialize writes to the same file.
public struct DataStore: Sendable {
    public let directories: UserDirectories
    /// Current time; injectable for tests.
    public let now: @Sendable () -> Date
    public let timeZone: TimeZone

    public init(root: URL, now: @escaping @Sendable () -> Date = { Date() }, timeZone: TimeZone = .current) {
        directories = UserDirectories(root: root)
        self.now = now
        self.timeZone = timeZone
    }

    var humanizedNow: String {
        STFormat.humanizedDateTime(now(), timeZone: timeZone)
    }

    // MARK: File helpers

    func fileExists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    /// Whether `url` stays inside the data folder once links are followed.
    /// Only the part of the path that exists can be a link, so only that part
    /// is resolved: `resolvingSymlinksInPath` keeps `/private` on a path that
    /// does not exist yet, and iOS's `/var` is a link to `/private/var`.
    func staysInsideRoot(_ url: URL) -> Bool {
        let manager = FileManager.default
        var existing = url.standardizedFileURL
        // `attributesOfItem` does not follow links, so a dangling one counts as there.
        while (try? manager.attributesOfItem(atPath: existing.path)) == nil {
            let parent = existing.deletingLastPathComponent()
            guard parent.path != existing.path else { return false }
            existing = parent
        }
        let root = directories.root.resolvingSymlinksInPath().standardizedFileURL.path
        let resolved = existing.resolvingSymlinksInPath().standardizedFileURL.path
        let rootPrefix = root.hasSuffix("/") ? root : root + "/"
        return resolved == root || resolved.hasPrefix(rootPrefix)
    }

    func write(_ data: Data, to url: URL) throws {
        let folder = url.deletingLastPathComponent()
        if !fileExists(folder) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try data.write(to: url, options: .atomic)
    }

    func contents(of folder: URL, withExtension pathExtension: String) -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return urls.filter { url in
            url.pathExtension.lowercased() == pathExtension
                && ((try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false)
        }
    }

    func attributes(of url: URL) -> (size: Int, modified: Date?, created: Date?) {
        let attributes = (try? FileManager.default.attributesOfItem(atPath: url.path)) ?? [:]
        let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
        return (size, attributes[.modificationDate] as? Date, attributes[.creationDate] as? Date)
    }

    /// A JSON file written the way SillyTavern writes its settings and presets:
    /// `JSON.stringify(value, null, 4)`.
    func writePrettyJSON(_ object: JSONObject, to url: URL) throws {
        try write(JSON.stringifyData(.object(object), indent: 4), to: url)
    }

    func readJSONObject(at url: URL) throws -> JSONObject {
        guard fileExists(url) else {
            throw DataStoreError.notFound(url.lastPathComponent)
        }
        guard case .object(let object) = try JSON.parse(Data(contentsOf: url)) else {
            throw DataStoreError.invalidFile(url.lastPathComponent)
        }
        return object
    }

    /// Names (without extension) of the JSON files in a folder, sorted for display.
    func jsonFileNames(in folder: URL) -> [String] {
        contents(of: folder, withExtension: "json")
            .map { $0.deletingPathExtension().lastPathComponent }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}
