import Foundation

/// Where an extension prompt goes (`extension_prompt_types`).
public enum ExtensionPromptPosition: Int, Sendable {
    case none = -1
    /// After the story string (relative, at the end of the main prompt).
    case inPrompt = 0
    /// Inside the chat history at a depth.
    case inChat = 1
    /// Before the story string (relative, at the start of the main prompt).
    case beforePrompt = 2
}

/// Role of an extension prompt (`extension_prompt_roles`).
public enum ExtensionPromptRole: Int, Sendable {
    case system = 0
    case user = 1
    case assistant = 2

    /// `getPromptRole`.
    public var chatRole: String {
        switch self {
        case .system: "system"
        case .user: "user"
        case .assistant: "assistant"
        }
    }

    /// `getExtensionPromptRoleByName`.
    public init(name: JSONValue?) {
        switch name {
        case .number(let value)?: self = ExtensionPromptRole(rawValue: Int(exactly: value) ?? 0) ?? .system
        case .string("user")?: self = .user
        case .string("assistant")?: self = .assistant
        default: self = .system
        }
    }
}

/// A prompt contributed outside the Prompt Manager: Author's Note, the
/// character's depth prompt, persona at depth, World Info at depth, summaries,
/// vectors (`extension_prompts[key]`).
public struct ExtensionPrompt: Sendable {
    public var value: String
    /// `Number(position)`; may be a value outside the enum.
    public var position: Int
    /// `Number(depth)`; `nan` when it was not given.
    public var depth: Double
    /// Whether World Info scanning includes it.
    public var scan: Bool
    /// `Number(role)`.
    public var role: Int
    public var filter: (@Sendable () -> Bool)?

    public init(value: String, position: Int, depth: Double, scan: Bool = false, role: Int = 0, filter: (@Sendable () -> Bool)? = nil) {
        self.value = value
        self.position = position
        self.depth = depth
        self.scan = scan
        self.role = role
        self.filter = filter
    }

    var passesFilter: Bool { filter?() ?? true }
}

/// The set of extension prompts for one generation (`extension_prompts`).
public struct ExtensionPrompts: Sendable {
    /// Keys used by SillyTavern (`inject_ids` and module names).
    public enum Key {
        public static let summary = "1_memory"
        public static let authorsNote = "2_floating_prompt"
        public static let vectors = "3_vectors"
        public static let vectorsDataBank = "4_vectors_data_bank"
        public static let smartContext = "chromadb"
        public static let personaDescription = "PERSONA_DESCRIPTION"
        public static let quietPrompt = "QUIET_PROMPT"
        public static let depthPrompt = "DEPTH_PROMPT"
        public static let storyString = "__STORY_STRING__"

        public static func depthPrompt(index: Int) -> String { "DEPTH_PROMPT_\(index)" }
        public static func worldInfoDepth(depth: Int, role: Int) -> String { "customDepthWI_\(depth)_\(role)" }
        public static func worldInfoOutlet(_ name: String) -> String { "customWIOutlet_\(name)" }
    }

    public private(set) var prompts: [String: ExtensionPrompt] = [:]
    /// Keys in insertion order, for `Object.keys` / `for…in`.
    public private(set) var keys: [String] = []

    public init() {}

    public subscript(key: String) -> ExtensionPrompt? {
        prompts[key]
    }

    /// `setExtensionPrompt`.
    public mutating func set(
        _ key: String,
        value: String,
        position: ExtensionPromptPosition,
        depth: Double,
        scan: Bool = false,
        role: Int = ExtensionPromptRole.system.rawValue,
        filter: (@Sendable () -> Bool)? = nil
    ) {
        set(key, ExtensionPrompt(value: value, position: position.rawValue, depth: depth, scan: scan, role: role, filter: filter))
    }

    public mutating func set(_ key: String, _ prompt: ExtensionPrompt) {
        if prompts[key] == nil {
            keys.append(key)
        }
        prompts[key] = prompt
    }

    public mutating func remove(_ key: String) {
        prompts[key] = nil
        keys.removeAll { $0 == key }
    }

    /// Keys in the order `Object.keys` gives them: integer-like keys first, ascending.
    var objectKeyOrder: [String] {
        let indexKeys = keys.compactMap { key -> (String, UInt32)? in
            guard let value = UInt32(key), value != UInt32.max, String(value) == key else { return nil }
            return (key, value)
        }.sorted { $0.1 < $1.1 }.map(\.0)
        let indexSet = Set(indexKeys)
        return indexKeys + keys.filter { !indexSet.contains($0) }
    }

    /// `getExtensionPrompt`: values at a position (and depth and role, when given),
    /// sorted by key, joined, and macro-substituted.
    public func prompt(
        position: ExtensionPromptPosition,
        depth: Int? = nil,
        separator: String = "\n",
        role: Int? = nil,
        wrap: Bool = true,
        substitute: (String) -> String
    ) -> String {
        let selected = keys
            .sorted { Array($0.utf16).lexicographicallyPrecedes(Array($1.utf16)) }
            .compactMap { prompts[$0] }
            .filter { $0.position == position.rawValue && !$0.value.isEmpty }
            .filter { depth == nil || $0.depth == Double(depth!) }
            .filter { role == nil || $0.role == role! }
            .filter(\.passesFilter)
        var values = selected.map { jsTrim($0.value) }.joined(separator: separator)
        if wrap, !values.isEmpty, !values.hasPrefix(separator) {
            values = separator + values
        }
        if wrap, !values.isEmpty, !values.hasSuffix(separator) {
            values += separator
        }
        if !values.isEmpty {
            values = substitute(values)
        }
        return values
    }

    /// Depths that have in-chat prompts, for injecting without scanning every depth.
    var inChatDepths: Set<Int> {
        var depths = Set<Int>()
        for prompt in prompts.values where prompt.position == ExtensionPromptPosition.inChat.rawValue && !prompt.value.isEmpty {
            if let depth = Int(exactly: prompt.depth) {
                depths.insert(depth)
            }
        }
        return depths
    }
}
