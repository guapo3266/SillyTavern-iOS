import Foundation

/// NanoGPT OpenAI-compatible API (`https://api.nano-gpt.com/api/v1`).
public enum NanoGPT {
    /// Root of the OpenAI-compatible API (`/models` and `/chat/completions`).
    public static let chatBaseURL = URL(string: "https://api.nano-gpt.com/api/v1")!

    /// Whether a URL points at NanoGPT, including `nano-gpt.com` or compatibility paths like `/api/v1legacy`.
    public static func serves(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else {
            return false
        }
        return host == "nano-gpt.com" || host.hasSuffix(".nano-gpt.com")
    }
}
