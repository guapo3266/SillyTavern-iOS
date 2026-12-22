import Foundation

public enum ChatRole: String, Codable, Sendable, CaseIterable {
    case system
    case user
    case assistant
}

/// One message of a chat-completion prompt.
public struct ChatTurn: Codable, Equatable, Sendable {
    public var role: ChatRole
    public var content: String

    public init(role: ChatRole, content: String) {
        self.role = role
        self.content = content
    }
}

/// What the caller wants generated. Backend-neutral; a wire turns it into HTTP.
public struct ChatGenerationRequest: Equatable, Sendable {
    public var messages: [ChatTurn]
    public var model: String
    public var temperature: Double?
    public var maxTokens: Int?
    public var stream: Bool
    /// Ask the backend for its reasoning ("thinking") output when it has one.
    public var includeReasoning: Bool

    public init(
        messages: [ChatTurn],
        model: String,
        temperature: Double? = nil,
        maxTokens: Int? = nil,
        stream: Bool = true,
        includeReasoning: Bool = false
    ) {
        self.messages = messages
        self.model = model
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.stream = stream
        self.includeReasoning = includeReasoning
    }
}

/// A transport-neutral description of an HTTP request.
///
/// STCore never touches `URLSession` (it is not part of Foundation proper outside
/// Apple platforms); STPlatform turns this into a real request.
public struct HTTPRequestSpec: Equatable, Sendable {
    public var url: URL
    public var method: String
    public var headers: [String: String]
    public var body: Data?
    /// The body to send again with if the server answers HTTP 400 to `body`.
    public var fallbackBody: Data?

    public init(url: URL, method: String = "GET", headers: [String: String] = [:], body: Data? = nil, fallbackBody: Data? = nil) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
        self.fallbackBody = fallbackBody
    }
}

/// An increment of a streamed reply.
public struct ChatStreamDelta: Equatable, Sendable {
    public var content: String
    public var reasoning: String
    public var finishReason: String?

    public init(content: String = "", reasoning: String = "", finishReason: String? = nil) {
        self.content = content
        self.reasoning = reasoning
        self.finishReason = finishReason
    }

    public var isEmpty: Bool {
        content.isEmpty && reasoning.isEmpty && finishReason == nil
    }
}

public enum ChatStreamSignal: Equatable, Sendable {
    case delta(ChatStreamDelta)
    /// The backend announced the end of the stream (`data: [DONE]`).
    case done
}

public enum ChatBackendError: Error, Equatable, Sendable {
    /// The server answered with a non-2xx status. `body` is the raw response text.
    case http(status: Int, body: String)
    /// The server reported an error inside an otherwise successful response or stream.
    case api(message: String)
    case invalidResponse
}

extension ChatBackendError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .http(let status, let body):
            let detail = ChatBackendError.message(fromErrorBody: body) ?? body
            return detail.isEmpty ? "HTTP \(status)" : "HTTP \(status): \(detail)"
        case .api(let message):
            return message
        case .invalidResponse:
            return "La respuesta del servidor no tiene el formato esperado."
        }
    }

    /// Pulls the human-readable message out of an OpenAI-style error body
    /// (`{"error": {"message": "..."}}` or `{"error": "..."}`), if there is one.
    static func message(fromErrorBody body: String) -> String? {
        guard let envelope = try? JSONDecoder().decode(ErrorEnvelope.self, from: Data(body.utf8)) else {
            return nil
        }
        return envelope.error?.message
    }
}

/// `{"error": ...}` where the payload is either an object with a `message` or a bare string.
struct ErrorEnvelope: Decodable {
    struct Payload: Decodable {
        var message: String?

        private enum CodingKeys: String, CodingKey {
            case message
        }

        init(from decoder: Decoder) throws {
            if let keyed = try? decoder.container(keyedBy: CodingKeys.self) {
                message = try? keyed.decode(String.self, forKey: .message)
            } else if let single = try? decoder.singleValueContainer() {
                message = try? single.decode(String.self)
            } else {
                message = nil
            }
        }
    }

    var error: Payload?
}
