import Foundation
import STCore

/// Tokenizers for token budgets, as SillyTavern's server keeps them: cl100k and
/// Llama 3 ship with the app; DeepSeek, Qwen 2, Command R/A and Nemo are
/// downloaded from SillyTavern-Tokenizers the first time they are needed, and
/// Llama 3 stands in until then.
public actor TokenizerStore {
    public static let shared = TokenizerStore()

    private var loaded: [TokenizerKind: BPETokenizer] = [:]
    private var downloads: [TokenizerKind: Task<BPETokenizer?, Never>] = [:]
    private let cacheFolder: URL
    private let session: URLSession

    public init(session: URLSession = .shared) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        cacheFolder = support.appendingPathComponent("Tokenizers", isDirectory: true)
        self.session = session
    }

    /// The counter for a source and model, falling back while a download is pending.
    public func counter(source: String, model: String) -> ChatMessageTokenCounter {
        let kind = TokenizerKind.forChatCompletion(source: source, model: model)
        if let tokenizer = tokenizer(for: kind) {
            return ChatMessageTokenCounter(tokenizer: tokenizer, tiktokenRules: kind.usesTiktokenRules)
        }
        startDownload(kind)
        let fallback = kind.fallback.flatMap { tokenizer(for: $0) }
        return ChatMessageTokenCounter(tokenizer: fallback, tiktokenRules: kind.usesTiktokenRules)
    }

    /// A loaded tokenizer: bundled, cached on disk, or `nil` when it has to be downloaded.
    public func tokenizer(for kind: TokenizerKind) -> BPETokenizer? {
        if let tokenizer = loaded[kind] {
            return tokenizer
        }
        var data: Data?
        if let bundled = Bundle.main.url(forResource: kind.rawValue, withExtension: "stbpe", subdirectory: "Tokenizers") {
            data = try? Data(contentsOf: bundled)
        }
        if data == nil {
            data = try? Data(contentsOf: cacheFolder.appendingPathComponent("\(kind.rawValue).stbpe"))
        }
        guard let data, let tokenizer = try? BPETokenizer(stbpe: data) else {
            return nil
        }
        loaded[kind] = tokenizer
        return tokenizer
    }

    private func startDownload(_ kind: TokenizerKind) {
        guard downloads[kind] == nil, let url = Self.downloadURL(for: kind) else { return }
        let folder = cacheFolder
        let session = session
        downloads[kind] = Task.detached(priority: .utility) {
            do {
                let (data, response) = try await session.data(from: url)
                guard (response as? HTTPURLResponse)?.statusCode ?? 200 < 400,
                      let json = Gzip.decompress(data) else { return nil }
                let tokenizer = try BPETokenizer.huggingFace(try JSON.parse(json))
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try tokenizer.stbpeData().write(to: folder.appendingPathComponent("\(kind.rawValue).stbpe"), options: .atomic)
                return tokenizer
            } catch {
                return nil
            }
        }
        Task {
            if let tokenizer = await downloads[kind]?.value {
                finishDownload(kind, tokenizer)
            }
        }
    }

    private func finishDownload(_ kind: TokenizerKind, _ tokenizer: BPETokenizer) {
        loaded[kind] = tokenizer
    }

    static func downloadURL(for kind: TokenizerKind) -> URL? {
        switch kind {
        case .deepseek, .qwen2, .commandR, .commandA, .nemo:
            URL(string: "https://github.com/SillyTavern/SillyTavern-Tokenizers/raw/main/\(kind.rawValue).json.gz")
        default:
            nil
        }
    }
}

/// gzip (RFC 1952) on top of Foundation's raw DEFLATE.
enum Gzip {
    static func decompress(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count > 18, bytes[0] == 0x1F, bytes[1] == 0x8B, bytes[2] == 8 else {
            // Not gzip: maybe the server already decompressed it.
            return data.first == UInt8(ascii: "{") ? data : nil
        }
        let flags = bytes[3]
        var index = 10
        if flags & 0x04 != 0 {
            guard index + 2 <= bytes.count else { return nil }
            index += 2 + Int(bytes[index]) + Int(bytes[index + 1]) << 8
        }
        if flags & 0x08 != 0 {
            while index < bytes.count, bytes[index] != 0 { index += 1 }
            index += 1
        }
        if flags & 0x10 != 0 {
            while index < bytes.count, bytes[index] != 0 { index += 1 }
            index += 1
        }
        if flags & 0x02 != 0 {
            index += 2
        }
        guard index < bytes.count - 8 else { return nil }
        let deflated = Data(bytes[index..<(bytes.count - 8)])
        return try? (deflated as NSData).decompressed(using: .zlib) as Data
    }
}
