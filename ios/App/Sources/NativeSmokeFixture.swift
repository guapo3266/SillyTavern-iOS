#if NATIVE_UI_TESTS
import Dispatch
import Foundation
import STCore
import STPlatform
import STUI

/// Only compiled into the simulator test configuration. It uses the bundled
/// card/settings but an isolated data folder and no provider traffic or real keys.
enum NativeSmokeFixture {
    static var mode: String? { ProcessInfo.processInfo.environment["ST_NATIVE_SMOKE"] }

    @MainActor static func makeIfRequested() -> AppModel? {
        guard let mode else { return nil }
        do {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("st-ui-" + UUID().uuidString, isDirectory: true)
            let store = DataStore(root: root)
            try store.directories.createMissing()
            guard let content = Bundle.main.url(forResource: "content", withExtension: nil) else {
                throw DataStoreError.notFound("content")
            }
            let avatar = "default_Seraphina.png"
            try FileManager.default.copyItem(at: content.appendingPathComponent(avatar), to: store.directories.characters.appendingPathComponent(avatar))
            let userAvatar = "user-default.png"
            try FileManager.default.copyItem(at: content.appendingPathComponent(userAvatar), to: store.directories.avatars.appendingPathComponent(userAvatar))
            let json = try JSON.parse(Data(contentsOf: content.appendingPathComponent("settings.json")))
            var settings = json.objectValue ?? JSONObject()
            var connection = ChatCompletionSettings(settings: settings).raw
            let provider: ChatProvider = mode == "go-error" || mode == "selector" ? .openCodeGo : .deepSeek
            provider.apply(to: &connection)
            connection["custom_model"] = "fixture-model"
            connection["stream_openai"] = .bool(mode != "complete")
            settings["oai_settings"] = .object(connection)
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [SmokeURLProtocol.self]
            let session = URLSession(configuration: configuration)
            // The placeholder passes local validation; this session never goes online.
            let keys: [ChatProvider: String] = mode == "missing-key" ? [:] : [provider: "fixture-only"]
            return AppModel(store: store, settings: settings, characters: [try store.loadCharacter(avatar: avatar)],
                            client: ChatHTTPClient(session: session), tokenizers: TokenizerStore(session: session), apiKeys: keys)
        } catch {
            fatalError("Could not prepare the simulator test fixture: \(error)")
        }
    }
}

private final class SmokeURLProtocol: URLProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let status: Int
        let type: String
        let body: String
        switch (url.path.hasSuffix("/chat/completions"), NativeSmokeFixture.mode) {
        case (true, "stream"):
            status = 200
            type = "text/event-stream"
            body = "data: {\"choices\":[{\"delta\":{\"content\":\"Respuesta de prueba.\"}}]}\n\ndata: [DONE]\n\n"
        case (true, "complete"):
            status = 200
            type = "application/json"
            body = #"{"choices":[{"message":{"content":"Respuesta de prueba."}}]}"#
        case (true, _):
            status = 401
            type = "application/json"
            body = #"{"error":{"message":"Fixture: acceso rechazado"}}"#
        default:
            // The tokenizer download is deliberately unavailable; exercise the
            // production Llama 3 fallback with the real bundled tokenizer.
            status = 404
            type = "application/json"
            body = "{}"
        }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": type]) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(200)) { [weak self] in
            guard let self, !self.lock.withLock({ self.stopped }) else { return }
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: Data(body.utf8))
            self.client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() { lock.withLock { stopped = true } }
}
#endif
