import Foundation

public enum ZipError: Error, Equatable, Sendable, LocalizedError {
    case invalidArchive
    case corruptEntry(String)
    case unsupportedMethod(UInt16, entry: String)
    case unsafePath(String)
    case conflictingPath(String)
    case crcMismatch(entry: String, expected: UInt32, actual: UInt32)
    case compressionFailed(String)
    /// No file of the app's data folder: nothing to restore.
    case notABackup
    /// "Replace everything" without `settings.json` would leave the app without settings.
    case incompleteBackup
    case rollbackFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidArchive: "El archivo ZIP no es válido."
        case .corruptEntry(let name): "La entrada «\(name)» está dañada."
        case .unsupportedMethod(let method, let name): "Método de compresión no compatible (\(method)) en «\(name)»."
        case .unsafePath(let name): "Ruta no segura en el ZIP: «\(name)»."
        case .conflictingPath(let name): "La ruta «\(name)» está repetida o entra en conflicto con otra ruta del respaldo."
        case .crcMismatch(let name, _, _): "Error de suma de verificación en «\(name)»."
        case .compressionFailed(let name): "Error al comprimir o descomprimir «\(name)»."
        case .notABackup: "Este ZIP no es una copia de seguridad de la app. No se cambió nada."
        case .incompleteBackup: "A esta copia le falta settings.json, así que no puede reemplazarlo todo. No se cambió nada."
        case .rollbackFailed(let folder): "No se pudo completar la restauración. Los archivos anteriores que no pudieron volver a su sitio se conservan en «\(folder)»."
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
        var writer = Writer(compress: compress)
        for entry in entries {
            try writer.append(entry) { output.append($0) }
        }
        try writer.finish { output.append($0) }
        return output
    }

    /// Writes the payload of each entry as it comes in, retaining only the
    /// central-directory records until the archive is finished.
    fileprivate struct Writer {
        let compress: Bool
        private var offset = 0
        private var centralDirectory = Data()
        private var recordCount: UInt16 = 0

        init(compress: Bool) {
            self.compress = compress
        }

        mutating func append(_ entry: ZipEntry, write: (Data) throws -> Void) throws {
            let safePath = try ZipArchive.validatePath(entry.path)
            guard !safePath.hasSuffix("/") else { return }
            let nameBytes = Array(safePath.utf8)
            guard nameBytes.count <= Int(UInt16.max),
                  entry.data.count < Int(UInt32.max) else {
                throw ZipError.corruptEntry(safePath)
            }
            // These sentinel values would indicate ZIP64 to a reader.
            guard offset < Int(UInt32.max), recordCount < UInt16.max - 1 else {
                throw ZipError.invalidArchive
            }

            let crc = CRC32.checksum(entry.data)
            let (method, payload) = ZipArchive.compressPayload(entry.data, compress: compress, entryName: safePath)
            let (dosTime, dosDate) = ZipArchive.dosDateTime(from: entry.modified)
            let localOffset = UInt32(offset)

            // Local File Header (30 bytes + filename)
            var header = Data()
            ZipArchive.appendUInt32(ZipArchive.localHeaderSignature, to: &header)
            ZipArchive.appendUInt16(20, to: &header) // version needed: 2.0
            ZipArchive.appendUInt16(ZipArchive.utf8Flag, to: &header)
            ZipArchive.appendUInt16(method, to: &header)
            ZipArchive.appendUInt16(dosTime, to: &header)
            ZipArchive.appendUInt16(dosDate, to: &header)
            ZipArchive.appendUInt32(crc, to: &header)
            ZipArchive.appendUInt32(UInt32(payload.count), to: &header)
            ZipArchive.appendUInt32(UInt32(entry.data.count), to: &header)
            ZipArchive.appendUInt16(UInt16(nameBytes.count), to: &header)
            ZipArchive.appendUInt16(0, to: &header) // extra field length
            header.append(contentsOf: nameBytes)
            let endOffset = offset + header.count + payload.count
            guard endOffset < Int(UInt32.max) else { throw ZipError.invalidArchive }
            try write(header)
            try write(payload)
            offset = endOffset

            // Central Directory File Header (46 bytes + filename)
            ZipArchive.appendUInt32(ZipArchive.centralHeaderSignature, to: &centralDirectory)
            ZipArchive.appendUInt16(0x0314, to: &centralDirectory) // version made by: Unix + 2.0
            ZipArchive.appendUInt16(20, to: &centralDirectory) // version needed: 2.0
            ZipArchive.appendUInt16(ZipArchive.utf8Flag, to: &centralDirectory)
            ZipArchive.appendUInt16(method, to: &centralDirectory)
            ZipArchive.appendUInt16(dosTime, to: &centralDirectory)
            ZipArchive.appendUInt16(dosDate, to: &centralDirectory)
            ZipArchive.appendUInt32(crc, to: &centralDirectory)
            ZipArchive.appendUInt32(UInt32(payload.count), to: &centralDirectory)
            ZipArchive.appendUInt32(UInt32(entry.data.count), to: &centralDirectory)
            ZipArchive.appendUInt16(UInt16(nameBytes.count), to: &centralDirectory)
            ZipArchive.appendUInt16(0, to: &centralDirectory) // extra length
            ZipArchive.appendUInt16(0, to: &centralDirectory) // comment length
            ZipArchive.appendUInt16(0, to: &centralDirectory) // disk number start
            ZipArchive.appendUInt16(0, to: &centralDirectory) // internal attributes
            ZipArchive.appendUInt32(0o10_0644 << 16, to: &centralDirectory) // external attributes
            ZipArchive.appendUInt32(localOffset, to: &centralDirectory)
            centralDirectory.append(contentsOf: nameBytes)

            recordCount += 1
        }

        func finish(write: (Data) throws -> Void) throws {
            guard centralDirectory.count < Int(UInt32.max) else { throw ZipError.invalidArchive }
            try write(centralDirectory)

            // End of Central Directory Record (22 bytes)
            var end = Data()
            ZipArchive.appendUInt32(ZipArchive.endOfCentralDirSignature, to: &end)
            ZipArchive.appendUInt16(0, to: &end) // disk number
            ZipArchive.appendUInt16(0, to: &end) // start disk
            ZipArchive.appendUInt16(recordCount, to: &end)
            ZipArchive.appendUInt16(recordCount, to: &end)
            ZipArchive.appendUInt32(UInt32(centralDirectory.count), to: &end)
            ZipArchive.appendUInt32(UInt32(offset), to: &end)
            ZipArchive.appendUInt16(0, to: &end) // comment length
            try write(end)
        }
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
        var data = Data()
        try writeBackupArchive { data.append($0) }
        return data
    }

    /// Writes the ZIP to a new file, reading one source file at a time.
    public func exportBackupZip(to url: URL) throws {
        let manager = FileManager.default
        guard !fileExists(url) else { throw DataStoreError.alreadyExists(url.lastPathComponent) }
        guard manager.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        do {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try writeBackupArchive { try handle.write(contentsOf: $0) }
            try handle.synchronize()
        } catch {
            try? manager.removeItem(at: url)
            throw error
        }
    }

    private struct BackupFile {
        let path: String
        let url: URL
        let modified: Date
    }

    private func writeBackupArchive(_ write: (Data) throws -> Void) throws {
        var writer = ZipArchive.Writer(compress: true)
        for file in try backupFiles() {
            func writeFile() throws {
                let data = try Data(contentsOf: file.url, options: .mappedIfSafe)
                try writer.append(ZipEntry(path: file.path, data: data, modified: file.modified), write: write)
            }
            #if canImport(ObjectiveC)
            try autoreleasepool(invoking: writeFile)
            #else
            try writeFile()
            #endif
        }
        try writer.finish(write: write)
    }

    private func backupFiles() throws -> [BackupFile] {
        var files: [BackupFile] = []
        var seenPaths = Set<String>()

        if fileExists(directories.settingsFile) {
            let modified = attributes(of: directories.settingsFile).modified ?? now()
            files.append(BackupFile(path: "settings.json", url: directories.settingsFile, modified: modified))
            seenPaths.insert("settings.json")
        }

        let rootComponentsCount = directories.root.standardizedFileURL.pathComponents.count
        for directory in directories.all {
            let dirComponents = directory.standardizedFileURL.pathComponents
            guard dirComponents.count > rootComponentsCount else { continue }
            let relativeDir = dirComponents.dropFirst(rootComponentsCount).joined(separator: "/")
            try collectBackupFiles(
                in: directory,
                relativePrefix: relativeDir,
                seenPaths: &seenPaths,
                into: &files
            )
        }

        return files.sorted { $0.path < $1.path }
    }

    /// Safely extracts a backup ZIP archive into `directories.root`.
    ///
    /// The archive must hold the app's data. Replacing everything prepares
    /// the managed part of the archive, including `settings.json`, before
    /// moving the current folders aside. A failed swap puts them back.
    public func importBackupZip(_ data: Data, replaceExisting: Bool) throws -> BackupRestoreSummary {
        let listed = try ZipArchive.list(data)
        let managedDirectories = managedDirectoryNames
        let managed = try backupPaths(listed, directories: managedDirectories)
        guard !managed.isEmpty else { throw ZipError.notABackup }
        let paths = replaceExisting ? managed : Set(listed.map(\.path))

        for path in paths {
            guard staysInsideRoot(directories.root.appendingPathComponent(path, isDirectory: false)) else {
                throw ZipError.unsafePath(path)
            }
        }

        if replaceExisting {
            guard managed.contains("settings.json") else { throw ZipError.incompleteBackup }
            let topLevels = managedDirectories.filter { !$0.contains("/") }
            return try replaceManagedData(from: data, paths: managed, topLevels: ["settings.json"] + topLevels)
        }

        try directories.createMissing()
        var summary = BackupRestoreSummary()
        try ZipArchive.forEachEntry(data, include: { path in
            guard fileExists(directories.root.appendingPathComponent(path, isDirectory: false)) else { return true }
            summary.skippedFiles += 1
            return false
        }) { entry in
            let targetURL = directories.root.appendingPathComponent(entry.path, isDirectory: false)
            try restoreEntry(entry, to: targetURL, summary: &summary)
        }

        return summary
    }

    private var managedDirectoryNames: [String] {
        let rootCount = directories.root.standardizedFileURL.pathComponents.count
        return directories.all.map { directory in
            directory.standardizedFileURL.pathComponents.dropFirst(rootCount).joined(separator: "/")
        }
    }

    /// Lists the managed files and rejects paths that would collide, including
    /// on case-insensitive filesystems.
    private func backupPaths(_ entries: [ZipEntryInfo], directories: [String]) throws -> Set<String> {
        var folders = Dictionary(uniqueKeysWithValues: directories.map { ($0.lowercased(), $0) })
        var paths = Set<String>()
        var fileKeys = Set<String>()
        for entry in entries {
            let path = entry.path
            let components = path.split(separator: "/")
            guard let top = components.first else { continue }
            let topKey = top.lowercased()
            if topKey == "settings.json" {
                guard path == "settings.json" else { throw ZipError.conflictingPath(path) }
            } else if folders[topKey] == nil {
                continue
            }

            let key = path.lowercased()
            guard folders[key] == nil, fileKeys.insert(key).inserted else { throw ZipError.conflictingPath(path) }
            var folder = ""
            for component in components.dropLast() {
                folder = folder.isEmpty ? String(component) : "\(folder)/\(component)"
                let folderKey = folder.lowercased()
                guard !fileKeys.contains(folderKey), (folders[folderKey] ?? folder) == folder else {
                    throw ZipError.conflictingPath(path)
                }
                folders[folderKey] = folder
            }
            paths.insert(path)
        }
        return paths
    }

    private func restoreEntry(
        _ entry: ZipEntry,
        to target: URL,
        settingsOnlyBackup: Bool = false,
        summary: inout BackupRestoreSummary
    ) throws {
        if entry.path == "settings.json" {
            guard let settings = JSON.tryParse(entry.data)?.objectValue else { throw ZipError.corruptEntry(entry.path) }
            // An empty library can have only settings. Require recognizable
            // SillyTavern settings when there are no other managed files.
            if settingsOnlyBackup {
                guard settings["oai_settings"]?.objectValue != nil || settings["power_user"]?.objectValue != nil
                    || settings["username"]?.stringValue != nil || settings["main_api"]?.stringValue != nil else {
                    throw ZipError.notABackup
                }
            }
        }
        try write(entry.data, to: target)
        try? FileManager.default.setAttributes([.modificationDate: entry.modified], ofItemAtPath: target.path)
        summary.restoredFiles += 1
        recordRestoredPath(entry.path, in: &summary)
    }

    private func replaceManagedData(from data: Data, paths: Set<String>, topLevels: [String]) throws -> BackupRestoreSummary {
        let fileManager = FileManager.default
        let token = UUID().uuidString
        let staging = directories.root.appendingPathComponent(".restore-\(token)", isDirectory: true)
        let previous = directories.root.appendingPathComponent(".replaced-\(token)", isDirectory: true)
        defer { try? fileManager.removeItem(at: staging) }

        // Prepare all managed folders and files before touching the live data.
        try UserDirectories(root: staging).createMissing(fileManager: fileManager)
        var summary = BackupRestoreSummary()
        try ZipArchive.forEachEntry(data, include: paths.contains) { entry in
            let target = staging.appendingPathComponent(entry.path, isDirectory: false)
            try restoreEntry(entry, to: target, settingsOnlyBackup: paths.count == 1, summary: &summary)
        }

        // Each current item moves aside and the staged one takes its place.
        try fileManager.createDirectory(at: previous, withIntermediateDirectories: true)
        var movedAside: [String] = []
        var placed: [String] = []
        do {
            for name in topLevels {
                let current = directories.root.appendingPathComponent(name)
                if fileManager.fileExists(atPath: current.path) {
                    try fileManager.moveItem(at: current, to: previous.appendingPathComponent(name))
                    movedAside.append(name)
                }
                let staged = staging.appendingPathComponent(name)
                try fileManager.moveItem(at: staged, to: current)
                placed.append(name)
            }
        } catch {
            // Put the previous data back; keep it aside if even that fails.
            var restored = true
            for name in placed.reversed() {
                if (try? fileManager.removeItem(at: directories.root.appendingPathComponent(name))) == nil { restored = false }
            }
            for name in movedAside.reversed() {
                let back = directories.root.appendingPathComponent(name)
                if (try? fileManager.moveItem(at: previous.appendingPathComponent(name), to: back)) == nil { restored = false }
            }
            guard restored else { throw ZipError.rollbackFailed(previous.lastPathComponent) }
            try? fileManager.removeItem(at: previous)
            throw error
        }
        try? fileManager.removeItem(at: previous)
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

    private func collectBackupFiles(
        in folder: URL,
        relativePrefix: String,
        seenPaths: inout Set<String>,
        into files: inout [BackupFile]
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
                try collectBackupFiles(
                    in: item,
                    relativePrefix: relativePath,
                    seenPaths: &seenPaths,
                    into: &files
                )
            } else if values?.isRegularFile == true, !seenPaths.contains(relativePath) {
                seenPaths.insert(relativePath)
                let modified = values?.contentModificationDate ?? attributes(of: item).modified ?? now()
                files.append(BackupFile(path: relativePath, url: item, modified: modified))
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
