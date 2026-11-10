import Foundation
import Testing
@testable import STCore

@Suite("Tokenizers count like SillyTavern's server")
struct TokenizerTests {
    /// Counts from `tiktoken` and `@agnai/web-tokenizers`, written by ios/Tools/golden/tokenizers.mjs.
    private static let fixture: JSONValue = {
        let url = TestSupport.fixtures.appendingPathComponent("tokenizer-cases.json")
        return (try? JSON.parse(Data(contentsOf: url))) ?? .null
    }()

    private static let resources = TestSupport.repositoryRoot.appendingPathComponent("ios/App/Resources/Tokenizers")

    private static func bundled(_ name: String) throws -> BPETokenizer {
        try BPETokenizer(stbpe: Data(contentsOf: resources.appendingPathComponent("\(name).stbpe")))
    }

    private static let cl100k = try? bundled("cl100k")
    private static let llama3 = try? bundled("llama3")
    private static let claude: BPETokenizer? = {
        let url = TestSupport.repositoryRoot.appendingPathComponent("src/tokenizers/claude.json")
        guard let data = try? Data(contentsOf: url), let json = try? JSON.parse(data) else { return nil }
        return try? BPETokenizer.huggingFace(json)
    }()

    private func check(_ tokenizer: BPETokenizer?, key: String) {
        guard let tokenizer else {
            Issue.record("\(key) tokenizer did not load")
            return
        }
        let cases = Self.fixture["cases"]?.arrayValue ?? []
        #expect(cases.count > 20)
        var failures: [String] = []
        for testCase in cases {
            let text = testCase["text"]?.stringValue ?? ""
            let expected = testCase[key]?.intValue ?? -1
            let actual = tokenizer.count(text)
            if actual != expected {
                failures.append("\(JSON.stringify(.string(String(text.prefix(60))))): expected \(expected), got \(actual)")
            }
        }
        #expect(failures.isEmpty, "\(key): \(failures.joined(separator: "\n"))")
    }

    @Test func cl100kMatchesTiktoken() {
        check(Self.cl100k, key: "cl100k")
    }

    @Test func llama3MatchesWebTokenizers() {
        check(Self.llama3, key: "llama3")
    }

    @Test func huggingFaceMergesMatchWebTokenizers() {
        // claude.json exercises the merges algorithm, NFKC and GPT-2's pre-tokenizer,
        // which is the path SillyTavern's DeepSeek tokenizer takes.
        check(Self.claude, key: "claude")
    }

    @Test func convertedTokenizerSurvivesTheCacheFormat() throws {
        let original = try #require(Self.claude)
        let reloaded = try BPETokenizer(stbpe: original.stbpeData())
        #expect(reloaded.algorithm == .merges)
        #expect(reloaded.normalization == .nfkc)
        #expect(reloaded.tokenCount == original.tokenCount)
        for testCase in Self.fixture["cases"]?.arrayValue ?? [] {
            let text = testCase["text"]?.stringValue ?? ""
            #expect(reloaded.count(text) == original.count(text))
        }
    }

    @Test func messageCountsFollowTheServerRules() {
        let tiktoken = ChatMessageTokenCounter(tokenizer: Self.cl100k, tiktokenRules: true)
        let web = ChatMessageTokenCounter(tokenizer: Self.llama3, tiktokenRules: false)
        for testCase in Self.fixture["messageCases"]?.arrayValue ?? [] {
            let fields = (testCase["fields"]?.arrayValue ?? []).map { pair in
                (key: pair[0]?.stringValue ?? "", value: pair[1]?.stringValue ?? "")
            }
            let full = testCase["full"]?.boolValue ?? false
            #expect(tiktoken.countMessage(fields, full: full) == testCase["cl100k"]?.intValue)
            #expect(web.countMessage(fields, full: full) == testCase["llama3"]?.intValue)
        }
        // A second call is served from the cache and gives the same count.
        #expect(tiktoken.countMessage([("role", "system"), ("content", "Hello world")], full: false) == 7)
        #expect(web.countText("") == 0)
    }

    @Test func estimateIsBytesOverThreePointThreeFive() {
        #expect(estimateTokens("") == 0)
        #expect(estimateTokens("abc") == 1)
        #expect(estimateTokens("0123456789") == 3)
        #expect(estimateTokens("ñ") == 1)
        let counter = ChatMessageTokenCounter(tokenizer: nil, tiktokenRules: false)
        #expect(counter.countMessage([("role", "system"), ("content", "Hello")], full: true) == estimateTokens("system\n\nHello"))
    }

    @Test func modelNamesPickTheServersTokenizer() {
        #expect(TokenizerKind.forChatCompletion(source: "deepseek", model: "") == .deepseek)
        #expect(TokenizerKind.forChatCompletion(source: "custom", model: "kimi-k2") == .cl100k)
        #expect(TokenizerKind.forChatCompletion(source: "custom", model: "deepseek-v4-flash") == .deepseek)
        #expect(TokenizerKind.forChatCompletion(source: "custom", model: "") == .cl100k)
        #expect(TokenizerKind.forModel("claude-sonnet-5") == .claude)
        #expect(TokenizerKind.forModel("meta-llama-3.1-70b") == .llama3)
        #expect(TokenizerKind.forModel("llama-2-13b") == .sentencePiece)
        #expect(TokenizerKind.forModel("gpt-4o-mini") == .o200k)
        #expect(TokenizerKind.forModel("gpt-4-turbo") == .cl100k)
        #expect(TokenizerKind.forModel("qwen2.5-72b") == .qwen2)
        #expect(TokenizerKind.forModel("glm-4.6") == .cl100k)
        #expect(TokenizerKind.deepseek.fallback == .llama3)
        #expect(!TokenizerKind.deepseek.usesTiktokenRules)
        #expect(TokenizerKind.cl100k.usesTiktokenRules)
    }

    @Test func spacesTranslateToTheUnicodeWhitespaceClass() {
        #expect(BPETokenizer.translate(#"\s+(?!\S)"#) == #"[\t\n\x{0B}\f\r\x{85}\p{Z}]+(?![^\t\n\x{0B}\f\r\x{85}\p{Z}])"#)
        #expect(BPETokenizer.translate(#"[^\s\p{L}]"#) == #"[^\t\n\x{0B}\f\r\x{85}\p{Z}\p{L}]"#)
        #expect(BPETokenizer.translate(#"[\[\]]\d"#) == #"[\[\]]\d"#)
    }
}
