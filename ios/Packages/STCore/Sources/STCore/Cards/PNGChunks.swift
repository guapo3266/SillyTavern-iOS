import Foundation

public enum PNGError: Error, Equatable, Sendable {
    case invalidSignature
    case missingHeader
    case truncated
    case checksumMismatch(chunk: String)
    case missingEnd
    case nullInText
    case textNotLatin1
    case keywordTooLong
    case noCharacterData
}

public struct PNGChunk: Equatable, Sendable {
    public var name: String
    public var data: [UInt8]

    public init(name: String, data: [UInt8]) {
        self.name = name
        self.data = data
    }
}

/// Reads and writes PNG chunks.
///
/// Ports `png-chunks-extract` and `src/png/encode.js`: chunks are kept as they are,
/// so a card can be rewritten without re-encoding (and degrading) its image.
public enum PNGChunks {
    static let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    /// Splits a PNG into chunks, checking every chunk's CRC. `IEND` is kept with
    /// empty data; anything after it is ignored.
    public static func extract(_ data: Data) throws -> [PNGChunk] {
        try data.withUnsafeBytes { raw in
            try extract(raw.bindMemory(to: UInt8.self))
        }
    }

    static func extract(_ bytes: UnsafeBufferPointer<UInt8>) throws -> [PNGChunk] {
        guard bytes.count >= 8, Array(bytes[0..<8]) == signature else {
            throw PNGError.invalidSignature
        }
        var chunks: [PNGChunk] = []
        var position = 8
        while position < bytes.count {
            guard position + 8 <= bytes.count else {
                throw PNGError.truncated
            }
            let length = Int(readUInt32(bytes, at: position))
            let nameBytes = Array(bytes[(position + 4)..<(position + 8)])
            let name = String(decoding: nameBytes, as: UTF8.self)
            if chunks.isEmpty, name != "IHDR" {
                throw PNGError.missingHeader
            }
            if name == "IEND" {
                chunks.append(PNGChunk(name: name, data: []))
                return chunks
            }
            let dataStart = position + 8
            guard length <= bytes.count, dataStart + length + 4 <= bytes.count else {
                throw PNGError.truncated
            }
            let data = Array(bytes[dataStart..<(dataStart + length)])
            let expected = readUInt32(bytes, at: dataStart + length)
            let actual = CRC32.checksum(data, initial: CRC32.checksum(nameBytes))
            guard expected == actual else {
                throw PNGError.checksumMismatch(chunk: name)
            }
            chunks.append(PNGChunk(name: name, data: data))
            position = dataStart + length + 4
        }
        throw PNGError.missingEnd
    }

    public static func encode(_ chunks: [PNGChunk]) -> Data {
        var output = signature
        output.reserveCapacity(chunks.reduce(8) { $0 + $1.data.count + 12 })
        for chunk in chunks {
            let nameBytes = Array(chunk.name.utf8.prefix(4))
            appendUInt32(UInt32(chunk.data.count), to: &output)
            output.append(contentsOf: nameBytes)
            output.append(contentsOf: chunk.data)
            appendUInt32(CRC32.checksum(chunk.data, initial: CRC32.checksum(nameBytes)), to: &output)
        }
        return Data(output)
    }

    /// Reads only the `tEXt` chunks of a PNG file, seeking past image data.
    ///
    /// Listing hundreds of characters must not load every image into memory. Unlike
    /// `extract`, CRCs of skipped chunks are not checked.
    public static func textChunks(inFileAt url: URL) throws -> [PNGChunk] {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        func read(_ count: Int) throws -> [UInt8] {
            guard count > 0 else {
                return []
            }
            let data = try handle.read(upToCount: count) ?? Data()
            guard data.count == count else {
                throw PNGError.truncated
            }
            return Array(data)
        }

        guard try read(8) == signature else {
            throw PNGError.invalidSignature
        }
        var chunks: [PNGChunk] = []
        var position: UInt64 = 8
        var isFirst = true
        while true {
            let header = try read(8)
            let length = UInt32(header[0]) << 24 | UInt32(header[1]) << 16 | UInt32(header[2]) << 8 | UInt32(header[3])
            let nameBytes = Array(header[4..<8])
            let name = String(decoding: nameBytes, as: UTF8.self)
            if isFirst, name != "IHDR" {
                throw PNGError.missingHeader
            }
            isFirst = false
            if name == "IEND" {
                return chunks
            }
            position += 8
            if name == "tEXt" {
                let data = try read(Int(length))
                let crcBytes = try read(4)
                let expected = UInt32(crcBytes[0]) << 24 | UInt32(crcBytes[1]) << 16 | UInt32(crcBytes[2]) << 8 | UInt32(crcBytes[3])
                guard expected == CRC32.checksum(data, initial: CRC32.checksum(nameBytes)) else {
                    throw PNGError.checksumMismatch(chunk: name)
                }
                chunks.append(PNGChunk(name: name, data: data))
            } else {
                try handle.seek(toOffset: position + UInt64(length) + 4)
            }
            position += UInt64(length) + 4
        }
    }

    private static func readUInt32(_ bytes: UnsafeBufferPointer<UInt8>, at offset: Int) -> UInt32 {
        UInt32(bytes[offset]) << 24 | UInt32(bytes[offset + 1]) << 16 | UInt32(bytes[offset + 2]) << 8 | UInt32(bytes[offset + 3])
    }

    private static func appendUInt32(_ value: UInt32, to output: inout [UInt8]) {
        output.append(UInt8(truncatingIfNeeded: value >> 24))
        output.append(UInt8(truncatingIfNeeded: value >> 16))
        output.append(UInt8(truncatingIfNeeded: value >> 8))
        output.append(UInt8(truncatingIfNeeded: value))
    }
}

/// `tEXt` chunk payloads (`png-chunk-text`): a Latin-1 keyword, a NUL, Latin-1 text.
public enum PNGText {
    public static func decode(_ data: [UInt8]) throws -> (keyword: String, text: String) {
        var keyword = String.UnicodeScalarView()
        var text = String.UnicodeScalarView()
        var isKeyword = true
        for byte in data {
            if isKeyword {
                if byte == 0 {
                    isKeyword = false
                } else {
                    keyword.append(Unicode.Scalar(byte))
                }
            } else {
                guard byte != 0 else {
                    throw PNGError.nullInText
                }
                text.append(Unicode.Scalar(byte))
            }
        }
        return (String(keyword), String(text))
    }

    public static func encode(keyword: String, text: String) throws -> PNGChunk {
        guard keyword.unicodeScalars.count < 80 else {
            throw PNGError.keywordTooLong
        }
        var data: [UInt8] = []
        data.reserveCapacity(keyword.unicodeScalars.count + text.unicodeScalars.count + 1)
        for scalar in keyword.unicodeScalars {
            guard scalar.value <= 0xFF else { throw PNGError.textNotLatin1 }
            guard scalar.value != 0 else { throw PNGError.nullInText }
            data.append(UInt8(scalar.value))
        }
        data.append(0)
        for scalar in text.unicodeScalars {
            guard scalar.value <= 0xFF else { throw PNGError.textNotLatin1 }
            guard scalar.value != 0 else { throw PNGError.nullInText }
            data.append(UInt8(scalar.value))
        }
        return PNGChunk(name: "tEXt", data: data)
    }
}

/// Character data embedded in PNG files (`src/character-card-parser.js`).
///
/// The card JSON is stored base64-encoded in a `tEXt` chunk named `chara` (spec V2)
/// and, since V3, also in one named `ccv3`. When both exist, `ccv3` wins.
public enum CharacterCardPNG {
    /// The card JSON embedded in PNG data.
    public static func read(_ png: Data) throws -> String {
        try cardJSON(from: PNGChunks.extract(png).filter { $0.name == "tEXt" })
    }

    /// The card JSON embedded in a PNG file, without loading the image data.
    public static func read(fileAt url: URL) throws -> String {
        try cardJSON(from: PNGChunks.textChunks(inFileAt: url))
    }

    private static func cardJSON(from textChunks: [PNGChunk]) throws -> String {
        let decoded = try textChunks.map { try PNGText.decode($0.data) }
        guard !decoded.isEmpty else {
            throw PNGError.noCharacterData
        }
        for keyword in ["ccv3", "chara"] {
            if let entry = decoded.first(where: { $0.keyword.lowercased() == keyword }) {
                return String(decoding: LenientBase64.decode(entry.text), as: UTF8.self)
            }
        }
        throw PNGError.noCharacterData
    }

    /// Replaces the card stored in a PNG. Writes `chara` with the given JSON and, when
    /// it parses, a `ccv3` copy marked as spec V3. Other chunks are left untouched.
    public static func write(_ png: Data, cardJSON: String) throws -> Data {
        var chunks = try PNGChunks.extract(png)
        chunks = try chunks.filter { chunk in
            guard chunk.name == "tEXt" else {
                return true
            }
            let keyword = try PNGText.decode(chunk.data).keyword.lowercased()
            return keyword != "chara" && keyword != "ccv3"
        }

        let v2 = try PNGText.encode(keyword: "chara", text: Data(cardJSON.utf8).base64EncodedString())
        chunks.insert(v2, at: max(chunks.count - 1, 0))

        if case .object(var v3) = JSON.tryParse(cardJSON) {
            v3["spec"] = "chara_card_v3"
            v3["spec_version"] = "3.0"
            let v3JSON = JSON.stringify(.object(v3))
            let chunk = try PNGText.encode(keyword: "ccv3", text: Data(v3JSON.utf8).base64EncodedString())
            chunks.insert(chunk, at: max(chunks.count - 1, 0))
        }
        return PNGChunks.encode(chunks)
    }
}
