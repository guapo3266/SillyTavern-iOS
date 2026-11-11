import Foundation

/// One message or prompt section in a dry-run assembled prompt.
public struct PromptSectionReport: Sendable, Equatable, Identifiable {
    public var id: String
    public var identifier: String
    public var collectionIdentifier: String?
    public var title: String
    public var role: String
    public var name: String?
    public var tokens: Int
    public var content: String
    public var isChatHistory: Bool
    public var isImageContent: Bool

    public init(
        id: String,
        identifier: String,
        collectionIdentifier: String? = nil,
        title: String,
        role: String,
        name: String? = nil,
        tokens: Int,
        content: String,
        isChatHistory: Bool = false,
        isImageContent: Bool = false
    ) {
        self.id = id
        self.identifier = identifier
        self.collectionIdentifier = collectionIdentifier
        self.title = title
        self.role = role
        self.name = name
        self.tokens = tokens
        self.content = content
        self.isChatHistory = isChatHistory
        self.isImageContent = isImageContent
    }
}

/// One World Info entry activated during a dry-run generation pass.
public struct ActivatedWorldInfoReport: Sendable, Equatable, Identifiable {
    public var id: String
    public var world: String
    public var uid: String
    public var comment: String
    public var keys: [String]
    public var secondaryKeys: [String]
    public var position: Int
    public var depth: Int
    public var role: Int
    public var tokens: Int
    public var content: String
    public var isConstant: Bool

    public init(
        id: String,
        world: String,
        uid: String,
        comment: String,
        keys: [String],
        secondaryKeys: [String] = [],
        position: Int,
        depth: Int,
        role: Int,
        tokens: Int,
        content: String,
        isConstant: Bool = false
    ) {
        self.id = id
        self.world = world
        self.uid = uid
        self.comment = comment
        self.keys = keys
        self.secondaryKeys = secondaryKeys
        self.position = position
        self.depth = depth
        self.role = role
        self.tokens = tokens
        self.content = content
        self.isConstant = isConstant
    }
}

/// One active extension prompt injected into the prompt or chat history.
public struct ActiveExtensionPromptReport: Sendable, Equatable, Identifiable {
    public var id: String
    public var key: String
    public var title: String
    public var role: String
    public var position: ExtensionPromptPosition
    public var depth: Int
    public var tokens: Int
    public var content: String

    public init(
        id: String,
        key: String,
        title: String,
        role: String,
        position: ExtensionPromptPosition,
        depth: Int,
        tokens: Int,
        content: String
    ) {
        self.id = id
        self.key = key
        self.title = title
        self.role = role
        self.position = position
        self.depth = depth
        self.tokens = tokens
        self.content = content
    }
}

/// Full breakdown of a dry-run prompt assembly and wire request.
public struct PromptInspectionReport: Sendable, Equatable {
    public var totalPromptTokens: Int
    public var maxContextTokens: Int
    public var maxResponseTokens: Int
    public var remainingBudgetTokens: Int
    public var model: String
    public var characterName: String
    public var sections: [PromptSectionReport]
    public var activatedWorldInfo: [ActivatedWorldInfoReport]
    public var extensionPrompts: [ActiveExtensionPromptReport]
    public var requestBody: JSONObject
    public var prettyRequestJSON: String
    public var overriddenPrompts: [String]
    public var errorDescription: String?

    /// Context tokens available for the prompt (`maxContextTokens - maxResponseTokens`).
    public var availableContextTokens: Int {
        max(0, maxContextTokens - maxResponseTokens)
    }

    public init(
        totalPromptTokens: Int,
        maxContextTokens: Int,
        maxResponseTokens: Int,
        remainingBudgetTokens: Int,
        model: String,
        characterName: String,
        sections: [PromptSectionReport],
        activatedWorldInfo: [ActivatedWorldInfoReport],
        extensionPrompts: [ActiveExtensionPromptReport],
        requestBody: JSONObject,
        prettyRequestJSON: String,
        overriddenPrompts: [String] = [],
        errorDescription: String? = nil
    ) {
        self.totalPromptTokens = totalPromptTokens
        self.maxContextTokens = maxContextTokens
        self.maxResponseTokens = maxResponseTokens
        self.remainingBudgetTokens = remainingBudgetTokens
        self.model = model
        self.characterName = characterName
        self.sections = sections
        self.activatedWorldInfo = activatedWorldInfo
        self.extensionPrompts = extensionPrompts
        self.requestBody = requestBody
        self.prettyRequestJSON = prettyRequestJSON
        self.overriddenPrompts = overriddenPrompts
        self.errorDescription = errorDescription
    }
}

/// Runs `GenerationPlanner.prepare` in dry-run mode and packages a structured breakdown.
public enum PromptInspector: Sendable {
    public static func inspect(_ input: GenerationInput, services: GenerationServices) -> PromptInspectionReport {
        var dryInput = input
        dryInput.dryRun = true

        let prepared = GenerationPlanner.prepare(dryInput, services: services)
        let completion = prepared.prompt.completion

        var sections: [PromptSectionReport] = []
        for case let node? in completion.root.items {
            collectSections(
                from: node,
                collectionIdentifier: nil,
                promptManager: dryInput.promptManager,
                characterName: prepared.characterName,
                userName: dryInput.userName,
                into: &sections
            )
        }

        let activatedWorldInfo = prepared.worldInfo.activatedEntries.enumerated().map { offset, entry in
            let uidText = entry.uid.isNull ? "" : entry.uid.jsString
            return ActivatedWorldInfoReport(
                id: "\(entry.world).\(uidText)#\(offset)",
                world: entry.world,
                uid: uidText,
                comment: entry.comment,
                keys: entry.primaryKeys ?? [],
                secondaryKeys: entry.secondaryKeys ?? [],
                position: entry.position ?? 0,
                depth: entry.depth,
                role: entry.role,
                tokens: services.counter.countText(entry.content),
                content: entry.content,
                isConstant: entry.isConstant
            )
        }

        let extensionPrompts = collectExtensionPrompts(
            input: dryInput,
            prepared: prepared,
            sections: sections,
            services: services
        )

        let maxContext = dryInput.chatCompletion.maxContext
        let maxResponse = dryInput.chatCompletion.maxTokens
        let prettyJSON = JSON.stringify(.object(prepared.request.body), indent: 4)
        let errorDescription = prepared.prompt.error.map(describeError)

        return PromptInspectionReport(
            totalPromptTokens: completion.totalTokenCount,
            maxContextTokens: maxContext,
            maxResponseTokens: maxResponse,
            remainingBudgetTokens: completion.tokenBudget,
            model: prepared.model,
            characterName: prepared.characterName,
            sections: sections,
            activatedWorldInfo: activatedWorldInfo,
            extensionPrompts: extensionPrompts,
            requestBody: prepared.request.body,
            prettyRequestJSON: prettyJSON,
            overriddenPrompts: completion.overriddenPrompts,
            errorDescription: errorDescription
        )
    }

    // MARK: - Sections

    private static func collectSections(
        from node: PromptNode,
        collectionIdentifier: String?,
        promptManager: PromptManagerState,
        characterName: String,
        userName: String,
        into result: inout [PromptSectionReport]
    ) {
        switch node {
        case .collection(let collection):
            for case let child? in collection.items {
                collectSections(
                    from: child,
                    collectionIdentifier: collection.identifier,
                    promptManager: promptManager,
                    characterName: characterName,
                    userName: userName,
                    into: &result
                )
            }
        case .message(let message):
            guard message.content.isTruthy else { return }
            let rendered = renderContent(message.content)
            let isHistory = collectionIdentifier == "chatHistory" || message.identifier.hasPrefix("chatHistory-")
            let title = resolveTitle(
                identifier: message.identifier,
                collectionIdentifier: collectionIdentifier,
                role: message.role,
                name: message.name,
                promptManager: promptManager,
                characterName: characterName,
                userName: userName
            )
            let index = result.count
            result.append(PromptSectionReport(
                id: "\(index)-\(message.identifier)",
                identifier: message.identifier,
                collectionIdentifier: collectionIdentifier,
                title: title,
                role: message.role,
                name: message.name,
                tokens: message.tokens,
                content: rendered.text,
                isChatHistory: isHistory,
                isImageContent: rendered.isImage
            ))
        }
    }

    private static func renderContent(_ content: PromptContent) -> (text: String, isImage: Bool) {
        switch content {
        case .none:
            return ("", false)
        case .text(let text):
            return (text, false)
        case .parts(let parts):
            var rendered: [String] = []
            var hasImage = false
            for part in parts {
                guard let object = part.objectValue else {
                    rendered.append(part.jsString)
                    continue
                }
                let type = object["type"]?.stringValue ?? ""
                if type == "text", let text = object["text"]?.stringValue {
                    if !text.isEmpty {
                        rendered.append(text)
                    }
                } else if type == "image_url" {
                    hasImage = true
                    let url = object["image_url"]?["url"]?.stringValue ?? ""
                    if url.hasPrefix("data:") {
                        rendered.append("[image: data URI (\(url.utf8.count) bytes)]")
                    } else if !url.isEmpty {
                        rendered.append("[image: \(url)]")
                    } else {
                        rendered.append("[image]")
                    }
                } else {
                    rendered.append(JSON.stringify(part))
                }
            }
            return (rendered.joined(separator: "\n"), hasImage)
        }
    }

    private static let builtInTitles: [String: String] = [
        "main": "Main Prompt",
        "nsfw": "Auxiliary Prompt",
        "jailbreak": "Post-History Instructions",
        "enhanceDefinitions": "Enhance Definitions",
        "worldInfoBefore": "World Info (Before)",
        "worldInfoAfter": "World Info (After)",
        "charDescription": "Char Description",
        "charPersonality": "Char Personality",
        "scenario": "Scenario",
        "personaDescription": "Persona Description",
        "dialogueExamples": "Dialogue Examples",
        "chatHistory": "Chat History",
        "summary": "Summarize",
        "authorsNote": "Author's Note",
        "vectorsMemory": "Vectors (Chat)",
        "vectorsDataBank": "Vectors (Data Bank)",
        "smartContext": "Smart Context",
        "impersonate": "Impersonate",
        "quietPrompt": "Quiet Prompt",
        "groupNudge": "Group Nudge",
        "bias": "Response Bias",
        "continuePrefill": "Continue Prefill",
        "continueNudge": "Continue Nudge",
        "newMainChat": "New Chat Marker",
        "newChat": "New Example Chat",
        "emptyUserMessageReplacement": "Empty Message Replacement",
    ]

    private static func resolveTitle(
        identifier: String,
        collectionIdentifier: String?,
        role: String,
        name: String?,
        promptManager: PromptManagerState,
        characterName: String,
        userName: String
    ) -> String {
        if !identifier.isEmpty,
           let prompt = promptManager.prompt(withIdentifier: identifier),
           let customName = prompt["name"]?.stringValue,
           !customName.isEmpty {
            return customName
        }

        if identifier.hasPrefix("chatHistory-") {
            let suffix = identifier.dropFirst("chatHistory-".count)
            let speaker: String
            if let name, !name.isEmpty {
                speaker = name
            } else {
                switch role {
                case "user": speaker = userName.isEmpty ? "User" : userName
                case "assistant": speaker = characterName.isEmpty ? "Assistant" : characterName
                default: speaker = "System"
                }
            }
            return "#\(suffix) · \(speaker)"
        }

        if identifier.hasPrefix("dialogueExamples") {
            return builtInTitles["dialogueExamples"] ?? "Dialogue Examples"
        }

        if let known = builtInTitles[identifier] {
            return known
        }

        if identifier.isEmpty, let collectionIdentifier {
            if collectionIdentifier == "chatHistory" {
                return "Chat (\(role))"
            }
            if let prompt = promptManager.prompt(withIdentifier: collectionIdentifier),
               let customName = prompt["name"]?.stringValue,
               !customName.isEmpty {
                return customName
            }
            if let known = builtInTitles[collectionIdentifier] {
                return known
            }
            return collectionIdentifier
        }

        return identifier.isEmpty ? role : identifier
    }

    // MARK: - Extension prompts

    private static func collectExtensionPrompts(
        input: GenerationInput,
        prepared: PreparedGeneration,
        sections: [PromptSectionReport],
        services: GenerationServices
    ) -> [ActiveExtensionPromptReport] {
        var reports: [ActiveExtensionPromptReport] = []
        var seenKeys = Set<String>()

        func appendReport(_ report: ActiveExtensionPromptReport) {
            guard !report.content.isEmpty, seenKeys.insert(report.key).inserted else { return }
            reports.append(report)
        }

        // Character / group depth prompts.
        if input.isGroup {
            for (index, item) in input.groupDepthPrompts.enumerated() where !item.prompt.isEmpty {
                let text = services.macros.baseChatReplace(jsTrim(item.prompt))
                guard !text.isEmpty else { continue }
                let role = ExtensionPromptRole(name: .string(item.role)).chatRole
                let key = ExtensionPrompts.Key.depthPrompt(index: index)
                appendReport(ActiveExtensionPromptReport(
                    id: key,
                    key: key,
                    title: "Depth Prompt (\(index + 1))",
                    role: role,
                    position: .inChat,
                    depth: item.depth,
                    tokens: services.counter.countText(text),
                    content: text
                ))
            }
        } else {
            let depthPrompt = input.character.depthPrompt
            let text = services.macros.cardFields()["charDepthPrompt"]
            if !text.isEmpty {
                let role = ExtensionPromptRole(name: .string(depthPrompt.role)).chatRole
                let key = ExtensionPrompts.Key.depthPrompt
                appendReport(ActiveExtensionPromptReport(
                    id: key,
                    key: key,
                    title: "Character Depth Prompt",
                    role: role,
                    position: .inChat,
                    depth: depthPrompt.depth,
                    tokens: services.counter.countText(text),
                    content: text
                ))
            }
        }

        // Author's Note (mirrors GenerationPlanner's interval, WI note slots, and persona wrap).
        let noteSettings = AuthorsNoteSettings(settings: input.settings)
        let persona = PersonaSettings(settings: input.settings)
        let note = AuthorsNote.floatingPrompt(
            metadata: prepared.chatMetadata,
            chat: input.chat,
            characterFileName: input.character.chatFolderName,
            settings: noteSettings
        )
        var noteText = note.prompt.value
        if note.shouldAdd {
            let top = prepared.worldInfo.authorsNoteTop.joined(separator: "\n")
            let bottom = prepared.worldInfo.authorsNoteBottom.joined(separator: "\n")
            noteText = trimEdgeNewlines(top + "\n" + noteText + "\n" + bottom)
            if !persona.description.isEmpty, persona.position != 9, [2, 3].contains(persona.position) {
                noteText = persona.position == 2
                    ? "\(persona.description)\n\(noteText)"
                    : "\(noteText)\n\(persona.description)"
            }
        }
        let substitutedNote = services.macros.substitute(noteText)
        if !substitutedNote.isEmpty {
            let position = ExtensionPromptPosition(rawValue: note.prompt.position) ?? .inChat
            let role = (ExtensionPromptRole(rawValue: note.prompt.role) ?? .system).chatRole
            let depth = note.prompt.depth.isFinite ? Int(note.prompt.depth) : 4
            let key = ExtensionPrompts.Key.authorsNote
            appendReport(ActiveExtensionPromptReport(
                id: key,
                key: key,
                title: "Author's Note",
                role: role,
                position: position,
                depth: depth,
                tokens: services.counter.countText(substitutedNote),
                content: substitutedNote
            ))
        }

        // Persona injected at chat depth.
        if persona.position == 4, !persona.description.isEmpty {
            let text = services.macros.substitute(persona.description)
            if !text.isEmpty {
                let role = (ExtensionPromptRole(rawValue: persona.role) ?? .system).chatRole
                let key = ExtensionPrompts.Key.personaDescription
                appendReport(ActiveExtensionPromptReport(
                    id: key,
                    key: key,
                    title: "Persona (Depth)",
                    role: role,
                    position: .inChat,
                    depth: persona.depth,
                    tokens: services.counter.countText(text),
                    content: text
                ))
            }
        }

        // World Info at-depth entries.
        for item in prepared.worldInfo.depthEntries {
            let joined = item.entries.joined(separator: "\n")
            guard !joined.isEmpty else { continue }
            let depth = item.depth ?? 4
            let key = ExtensionPrompts.Key.worldInfoDepth(depth: depth, role: item.role)
            let role = (ExtensionPromptRole(rawValue: item.role) ?? .system).chatRole
            appendReport(ActiveExtensionPromptReport(
                id: key,
                key: key,
                title: "World Info (Depth \(depth))",
                role: role,
                position: .inChat,
                depth: depth,
                tokens: services.counter.countText(joined),
                content: joined
            ))
        }

        // World Info outlets.
        for (name, values) in prepared.worldInfo.outlets.sorted(by: { $0.key < $1.key }) {
            let joined = values.joined(separator: "\n")
            guard !joined.isEmpty else { continue }
            let key = ExtensionPrompts.Key.worldInfoOutlet(name)
            appendReport(ActiveExtensionPromptReport(
                id: key,
                key: key,
                title: "Outlet: \(name)",
                role: "system",
                position: .none,
                depth: 0,
                tokens: services.counter.countText(joined),
                content: joined
            ))
        }

        // Assembled extension-backed sections (Summarize, Vectors, Smart Context, Quiet Prompt).
        let sectionExtensionMap: [String: (key: String, title: String)] = [
            "summary": (ExtensionPrompts.Key.summary, "Summarize"),
            "authorsNote": (ExtensionPrompts.Key.authorsNote, "Author's Note"),
            "vectorsMemory": (ExtensionPrompts.Key.vectors, "Vectors (Chat)"),
            "vectorsDataBank": (ExtensionPrompts.Key.vectorsDataBank, "Vectors (Data Bank)"),
            "smartContext": (ExtensionPrompts.Key.smartContext, "Smart Context"),
            "quietPrompt": (ExtensionPrompts.Key.quietPrompt, "Quiet Prompt"),
        ]
        for section in sections {
            guard let mapping = sectionExtensionMap[section.identifier] else { continue }
            appendReport(ActiveExtensionPromptReport(
                id: mapping.key,
                key: mapping.key,
                title: mapping.title,
                role: section.role,
                position: .inPrompt,
                depth: 0,
                tokens: section.tokens,
                content: section.content
            ))
        }

        return reports
    }

    private static func trimEdgeNewlines(_ text: String) -> String {
        var result = text
        while result.hasPrefix("\n") { result.removeFirst() }
        while result.hasSuffix("\n") { result.removeLast() }
        return result
    }

    private static func describeError(_ error: ChatCompletionError) -> String {
        switch error {
        case .tokenBudgetExceeded(let identifier):
            return "Token budget exceeded at \(identifier)"
        case .identifierNotFound(let identifier):
            return "Prompt identifier not found: \(identifier)"
        }
    }
}
