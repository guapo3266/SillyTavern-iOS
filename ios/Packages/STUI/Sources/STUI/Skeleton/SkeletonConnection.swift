import Foundation
import STCore

/// Connection settings of the phase-0 walking skeleton.
///
/// Throwaway on purpose: it lives in `UserDefaults` only until phase 1 brings the
/// real `settings.json` store and phase 5 the Connection Manager.
public struct SkeletonConnection: Codable, Equatable, Sendable {
    public enum Provider: String, Codable, CaseIterable, Identifiable, Sendable {
        case deepSeek
        case openCodeGo
        case custom

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .deepSeek: "DeepSeek"
            case .openCodeGo: "OpenCode Go"
            case .custom: "Compatible con OpenAI"
            }
        }

        /// DeepSeek and custom reuse the identifiers of `SECRET_KEYS` in
        /// `src/endpoints/secrets.js`. SillyTavern has no OpenCode Go source, so its
        /// identifier is new.
        public var secretKey: String {
            switch self {
            case .deepSeek: "api_key_deepseek"
            case .openCodeGo: "api_key_opencode_go"
            case .custom: "api_key_custom"
            }
        }

        var flavor: OpenAIChatWire.Flavor {
            switch self {
            case .deepSeek: .deepSeek
            case .openCodeGo, .custom: .generic
            }
        }

        var defaultEndpoint: Endpoint {
            switch self {
            case .deepSeek:
                Endpoint(baseURL: OpenAIChatWire.deepSeekBaseURL.absoluteString, model: "deepseek-chat")
            case .openCodeGo:
                // No default model: the catalogue changes, so it is picked from the server's list.
                Endpoint(baseURL: OpenCodeGo.chatBaseURL.absoluteString, model: "")
            case .custom:
                Endpoint(baseURL: "", model: "")
            }
        }
    }

    public struct Endpoint: Codable, Equatable, Sendable {
        public var baseURL: String
        public var model: String
    }

    public var provider: Provider = .deepSeek
    public var baseURL: String = Provider.deepSeek.defaultEndpoint.baseURL
    public var model: String = Provider.deepSeek.defaultEndpoint.model
    public var systemPrompt: String = ""
    public var showReasoning: Bool = true
    /// What each provider was last set to, so switching back and forth loses nothing.
    var rememberedEndpoints: [String: Endpoint] = [:]

    public init() {}

    /// Switches provider, remembering the endpoint of the one being left.
    mutating func select(_ newProvider: Provider, leaving oldProvider: Provider) {
        rememberedEndpoints[oldProvider.rawValue] = Endpoint(baseURL: baseURL, model: model)
        let endpoint = rememberedEndpoints[newProvider.rawValue] ?? newProvider.defaultEndpoint
        provider = newProvider
        baseURL = endpoint.baseURL
        model = endpoint.model
    }

    /// The wire for the current settings, or `nil` when the base URL is unusable.
    /// - Parameter sessionID: Identifies the conversation; sent to OpenCode as `x-opencode-session`.
    func makeWire(sessionID: String) -> OpenAIChatWire? {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", url.host != nil else {
            return nil
        }
        return OpenCodeGo.adapting(OpenAIChatWire(baseURL: url, flavor: provider.flavor), sessionID: sessionID)
    }

    // MARK: Persistence

    private static let defaultsKey = "skeleton.connection"

    static func load(from defaults: UserDefaults = .standard) -> SkeletonConnection {
        guard let data = defaults.data(forKey: defaultsKey),
              let stored = try? JSONDecoder().decode(SkeletonConnection.self, from: data) else {
            return SkeletonConnection()
        }
        return stored
    }

    func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else {
            return
        }
        defaults.set(data, forKey: Self.defaultsKey)
    }
}
