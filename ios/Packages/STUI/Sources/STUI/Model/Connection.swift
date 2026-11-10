import Foundation
import STCore

/// The three ways the app reaches a model. They map onto SillyTavern's own
/// settings: DeepSeek is the `deepseek` source; OpenCode Go and any other
/// endpoint are the `custom` source with a `custom_url`.
public enum Provider: String, CaseIterable, Identifiable, Sendable {
    case deepSeek
    case openCodeGo
    case custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .deepSeek: "DeepSeek"
        case .openCodeGo: "OpenCode Go"
        case .custom: "OpenAI"
        }
    }

    /// Keychain entry for the API key (SillyTavern's secret key names where they exist).
    public var secretKey: String {
        switch self {
        case .deepSeek: "api_key_deepseek"
        case .openCodeGo: "api_key_opencode_go"
        case .custom: "api_key_custom"
        }
    }

    /// The provider stored in `oai_settings`. Sources the app does not support fall back to DeepSeek.
    public static func current(in settings: ChatCompletionSettings) -> Provider {
        guard settings.source == "custom" else { return .deepSeek }
        if let url = URL(string: settings.customURL), OpenCodeGo.serves(url) {
            return .openCodeGo
        }
        return .custom
    }

    /// Writes this provider into `oai_settings`.
    public func apply(to raw: inout JSONObject, customURL: String? = nil) {
        switch self {
        case .deepSeek:
            raw["chat_completion_source"] = "deepseek"
        case .openCodeGo:
            raw["chat_completion_source"] = "custom"
            raw["custom_url"] = .string(OpenCodeGo.chatBaseURL.absoluteString)
        case .custom:
            raw["chat_completion_source"] = "custom"
            if let customURL {
                raw["custom_url"] = .string(customURL)
            }
        }
    }

    /// The wire for requests; `sessionID` is the conversation, for OpenCode Go.
    public func wire(settings: ChatCompletionSettings, sessionID: String) -> OpenAIChatWire? {
        switch self {
        case .deepSeek:
            return OpenAIChatWire(baseURL: OpenAIChatWire.deepSeekBaseURL, flavor: .deepSeek)
        case .openCodeGo:
            return OpenCodeGo.adapting(OpenAIChatWire(baseURL: OpenCodeGo.chatBaseURL), sessionID: sessionID)
        case .custom:
            var text = jsTrim(settings.customURL)
            while text.hasSuffix("/") { text.removeLast() }
            guard let url = URL(string: text), url.scheme != nil else { return nil }
            return OpenAIChatWire(baseURL: url)
        }
    }

    /// `getChatCompletionModel`.
    public func model(in settings: ChatCompletionSettings) -> String {
        self == .deepSeek ? settings.deepSeekModel : settings.customModel
    }

    public var modelKey: String {
        self == .deepSeek ? "deepseek_model" : "custom_model"
    }
}
