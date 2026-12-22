import Foundation

// Importing a SillyTavern user folder (`data/default-user/`) from a zip.
//
// Unlike restoring one of the app's own backups, the archive can come from
// anywhere: the whole folder zipped by hand (with `default-user/` or
// `data/default-user/` around it), SillyTavern's own user backup, or just a few
// cards and lorebooks. The importer finds the data folder inside the archive,
// keeps only what the app reads, never touches the API keys (`secrets.json`),
// and when a file already exists keeps whichever copy is newer.

/// A part of a SillyTavern user folder, as the importer groups it.
public enum SillyTavernImportCategory: String, CaseIterable, Sendable, Identifiable {
    case characters, chats, groups, worlds, personas, backgrounds, presets, quickReplies, themes, files, settings

    public var id: String { rawValue }
}

/// One file to import, with its path inside the data folder (`characters/Ana.png`).
public struct SillyTavernImportItem: Sendable {
    public let path: String
    /// Where the file sits in the archive; it is read from there on import.
    public let archivePath: String
    public let modified: Date
    /// Uncompressed size in bytes.
    public let size: Int
    public let category: SillyTavernImportCategory
}

/// What an archive holds that the app can import, found before anything is written.
public struct SillyTavernImportPlan: Sendable {
    public var items: [SillyTavernImportItem] = []
    /// The zip itself (mapped from disk when possible). Files stay compressed
    /// in it until the import writes them, one at a time.
    public var archive = Data()
    /// Entries left out on purpose: API keys, automatic backups, thumbnails,
    /// `.bak` copies, extensions and anything outside the data folder.
    public var ignored = 0

    public init() {}

    public func count(_ category: SillyTavernImportCategory) -> Int {
        items.reduce(0) { $0 + ($1.category == category ? 1 : 0) }
    }

    /// The categories present in the archive, in a stable order.
    public var categories: [SillyTavernImportCategory] {
        SillyTavernImportCategory.allCases.filter { count($0) > 0 }
    }

    public var isEmpty: Bool { items.isEmpty }
}

/// What an import did.
public struct SillyTavernImportSummary: Sendable, Equatable {
    public var added = 0
    public var updated = 0
    /// Files the app already had in the same or a newer version.
    public var unchanged = 0
    /// Character files written (added or updated), to check their embedded lorebooks.
    public var characterAvatars: [String] = []
    /// Chat Completion presets written (added or updated), by name.
    public var presetNames: [String] = []
    /// `settings.json` was imported.
    public var importedSettings = false

    public init() {}

    /// The active preset, when this import replaced its file and should be
    /// applied again.
    ///
    /// SillyTavern works from a copy of the preset kept in the settings and
    /// ignores choosing the preset that is already chosen, so a newer file
    /// from a zip went unused until the user picked another preset and came
    /// back. The app applies it right away instead. Imported settings bring
    /// their own copy, so then nothing is applied.
    public func presetToReapply(activePresetName: String) -> String? {
        guard !importedSettings, !activePresetName.isEmpty else { return nil }
        let active = activePresetName.precomposedStringWithCanonicalMapping
        return presetNames.first { $0.precomposedStringWithCanonicalMapping == active }
    }
}

public enum SillyTavernImport {
    /// Folders of SillyTavern's `data/<user>/` that the app reads, and what each holds.
    static let folders: [String: SillyTavernImportCategory] = [
        "characters": .characters,
        "chats": .chats,
        "group chats": .chats,
        "groups": .groups,
        "worlds": .worlds,
        "User Avatars": .personas,
        "backgrounds": .backgrounds,
        "OpenAI Settings": .presets,
        "QuickReplies": .quickReplies,
        "themes": .themes,
        "user": .files,
    ]

    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "webp", "gif", "bmp", "avif", "heic"]

    /// `oai_settings` keys that hold the app's working connection. Imported
    /// settings keep the app's values for them, so the app still reaches the
    /// same API (SillyTavern may point at a source the app does not support).
    static let connectionKeys = ["chat_completion_source", "custom_url", "deepseek_model", "custom_model", NanoGPT.providersKey, NanoGPT.avoidedKey]

    /// `power_user` keys that are the app's own preferences: the library order,
    /// background shade, color scheme, and reading font family.
    static let appPreferenceKeys = [
        "sort_field",
        "sort_order",
        "sort_rule",
        "ios_background_dim",
        "ios_color_scheme",
        "ios_font_family",
    ]

    /// The archive's data folder: the path in front of `characters/`, `chats/`,
    /// `settings.json`… shared by most entries. "" when they sit at the top,
    /// "default-user" or "data/default-user" when the zip wraps them; nil when
    /// nothing in the archive looks like SillyTavern data.
    public static func dataRoot(of paths: [String]) -> String? {
        var votes: [String: Int] = [:]
        for path in paths {
            let parts = components(path)
            guard let last = parts.last else { continue }
            if last == "settings.json" {
                votes[parts.dropLast().joined(separator: "/"), default: 0] += 1
                continue
            }
            if let index = parts.dropLast().firstIndex(where: { folders[$0] != nil }) {
                votes[parts[..<index].joined(separator: "/"), default: 0] += 1
            }
        }
        // Most entries win; on a tie, the shorter (outer) folder.
        return votes.max { lhs, rhs in
            lhs.value != rhs.value ? lhs.value < rhs.value : lhs.key.count > rhs.key.count
        }?.key
    }

    /// Where an archive path goes in the data folder, or nil to leave it out.
    public static func classify(_ path: String, root: String) -> (path: String, category: SillyTavernImportCategory)? {
        var parts = components(path)
        let rootParts = components(root)
        guard parts.count > rootParts.count, Array(parts.prefix(rootParts.count)) == rootParts else { return nil }
        parts.removeFirst(rootParts.count)
        guard !parts.contains(where: { $0.hasPrefix(".") || $0 == "__MACOSX" }) else { return nil }
        if parts == ["settings.json"] {
            return ("settings.json", .settings)
        }
        guard parts.count >= 2, let category = folders[parts[0]] else { return nil }
        let ext = fileExtension(parts[parts.count - 1])
        let depth = parts.count - 1
        let accepted: Bool
        switch parts[0] {
        case "characters":
            // Only the cards themselves: `.bak` copies and sprite folders stay out.
            accepted = depth == 1 && ext == "png"
        case "chats":
            accepted = depth == 2 && ext == "jsonl"
        case "group chats":
            accepted = depth == 1 && ext == "jsonl"
        case "User Avatars", "backgrounds":
            accepted = depth == 1 && imageExtensions.contains(ext)
        case "groups", "worlds", "OpenAI Settings", "QuickReplies", "themes":
            accepted = depth == 1 && ext == "json"
        case "user":
            // Data Bank files and the images attached to messages.
            accepted = depth >= 2 && (parts[1] == "files" || parts[1] == "images")
        default:
            accepted = false
        }
        return accepted ? (parts.joined(separator: "/"), category) : nil
    }

    /// Lists what the app can import from a zip. Nothing is decompressed here:
    /// a large backup would not fit in memory, so the import reads each file
    /// from the archive as it writes it.
    public static func plan(zip data: Data) throws -> SillyTavernImportPlan {
        let entries = try ZipArchive.list(data)
        var plan = SillyTavernImportPlan()
        guard let root = dataRoot(of: entries.map(\.path)) else {
            plan.ignored = entries.count
            return plan
        }
        plan.archive = data
        for entry in entries {
            guard let target = classify(entry.path, root: root) else { continue }
            plan.items.append(SillyTavernImportItem(
                path: target.path,
                archivePath: entry.path,
                modified: entry.modified,
                size: entry.size,
                category: target.category
            ))
        }
        plan.ignored = entries.count - plan.items.count
        return plan
    }

    /// The imported settings, keeping the app's connection (provider, URL and
    /// models) and its own preferences (library order, background shade).
    public static func mergeSettings(imported: JSONObject, current: JSONObject?) -> JSONObject {
        var result = imported
        if let currentOAI = current?["oai_settings"]?.objectValue {
            var oai = imported["oai_settings"]?.objectValue ?? JSONObject()
            for key in connectionKeys {
                if let value = currentOAI[key] {
                    oai[key] = value
                }
            }
            result["oai_settings"] = .object(oai)
        }
        if let currentPower = current?["power_user"]?.objectValue {
            var power = imported["power_user"]?.objectValue ?? JSONObject()
            for key in appPreferenceKeys {
                if let value = currentPower[key] {
                    power[key] = value
                }
            }
            result["power_user"] = .object(power)
        }
        // SillyTavern's extra headers were written for its own server, which
        // the app's connection may replace: they stay tied to that server.
        if var oai = result["oai_settings"]?.objectValue {
            let importedURL = imported["oai_settings"]?["custom_url"]?.stringValue ?? ""
            ChatCompletionSettings.bindIncludeHeaders(in: &oai, to: importedURL)
            result["oai_settings"] = .object(oai)
        }
        return result
    }

    static func components(_ path: String) -> [String] {
        path.replacingOccurrences(of: "\\", with: "/").split(separator: "/").map(String.init)
    }

    static func fileExtension(_ name: String) -> String {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return "" }
        return String(name[name.index(after: dot)...]).lowercased()
    }
}

extension DataStore {
    /// Writes a SillyTavern import. Files the app lacks are added; files it has
    /// are replaced only by a newer copy, so nothing more recent is lost.
    /// `settings.json` is merged, keeping the app's connection.
    public func importSillyTavern(
        _ plan: SillyTavernImportPlan,
        categories: Set<SillyTavernImportCategory>
    ) throws -> SillyTavernImportSummary {
        var summary = SillyTavernImportSummary()
        // Decided from the listing first: older copies are never decompressed.
        var wanted: [String: SillyTavernImportItem] = [:]
        var targets = Set<String>()
        for item in plan.items where categories.contains(item.category) {
            if item.category != .settings {
                let target = directories.root.appendingPathComponent(item.path, isDirectory: false)
                if fileExists(target) {
                    let current = attributes(of: target).modified ?? .distantPast
                    // Zip times have a two-second resolution.
                    guard item.modified.timeIntervalSince(current) > 2 else {
                        summary.unchanged += 1
                        continue
                    }
                }
            }
            guard wanted[item.archivePath] == nil, targets.insert(item.path.lowercased()).inserted else {
                throw ZipError.conflictingPath(item.path)
            }
            wanted[item.archivePath] = item
        }
        guard !wanted.isEmpty else { return summary }

        let manager = FileManager.default
        let token = UUID().uuidString
        let root = directories.root.resolvingSymlinksInPath().standardizedFileURL
        let staging = root.appendingPathComponent(".import-\(token)", isDirectory: true)
        let originals = root.appendingPathComponent(".before-import-\(token)", isDirectory: true)
        defer { try? manager.removeItem(at: staging) }
        var staged: [SillyTavernImportItem] = []
        // Check CRCs and prepare the selected files before changing the library.
        try ZipArchive.forEachEntry(plan.archive, include: { wanted[$0] != nil }) { entry in
            guard let item = wanted[entry.path] else { return }
            let file = staging.appendingPathComponent(item.path, isDirectory: false)
            if item.category == .settings {
                guard let imported = JSON.tryParse(entry.data)?.objectValue else {
                    throw ZipError.corruptEntry(entry.path)
                }
                let current = try? loadSettings()
                try writePrettyJSON(SillyTavernImport.mergeSettings(imported: imported, current: current), to: file)
            } else {
                if [.groups, .worlds, .presets, .quickReplies, .themes].contains(item.category),
                   JSON.tryParse(entry.data)?.objectValue == nil {
                    throw ZipError.corruptEntry(entry.path)
                }
                try write(entry.data, to: file)
                try? manager.setAttributes([.modificationDate: item.modified], ofItemAtPath: file.path)
            }
            staged.append(item)
        }
        guard staged.count == wanted.count else { throw ZipError.invalidArchive }

        var installed: [URL] = []
        var previous: [(target: URL, backup: URL)] = []
        var createdFolders: [URL] = []
        do {
            for item in staged {
                let target = root.appendingPathComponent(item.path, isDirectory: false)
                guard staysInsideRoot(target) else { throw ZipError.unsafePath(item.path) }
                try createImportFolders(for: target, inside: root, created: &createdFolders)
                var isDirectory: ObjCBool = false
                let existed = manager.fileExists(atPath: target.path, isDirectory: &isDirectory)
                if existed {
                    guard !isDirectory.boolValue else { throw ZipError.conflictingPath(item.path) }
                    if item.category != .settings,
                       item.modified.timeIntervalSince(attributes(of: target).modified ?? .distantPast) <= 2 {
                        summary.unchanged += 1
                        continue
                    }
                    let backup = originals.appendingPathComponent(item.path, isDirectory: false)
                    try manager.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try manager.moveItem(at: target, to: backup)
                    previous.append((target, backup))
                }
                try manager.moveItem(at: staging.appendingPathComponent(item.path), to: target)
                installed.append(target)
                if existed { summary.updated += 1 } else { summary.added += 1 }
                switch item.category {
                case .characters:
                    summary.characterAvatars.append(target.lastPathComponent)
                case .presets:
                    summary.presetNames.append(target.deletingPathExtension().lastPathComponent)
                case .settings:
                    summary.importedSettings = true
                default:
                    break
                }
            }
        } catch {
            var restored = true
            for file in installed.reversed() {
                if (try? manager.removeItem(at: file)) == nil { restored = false }
            }
            for (target, backup) in previous.reversed() {
                if (try? manager.moveItem(at: backup, to: target)) == nil { restored = false }
            }
            for folder in createdFolders.reversed() where (try? manager.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
                try? manager.removeItem(at: folder)
            }
            guard restored else { throw ZipError.rollbackFailed(originals.lastPathComponent) }
            try? manager.removeItem(at: originals)
            throw error
        }
        try? manager.removeItem(at: originals)
        return summary
    }

    private func createImportFolders(for target: URL, inside root: URL, created: inout [URL]) throws {
        let manager = FileManager.default
        var missing: [URL] = []
        var folder = target.deletingLastPathComponent()
        while folder.path != root.path {
            var isDirectory: ObjCBool = false
            if manager.fileExists(atPath: folder.path, isDirectory: &isDirectory) {
                guard isDirectory.boolValue else { throw ZipError.conflictingPath(folder.lastPathComponent) }
                break
            }
            missing.append(folder)
            folder.deleteLastPathComponent()
        }
        for folder in missing.reversed() {
            try manager.createDirectory(at: folder, withIntermediateDirectories: false)
            created.append(folder)
        }
    }
}
