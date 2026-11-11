import Foundation

public enum ZipError: Error, Equatable, Sendable, LocalizedError {
    case invalidArchive
    case corruptEntry(String)
    case unsupportedMethod(UInt16, entry: String)
    case unsafePath(String)
    case crcMismatch(entry: String, expected: UInt32, actual: UInt32)
    case compressionFailed(String)
    /// No file of the app's data folder: nothing to restore.
    case notABackup
    /// "Replace everything" without `settings.json` would leave the app without settings.
    case incompleteBackup

    public var errorDescription: String? {
        switch self {
        case .invalidArchive: "El archivo ZIP no es válido."
        case .corruptEntry(let name): "La entrada «\(name)» está dañada."
        case .unsupportedMethod(let method, let name): "Método de compresión no compatible (\(method)) en «\(name)»."
        case .unsafePath(let name): "Ruta no segura en el ZIP: «\(name)»."
        case .crcMismatch(let name, _, _): "Error de suma de verificación en «\(name)»."
        case .compressionFailed(let name): "Error al comprimir o descomprimir «\(name)»."
        case .notABackup: "Este ZIP no es una copia de seguridad de la app. No se cambió nada."
        case .incompleteBackup: "A esta copia le falta settings.json, así que no puede reemplazarlo todo. No se cambió nada."
        }
    }
}

/// An entry as the central directory lists it, before any decompression.
public struct ZipEntryInfo: Sendable, Equatable {
    public let path: String
    public let modified: Date
    /// Uncompressed size in bytes.
    public let size: Int
}

public struct ZipEntry: Sendable, Equatable {
    public var path: String
    public var data: Data
    public var modified: Date

    public init(path: String, data: Data, modified: Date = Date()) {
        self.path = path
        self.data = data
        self.modified = modified
    }
}

/// Pure-Swift PKZIP reader and writer using standard PKZIP headers, `CRC32`,
/// and Apple's raw-deflate `NSData.CompressionAlgorithm.zlib`.
public enum ZipArchive {
    private static let localHeaderSignature: UInt32 = 0x0403_4B50
    private static let centralHeaderSignature: UInt32 = 0x0201_4B50
    private static let endOfCentralDirSignature: UInt32 = 0x0605_4B50

    private static let methodStored: UInt16 = 0
    private static let methodDeflate: UInt16 = 8
    private static let utf8Flag: UInt16 = 0x0800
    private static let dataDescriptorFlag: UInt16 = 0x0008

    /// Validates that a ZIP archive path is relative and cannot escape the extraction root.
    public static func validatePath(_ rawPath: String) throws -> String {
        guard !rawPath.isEmpty,
              !rawPath.hasPrefix("/"),
              !rawPath.hasPrefix("\\"),
              !rawPath.contains("\0"),
              !rawPath.contains("..") else {
            throw ZipError.unsafePath(rawPath)
        }
        // Reject Windows drive-letter prefixes like `C:...`.
        if rawPath.count >= 2 {
            let second = rawPath[rawPath.index(after: rawPath.startIndex)]
            if second == ":" {
                throw ZipError.unsafePath(rawPath)
            }
        }
        let normalized = rawPath.replacingOccurrences(of: "\\", with: "/")
        let components = normalized.split(separator: "/", omittingEmptySubsequences: false)
        for (index, component) in components.enumerated() {
            if component == "." || component == ".." {
                throw ZipError.unsafePath(rawPath)
            }
            // Allow a single trailing slash for directory entries, reject empty interior segments.
            if component.isEmpty && index != components.count - 1 {
                throw ZipError.unsafePath(rawPath)
            }
        }
        return normalized
    }

    public static func encode(_ entries: [ZipEntry], compress: Bool = true) throws -> Data {
        var output = Data()
        var centralDirectory = Data()
        var recordCount: UInt16 = 0

        for entry in entries {
            let safePath = try validatePath(entry.path)
            guard !safePath.hasSuffix("/") else {
                continue
            }
            let nameBytes = Array(safePath.utf8)
            guard nameBytes.count <= Int(UInt16.max),
                  entry.data.count <= Int(UInt32.max) else {
                throw ZipError.corruptEntry(safePath)
            }

            let crc = CRC32.checksum(entry.data)
            let (method, payload) = compressPayload(entry.data, compress: compress, entryName: safePath)
            let (dosTime, dosDate) = dosDateTime(from: entry.modified)
            guard output.count <= Int(UInt32.max) else {
                throw ZipError.invalidArchive
            }
            let localOffset = UInt32(output.count)

            // Local File Header (30 bytes + filename)
            appendUInt32(localHeaderSignature, to: &output)
            appendUInt16(20, to: &output) // version needed: 2.0
            appendUInt16(utf8Flag, to: &output)
            appendUInt16(method, to: &output)
            appendUInt16(dosTime, to: &output)
            appendUInt16(dosDate, to: &output)
            appendUInt32(crc, to: &output)
            appendUInt32(UInt32(payload.count), to: &output)
            appendUInt32(UInt32(entry.data.count), to: &output)
            appendUInt16(UInt16(nameBytes.count), to: &output)
            appendUInt16(0, to: &output) // extra field length
            output.append(contentsOf: nameBytes)
            output.append(payload)

            // Central Directory File Header (46 bytes + filename)
            appendUInt32(centralHeaderSignature, to: &centralDirectory)
            appendUInt16(0x0314, to: &centralDirectory) // version made by: Unix + 2.0
            appendUInt16(20, to: &centralDirectory) // version needed: 2.0
            appendUInt16(utf8Flag, to: &centralDirectory)
            appendUInt16(method, to: &centralDirectory)
            appendUInt16(dosTime, to: &centralDirectory)
            appendUInt16(dosDate, to: &centralDirectory)
            appendUInt32(crc, to: &centralDirectory)
            appendUInt32(UInt32(payload.count), to: &centralDirectory)
            appendUInt32(UInt32(entry.data.count), to: &centralDirectory)
            appendUInt16(UInt16(nameBytes.count), to: &centralDirectory)
            appendUInt16(0, to: &centralDirectory) // extra length
            appendUInt16(0, to: &centralDirectory) // comment length
            appendUInt16(0, to: &centralDirectory) // disk number start
            appendUInt16(0, to: &centralDirectory) // internal attributes
            appendUInt32(0o10_0644 << 16, to: &centralDirectory) // external attributes
            appendUInt32(localOffset, to: &centralDirectory)
            centralDirectory.append(contentsOf: nameBytes)

            guard recordCount < UInt16.max else {
                throw ZipError.invalidArchive
            }
            recordCount += 1
        }

        guard output.count <= Int(UInt32.max),
              centralDirectory.count <= Int(UInt32.max) else {
            throw ZipError.invalidArchive
        }
        let cdOffset = UInt32(output.count)
        let cdSize = UInt32(centralDirectory.count)
        output.append(centralDirectory)

        // End of Central Directory Record (22 bytes)
        appendUInt32(endOfCentralDirSignature, to: &output)
        appendUInt16(0, to: &output) // disk number
        appendUInt16(0, to: &output) // start disk
        appendUInt16(recordCount, to: &output)
        appendUInt16(recordCount, to: &output)
        appendUInt32(cdSize, to: &output)
        appendUInt32(cdOffset, to: &output)
        appendUInt16(0, to: &output) // comment length

        return output
    }

    /// Reads every file entry. `include` sees each path first: entries it rejects
    /// are skipped without being decompressed (useful for large archives).
    public static func decode(_ data: Data, include: (String) -> Bool = { _ in true }) throws -> [ZipEntry] {
        var result: [ZipEntry] = []
        try forEachEntry(data, include: include) { result.append($0) }
        return result
    }

    /// Every file's path, date and size, from the central directory alone:
    /// nothing is decompressed.
    public static func list(_ data: Data) throws -> [ZipEntryInfo] {
        var result: [ZipEntryInfo] = []
        try walk(data, include: { _ in true }, decompress: false) { info, _ in
            result.append(info)
        }
        return result
    }

    /// Decompresses the entries `include` accepts one at a time and hands each
    /// to `body`, so a large archive never has more than one entry in memory.
    public static func forEachEntry(
        _ data: Data,
        include: (String) -> Bool = { _ in true },
        _ body: (ZipEntry) throws -> Void
    ) throws {
        try walk(data, include: include, decompress: true) { info, payload in
            try body(ZipEntry(path: info.path, data: payload ?? Data(), modified: info.modified))
        }
    }

    private static func walk(
        _ data: Data,
        include: (String) -> Bool,
        decompress: Bool,
        _ visit: (ZipEntryInfo, Data?) throws -> Void
    ) throws {
        guard data.count >= 22 else {
            throw ZipError.invalidArchive
        }
        // Read in place: a mapped archive is never copied whole into memory.
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            let eocdOffset = try findEndOfCentralDirectory(in: bytes)
            let diskNumber = readUInt16(bytes, at: eocdOffset + 4)
            let startDisk = readUInt16(bytes, at: eocdOffset + 6)
            let diskEntries = readUInt16(bytes, at: eocdOffset + 8)
            let totalEntries = readUInt16(bytes, at: eocdOffset + 10)
            let cdSize = Int(readUInt32(bytes, at: eocdOffset + 12))
            let cdOffset = Int(readUInt32(bytes, at: eocdOffset + 16))

            guard diskNumber == 0, startDisk == 0, diskEntries == totalEntries,
                  diskEntries != UInt16.max, cdSize != Int(UInt32.max), cdOffset != Int(UInt32.max),
                  cdOffset >= 0, cdSize >= 0, cdOffset + cdSize <= eocdOffset else {
                throw ZipError.invalidArchive
            }

            var cursor = cdOffset
            let cdEnd = cdOffset + cdSize

            for _ in 0..<Int(totalEntries) {
                guard cursor + 46 <= cdEnd,
                      readUInt32(bytes, at: cursor) == centralHeaderSignature else {
                    throw ZipError.invalidArchive
                }

                let flags = readUInt16(bytes, at: cursor + 8)
                let method = readUInt16(bytes, at: cursor + 10)
                let dosTime = readUInt16(bytes, at: cursor + 12)
                let dosDate = readUInt16(bytes, at: cursor + 14)
                let expectedCRC = readUInt32(bytes, at: cursor + 16)
                let compressedSize = Int(readUInt32(bytes, at: cursor + 20))
                let uncompressedSize = Int(readUInt32(bytes, at: cursor + 24))
                let nameLength = Int(readUInt16(bytes, at: cursor + 28))
                let extraLength = Int(readUInt16(bytes, at: cursor + 30))
                let commentLength = Int(readUInt16(bytes, at: cursor + 32))
                let localOffset = Int(readUInt32(bytes, at: cursor + 42))

                let headerEnd = cursor + 46 + nameLength + extraLength + commentLength
                guard headerEnd <= cdEnd else {
                    throw ZipError.invalidArchive
                }

                let nameBytes = bytes[(cursor + 46)..<(cursor + 46 + nameLength)]
                let rawName: String
                if (flags & utf8Flag) != 0 {
                    guard let decoded = String(bytes: nameBytes, encoding: .utf8) else {
                        throw ZipError.invalidArchive
                    }
                    rawName = decoded
                } else {
                    rawName = String(decoding: nameBytes, as: UTF8.self)
                }

                let safePath = try validatePath(rawName)
                cursor = headerEnd

                // Skip directory entries after validating path safety.
                if safePath.hasSuffix("/") {
                    continue
                }
                guard include(safePath) else {
                    continue
                }
                let info = ZipEntryInfo(
                    path: safePath,
                    modified: dateFromDOS(time: dosTime, date: dosDate),
                    size: uncompressedSize
                )
                guard decompress else {
                    try visit(info, nil)
                    continue
                }

                // Locate compressed payload via Local File Header.
                guard localOffset >= 0,
                      localOffset + 30 <= cdOffset,
                      readUInt32(bytes, at: localOffset) == localHeaderSignature else {
                    throw ZipError.corruptEntry(safePath)
                }
                let localNameLen = Int(readUInt16(bytes, at: localOffset + 26))
                let localExtraLen = Int(readUInt16(bytes, at: localOffset + 28))
                let dataStart = localOffset + 30 + localNameLen + localExtraLen
                let dataEnd = dataStart + compressedSize
                guard dataStart >= 0, compressedSize >= 0, dataEnd <= cdOffset else {
                    throw ZipError.corruptEntry(safePath)
                }

                // Reject encrypted entries (bit 0).
                if (flags & 0x0001) != 0 {
                    throw ZipError.corruptEntry(safePath)
                }
                _ = dataDescriptorFlag // Central directory already holds authoritative sizes/CRC.

                let payload = Data(bytes[dataStart..<dataEnd])
                let uncompressed = try decompressPayload(
                    payload,
                    method: method,
                    uncompressedSize: uncompressedSize,
                    entryName: safePath
                )
                guard uncompressed.count == uncompressedSize else {
                    throw ZipError.corruptEntry(safePath)
                }
                let actualCRC = CRC32.checksum(uncompressed)
                guard actualCRC == expectedCRC else {
                    throw ZipError.crcMismatch(entry: safePath, expected: expectedCRC, actual: actualCRC)
                }

                try visit(info, uncompressed)
            }

        }
    }

    // MARK: Compression

    private static func compressPayload(
        _ data: Data,
        compress: Bool,
        entryName: String
    ) -> (method: UInt16, payload: Data) {
        guard compress, !data.isEmpty else {
            return (methodStored, data)
        }
        #if os(iOS) || os(macOS) || os(tvOS) || os(watchOS) || os(visionOS)
        if let compressed = try? (data as NSData).compressed(using: .zlib) as Data,
           compressed.count < data.count {
            return (methodDeflate, compressed)
        }
        #endif
        _ = entryName
        return (methodStored, data)
    }

    private static func decompressPayload(
        _ payload: Data,
        method: UInt16,
        uncompressedSize: Int,
        entryName: String
    ) throws -> Data {
        switch method {
        case methodStored:
            return payload
        case methodDeflate:
            if uncompressedSize == 0 {
                return Data()
            }
            #if os(iOS) || os(macOS) || os(tvOS) || os(watchOS) || os(visionOS)
            do {
                return try (payload as NSData).decompressed(using: .zlib) as Data
            } catch {
                throw ZipError.compressionFailed(entryName)
            }
            #else
            throw ZipError.unsupportedMethod(method, entry: entryName)
            #endif
        default:
            throw ZipError.unsupportedMethod(method, entry: entryName)
        }
    }

    // MARK: Binary helpers

    private static func findEndOfCentralDirectory<Bytes: RandomAccessCollection>(in bytes: Bytes) throws -> Int
        where Bytes.Element == UInt8, Bytes.Index == Int {
        let minOffset = max(0, bytes.count - 22 - Int(UInt16.max))
        var offset = bytes.count - 22
        while offset >= minOffset {
            if readUInt32(bytes, at: offset) == endOfCentralDirSignature {
                let commentLength = Int(readUInt16(bytes, at: offset + 20))
                if offset + 22 + commentLength == bytes.count {
                    return offset
                }
            }
            offset -= 1
        }
        throw ZipError.invalidArchive
    }

    private static func readUInt16<Bytes: RandomAccessCollection>(_ bytes: Bytes, at offset: Int) -> UInt16
        where Bytes.Element == UInt8, Bytes.Index == Int {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func readUInt32<Bytes: RandomAccessCollection>(_ bytes: Bytes, at offset: Int) -> UInt32
        where Bytes.Element == UInt8, Bytes.Index == Int {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    private static func appendUInt16(_ value: UInt16, to data: inout Data) {
        data.append(UInt8(truncatingIfNeeded: value))
        data.append(UInt8(truncatingIfNeeded: value >> 8))
    }

    private static func appendUInt32(_ value: UInt32, to data: inout Data) {
        data.append(UInt8(truncatingIfNeeded: value))
        data.append(UInt8(truncatingIfNeeded: value >> 8))
        data.append(UInt8(truncatingIfNeeded: value >> 16))
        data.append(UInt8(truncatingIfNeeded: value >> 24))
    }

    private static func dosDateTime(from date: Date) -> (time: UInt16, date: UInt16) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = min(max(comps.year ?? 1980, 1980), 2107) - 1980
        let month = min(max(comps.month ?? 1, 1), 12)
        let day = min(max(comps.day ?? 1, 1), 31)
        let hour = min(max(comps.hour ?? 0, 0), 23)
        let minute = min(max(comps.minute ?? 0, 0), 59)
        let second = min(max(comps.second ?? 0, 0), 59) / 2
        let dosTime = UInt16((hour << 11) | (minute << 5) | second)
        let dosDate = UInt16((year << 9) | (month << 5) | day)
        return (dosTime, dosDate)
    }

    private static func dateFromDOS(time: UInt16, date: UInt16) -> Date {
        let year = ((Int(date) >> 9) & 0x7F) + 1980
        let month = max((Int(date) >> 5) & 0x0F, 1)
        let day = max(Int(date) & 0x1F, 1)
        let hour = (Int(time) >> 11) & 0x1F
        let minute = (Int(time) >> 5) & 0x3F
        let second = (Int(time) & 0x1F) * 2
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let comps = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        return calendar.date(from: comps) ?? Date(timeIntervalSince1970: 0)
    }
}

// MARK: - Backup Summary & Chat Backups

public struct BackupRestoreSummary: Sendable, Equatable {
    public var restoredFiles: Int
    public var skippedFiles: Int
    public var characters: Int
    public var chats: Int
    public var worlds: Int
    public var presets: Int
    public var themes: Int
    public var backgrounds: Int
    public var personas: Int
    public var groups: Int
    public var settingsRestored: Bool

    public init(
        restoredFiles: Int = 0,
        skippedFiles: Int = 0,
        characters: Int = 0,
        chats: Int = 0,
        worlds: Int = 0,
        presets: Int = 0,
        themes: Int = 0,
        backgrounds: Int = 0,
        personas: Int = 0,
        groups: Int = 0,
        settingsRestored: Bool = false
    ) {
        self.restoredFiles = restoredFiles
        self.skippedFiles = skippedFiles
        self.characters = characters
        self.chats = chats
        self.worlds = worlds
        self.presets = presets
        self.themes = themes
        self.backgrounds = backgrounds
        self.personas = personas
        self.groups = groups
        self.settingsRestored = settingsRestored
    }
}

public struct ChatBackupInfo: Sendable, Equatable, Identifiable {
    public var fileName: String
    public var fileSize: Int
    public var modifiedDate: Date
    public var messageCount: Int
    public var lastMessage: String
    public var backupKey: String

    public var id: String { fileName }

    public var formattedSize: String {
        STFormat.formatBytes(fileSize)
    }

    public init(
        fileName: String,
        fileSize: Int,
        modifiedDate: Date,
        messageCount: Int,
        lastMessage: String,
        backupKey: String
    ) {
        self.fileName = fileName
        self.fileSize = fileSize
        self.modifiedDate = modifiedDate
        self.messageCount = messageCount
        self.lastMessage = lastMessage
        self.backupKey = backupKey
    }
}

// MARK: - DataStore Backup & Restore

extension DataStore {
    private static let chatBackupPrefix = "chat_"

    /// Packs `settings.json` and all managed directories in `UserDirectories.all` into a ZIP archive.
    public func exportBackupZip() throws -> Data {
        var entries: [ZipEntry] = []
        var seenPaths = Set<String>()

        if fileExists(directories.settingsFile) {
            let data = try Data(contentsOf: directories.settingsFile)
            let modified = attributes(of: directories.settingsFile).modified ?? now()
            entries.append(ZipEntry(path: "settings.json", data: data, modified: modified))
            seenPaths.insert("settings.json")
        }

        let rootComponentsCount = directories.root.standardizedFileURL.pathComponents.count
        for directory in directories.all {
            let dirComponents = directory.standardizedFileURL.pathComponents
            guard dirComponents.count > rootComponentsCount else { continue }
            let relativeDir = dirComponents.dropFirst(rootComponentsCount).joined(separator: "/")
            try collectZipEntries(
                in: directory,
                relativePrefix: relativeDir,
                seenPaths: &seenPaths,
                into: &entries
            )
        }

        entries.sort { $0.path < $1.path }
        return try ZipArchive.encode(entries, compress: true)
    }

    /// Safely extracts a backup ZIP archive into `directories.root`.
    ///
    /// Every path is checked, and the archive must hold the app's data, before
    /// anything on disk changes. Replacing everything also needs `settings.json`
    /// and writes the backup aside first: the current folders only make way
    /// once all of it is written, and come back if the swap fails.
    public func importBackupZip(_ data: Data, replaceExisting: Bool) throws -> BackupRestoreSummary {
        let listed = try ZipArchive.list(data)
        let rootStd = directories.root.resolvingSymlinksInPath().standardizedFileURL
        let rootPrefix = rootStd.path.hasSuffix("/") ? rootStd.path : rootStd.path + "/"

        for info in listed {
            let targetURL = directories.root.appendingPathComponent(info.path, isDirectory: false)
            let resolvedTarget = targetURL.resolvingSymlinksInPath().standardizedFileURL
            guard resolvedTarget.path.hasPrefix(rootPrefix) else {
                throw ZipError.unsafePath(info.path)
            }
        }
        let managed = managedTopLevelNames
        guard listed.contains(where: { isManagedPath($0.path, managed: managed) }) else {
            throw ZipError.notABackup
        }

        if replaceExisting {
            guard listed.contains(where: { $0.path == "settings.json" }) else {
                throw ZipError.incompleteBackup
            }
            return try replaceManagedData(from: data, managed: managed)
        }

        try directories.createMissing()
        var summary = BackupRestoreSummary()
        try ZipArchive.forEachEntry(data, include: { path in
            guard fileExists(directories.root.appendingPathComponent(path, isDirectory: false)) else { return true }
            summary.skippedFiles += 1
            return false
        }) { entry in
            let targetURL = directories.root.appendingPathComponent(entry.path, isDirectory: false)
            try write(entry.data, to: targetURL)
            try? FileManager.default.setAttributes([.modificationDate: entry.modified], ofItemAtPath: targetURL.path)
            summary.restoredFiles += 1
            recordRestoredPath(entry.path, in: &summary)
        }

        try directories.createMissing()
        return summary
    }

    /// What a full restore replaces: `settings.json` and the top folder of each
    /// managed directory (`user` holds `user/images` and `user/files`).
    private var managedTopLevelNames: [String] {
        let rootCount = directories.root.standardizedFileURL.pathComponents.count
        var names = ["settings.json"]
        for directory in directories.all {
            let components = directory.standardizedFileURL.pathComponents
            guard components.count > rootCount else { continue }
            let top = components[rootCount]
            if !names.contains(top) { names.append(top) }
        }
        return names
    }

    private func isManagedPath(_ path: String, managed: [String]) -> Bool {
        if path == "settings.json" { return true }
        guard let slash = path.firstIndex(of: "/") else { return false }
        return managed.contains(String(path[..<slash]))
    }

    private func replaceManagedData(from data: Data, managed: [String]) throws -> BackupRestoreSummary {
        let fileManager = FileManager.default
        let token = UUID().uuidString
        let staging = directories.root.appendingPathComponent(".restore-\(token)", isDirectory: true)
        let previous = directories.root.appendingPathComponent(".replaced-\(token)", isDirectory: true)
        defer { try? fileManager.removeItem(at: staging) }

        // 1. The managed part of the backup goes to a staging folder, one file at a time.
        var summary = BackupRestoreSummary()
        try ZipArchive.forEachEntry(data, include: { isManagedPath($0, managed: managed) }) { entry in
            let target = staging.appendingPathComponent(entry.path, isDirectory: false)
            try write(entry.data, to: target)
            try? fileManager.setAttributes([.modificationDate: entry.modified], ofItemAtPath: target.path)
            summary.restoredFiles += 1
            recordRestoredPath(entry.path, in: &summary)
        }

        // 2. Each current item moves aside and the staged one takes its place.
        try fileManager.createDirectory(at: previous, withIntermediateDirectories: true)
        var movedAside: [String] = []
        var placed: [String] = []
        do {
            for name in managed {
                let current = directories.root.appendingPathComponent(name)
                if fileManager.fileExists(atPath: current.path) {
                    try fileManager.moveItem(at: current, to: previous.appendingPathComponent(name))
                    movedAside.append(name)
                }
                let staged = staging.appendingPathComponent(name)
                if fileManager.fileExists(atPath: staged.path) {
                    try fileManager.moveItem(at: staged, to: current)
                    placed.append(name)
                }
            }
        } catch {
            // Put the previous data back; keep it aside if even that fails.
            var restored = true
            for name in placed {
                if (try? fileManager.removeItem(at: directories.root.appendingPathComponent(name))) == nil { restored = false }
            }
            for name in movedAside {
                let back = directories.root.appendingPathComponent(name)
                if (try? fileManager.moveItem(at: previous.appendingPathComponent(name), to: back)) == nil { restored = false }
            }
            if restored { try? fileManager.removeItem(at: previous) }
            throw error
        }
        try? fileManager.removeItem(at: previous)

        // 3. Files outside the app's folders are written as before.
        try ZipArchive.forEachEntry(data, include: { !isManagedPath($0, managed: managed) }) { entry in
            try write(entry.data, to: directories.root.appendingPathComponent(entry.path, isDirectory: false))
            summary.restoredFiles += 1
        }
        try directories.createMissing()
        return summary
    }

    /// Lists `.jsonl` chat backups in `backups/`, optionally filtered to a character avatar, newest first.
    public func listChatBackups(avatar: String?) -> [ChatBackupInfo] {
        let targetPrefix: String?
        if let avatar, !avatar.isEmpty {
            let key = STFormat.backupKey(for: TavernCharacter.chatFolderName(forAvatar: avatar))
            targetPrefix = "\(Self.chatBackupPrefix)\(key)_"
        } else {
            targetPrefix = nil
        }

        return contents(of: directories.backups, withExtension: "jsonl")
            .filter { url in
                let name = url.lastPathComponent
                guard name.hasPrefix(Self.chatBackupPrefix), name.hasSuffix(".jsonl") else { return false }
                if let targetPrefix {
                    return name.hasPrefix(targetPrefix)
                }
                return true
            }
            .compactMap { url in
                guard let data = try? Data(contentsOf: url) else { return nil }
                let attrs = attributes(of: url)
                let modified = attrs.modified ?? now()
                let info = ChatInfo.summarize(
                    fileName: url.lastPathComponent,
                    data: data,
                    modificationDate: modified,
                    includeMetadata: false
                )
                return ChatBackupInfo(
                    fileName: url.lastPathComponent,
                    fileSize: attrs.size,
                    modifiedDate: modified,
                    messageCount: info.messageCount,
                    lastMessage: info.lastMessage,
                    backupKey: Self.extractBackupKey(from: url.lastPathComponent)
                )
            }
            .sorted {
                if $0.modifiedDate != $1.modifiedDate {
                    return $0.modifiedDate > $1.modifiedDate
                }
                return $0.fileName > $1.fileName
            }
    }

    public func loadChatBackup(named fileName: String) throws -> ChatFile {
        let url = try validatedChatBackupURL(named: fileName)
        guard fileExists(url) else {
            throw DataStoreError.notFound(fileName)
        }
        return ChatFile.parse(try Data(contentsOf: url))
    }

    public func deleteChatBackup(named fileName: String) throws {
        let url = try validatedChatBackupURL(named: fileName)
        guard fileExists(url) else {
            throw DataStoreError.notFound(fileName)
        }
        try FileManager.default.removeItem(at: url)
    }

    private func validatedChatBackupURL(named fileName: String) throws -> URL {
        guard !fileName.isEmpty,
              fileName == STFormat.sanitizeFileName(fileName),
              fileName.hasPrefix(Self.chatBackupPrefix),
              fileName.hasSuffix(".jsonl") else {
            throw DataStoreError.invalidName(fileName)
        }
        return directories.backups.appendingPathComponent(fileName)
    }

    private func collectZipEntries(
        in folder: URL,
        relativePrefix: String,
        seenPaths: inout Set<String>,
        into entries: inout [ZipEntry]
    ) throws {
        guard fileExists(folder) else { return }
        let items = try FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )
        for item in items {
            let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .contentModificationDateKey])
            let relativePath = relativePrefix + "/" + item.lastPathComponent
            if values?.isDirectory == true {
                try collectZipEntries(
                    in: item,
                    relativePrefix: relativePath,
                    seenPaths: &seenPaths,
                    into: &entries
                )
            } else if values?.isRegularFile == true, !seenPaths.contains(relativePath) {
                seenPaths.insert(relativePath)
                let data = try Data(contentsOf: item)
                let modified = values?.contentModificationDate ?? attributes(of: item).modified ?? now()
                entries.append(ZipEntry(path: relativePath, data: data, modified: modified))
            }
        }
    }

    private func recordRestoredPath(_ path: String, in summary: inout BackupRestoreSummary) {
        if path == "settings.json" {
            summary.settingsRestored = true
        } else if path.hasPrefix("characters/"), path.lowercased().hasSuffix(".png") {
            summary.characters += 1
        } else if (path.hasPrefix("chats/") || path.hasPrefix("group chats/")), path.lowercased().hasSuffix(".jsonl") {
            summary.chats += 1
        } else if path.hasPrefix("worlds/"), path.lowercased().hasSuffix(".json") {
            summary.worlds += 1
        } else if path.hasPrefix("OpenAI Settings/"), path.lowercased().hasSuffix(".json") {
            summary.presets += 1
        } else if path.hasPrefix("themes/"), path.lowercased().hasSuffix(".json") {
            summary.themes += 1
        } else if path.hasPrefix("backgrounds/") {
            summary.backgrounds += 1
        } else if path.hasPrefix("User Avatars/") {
            summary.personas += 1
        } else if path.hasPrefix("groups/"), path.lowercased().hasSuffix(".json") {
            summary.groups += 1
        }
    }

    private static func extractBackupKey(from fileName: String) -> String {
        var stem = fileName
        if stem.hasPrefix(chatBackupPrefix) {
            stem = String(stem.dropFirst(chatBackupPrefix.count))
        }
        if stem.hasSuffix(".jsonl") {
            stem = String(stem.dropLast(".jsonl".count))
        }
        // Strip `_YYYYMMDD-HHMMSS` suffix when present.
        if let lastUnderscore = stem.lastIndex(of: "_") {
            let suffix = stem[stem.index(after: lastUnderscore)...]
            if suffix.count == 15,
               suffix.enumerated().allSatisfy({ $0.offset == 8 ? $0.element == "-" : ($0.element >= "0" && $0.element <= "9") }) {
                return String(stem[..<lastUnderscore])
            }
        }
        return stem
    }
}
