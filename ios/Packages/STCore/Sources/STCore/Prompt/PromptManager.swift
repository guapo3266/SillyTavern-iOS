import Foundation

/// Where a Prompt Manager prompt goes (`INJECTION_POSITION`).
public enum PromptInjectionPosition: Int, Sendable {
    /// In the prompt order, relative to the other prompts.
    case relative = 0
    /// Inside the chat history at a depth.
    case absolute = 1
}

/// A prompt (`Prompt` in `PromptManager.js`).
///
/// SillyTavern builds a fresh `Prompt` from plain objects in many places, and the
/// constructor only copies a fixed set of fields. Notably it drops `marker` and
/// `enabled`, and gives `injection_order` a default of 100.
public struct PromptDefinition: Sendable, Equatable {
    public var identifier: String
    public var role: String?
    /// `nil` means `undefined` (markers have no content).
    public var content: String?
    public var name: String?
    /// `nil` means `undefined`; custom prompts store `false`.
    public var systemPrompt: Bool?
    /// `"start"` or `"end"` for relative extension prompts.
    public var position: String?
    public var injectionPosition: Int?
    public var injectionDepth: Double?
    public var injectionOrder: Double = 100
    public var injectionTrigger: [String] = []
    public var forbidOverrides = false
    public var isExtension = false

    public init(
        identifier: String,
        role: String? = nil,
        content: String? = nil,
        name: String? = nil,
        systemPrompt: Bool? = nil,
        position: String? = nil,
        injectionPosition: Int? = nil,
        injectionDepth: Double? = nil,
        injectionOrder: Double = 100,
        injectionTrigger: [String] = [],
        forbidOverrides: Bool = false,
        isExtension: Bool = false
    ) {
        self.identifier = identifier
        self.role = role
        self.content = content
        self.name = name
        self.systemPrompt = systemPrompt
        self.position = position
        self.injectionPosition = injectionPosition
        self.injectionDepth = injectionDepth
        self.injectionOrder = injectionOrder
        self.injectionTrigger = injectionTrigger
        self.forbidOverrides = forbidOverrides
        self.isExtension = isExtension
    }

    /// `new Prompt(storedPrompt)`.
    public init(json: JSONObject) {
        func string(_ key: String) -> String? {
            guard let value = json[key], !value.isNull else { return nil }
            return value.jsString
        }
        func number(_ key: String) -> Double? {
            guard let value = json[key], case .number(let number) = value else { return nil }
            return number
        }
        identifier = string("identifier") ?? ""
        role = string("role")
        content = string("content")
        name = string("name")
        if let value = json["system_prompt"], !value.isNull {
            systemPrompt = value.boolValue ?? value.isTruthy
        }
        if let value = json["position"], case .string(let text) = value {
            position = text
        }
        injectionPosition = number("injection_position").flatMap { Int(exactly: $0) }
        injectionDepth = number("injection_depth")
        if let value = json["injection_order"], !value.isNull {
            injectionOrder = value.jsNumber
        }
        injectionTrigger = json["injection_trigger"]?.arrayValue?.map(\.jsString) ?? []
        forbidOverrides = json["forbid_overrides"] == .bool(true)
        isExtension = json["extension"].isTruthy
    }

    var isAbsolute: Bool { injectionPosition == PromptInjectionPosition.absolute.rawValue }

    /// `injection_order` as the object key SillyTavern groups by.
    var injectionOrderKey: String { JSNumberFormat.string(from: injectionOrder) }
}

/// An ordered set of prompts (`PromptCollection`).
public struct PromptCollection: Sendable {
    public var prompts: [PromptDefinition] = []
    /// Identifiers replaced by a character's own prompts.
    public var overriddenPrompts: [String] = []

    public init(_ prompts: [PromptDefinition] = []) {
        self.prompts = prompts
    }

    public mutating func add(_ prompt: PromptDefinition) {
        prompts.append(prompt)
    }

    public func get(_ identifier: String) -> PromptDefinition? {
        prompts.first { $0.identifier == identifier }
    }

    /// Position of the prompt, or -1.
    public func index(_ identifier: String) -> Int {
        prompts.firstIndex { $0.identifier == identifier } ?? -1
    }

    public func has(_ identifier: String) -> Bool {
        index(identifier) != -1
    }

    public mutating func set(_ prompt: PromptDefinition, at position: Int) {
        prompts[position] = prompt
    }

    public mutating func override(_ prompt: PromptDefinition, at position: Int) {
        set(prompt, at: position)
        overriddenPrompts.append(prompt.identifier)
    }
}

/// One entry of a prompt order.
public struct PromptOrderEntry: Sendable, Equatable {
    public var identifier: String
    public var enabled: Bool

    public init(identifier: String, enabled: Bool) {
        self.identifier = identifier
        self.enabled = enabled
    }
}

/// The Prompt Manager's data for Chat Completion: the `prompts` list and the
/// global prompt order, as SillyTavern sanitizes them on load.
///
/// SillyTavern runs the Prompt Manager with the "global" strategy, so a single
/// order is shared by every character, stored under the dummy id 100001.
public struct PromptManagerState: Sendable {
    public static let globalOrderID = "100001"

    public var prompts: [JSONObject]
    public var order: [PromptOrderEntry]

    /// Reads and sanitizes `prompts` and `prompt_order` (`sanitizeServiceSettings`).
    public init(settings: JSONObject) {
        var prompts = settings["prompts"]?.arrayValue?.compactMap(\.objectValue) ?? []
        let orders = settings["prompt_order"]?.arrayValue ?? []
        let stored = orders.first { $0["character_id"].jsString == Self.globalOrderID }
        var order = (stored?["order"]?.arrayValue ?? []).compactMap { entry -> PromptOrderEntry? in
            guard let object = entry.objectValue else { return nil }
            return PromptOrderEntry(identifier: object["identifier"].jsString, enabled: object["enabled"].isTruthy)
        }
        if order.isEmpty {
            order = Self.defaultOrder
        }

        if prompts.isEmpty {
            prompts = Self.defaultPrompts
        } else {
            for prompt in Self.defaultPrompts {
                let identifier = prompt["identifier"].jsString
                if !prompts.contains(where: { $0["identifier"].jsString == identifier }) {
                    prompts.append(prompt)
                }
            }
        }
        for index in prompts.indices where prompts[index]["identifier"] == nil || prompts[index]["identifier"] == .null {
            prompts[index]["identifier"] = .string(UUID().uuidString.lowercased())
        }
        let identifiers = Set(prompts.map { $0["identifier"].jsString })
        order.removeAll { !identifiers.contains($0.identifier) }

        self.prompts = prompts
        self.order = order
    }

    public func prompt(withIdentifier identifier: String) -> JSONObject? {
        prompts.first { $0["identifier"].jsString == identifier }
    }

    /// `isPromptDisabledForActiveCharacter`.
    public func isDisabled(_ identifier: String) -> Bool {
        guard let entry = order.first(where: { $0.identifier == identifier }) else {
            return false
        }
        return !entry.enabled
    }

    /// `getPromptCollection`: enabled prompts in order, with macros substituted.
    /// A disabled main prompt is kept with empty content so relative extension
    /// prompts still have something to attach to.
    public func collection(
        generationType: String,
        prepare: (PromptDefinition) -> PromptDefinition
    ) -> PromptCollection {
        let type = generationType.isEmpty ? "normal" : jsTrim(generationType.lowercased())
        var collection = PromptCollection()
        for entry in order {
            guard let stored = prompt(withIdentifier: entry.identifier) else {
                continue
            }
            var prompt = PromptDefinition(json: stored)
            let triggered = prompt.injectionTrigger.isEmpty || prompt.injectionTrigger.contains(type)
            if entry.enabled, triggered {
                collection.add(prepare(prompt))
            } else if entry.identifier == "main" {
                prompt.content = ""
                collection.add(prepare(prompt))
            }
        }
        return collection
    }

    // MARK: Defaults

    /// `chatCompletionDefaultPrompts.prompts`.
    public static let defaultPrompts: [JSONObject] = [
        ["name": "Main Prompt", "system_prompt": true, "role": "system",
         "content": "Write {{char}}'s next reply in a fictional chat between {{charIfNotGroup}} and {{user}}.",
         "identifier": "main"],
        ["name": "Auxiliary Prompt", "system_prompt": true, "role": "system", "content": "", "identifier": "nsfw"],
        ["identifier": "dialogueExamples", "name": "Chat Examples", "system_prompt": true, "marker": true],
        ["name": "Post-History Instructions", "system_prompt": true, "role": "system", "content": "", "identifier": "jailbreak"],
        ["identifier": "chatHistory", "name": "Chat History", "system_prompt": true, "marker": true],
        ["identifier": "worldInfoAfter", "name": "World Info (after)", "system_prompt": true, "marker": true],
        ["identifier": "worldInfoBefore", "name": "World Info (before)", "system_prompt": true, "marker": true],
        ["identifier": "enhanceDefinitions", "role": "system", "name": "Enhance Definitions",
         "content": "If you have more knowledge of {{char}}, add to the character's lore and personality to enhance them but keep the Character Sheet's definitions absolute.",
         "system_prompt": true, "marker": false],
        ["identifier": "charDescription", "name": "Char Description", "system_prompt": true, "marker": true],
        ["identifier": "charPersonality", "name": "Char Personality", "system_prompt": true, "marker": true],
        ["identifier": "scenario", "name": "Scenario", "system_prompt": true, "marker": true],
        ["identifier": "personaDescription", "name": "Persona Description", "system_prompt": true, "marker": true],
    ]

    /// `promptManagerDefaultPromptOrder`.
    public static let defaultOrder: [PromptOrderEntry] = [
        .init(identifier: "main", enabled: true),
        .init(identifier: "worldInfoBefore", enabled: true),
        .init(identifier: "personaDescription", enabled: true),
        .init(identifier: "charDescription", enabled: true),
        .init(identifier: "charPersonality", enabled: true),
        .init(identifier: "scenario", enabled: true),
        .init(identifier: "enhanceDefinitions", enabled: false),
        .init(identifier: "nsfw", enabled: true),
        .init(identifier: "worldInfoAfter", enabled: true),
        .init(identifier: "dialogueExamples", enabled: true),
        .init(identifier: "chatHistory", enabled: true),
        .init(identifier: "jailbreak", enabled: true),
    ]

    /// `isValidName`: names the OpenAI API accepts.
    public static func isValidName(_ name: String) -> Bool {
        let scalars = name.unicodeScalars
        guard (1...64).contains(scalars.count) else {
            return false
        }
        return scalars.allSatisfy(isNameScalar)
    }

    /// `sanitizeName`: invalid characters become `_`, cut to 64 UTF-16 units.
    public static func sanitizeName(_ name: String) -> String {
        var output: [UInt16] = []
        for unit in name.utf16 {
            if let scalar = Unicode.Scalar(unit), isNameScalar(scalar) {
                output.append(unit)
            } else {
                output.append(0x5F)
            }
        }
        return String(decoding: output.prefix(64), as: UTF16.self)
    }

    private static func isNameScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "a"..."z", "A"..."Z", "0"..."9", "_": true
        default: false
        }
    }
}
