import Foundation

/// OpenCode Go, as documented at https://opencode.ai/docs/go
///
/// The documentation asks third-party clients to identify themselves with their own
/// user agent and to send a stable session id per conversation. It does not state the
/// authentication header. Probing the endpoint shows it reads `Authorization: Bearer`:
/// it answers "Go requires a credential" without one and "Invalid credential" to a
/// made-up Bearer token.
public enum OpenCodeGo {
    /// Root of the OpenAI-compatible API.
    ///
    /// The docs list every model under its native API (chat completions, Anthropic
    /// messages, OpenAI responses or Gemini) and add that every text model also works
    /// through the other APIs, which their console translates.
    public static let chatBaseURL = URL(string: "https://opencode.ai/inference/go/openai/v1")!

    /// The model list is served outside the OpenAI-compatible root.
    public static let modelListURL = URL(string: "https://opencode.ai/inference/go/v1/models")!

    /// Carries a stable id for each conversation, which OpenCode uses for routing and
    /// prompt caching.
    public static let sessionHeader = "x-opencode-session"

    /// Body fields that turn thinking off for `model`. Most Go models think by
    /// default and none reads SillyTavern's reasoning toggle. Probed on
    /// 2026-11-12: DeepSeek V4.1 Flash, Hy4, LongCat, GLM and MiniMax read
    /// `thinking: {type: disabled}`; MiMo ignores it and reads
    /// `reasoning_effort: "none"`, which makes MiniMax leak its thinking into
    /// the reply, so that one goes to MiMo only. Probed on 2026-11-17:
    /// `hy4-flash-free` also ignores `thinking` (it spends up to 2048 tokens
    /// reasoning and returns empty text) and honors `reasoning_effort: "none"`.
    public static func thinkingOff(model: String) -> JSONObject {
        var fields: JSONObject = ["thinking": ["type": "disabled"]]
        let name = model.lowercased()
        if name.hasPrefix("mimo") || name == "hy4-flash-free" {
            fields["reasoning_effort"] = "none"
        }
        return fields
    }

    /// Whether a URL points at OpenCode, including when it was typed in as a custom endpoint.
    public static func serves(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else {
            return false
        }
        return host == "opencode.ai" || host.hasSuffix(".opencode.ai")
    }

    /// Returns `wire` set up for OpenCode Go when it points at OpenCode, unchanged otherwise.
    /// - Parameter sessionID: Must stay the same for the whole conversation.
    public static func adapting(_ wire: OpenAIChatWire, sessionID: String) -> OpenAIChatWire {
        guard serves(wire.baseURL) else {
            return wire
        }
        var adapted = wire
        if !sessionID.isEmpty {
            adapted.extraHeaders[sessionHeader] = sessionID
        }
        if adapted.modelListURL == nil, wire.baseURL.path.hasPrefix("/inference/go") {
            adapted.modelListURL = modelListURL
        }
        return adapted
    }
}
