import Foundation

/// Which tokenizer SillyTavern's server uses for a Chat Completion model
/// (`getTokenizerModel` in public/scripts/tokenizers.js, then in
/// src/endpoints/tokenizers.js).
public enum TokenizerKind: String, Sendable, CaseIterable {
    /// tiktoken cl100k_base (`gpt-3.5-turbo`, `gpt-4`, and the default).
    case cl100k
    /// tiktoken o200k_base (`gpt-4o`, `o1` and later).
    case o200k
    case llama3
    case claude
    case deepseek
    case qwen2
    case commandR = "command-r"
    case commandA = "command-a"
    case nemo
    /// SentencePiece models SillyTavern bundles (Llama 2, Mistral, Yi, Gemma,
    /// Jamba). The app does not ship them and counts with Llama 3 instead.
    case sentencePiece

    /// Counting rules: tiktoken adds per-message overhead, the others encode the
    /// message's values joined by blank lines.
    public var usesTiktokenRules: Bool {
        self == .cl100k || self == .o200k
    }

    /// The tokenizer SillyTavern falls back to when this one is unavailable.
    public var fallback: TokenizerKind? {
        switch self {
        case .deepseek, .qwen2, .commandR, .commandA, .nemo, .sentencePiece: .llama3
        case .o200k, .claude: .cl100k
        case .cl100k, .llama3: nil
        }
    }

    /// For a Chat Completion source and the model selected for it.
    public static func forChatCompletion(source: String, model: String) -> TokenizerKind {
        switch source {
        case "deepseek": return .deepseek
        case "openai", "custom": return forModel(model)
        default: return forModel("gpt-3.5-turbo")
        }
    }

    /// The server's mapping from a model name.
    public static func forModel(_ model: String) -> TokenizerKind {
        func has(_ text: String) -> Bool { model.contains(text) }
        if model == "o1" || has("o1-preview") || has("o1-mini") || has("o3-mini") { return .o200k }
        if has("gpt-5") || has("gpt-6-astra") || has("o3") || has("o4-mini") { return .o200k }
        if has("gpt-4o") || has("chatgpt-4o-latest") || has("gpt-4.1") || has("gpt-4.5") { return .o200k }
        if has("gpt-4") || has("gpt-3.5-turbo") { return .cl100k }
        if has("claude") { return .claude }
        if has("llama3") || has("llama-3") { return .llama3 }
        if has("llama") || has("mistral") || has("yi") { return .sentencePiece }
        if has("deepseek") { return .deepseek }
        if has("gemma") || has("gemini") || has("learnlm") || has("jamba") { return .sentencePiece }
        if has("qwen2") { return .qwen2 }
        if has("command-r") { return .commandR }
        if has("command-a") { return .commandA }
        if has("nemo") { return .nemo }
        return .cl100k
    }
}

/// `guesstimate`: bytes divided by 3.35, the server's fallback.
public func estimateTokens(_ text: String) -> Int {
    Int((Double(text.utf8.count) / 3.35).rounded(.up))
}

/// Counts Chat Completion messages the way `/api/tokenizers/openai/count` does,
/// with a cache like the client's.
public final class ChatMessageTokenCounter: ChatTokenCounting, @unchecked Sendable {
    public let tokenizer: BPETokenizer?
    public let tiktokenRules: Bool
    private let lock = NSLock()
    private var cache: [String: Int] = [:]

    /// - Parameters:
    ///   - tokenizer: `nil` estimates from the byte length.
    ///   - tiktokenRules: per-message overhead of OpenAI's tokenizers.
    public init(tokenizer: BPETokenizer?, tiktokenRules: Bool) {
        self.tokenizer = tokenizer
        self.tiktokenRules = tiktokenRules
    }

    public func countMessage(_ fields: [(key: String, value: String)], full: Bool) -> Int {
        let key = fields.map { "\($0.key)\u{1}\($0.value)" }.joined(separator: "\u{2}")
        lock.lock()
        let cached = cache[key]
        lock.unlock()
        let count: Int
        if let cached {
            count = cached
        } else {
            count = compute(fields)
            lock.lock()
            if cache.count > 20_000 {
                cache.removeAll(keepingCapacity: true)
            }
            cache[key] = count
            lock.unlock()
        }
        return full ? count : count - 2
    }

    /// `getTokenCountAsync(text)` with Chat Completion: the text as a lone message.
    public func countText(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        return countMessage([("content", text)], full: true)
    }

    private func compute(_ fields: [(key: String, value: String)]) -> Int {
        guard let tokenizer else {
            if tiktokenRules {
                // The server estimates from the request body when tiktoken fails.
                var object = JSONObject()
                for field in fields {
                    object[field.key] = .string(field.value)
                }
                return estimateTokens(JSON.stringify(.array([.object(object)])))
            }
            return estimateTokens(fields.map(\.value).joined(separator: "\n\n"))
        }
        guard tiktokenRules else {
            return tokenizer.count(fields.map(\.value).joined(separator: "\n\n"))
        }
        var total = 3 // tokens per message
        for field in fields {
            total += tokenizer.count(field.value)
            if field.key == "name" {
                total += 1
            }
        }
        return total + 3 // padding: every reply is primed
    }

    public func clearCache() {
        lock.lock()
        cache.removeAll()
        lock.unlock()
    }
}
