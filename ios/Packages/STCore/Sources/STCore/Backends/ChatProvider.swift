import Foundation

/// Native connection choices backed by SillyTavern's existing oai_settings keys.
public enum ChatProvider: String, CaseIterable, Identifiable, Sendable {
    case deepSeek
    case openCodeGo
    case nanoGPT
    case custom

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .deepSeek: "DeepSeek"
        case .openCodeGo: "OpenCode Go"
        case .nanoGPT: "NanoGPT"
        case .custom: "OpenAI"
        }
    }
    public var secretKey: String {
        switch self {
        case .deepSeek: "api_key_deepseek"
        case .openCodeGo: "api_key_opencode_go"
        case .nanoGPT: "api_key_nanogpt"
        case .custom: "api_key_custom"
        }
    }
    public static let openAIBaseURL = URL(string: "https://api.openai.com/v1")!

    public static func current(in settings: ChatCompletionSettings) -> ChatProvider {
        guard settings.source == "custom" else { return .deepSeek }
        if let url = URL(string: settings.customURL) {
            if OpenCodeGo.serves(url) { return .openCodeGo }
            if NanoGPT.serves(url) { return .nanoGPT }
        }
        return .custom
    }

    public func apply(to raw: inout JSONObject, customURL: String? = nil) {
        switch self {
        case .deepSeek:
            raw["chat_completion_source"] = "deepseek"
        case .openCodeGo:
            raw["chat_completion_source"] = "custom"
            raw["custom_url"] = .string(OpenCodeGo.chatBaseURL.absoluteString)
        case .nanoGPT:
            raw["chat_completion_source"] = "custom"
            raw["custom_url"] = .string(NanoGPT.chatBaseURL.absoluteString)
        case .custom:
            raw["chat_completion_source"] = "custom"
            if let customURL {
                raw["custom_url"] = .string(customURL)
            } else {
                let previous = raw["custom_url"]?.stringValue ?? ""
                let isManagedPreset = URL(string: previous).map { OpenCodeGo.serves($0) || NanoGPT.serves($0) } == true
                if jsTrim(previous).isEmpty || isManagedPreset {
                    // Keeping a preset provider's URL makes current(in:) immediately select it again.
                    raw["custom_url"] = .string(Self.openAIBaseURL.absoluteString)
                    raw["custom_model"] = ""
                }
            }
        }
    }

    /// The visible fallback and the source used by the planner must agree.
    public static func normalize(_ raw: JSONObject) -> JSONObject {
        var raw = raw
        let source = ChatCompletionSettings(raw).source
        if source != "custom", source != "deepseek" { ChatProvider.deepSeek.apply(to: &raw) }
        return raw
    }

    public func wire(settings: ChatCompletionSettings, sessionID: String) -> OpenAIChatWire? {
        switch self {
        case .deepSeek: return OpenAIChatWire(baseURL: OpenAIChatWire.deepSeekBaseURL, flavor: .deepSeek)
        case .openCodeGo: return OpenCodeGo.adapting(OpenAIChatWire(baseURL: OpenCodeGo.chatBaseURL), sessionID: sessionID)
        case .nanoGPT:
            var text = jsTrim(settings.customURL)
            while text.hasSuffix("/") { text.removeLast() }
            let url = URL(string: text).flatMap { NanoGPT.serves($0) ? $0 : nil } ?? NanoGPT.chatBaseURL
            var wire = OpenAIChatWire(baseURL: url)
            wire.preferredProvider = settings.nanoGPTProvider(for: model(in: settings))
            return wire
        case .custom:
            var text = jsTrim(settings.customURL)
            while text.hasSuffix("/") { text.removeLast() }
            guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                  url.host?.isEmpty == false else { return nil }
            return OpenAIChatWire(baseURL: url)
        }
    }

    public func model(in settings: ChatCompletionSettings) -> String {
        self == .deepSeek ? settings.deepSeekModel : settings.customModel
    }
    public var modelKey: String { self == .deepSeek ? "deepseek_model" : "custom_model" }

    /// Validate before changing the chat or loading a tokenizer. Local generic
    /// endpoints may be unauthenticated; hosted connections require a key.
    public func validationError(settings: ChatCompletionSettings, apiKey: String) -> String? {
        guard wire(settings: settings, sessionID: "") != nil else { return "La URL del endpoint no es válida." }
        guard !jsTrim(model(in: settings)).isEmpty else { return "Selecciona un modelo en Ajustes." }
        let needsKey = self != .custom || URL(string: settings.customURL)?.host?.lowercased() == "api.openai.com"
        if needsKey, jsTrim(apiKey).isEmpty { return "Introduce la clave de API en Ajustes." }
        return nil
    }
}
