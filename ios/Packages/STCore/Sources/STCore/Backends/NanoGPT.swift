import Foundation

/// NanoGPT OpenAI-compatible API (`https://api.nano-gpt.com/api/v1`).
public enum NanoGPT {
    /// Root of the OpenAI-compatible API (`/models` and `/chat/completions`).
    public static let chatBaseURL = URL(string: "https://api.nano-gpt.com/api/v1")!

    /// Body fields that turn thinking off. `include_reasoning: false` only hides
    /// it, and the tokens are still spent. Probed on 2026-12-21: DeepSeek V4
    /// Flash stops thinking with this, while models that always think
    /// (Mistral 5 Nano) answer HTTP 400, so the request needs a fallback.
    public static let thinkingOff: JSONObject = ["reasoning": ["effort": "none"]]

    /// Whether a URL points at NanoGPT, including `nano-gpt.com` or compatibility paths like `/api/v1legacy`.
    public static func serves(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else {
            return false
        }
        return host == "nano-gpt.com" || host.hasSuffix(".nano-gpt.com")
    }

    // MARK: Providers

    /// `oai_settings` key with the provider chosen for each model, "" for
    /// automatic. Not in SillyTavern, whose single `nanogpt_provider` stays
    /// selected for the next model even when that one is served by others.
    public static let providersKey = "nanogpt_providers"

    public static func setProvider(_ provider: String?, for model: String, in oaiSettings: inout JSONObject) {
        var chosen = oaiSettings[providersKey]?.objectValue ?? JSONObject()
        chosen[model] = .string(provider ?? "")
        oaiSettings[providersKey] = .object(chosen)
    }

    /// Body fields that try `provider` first and let NanoGPT move to another
    /// when it is busy or down. SillyTavern's `X-Provider` header allows no
    /// other: on 2026-12-22, while ArliAI was busy, it got HTTP 429 to some
    /// requests, and `order` always got a reply.
    public static func preferring(_ provider: String) -> JSONObject {
        ["provider": .object(["order": .array([.string(provider)])])]
    }

    /// Who serves a model (`/api/models/{model}/providers`). It needs no key.
    public static func providersURL(model: String) -> URL? {
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard !model.isEmpty, let encoded = model.addingPercentEncoding(withAllowedCharacters: unreserved) else { return nil }
        return URL(string: "https://nano-gpt.com/api/models/\(encoded)/providers")
    }

    /// The providers that can be chosen now, the quickest to start first.
    /// Empty when the model does not let you choose.
    public static func decodeProviders(_ data: Data) throws -> [NanoGPTProvider] {
        guard case .object(let root)? = JSON.tryParse(data) else { throw ChatBackendError.invalidResponse }
        guard root["supportsProviderSelection"].isTruthy else { return [] }
        var seen = Set<String>()
        let providers = (root["providers"]?.arrayValue ?? []).compactMap { row -> NanoGPTProvider? in
            guard let id = row["provider"]?.stringValue, !id.isEmpty, row["available"] != JSONValue.bool(false),
                  seen.insert(id).inserted else { return nil }
            let name = row["displayName"]?.stringValue ?? ""
            return NanoGPTProvider(
                id: id,
                name: name.isEmpty ? id : name,
                firstWordSeconds: positive(row["ttftMs"]).map { $0 / 1000 },
                tokensPerSecond: positive(row["tps"]),
                uptimePercent: row["uptime"]?["uptimePct"]?.doubleValue.flatMap { (0...100).contains($0) ? $0 : nil }
            )
        }
        return providers.enumerated().sorted { a, b in
            let first = a.element.firstWordSeconds ?? .infinity
            let second = b.element.firstWordSeconds ?? .infinity
            return first == second ? a.offset < b.offset : first < second
        }.map(\.element)
    }

    private static func positive(_ value: JSONValue?) -> Double? {
        guard let number = value?.doubleValue, number.isFinite, number > 0 else { return nil }
        return number
    }
}

/// A company that runs a NanoGPT model, with NanoGPT's recent averages.
public struct NanoGPTProvider: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    /// How long the first word takes.
    public let firstWordSeconds: Double?
    public let tokensPerSecond: Double?
    /// Requests answered without failing.
    public let uptimePercent: Double?
}

extension ChatCompletionSettings {
    /// The provider chosen for a NanoGPT model, nil for automatic. Settings
    /// from SillyTavern hold one, for the model that was selected there.
    public func nanoGPTProvider(for model: String) -> String? {
        var chosen = raw[NanoGPT.providersKey]?[model]?.stringValue
        if chosen == nil, raw["nanogpt_model"]?.stringValue == model {
            chosen = raw["nanogpt_provider"]?.stringValue
        }
        let id = jsTrim(chosen ?? "")
        return id.isEmpty ? nil : id
    }
}
