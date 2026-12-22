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
                    var (bytes, response) = try await session.bytes(for: request)
                    if let retry = Self.fallback(for: request, spec: spec, response: response) {
                        bytes.task.cancel()
                        (bytes, response) = try await session.bytes(for: retry)
                    }
                    let http = response as? HTTPURLResponse
                    if let http, !(200..<300).contains(http.statusCode) {
                        var body: [UInt8] = []
                        for try await byte in bytes {
                            body.append(byte)
                            if body.count >= 64 * 1024 {
                                break
                            }
                        }
                        throw ChatBackendError.http(status: http.statusCode, body: String(decoding: body, as: UTF8.self))
                    }

                    let contentType = http?.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
                    if contentType.contains("application/json") && !contentType.contains("text/event-stream") {
                        var body: [UInt8] = []
                        for try await byte in bytes {
                            body.append(byte)
                            if body.count >= 4 * 1024 * 1024 {
                                break
                            }
                        }
                        let delta = try wire.decodeCompletion(Data(body))
                        if !delta.isEmpty {
                            continuation.yield(delta)
                        }
                        continuation.finish()
                        return
                    }

                    var parser = ServerSentEventParser()
                    var eventCount = 0
                    var rawFallback: [UInt8] = []
                    for try await byte in bytes {
                        if eventCount == 0 && rawFallback.count < 512 * 1024 {
                            rawFallback.append(byte)
                        }
                        guard let event = parser.feed(byte) else {
                            continue
                        }
                        if eventCount == 0 {
                            rawFallback.removeAll(keepingCapacity: false)
                        }
                        eventCount += 1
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
                    if let trailing = parser.finish() {
                        eventCount += 1
                        if let signal = try wire.decode(trailing), case .delta(let delta) = signal {
                            continuation.yield(delta)
                        }
                    }
                    if eventCount == 0 && !rawFallback.isEmpty {
                        let data = Data(rawFallback)
                        if let root = JSON.tryParse(data) {
                            if let message = OpenAIChatWire.extractErrorMessage(from: root) {
                                throw ChatBackendError.api(message: message)
                            }
                            let delta = try wire.decodeCompletion(data)
                            if !delta.isEmpty {
                                continuation.yield(delta)
                            }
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

    /// A whole (non-streamed) Chat Completion: the reply text, its reasoning and why it ended.
    public func complete(_ spec: HTTPRequestSpec, source: String) async throws -> (text: String, reasoning: String, finishReason: String?) {
        let request = urlRequest(for: spec, timeout: 600)
        var (data, response) = try await session.data(for: request)
        if let retry = Self.fallback(for: request, spec: spec, response: response) {
            (data, response) = try await session.data(for: retry)
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ChatBackendError.http(status: http.statusCode, body: String(decoding: data, as: UTF8.self))
        }
        let json = try JSON.parse(data)
        if let message = OpenAIChatWire.extractErrorMessage(from: json) {
            throw ChatBackendError.api(message: message)
        }
        let choice = json["choices"]?[0]
        let text = OpenAIChatWire.extractText(from: choice?["message"]?["content"])
            ?? OpenAIChatWire.extractText(from: choice?["text"])
            ?? ""
        let extractedReasoning = ReasoningText.extract(from: json, source: source)
        let reasoning = extractedReasoning.isEmpty
            ? (OpenAIChatWire.extractText(from: choice?["message"]?["reasoning_text"])
                ?? OpenAIChatWire.extractText(from: choice?["message"]?["thinking"])
                ?? "")
            : extractedReasoning
        return (text, reasoning, choice?["finish_reason"]?.stringValue)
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

    /// Who can run a NanoGPT model right now, and how it is doing.
    public func nanoGPTProviders(model: String) async throws -> [NanoGPTProvider] {
        guard let url = NanoGPT.providersURL(model: model) else { return [] }
        let request = urlRequest(for: HTTPRequestSpec(url: url), timeout: 30)
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ChatBackendError.http(status: http.statusCode, body: String(decoding: data, as: UTF8.self))
        }
        return try NanoGPT.decodeProviders(data)
    }

    /// The request again with its fallback body, when it has one and got HTTP 400.
    private static func fallback(for request: URLRequest, spec: HTTPRequestSpec, response: URLResponse) -> URLRequest? {
        guard let body = spec.fallbackBody, (response as? HTTPURLResponse)?.statusCode == 400 else { return nil }
        var retry = request
        retry.httpBody = body
        return retry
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
