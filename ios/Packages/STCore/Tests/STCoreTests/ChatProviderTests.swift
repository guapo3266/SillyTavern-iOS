import Foundation
import Testing
@testable import STCore

@Suite("Native connection settings")
struct ChatProviderTests {
    @Test func openAISelectionCanLeaveOpenCodeGoEvenAfterDeepSeek() throws {
        var raw: JSONObject = ["custom_model": "go-model", "keep": "value"]
        ChatProvider.openCodeGo.apply(to: &raw)
        #expect(ChatProvider.current(in: ChatCompletionSettings(raw)) == .openCodeGo)
        ChatProvider.deepSeek.apply(to: &raw)
        #expect(ChatProvider.current(in: ChatCompletionSettings(raw)) == .deepSeek)
        ChatProvider.custom.apply(to: &raw)
        let settings = ChatCompletionSettings(raw)
        #expect(ChatProvider.current(in: settings) == .custom)
        #expect(ChatProvider.custom.wire(settings: settings, sessionID: "chat")?.baseURL == ChatProvider.openAIBaseURL)
        #expect(settings.customModel.isEmpty)
        #expect(raw["keep"] == "value")
        #expect(try JSON.parse(JSON.stringify(.object(raw))).objectValue.map { ChatProvider.current(in: ChatCompletionSettings($0)) } == .custom)
    }

    @Test func validGenericURLAndModelSurviveSwitchingFromDeepSeek() {
        var raw: JSONObject = ["custom_url": "https://example.test/v1/", "custom_model": "local-model"]
        ChatProvider.deepSeek.apply(to: &raw)
        ChatProvider.custom.apply(to: &raw)
        let settings = ChatCompletionSettings(raw)
        #expect(settings.customModel == "local-model")
        #expect(ChatProvider.custom.wire(settings: settings, sessionID: "chat")?.baseURL.absoluteString == "https://example.test/v1")
        #expect(ChatProvider.custom.validationError(settings: settings, apiKey: "") == nil)
    }

    @Test func bundledFallbackBuildsDeepSeekRequests() throws {
        let data = try Data(contentsOf: TestSupport.defaultContent.appendingPathComponent("settings.json"))
        let parsed = try JSON.parse(data)
        let stored = try #require(parsed.objectValue)
        let settings = ChatCompletionSettings(ChatProvider.normalize(ChatCompletionSettings(settings: stored).raw))
        #expect(ChatProvider.current(in: settings) == .deepSeek)
        #expect(settings.source == "deepseek")
        let context = ChatCompletionRequestContext(settings: settings, model: ChatProvider.deepSeek.model(in: settings), type: "normal", messages: [["role": "user", "content": "Hola"]], names: PromptNames(charName: "Seraphina", userName: "User"))
        let plan = ChatCompletionRequestBuilder.build(context)
        #expect(plan.body["model"] == .string(settings.deepSeekModel))
        #expect(plan.body["thinking"] != nil)
    }

    @Test func nanoGPTUsesConfiguredEndpointAndRequiresKey() throws {
        var raw: JSONObject = ["custom_model": "gpt-5.4", "keep": "value"]
        ChatProvider.nanoGPT.apply(to: &raw)
        let settings = ChatCompletionSettings(raw)
        #expect(ChatProvider.current(in: settings) == .nanoGPT)
        #expect(ChatProvider.nanoGPT.secretKey == "api_key_nanogpt")
        #expect(ChatProvider.nanoGPT.wire(settings: settings, sessionID: "chat")?.baseURL == NanoGPT.chatBaseURL)
        #expect(ChatProvider.nanoGPT.validationError(settings: settings, apiKey: "") != nil)
        #expect(ChatProvider.nanoGPT.validationError(settings: settings, apiKey: "ng-key") == nil)

        ChatProvider.custom.apply(to: &raw)
        let afterCustom = ChatCompletionSettings(raw)
        #expect(ChatProvider.current(in: afterCustom) == .custom)
        #expect(afterCustom.customURL == ChatProvider.openAIBaseURL.absoluteString)
        #expect(afterCustom.customModel.isEmpty)
        #expect(raw["keep"] == "value")
    }

    @Test func incompleteConnectionsAreRejectedBeforeGenerating() {
        #expect(ChatProvider.deepSeek.validationError(settings: ChatCompletionSettings(), apiKey: "") != nil)
        var raw = JSONObject()
        ChatProvider.openCodeGo.apply(to: &raw)
        #expect(ChatProvider.openCodeGo.validationError(settings: ChatCompletionSettings(raw), apiKey: "fixture") != nil)
        for url in ["file:///tmp/model", "https://", ""] {
            let settings = ChatCompletionSettings(["custom_url": .string(url), "custom_model": "model"])
            #expect(ChatProvider.custom.validationError(settings: settings, apiKey: "") != nil)
        }
    }
}
