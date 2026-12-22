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
}
