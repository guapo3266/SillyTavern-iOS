import Foundation

/// Counts tokens for Chat Completion messages (`countTokensOpenAIAsync`).
public protocol ChatTokenCounting: AnyObject {
    /// Tokens of one message, given as its fields in order (`role`, `content`, `name`…).
    /// Without `full`, SillyTavern subtracts 2 from the count.
    func countMessage(_ fields: [(key: String, value: String)], full: Bool) -> Int
}

/// The content of a Chat Completion message.
public enum PromptContent: Sendable, Equatable {
    /// `undefined`.
    case none
    case text(String)
    /// Multimodal parts (`[{ type: 'text', … }, { type: 'image_url', … }]`).
    case parts([JSONValue])

    /// JavaScript truthiness of the content.
    public var isTruthy: Bool {
        switch self {
        case .none: false
        case .text(let text): !text.isEmpty
        case .parts: true
        }
    }

    public var text: String? {
        if case .text(let text) = self { text } else { nil }
    }

    var json: JSONValue {
        switch self {
        case .none: .null
        case .text(let text): .string(text)
        case .parts(let parts): .array(parts)
        }
    }
}

/// A message in a Chat Completion (`Message` in openai.js).
///
/// A class, because SillyTavern mutates messages after they are placed (names,
/// images, squashing).
public final class PromptMessage {
    public static let tokensPerImage = 85

    public var identifier: String
    public var role: String
    public var content: PromptContent
    public var name: String?
    public var tokens = 0

    init(role: String?, content: PromptContent, identifier: String) {
        self.identifier = identifier
        self.role = (role?.isEmpty ?? true) ? "system" : role!
        self.content = content
    }

    /// `Message.createAsync`: counts tokens when the content is a non-empty string.
    static func create(role: String?, content: String?, identifier: String, counter: ChatTokenCounting) -> PromptMessage {
        let message = PromptMessage(role: role, content: content.map(PromptContent.text) ?? .none, identifier: identifier)
        if let content, !content.isEmpty {
            message.tokens = counter.countMessage([("role", message.role), ("content", content)], full: false)
        }
        return message
    }

    /// `Message.fromPromptAsync`.
    static func from(_ prompt: PromptDefinition, counter: ChatTokenCounting) -> PromptMessage {
        create(role: prompt.role, content: prompt.content, identifier: prompt.identifier, counter: counter)
    }

    /// `setName`: recounts with the name.
    func setName(_ name: String, counter: ChatTokenCounting) {
        self.name = name
        var fields: [(key: String, value: String)] = [("role", role)]
        switch content {
        // `Object.values(...).join()` turns `undefined` into an empty string.
        case .none: fields.append(("content", ""))
        case .text(let text): fields.append(("content", text))
        case .parts(let parts): fields.append(("content", JSONValue.array(parts).jsString))
        }
        fields.append(("name", name))
        tokens = counter.countMessage(fields, full: false)
    }

    /// `addImage`, for an image already read as a data URL.
    func addImage(dataURL: String, width: Int?, height: Int?, quality: String) {
        var parts: [JSONValue]
        switch content {
        case .parts(let existing): parts = existing
        case .text(let text): parts = [["type": "text", "text": .string(text)]]
        case .none: parts = []
        }
        parts.append(["type": "image_url", "image_url": ["url": .string(dataURL), "detail": .string(quality)]])
        content = .parts(parts)
        tokens += Self.imageTokenCost(width: width, height: height, quality: quality)
    }

    /// `getImageTokenCost` (OpenAI's tile formula).
    static func imageTokenCost(width: Int?, height: Int?, quality: String) -> Int {
        guard quality != "low", let width, let height, width > 0, height > 0 else {
            return tokensPerImage
        }
        if quality == "auto", width <= 512, height <= 512 {
            return tokensPerImage
        }
        func round(_ value: Double) -> Double { (value + 0.5).rounded(.down) }
        let scale = 2048 / Double(min(width, height))
        let scaledWidth = round(Double(width) * scale)
        let scaledHeight = round(Double(height) * scale)
        let finalScale = 768 / min(scaledWidth, scaledHeight)
        let finalWidth = round(scaledWidth * finalScale)
        let finalHeight = round(scaledHeight * finalScale)
        let squares = (finalWidth / 512).rounded(.up) * (finalHeight / 512).rounded(.up)
        return Int(squares) * 170 + 85
    }
}

/// A node of a Chat Completion tree.
public enum PromptNode {
    case message(PromptMessage)
    case collection(MessageCollection)

    public var identifier: String {
        switch self {
        case .message(let message): message.identifier
        case .collection(let collection): collection.identifier
        }
    }

    public var tokens: Int {
        switch self {
        case .message(let message): message.tokens
        case .collection(let collection): collection.tokens
        }
    }
}

/// A group of messages (`MessageCollection`). The root collection is a sparse
/// array, as in JavaScript: prompts are placed at their index in the prompt order,
/// leaving holes for prompts that were not added.
public final class MessageCollection {
    public let identifier: String
    public var items: [PromptNode?]

    public init(_ identifier: String, _ items: [PromptNode] = []) {
        self.identifier = identifier
        self.items = items
    }

    public func add(_ node: PromptNode) {
        items.append(node)
    }

    public func add(_ message: PromptMessage) {
        items.append(.message(message))
    }

    public var tokens: Int {
        items.reduce(0) { $0 + ($1?.tokens ?? 0) }
    }

    public var isEmpty: Bool {
        !items.contains { $0 != nil }
    }

    func hasItem(withIdentifier identifier: String) -> Bool {
        items.contains { $0?.identifier == identifier }
    }

    /// `flatten`: every message, depth first.
    public func flatten() -> [PromptMessage] {
        var result: [PromptMessage] = []
        for item in items {
            switch item {
            case .message(let message): result.append(message)
            case .collection(let collection): result += collection.flatten()
            case nil: break
            }
        }
        return result
    }

    /// `getChat`: this collection's own messages that have content.
    func chat() -> [JSONObject] {
        items.compactMap { item in
            guard case .message(let message)? = item, message.content.isTruthy else {
                return nil
            }
            return Self.wire(message)
        }
    }

    static func wire(_ message: PromptMessage) -> JSONObject {
        var object: JSONObject = ["role": .string(message.role), "content": message.content.json]
        if let name = message.name, !name.isEmpty {
            object["name"] = .string(name)
        }
        return object
    }
}

/// Errors that stop the prompt from being filled (`TokenBudgetExceededError`,
/// `IdentifierNotFoundError`).
public enum ChatCompletionError: Error, Equatable {
    case tokenBudgetExceeded(String)
    case identifierNotFound(String)
}

/// Where to insert a message in a collection.
public enum InsertPosition {
    case start
    case end
    case index(Int)
}

/// A Chat Completion being assembled under a token budget (`ChatCompletion`).
public final class ChatCompletion {
    public private(set) var tokenBudget = 0
    public let root = MessageCollection("root")
    public var overriddenPrompts: [String] = []
    private let counter: ChatTokenCounting

    public init(counter: ChatTokenCounting) {
        self.counter = counter
    }

    /// `setTokenBudget`: context minus the tokens reserved for the reply.
    public func setTokenBudget(context: Int, response: Int) {
        tokenBudget = context - response
    }

    /// `add`: places a collection at `position` (the prompt's index in the order),
    /// or at the end when the position is `nil` or -1.
    public func add(_ collection: MessageCollection, at position: Int? = nil) throws {
        try checkBudget(collection.tokens, identifier: collection.identifier)
        if let position, position != -1 {
            if position >= root.items.count {
                root.items += Array(repeating: nil, count: position - root.items.count + 1)
            }
            root.items[position] = .collection(collection)
        } else {
            root.items.append(.collection(collection))
        }
        tokenBudget -= collection.tokens
    }

    /// `insert`: adds a message to the collection with the given identifier. Messages
    /// without content are not inserted, but the budget is still checked.
    public func insert(_ message: PromptMessage, into identifier: String, at position: InsertPosition = .end) throws {
        try checkBudget(message.tokens, identifier: message.identifier)
        let index = try collectionIndex(identifier)
        guard message.content.isTruthy, case .collection(let collection)? = root.items[index] else {
            return
        }
        switch position {
        case .start: collection.items.insert(.message(message), at: 0)
        case .end: collection.items.append(.message(message))
        case .index(let offset):
            collection.items.insert(.message(message), at: min(max(offset, 0), collection.items.count))
        }
        tokenBudget -= message.tokens
    }

    public func insertAtStart(_ message: PromptMessage, into identifier: String) throws {
        try insert(message, into: identifier, at: .start)
    }

    public func insertAtEnd(_ message: PromptMessage, into identifier: String) throws {
        try insert(message, into: identifier, at: .end)
    }

    public func canAfford(_ tokens: Int) -> Bool {
        tokenBudget - tokens >= 0
    }

    public func canAfford(_ message: PromptMessage) -> Bool {
        canAfford(message.tokens)
    }

    public func canAffordAll(_ messages: [PromptMessage]) -> Bool {
        canAfford(messages.reduce(0) { $0 + $1.tokens })
    }

    public func has(_ identifier: String) -> Bool {
        root.hasItem(withIdentifier: identifier)
    }

    public var totalTokenCount: Int { root.tokens }

    public func reserveBudget(_ tokens: Int) {
        tokenBudget -= tokens
    }

    public func freeBudget(_ tokens: Int) {
        tokenBudget += tokens
    }

    /// `getChat`: the `messages` array for the request.
    public func chat() -> [JSONObject] {
        var chat: [JSONObject] = []
        for item in root.items {
            switch item {
            case .collection(let collection):
                chat += collection.chat()
            case .message(let message) where message.content.isTruthy:
                chat.append(MessageCollection.wire(message))
            default:
                break
            }
        }
        return chat
    }

    /// `squashSystemMessages`: merges consecutive unnamed system messages, except
    /// the new-chat separators and the group nudge, and drops empty system messages.
    public func squashSystemMessages() {
        root.items = squashedMessages().map { PromptNode.message($0) }
    }

    /// The request `messages` that `squashSystemMessages` would leave, without
    /// changing the prompt. The inspector's dry run keeps its sections apart
    /// but still shows the JSON that a real generation sends.
    public func squashedChat() -> [JSONObject] {
        squashedMessages().compactMap { $0.content.isTruthy ? MessageCollection.wire($0) : nil }
    }

    /// The squash itself. A message that absorbs others is a copy, so the
    /// prompt's own messages stay as they were.
    private func squashedMessages() -> [PromptMessage] {
        let excluded: Set<String> = ["newMainChat", "newChat", "groupNudge"]
        func shouldSquash(_ message: PromptMessage) -> Bool {
            !excluded.contains(message.identifier) && message.role == "system" && (message.name ?? "").isEmpty
        }
        var squashed: [PromptMessage] = []
        var lastIsCopy = false
        for message in root.flatten() {
            if message.role == "system", !message.content.isTruthy {
                continue
            }
            if shouldSquash(message), let previous = squashed.last, shouldSquash(previous) {
                let target: PromptMessage
                if lastIsCopy {
                    target = previous
                } else {
                    target = PromptMessage(role: previous.role, content: previous.content, identifier: previous.identifier)
                    target.name = previous.name
                    squashed[squashed.count - 1] = target
                    lastIsCopy = true
                }
                target.content = .text(Self.text(of: target.content) + "\n" + Self.text(of: message.content))
                target.tokens = counter.countMessage(
                    [("role", target.role), ("content", Self.text(of: target.content))],
                    full: false
                )
            } else {
                squashed.append(message)
                lastIsCopy = false
            }
        }
        return squashed
    }

    private static func text(of content: PromptContent) -> String {
        switch content {
        case .none: "undefined"
        case .text(let text): text
        case .parts(let parts): JSONValue.array(parts).jsString
        }
    }

    private func checkBudget(_ tokens: Int, identifier: String) throws {
        guard canAfford(tokens) else {
            throw ChatCompletionError.tokenBudgetExceeded(identifier)
        }
    }

    private func collectionIndex(_ identifier: String) throws -> Int {
        guard let index = root.items.firstIndex(where: { $0?.identifier == identifier }) else {
            throw ChatCompletionError.identifierNotFound(identifier)
        }
        return index
    }
}
