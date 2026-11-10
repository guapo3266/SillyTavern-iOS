import Foundation

/// Byte-level BPE tokenizer, for counting tokens the way SillyTavern's server does.
///
/// Two merge strategies cover the tokenizers SillyTavern uses for Chat Completion:
/// - `ranks`: tiktoken's algorithm (cl100k, o200k, and Llama 3, which was trained
///   with tiktoken). Adjacent parts merge by the rank of the token they form.
/// - `merges`: Hugging Face's BPE (DeepSeek, Claude, Qwen…). Adjacent symbols
///   merge by the rank of the pair in the `merges` list.
///
/// Text is first split into pieces with the tokenizer's regexes; pieces never merge
/// with each other. Tokens are stored as raw bytes, so the GPT-2 byte-to-character
/// mapping of Hugging Face vocabularies is undone on load.
public final class BPETokenizer: @unchecked Sendable {
    public enum Algorithm: UInt8, Sendable {
        case ranks = 0
        case merges = 1
    }

    public enum Normalization: Sendable {
        case none
        case nfc
        case nfkc
    }

    public enum LoadError: Error, Equatable {
        case invalidFormat(String)
        case unsupported(String)
    }

    public let algorithm: Algorithm
    /// A piece that is already a token is not merged (`ignore_merges`; always true
    /// for tiktoken).
    public let ignoreMerges: Bool
    public let patterns: [String]
    public let normalization: Normalization
    /// `add_prefix_space` of a ByteLevel pre-tokenizer.
    public let addPrefixSpace: Bool

    private let expressions: [NSRegularExpression]
    private let bytes: [UInt8]
    private let offsets: [Int32]
    private let table: [Int32]
    private let mask: Int
    private let merges: [(left: Int32, right: Int32)]
    private let pairs: [UInt64: (rank: Int32, result: Int32)]
    private let byteToID: [Int32]

    public var tokenCount: Int { offsets.count - 1 }

    // MARK: Construction

    init(
        algorithm: Algorithm,
        ignoreMerges: Bool,
        patterns: [String],
        normalization: Normalization = .none,
        addPrefixSpace: Bool = false,
        tokens: [[UInt8]],
        merges: [(left: Int32, right: Int32)] = []
    ) throws {
        let expressions = try patterns.map { (pattern: String) throws -> NSRegularExpression in
            do {
                return try NSRegularExpression(pattern: BPETokenizer.translate(pattern))
            } catch {
                throw LoadError.unsupported("pattern \(pattern)")
            }
        }

        var flat: [UInt8] = []
        var starts: [Int32] = [0]
        flat.reserveCapacity(tokens.reduce(0) { $0 + $1.count })
        starts.reserveCapacity(tokens.count + 1)
        for token in tokens {
            flat += token
            starts.append(Int32(flat.count))
        }
        let vocabularyBytes = flat
        let tokenOffsets = starts

        var capacity = 1
        while capacity < tokens.count * 2 {
            capacity <<= 1
        }
        let hashMask = capacity - 1
        var slots = [Int32](repeating: 0, count: capacity)
        vocabularyBytes.withUnsafeBufferPointer { (buffer: UnsafeBufferPointer<UInt8>) in
            for id in tokens.indices where !tokens[id].isEmpty {
                let start = Int(tokenOffsets[id]), end = Int(tokenOffsets[id + 1])
                var slot = Int(truncatingIfNeeded: BPETokenizer.hash(buffer, start, end)) & hashMask
                var duplicate = false
                while slots[slot] != 0 {
                    let existing = Int(slots[slot] - 1)
                    if BPETokenizer.equal(buffer, Int(tokenOffsets[existing]), Int(tokenOffsets[existing + 1]), buffer, start, end) {
                        duplicate = true // same bytes as a lower id: keep that one
                        break
                    }
                    slot = (slot + 1) & hashMask
                }
                if !duplicate {
                    slots[slot] = Int32(id + 1)
                }
            }
        }
        let hashTable = slots

        func find(_ token: [UInt8]) -> Int32? {
            token.withUnsafeBufferPointer { (query: UnsafeBufferPointer<UInt8>) -> Int32? in
                vocabularyBytes.withUnsafeBufferPointer { (buffer: UnsafeBufferPointer<UInt8>) -> Int32? in
                    BPETokenizer.lookup(query, 0, query.count, in: buffer, offsets: tokenOffsets, table: hashTable, mask: hashMask)
                }
            }
        }
        var byteIDs = [Int32](repeating: -1, count: 256)
        for value in 0..<256 {
            byteIDs[value] = find([UInt8(value)]) ?? -1
        }
        var pairTable: [UInt64: (rank: Int32, result: Int32)] = [:]
        if algorithm == .merges {
            pairTable.reserveCapacity(merges.count)
            for (rank, merge) in merges.enumerated() {
                guard tokens.indices.contains(Int(merge.left)), tokens.indices.contains(Int(merge.right)),
                      let result = find(tokens[Int(merge.left)] + tokens[Int(merge.right)]) else {
                    continue
                }
                let key = UInt64(UInt32(bitPattern: merge.left)) << 32 | UInt64(UInt32(bitPattern: merge.right))
                if pairTable[key] == nil {
                    pairTable[key] = (Int32(rank), result)
                }
            }
        }

        self.algorithm = algorithm
        self.ignoreMerges = ignoreMerges
        self.patterns = patterns
        self.normalization = normalization
        self.addPrefixSpace = addPrefixSpace
        self.expressions = expressions
        self.bytes = vocabularyBytes
        self.offsets = tokenOffsets
        self.table = hashTable
        self.mask = hashMask
        self.merges = merges
        self.pairs = pairTable
        self.byteToID = byteIDs
    }

    /// Reads the `.stbpe` format written by `ios/Tools/golden/tokenizers.mjs`.
    public convenience init(stbpe data: Data) throws {
        var reader = ByteReader(data: data)
        guard reader.read(count: 6) == Array("STBPE1".utf8) else {
            throw LoadError.invalidFormat("magic")
        }
        guard let kind = reader.u8(), let algorithm = Algorithm(rawValue: kind), let flags = reader.u8(),
              let patternCount = reader.u16() else {
            throw LoadError.invalidFormat("header")
        }
        var patterns: [String] = []
        for _ in 0..<patternCount {
            guard let length = reader.u32(), let text = reader.read(count: Int(length)) else {
                throw LoadError.invalidFormat("pattern")
            }
            patterns.append(String(decoding: text, as: UTF8.self))
        }
        guard let tokenCount = reader.u32() else {
            throw LoadError.invalidFormat("token count")
        }
        var tokens: [[UInt8]] = []
        tokens.reserveCapacity(Int(tokenCount))
        for _ in 0..<tokenCount {
            guard let length = reader.u16(), let token = reader.read(count: Int(length)) else {
                throw LoadError.invalidFormat("token")
            }
            tokens.append(token)
        }
        var merges: [(left: Int32, right: Int32)] = []
        if algorithm == .merges {
            guard let mergeCount = reader.u32() else {
                throw LoadError.invalidFormat("merge count")
            }
            merges.reserveCapacity(Int(mergeCount))
            for _ in 0..<mergeCount {
                guard let left = reader.u32(), let right = reader.u32() else {
                    throw LoadError.invalidFormat("merge")
                }
                merges.append((Int32(bitPattern: left), Int32(bitPattern: right)))
            }
        }
        let normalization: Normalization = flags & 2 != 0 ? .nfkc : (flags & 4 != 0 ? .nfc : .none)
        try self.init(
            algorithm: algorithm,
            ignoreMerges: flags & 1 != 0,
            patterns: patterns,
            normalization: normalization,
            addPrefixSpace: flags & 8 != 0,
            tokens: tokens,
            merges: merges
        )
    }

    /// Builds a tokenizer from a Hugging Face `tokenizer.json` (byte-level BPE only).
    public static func huggingFace(_ json: JSONValue) throws -> BPETokenizer {
        guard let model = json["model"], model["type"]?.stringValue == "BPE",
              let vocab = model["vocab"]?.objectValue else {
            throw LoadError.unsupported("model type")
        }
        var normalization = Normalization.none
        switch json["normalizer"]?["type"]?.stringValue {
        case nil: break
        case "NFKC"?: normalization = .nfkc
        case "NFC"?: normalization = .nfc
        case let other?: throw LoadError.unsupported("normalizer \(other)")
        }

        var patterns: [String] = []
        var addPrefixSpace = false
        func readPreTokenizer(_ value: JSONValue) throws {
            switch value["type"]?.stringValue {
            case "Sequence"?:
                for item in value["pretokenizers"]?.arrayValue ?? [] {
                    try readPreTokenizer(item)
                }
            case "Split"?:
                guard let pattern = value["pattern"]?["Regex"]?.stringValue ?? value["pattern"]?["String"]?.stringValue.map(NSRegularExpression.escapedPattern(for:)),
                      value["behavior"]?.stringValue ?? "Isolated" == "Isolated",
                      !(value["invert"]?.boolValue ?? false) else {
                    throw LoadError.unsupported("split")
                }
                patterns.append(pattern)
            case "ByteLevel"?:
                addPrefixSpace = value["add_prefix_space"]?.boolValue ?? false
                if value["use_regex"]?.boolValue ?? true {
                    patterns.append(gpt2Pattern)
                }
            case let other:
                throw LoadError.unsupported("pre-tokenizer \(other ?? "none")")
            }
        }
        if let preTokenizer = json["pre_tokenizer"], !preTokenizer.isNull {
            try readPreTokenizer(preTokenizer)
        }

        let alphabet = byteLevelDecoding
        func decode(_ key: String) -> [UInt8]? {
            var output: [UInt8] = []
            output.reserveCapacity(key.unicodeScalars.count)
            for scalar in key.unicodeScalars {
                guard let byte = alphabet[scalar] else { return nil }
                output.append(byte)
            }
            return output
        }

        var tokens: [[UInt8]] = []
        var ids: [String: Int32] = [:]
        ids.reserveCapacity(vocab.count)
        for (key, value) in vocab.entries {
            guard let id = value.intValue, id >= 0, let token = decode(key) else { continue }
            if id >= tokens.count {
                tokens += Array(repeating: [], count: id - tokens.count + 1)
            }
            tokens[id] = token
            ids[key] = Int32(id)
        }

        var merges: [(left: Int32, right: Int32)] = []
        for merge in model["merges"]?.arrayValue ?? [] {
            let parts: [String]
            if let text = merge.stringValue {
                parts = text.components(separatedBy: " ")
            } else {
                parts = merge.arrayValue?.compactMap(\.stringValue) ?? []
            }
            guard parts.count == 2, let left = ids[parts[0]], let right = ids[parts[1]] else { continue }
            merges.append((left, right))
        }

        return try BPETokenizer(
            algorithm: .merges,
            ignoreMerges: model["ignore_merges"]?.boolValue ?? false,
            patterns: patterns,
            normalization: normalization,
            addPrefixSpace: addPrefixSpace,
            tokens: tokens,
            merges: merges
        )
    }

    /// Writes the `.stbpe` format, to cache a converted tokenizer.
    public func stbpeData() -> Data {
        var data = Data("STBPE1".utf8)
        func u16(_ value: Int) { withUnsafeBytes(of: UInt16(value).littleEndian) { data.append(contentsOf: $0) } }
        func u32(_ value: Int) { withUnsafeBytes(of: UInt32(truncatingIfNeeded: value).littleEndian) { data.append(contentsOf: $0) } }
        var flags: UInt8 = ignoreMerges ? 1 : 0
        switch normalization {
        case .none: break
        case .nfkc: flags |= 2
        case .nfc: flags |= 4
        }
        if addPrefixSpace {
            flags |= 8
        }
        data.append(algorithm.rawValue)
        data.append(flags)
        u16(patterns.count)
        for pattern in patterns {
            let utf8 = Array(pattern.utf8)
            u32(utf8.count)
            data.append(contentsOf: utf8)
        }
        u32(tokenCount)
        for id in 0..<tokenCount {
            let start = Int(offsets[id]), end = Int(offsets[id + 1])
            u16(end - start)
            data.append(contentsOf: bytes[start..<end])
        }
        if algorithm == .merges {
            u32(merges.count)
            for merge in merges {
                u32(Int(merge.left))
                u32(Int(merge.right))
            }
        }
        return data
    }

    // MARK: Counting

    /// Number of tokens in `text`, without special tokens.
    public func count(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        var total = 0
        for piece in pieces(of: text) {
            total += countPiece(Array(piece.utf8))
        }
        return total
    }

    /// The pre-tokenizer: every regex splits the pieces left by the previous one,
    /// keeping both matches and the text between them.
    func pieces(of text: String) -> [String] {
        var normalized: String
        switch normalization {
        case .none: normalized = text
        case .nfc: normalized = text.precomposedStringWithCanonicalMapping
        case .nfkc: normalized = text.precomposedStringWithCompatibilityMapping
        }
        if addPrefixSpace, !normalized.hasPrefix(" ") {
            normalized = " " + normalized
        }
        var pieces = [normalized]
        for expression in expressions {
            var next: [String] = []
            for piece in pieces {
                let source = piece as NSString
                var cursor = 0
                expression.enumerateMatches(in: piece, options: [], range: NSRange(location: 0, length: source.length)) { match, _, _ in
                    guard let range = match?.range, range.length > 0 else { return }
                    if range.location > cursor {
                        next.append(source.substring(with: NSRange(location: cursor, length: range.location - cursor)))
                    }
                    next.append(source.substring(with: range))
                    cursor = range.location + range.length
                }
                if cursor < source.length {
                    next.append(source.substring(from: cursor))
                }
            }
            pieces = next
        }
        return pieces
    }

    private func countPiece(_ piece: [UInt8]) -> Int {
        guard piece.count > 1 else { return piece.count }
        return bytes.withUnsafeBufferPointer { (vocabulary: UnsafeBufferPointer<UInt8>) -> Int in
            piece.withUnsafeBufferPointer { (query: UnsafeBufferPointer<UInt8>) -> Int in
                if algorithm == .ranks || ignoreMerges,
                   Self.lookup(query, 0, query.count, in: vocabulary, offsets: offsets, table: table, mask: mask) != nil {
                    return 1
                }
                switch algorithm {
                case .ranks: return rankMerge(query, vocabulary)
                case .merges: return pairMerge(query)
                }
            }
        }
    }

    /// tiktoken's `_byte_pair_merge`.
    private func rankMerge(_ piece: UnsafeBufferPointer<UInt8>, _ vocabulary: UnsafeBufferPointer<UInt8>) -> Int {
        let none = Int32.max
        var starts = Array(0...piece.count)
        func rank(_ index: Int) -> Int32 {
            guard index + 2 < starts.count else { return none }
            return Self.lookup(piece, starts[index], starts[index + 2], in: vocabulary, offsets: offsets, table: table, mask: mask) ?? none
        }
        var ranks = starts.indices.map(rank)
        while starts.count > 2 {
            var best = none
            var at = -1
            for index in 0..<(starts.count - 2) where ranks[index] < best {
                best = ranks[index]
                at = index
            }
            guard at >= 0 else { break }
            starts.remove(at: at + 1)
            ranks.remove(at: at + 1)
            ranks[at] = rank(at)
            if at > 0 {
                ranks[at - 1] = rank(at - 1)
            }
        }
        return starts.count - 1
    }

    /// Hugging Face's BPE merge: lowest pair rank first, leftmost on ties.
    private func pairMerge(_ piece: UnsafeBufferPointer<UInt8>) -> Int {
        var symbols = piece.map { byteToID[Int($0)] }
        while symbols.count > 1 {
            var best = Int32.max
            var at = -1
            var result: Int32 = -1
            for index in 0..<(symbols.count - 1) {
                let left = symbols[index], right = symbols[index + 1]
                guard left >= 0, right >= 0 else { continue }
                let key = UInt64(UInt32(bitPattern: left)) << 32 | UInt64(UInt32(bitPattern: right))
                if let entry = pairs[key], entry.rank < best {
                    best = entry.rank
                    at = index
                    result = entry.result
                }
            }
            guard at >= 0 else { break }
            symbols.replaceSubrange(at...(at + 1), with: [result])
        }
        return symbols.count
    }

    // MARK: Lookup

    private static func hash(_ buffer: UnsafeBufferPointer<UInt8>, _ start: Int, _ end: Int) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for index in start..<end {
            hash ^= UInt64(buffer[index])
            hash &*= 0x0000_0100_0000_01B3
        }
        return hash
    }

    private static func equal(
        _ a: UnsafeBufferPointer<UInt8>, _ aStart: Int, _ aEnd: Int,
        _ b: UnsafeBufferPointer<UInt8>, _ bStart: Int, _ bEnd: Int
    ) -> Bool {
        guard aEnd - aStart == bEnd - bStart else { return false }
        var i = aStart, j = bStart
        while i < aEnd {
            if a[i] != b[j] { return false }
            i += 1
            j += 1
        }
        return true
    }

    private static func lookup(
        _ query: UnsafeBufferPointer<UInt8>, _ start: Int, _ end: Int,
        in vocabulary: UnsafeBufferPointer<UInt8>, offsets: [Int32], table: [Int32], mask: Int
    ) -> Int32? {
        var slot = Int(truncatingIfNeeded: hash(query, start, end)) & mask
        while true {
            let entry = table[slot]
            if entry == 0 {
                return nil
            }
            let id = Int(entry - 1)
            if equal(vocabulary, Int(offsets[id]), Int(offsets[id + 1]), query, start, end) {
                return Int32(id)
            }
            slot = (slot + 1) & mask
        }
    }

    // MARK: Patterns

    /// GPT-2's pre-tokenizer regex (ByteLevel with `use_regex`).
    static let gpt2Pattern = #"'s|'t|'re|'ve|'m|'ll|'d| ?\p{L}+| ?\p{N}+| ?[^\s\p{L}\p{N}]+|\s+(?!\S)|\s+"#

    /// ICU's `\s` leaves out U+000B and U+0085, which Rust's and JavaScript's
    /// include; spell the class out so splits match the reference tokenizers.
    static func translate(_ pattern: String) -> String {
        let spaces = #"\t\n\x{0B}\f\r\x{85}\p{Z}"#
        var output = ""
        var inClass = false
        var iterator = pattern.unicodeScalars.makeIterator()
        while let scalar = iterator.next() {
            switch scalar {
            case "\\":
                guard let next = iterator.next() else {
                    output += "\\"
                    continue
                }
                switch next {
                case "s": output += inClass ? spaces : "[\(spaces)]"
                case "S" where !inClass: output += "[^\(spaces)]"
                default: output += "\\" + String(next)
                }
            case "[":
                inClass = true
                output.unicodeScalars.append(scalar)
            case "]":
                inClass = false
                output.unicodeScalars.append(scalar)
            default:
                output.unicodeScalars.append(scalar)
            }
        }
        return output
    }

    /// Hugging Face byte-level characters back to bytes (inverse of GPT-2's `bytes_to_unicode`).
    static let byteLevelDecoding: [Unicode.Scalar: UInt8] = {
        var direct: [Int] = Array(0x21...0x7E) + Array(0xA1...0xAC) + Array(0xAE...0xFF)
        var codes = direct
        var extra = 0
        for byte in 0..<256 where !direct.contains(byte) {
            direct.append(byte)
            codes.append(256 + extra)
            extra += 1
        }
        var map: [Unicode.Scalar: UInt8] = [:]
        for (byte, code) in zip(direct, codes) {
            map[Unicode.Scalar(UInt32(code))!] = UInt8(byte)
        }
        return map
    }()
}

/// Little-endian reader over `Data`.
private struct ByteReader {
    let data: Data
    var position: Int

    init(data: Data) {
        self.data = data
        position = data.startIndex
    }

    mutating func read(count: Int) -> [UInt8]? {
        guard count >= 0, position + count <= data.endIndex else { return nil }
        defer { position += count }
        return Array(data[position..<(position + count)])
    }

    mutating func u8() -> UInt8? { read(count: 1)?.first }

    mutating func u16() -> UInt16? {
        guard let bytes = read(count: 2) else { return nil }
        return UInt16(bytes[0]) | UInt16(bytes[1]) << 8
    }

    mutating func u32() -> UInt32? {
        guard let bytes = read(count: 4) else { return nil }
        return UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24
    }
}
