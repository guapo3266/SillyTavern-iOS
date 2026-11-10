import Foundation
import STCore

/// Sends the requests a chat wire describes and streams the replies back.
///
/// In the web version the browser talks to the Node server, which forwards to the
/// provider. Here the device talks to the provider directly.
public struct ChatHTTPClient: Sendable {
    /// Identifies this app honestly to providers. OpenCode Go in particular asks
    /// third-party clients not to send a generic SDK or HTTP-library user agent.
    public static let defaultUserAgent = "SillyTavernNative/0.1 (iOS)"

    public var session: URLSession
    public var userAgent: String

    public init(session: URLSession = .shared, userAgent: String = ChatHTTPClient.defaultUserAgent) {
        self.session = session
        self.userAgent = userAgent
    }

    /// Streams a chat completion. Cancelling the consuming task cancels the request.
    public func stream(_ spec: HTTPRequestSpec, wire: OpenAIChatWire) -> AsyncThrowingStream<ChatStreamDelta, any Error> {
        let request = urlRequest(for: spec, timeout: 600)
        let session = self.session

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await session.bytes(for: request)
                    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                        var body: [UInt8] = []
                        for try await byte in bytes {
                            body.append(byte)
                            if body.count >= 64 * 1024 {
                                break
                            }
                        }
                        throw ChatBackendError.http(status: http.statusCode, body: String(decoding: body, as: UTF8.self))
                    }

                    var parser = ServerSentEventParser()
                    for try await byte in bytes {
                        guard let event = parser.feed(byte) else {
                            continue
                        }
                        guard let signal = try wire.decode(event) else {
                            continue
                        }
                        switch signal {
                        case .delta(let delta):
                            continuation.yield(delta)
                        case .done:
                            continuation.finish()
                            return
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    /// A whole (non-streamed) Chat Completion: the reply text and its reasoning.
    public func complete(_ spec: HTTPRequestSpec, source: String) async throws -> (text: String, reasoning: String) {
        let request = urlRequest(for: spec, timeout: 600)
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ChatBackendError.http(status: http.statusCode, body: String(decoding: data, as: UTF8.self))
        }
        let json = try JSON.parse(data)
        if let error = json["error"], error.isTruthy {
            let message = error["message"]?.stringValue ?? error.stringValue ?? "Unknown error"
            throw ChatBackendError.api(message: message)
        }
        let choice = json["choices"]?[0]
        let content = choice?["message"]?["content"] ?? choice?["text"]
        let text = content.map { $0.isNull ? "" : $0.jsString } ?? ""
        return (text, ReasoningText.extract(from: json, source: source))
    }

    /// Fetches the ids of the models the backend offers.
    public func models(wire: OpenAIChatWire, apiKey: String?) async throws -> [String] {
        let request = urlRequest(for: wire.makeModelListRequest(apiKey: apiKey), timeout: 30)
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ChatBackendError.http(status: http.statusCode, body: String(decoding: data, as: UTF8.self))
        }
        return try wire.decodeModelList(data)
    }

    private func urlRequest(for spec: HTTPRequestSpec, timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: spec.url)
        request.httpMethod = spec.method
        request.httpBody = spec.body
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        for (name, value) in spec.headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }
}
