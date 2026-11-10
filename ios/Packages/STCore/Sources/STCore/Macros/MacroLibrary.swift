import Foundation

/// SillyTavern's built-in macros (public/scripts/macros/definitions/*.js).
public enum MacroLibrary {
    public static func registerAll(in registry: MacroRegistry) {
        registerCore(registry)
        registerEnvironment(registry)
        registerState(registry)
        registerChat(registry)
        registerTime(registry)
        registerVariables(registry)
        registerInstruct(registry)
    }

    // MARK: Core (core-macros.js)

    static func registerCore(_ registry: MacroRegistry) {
        registry.register(MacroDefinition(name: "space", optional: 1, types: [[.integer]]) { call in
            String(repeating: " ", count: max(0, Int(JSNumberFormat.parse(call.argument(0) ?? "1"))))
        })
        registry.register(MacroDefinition(name: "newline", optional: 1, types: [[.integer]]) { call in
            String(repeating: "\n", count: max(0, Int(JSNumberFormat.parse(call.argument(0) ?? "1"))))
        })
        registry.register(MacroDefinition(name: "noop") { _ in "" })
        registry.register(MacroDefinition(name: "trim", optional: 1) { call in
            // Scoped: the engine already trimmed the content. Inline: a marker removed,
            // together with the line breaks around it, after evaluation.
            call.isScoped ? (call.argument(0) ?? "") : "{{trim}}"
        })

        registry.register(MacroDefinition(name: "if", required: 2, delayArgResolution: true) { call in
            let rawCondition = call.argument(0) ?? ""
            let rawContent = call.argument(1) ?? ""

            var inverted = false
            var condition = rawCondition
            if let match = RegexHelper.firstMatch(#"^\s*!\s*"#, in: rawCondition), let prefix = match[0] {
                inverted = true
                condition = String(rawCondition.dropFirst(prefix.count))
            }
            condition = call.resolve(condition)

            if let match = RegexHelper.firstMatch(#"^([.$])([a-zA-Z](?:[\w\-_]*[\w])?)$"#, in: condition),
               let prefix = match[1], let name = match[2] {
                condition = call.resolve("{{\(prefix == "." ? "getvar" : "getglobalvar")::\(name)}}")
            } else if let definition = call.engine.registry.primaryMacro(named: condition), definition.minArgs == 0 {
                condition = call.resolve("{{\(condition)}}")
            }

            var isFalsy = condition.isEmpty || isFalseBoolean(condition)
            if inverted {
                isFalsy.toggle()
            }
            let branches = call.engine.splitOnTopLevelElse(rawContent)
            guard let chosen = isFalsy ? branches.else : branches.then else {
                return ""
            }
            let result = call.resolve(chosen)
            return call.flags.preserveWhitespace ? result : call.trimContent(result)
        })
        registry.register(MacroDefinition(name: "else") { _ in MacroEngine.elseMarker })

        registry.register(MacroDefinition(name: "input") { call in call.env.state.inputText })
        registry.register(MacroDefinition(name: "maxPrompt", aliases: ["maxPromptTokens"]) { call in
            String(call.env.state.maxPrompt)
        })
        registry.register(MacroDefinition(name: "maxContext", aliases: ["maxContextTokens"]) { call in
            String(call.env.state.maxContext)
        })
        registry.register(MacroDefinition(name: "maxResponse", aliases: ["maxResponseTokens"]) { call in
            String(call.env.state.maxResponse)
        })

        registry.register(MacroDefinition(name: "reverse", required: 1, types: [[.string]]) { call in
            // Array.from(value).reverse(): by code point.
            String(String.UnicodeScalarView((call.argument(0) ?? "").unicodeScalars.reversed()))
        })
        registry.register(MacroDefinition(name: "//", aliases: ["comment"], required: 1, types: [[.string]]) { _ in "" })

        registry.register(MacroDefinition(name: "roll", required: 1, types: [[.string]]) { call in
            var formula = call.argument(0) ?? ""
            if !formula.isEmpty, formula.allSatisfy({ $0.isASCII && $0.isNumber }) {
                formula = "1d\(formula)"
            }
            guard let parsed = Dice.parse(formula) else {
                return ""
            }
            return String(Dice.roll(parsed, random: call.env.state.random))
        })

        registry.register(MacroDefinition(name: "random", list: (0, nil)) { call in
            var list = call.list ?? []
            if list.count == 1 {
                list = splitLegacyList(list[0])
            }
            guard !list.isEmpty else {
                return ""
            }
            let index = Int((call.env.state.random() * Double(list.count)).rounded(.down))
            return list[min(index, list.count - 1)]
        })

        registry.register(MacroDefinition(name: "pick", list: (0, nil)) { call in
            var list = call.list ?? []
            if list.count == 1 {
                list = splitLegacyList(list[0])
            }
            guard !list.isEmpty else {
                return ""
            }
            let state = call.env.state
            var parts: [String] = [
                state.chatIDHash().jsString,
                String(call.env.contentHash),
                String(call.globalOffset),
            ]
            if let reroll = state.chatMetadata["pick_reroll_seed"], reroll.isTruthy {
                parts.append(reroll.jsString)
            }
            let seed = STHash.stringHash(parts.joined(separator: "-"))
            var generator = SeedRandom(seed: String(seed))
            let index = Int((generator.nextDouble() * Double(list.count)).rounded(.down))
            return list[min(index, list.count - 1)]
        })

        // Text Completion only; with Chat Completion it just disappears.
        registry.register(MacroDefinition(name: "banned", required: 1, types: [[.string]]) { _ in "" })

        registry.register(MacroDefinition(name: "outlet", required: 1, types: [[.string]]) { call in
            guard let key = call.argument(0), !key.isEmpty else {
                return ""
            }
            return call.env.state.outlets[key] ?? ""
        })
    }

    /// `readSingleArgsRandomList`: `a::b` or `a, b` with `\,` for a literal comma.
    static func splitLegacyList(_ text: String) -> [String] {
        if text.contains("::") {
            return text.components(separatedBy: "::").map(jsTrim)
        }
        let placeholder = "##\u{FFFD}COMMA\u{FFFD}##"
        return text.replacingOccurrences(of: "\\,", with: placeholder)
            .components(separatedBy: ",")
            .map { jsTrim($0).replacingOccurrences(of: placeholder, with: ",") }
    }

    // MARK: Environment (env-macros.js)

    static func registerEnvironment(_ registry: MacroRegistry) {
        registry.register(MacroDefinition(name: "user") { call in call.env.user })
        registry.register(MacroDefinition(name: "char") { call in call.env.char })
        registry.register(MacroDefinition(name: "group", aliases: ["charIfNotGroup"]) { call in call.env.group })
        registry.register(MacroDefinition(name: "groupNotMuted") { call in call.env.groupNotMuted })
        registry.register(MacroDefinition(name: "notChar") { call in call.env.notChar })

        func field(_ name: String, aliases: [String] = [], _ key: String) {
            registry.register(MacroDefinition(name: name, aliases: aliases) { call in
                call.env.character?[key] ?? ""
            })
        }
        field("charPrompt", "system")
        field("charInstruction", "jailbreak")
        field("charDescription", aliases: ["description"], "description")
        field("charPersonality", aliases: ["personality"], "personality")
        field("charScenario", aliases: ["scenario"], "scenario")
        field("persona", "persona")
        field("mesExamplesRaw", "mesExamples")
        field("charDepthPrompt", "charDepthPrompt")
        field("charCreatorNotes", aliases: ["creatorNotes"], "creatorNotes")
        field("charVersion", aliases: ["version", "char_version"], "version")

        registry.register(MacroDefinition(name: "mesExamples") { call in
            let raw = call.env.character?["mesExamples"] ?? ""
            // Chat Completion formatting: blocks headed by <START>.
            return parseExampleBlocks(raw).joined()
        })

        registry.register(MacroDefinition(name: "charFirstMessage", aliases: ["greeting"], optional: 1, types: [[.integer]]) { call in
            let index = Int(JSNumberFormat.parse(call.argument(0) ?? "0"))
            guard let fields = call.env.character else {
                return ""
            }
            if index == 0 {
                return fields["firstMessage"]
            }
            let greetings = fields.alternateGreetings
            return index - 1 >= 0 && index - 1 < greetings.count ? greetings[index - 1] : ""
        })

        registry.register(MacroDefinition(name: "model") { call in call.env.model })
        registry.register(MacroDefinition(name: "original") { call in call.env.consumeOriginal() })
        registry.register(MacroDefinition(name: "isMobile") { call in call.env.state.isMobile ? "true" : "false" })
    }

    /// `parseMesExamples` for Chat Completion: each `<START>` block, headed by
    /// `<START>\n` and ending with a line break.
    public static func parseExampleBlocks(_ examples: String) -> [String] {
        guard !examples.isEmpty, examples != "<START>" else {
            return []
        }
        var text = examples
        if !text.hasPrefix("<START>") {
            text = "<START>\n" + jsTrim(text)
        }
        let blocks = RegexHelper.split(text, separatorPattern: "<START>", caseInsensitive: true).dropFirst()
        return blocks.map { "<START>\n\(jsTrim($0))\n" }
    }

    // MARK: State (state-macros.js)

    static func registerState(_ registry: MacroRegistry) {
        registry.register(MacroDefinition(name: "lastGenerationType") { call in call.env.state.lastGenerationType })
        registry.register(MacroDefinition(name: "hasExtension", required: 1, types: [[.string]]) { call in
            call.env.state.enabledExtensions.contains(call.argument(0) ?? "") ? "true" : "false"
        })
    }

    // MARK: Chat (chat-macros.js)

    static func registerChat(_ registry: MacroRegistry) {
        func lastMessageIndex(_ chat: [ChatMessage], excludeSwipeInProgress: Bool = true, where filter: ((ChatMessage) -> Bool)? = nil) -> Int? {
            for index in chat.indices.reversed() {
                let message = chat[index]
                if excludeSwipeInProgress, let swipes = message.swipes, let swipeID = message.swipeID, swipeID >= swipes.count {
                    continue
                }
                if filter?(message) ?? true {
                    return index
                }
            }
            return nil
        }
        registry.register(MacroDefinition(name: "lastMessage") { call in
            let chat = call.env.state.chat
            return lastMessageIndex(chat).map { chat[$0].text } ?? ""
        })
        registry.register(MacroDefinition(name: "lastMessageId") { call in
            lastMessageIndex(call.env.state.chat).map(String.init) ?? ""
        })
        registry.register(MacroDefinition(name: "lastUserMessage") { call in
            let chat = call.env.state.chat
            return lastMessageIndex(chat, where: { $0.isUser && !$0.isSystem }).map { chat[$0].text } ?? ""
        })
        registry.register(MacroDefinition(name: "lastCharMessage") { call in
            let chat = call.env.state.chat
            return lastMessageIndex(chat, where: { !$0.isUser && !$0.isSystem }).map { chat[$0].text } ?? ""
        })
        registry.register(MacroDefinition(name: "firstIncludedMessageId") { call in
            if case .number(let value)? = call.env.state.chatMetadata["lastInContextMessageId"] {
                return JSNumberFormat.string(from: value)
            }
            return ""
        })
        registry.register(MacroDefinition(name: "firstDisplayedMessageId") { call in
            call.env.state.chat.isEmpty ? "" : "0"
        })
        registry.register(MacroDefinition(name: "lastSwipeId") { call in
            let chat = call.env.state.chat
            guard let index = lastMessageIndex(chat, excludeSwipeInProgress: false), let swipes = chat[index].swipes else {
                return ""
            }
            return String(swipes.count)
        })
        registry.register(MacroDefinition(name: "currentSwipeId") { call in
            let chat = call.env.state.chat
            guard let index = lastMessageIndex(chat, excludeSwipeInProgress: false), let swipeID = chat[index].swipeID else {
                return ""
            }
            return String(swipeID + 1)
        })
        registry.register(MacroDefinition(name: "allChatRange") { call in
            let count = call.env.state.chat.count
            return count == 0 ? "" : "0-\(count - 1)"
        })
    }

    // MARK: Time (time-macros.js)

    static func registerTime(_ registry: MacroRegistry) {
        func now(_ call: MacroInvocation) -> Date { call.env.state.now() }
        func zone(_ call: MacroInvocation) -> TimeZone { call.env.state.timeZone }

        registry.register(MacroDefinition(name: "time", optional: 1, types: [[.string]]) { call in
            if let spec = call.argument(0), let match = RegexHelper.firstMatch(#"^UTC([+-]\d+)$"#, in: spec),
               let hours = match[1].flatMap({ Int($0) }) {
                // moment().utcOffset(n) takes hours when |n| < 16, minutes otherwise.
                let minutes = abs(hours) < 16 ? hours * 60 : hours
                let offsetZone = TimeZone(secondsFromGMT: minutes * 60) ?? .current
                return MomentFormat.format(now(call), "LT", timeZone: offsetZone)
            }
            return MomentFormat.format(now(call), "LT", timeZone: zone(call))
        })
        registry.register(MacroDefinition(name: "date") { call in MomentFormat.format(now(call), "LL", timeZone: zone(call)) })
        registry.register(MacroDefinition(name: "weekday") { call in MomentFormat.format(now(call), "dddd", timeZone: zone(call)) })
        registry.register(MacroDefinition(name: "isotime") { call in MomentFormat.format(now(call), "HH:mm", timeZone: zone(call)) })
        registry.register(MacroDefinition(name: "isodate") { call in MomentFormat.format(now(call), "YYYY-MM-DD", timeZone: zone(call)) })
        registry.register(MacroDefinition(name: "datetimeformat", required: 1, types: [[.string]]) { call in
            MomentFormat.format(now(call), call.argument(0) ?? "", timeZone: zone(call))
        })
        registry.register(MacroDefinition(name: "idleDuration", aliases: ["idle_duration"]) { call in
            idleDuration(call.env.state)
        })
        registry.register(MacroDefinition(name: "timeDiff", required: 2, types: [[.string], [.string]]) { call in
            guard let left = STFormat.date(from: .string(call.argument(0) ?? "")),
                  let right = STFormat.date(from: .string(call.argument(1) ?? "")) else {
                return "Invalid date"
            }
            return MomentFormat.humanize(milliseconds: left.timeIntervalSince(right) * 1000, withSuffix: true)
        })
    }

    /// `getTimeSinceLastMessage`: time since the user's message before the last one.
    static func idleDuration(_ state: MacroState) -> String {
        var takeNext = false
        var lastMessage: ChatMessage?
        for message in state.chat.reversed() where !message.isSystem {
            if message.isUser, takeNext {
                lastMessage = message
                break
            }
            takeNext = true
        }
        guard let date = lastMessage?.sendDate else {
            return "just now"
        }
        return MomentFormat.humanize(milliseconds: state.now().timeIntervalSince(date) * 1000)
    }

    // MARK: Variables (variable-macros.js)

    static func registerVariables(_ registry: MacroRegistry) {
        let nameType: [MacroValueType] = [.string]
        let valueType: [MacroValueType] = [.string, .number]

        for scope in ["local", "global"] {
            let infix = scope == "local" ? "" : "global"
            func variables(_ call: MacroInvocation) -> VariableScope {
                scope == "local" ? call.env.state.localVariables : call.env.state.globalVariables
            }
            registry.register(MacroDefinition(name: "set\(infix)var", required: 2, types: [nameType, valueType]) { call in
                variables(call).set(call.argument(0) ?? "", .string(call.argument(1) ?? ""))
                return ""
            })
            registry.register(MacroDefinition(name: "add\(infix)var", required: 2, types: [nameType, valueType]) { call in
                variables(call).add(call.argument(0) ?? "", .string(call.argument(1) ?? ""))
                return ""
            })
            registry.register(MacroDefinition(name: "inc\(infix)var", required: 1, types: [nameType]) { call in
                MacroEngine.normalize(variables(call).add(call.argument(0) ?? "", .number(1)))
            })
            registry.register(MacroDefinition(name: "dec\(infix)var", required: 1, types: [nameType]) { call in
                MacroEngine.normalize(variables(call).add(call.argument(0) ?? "", .number(-1)))
            })
            registry.register(MacroDefinition(name: "get\(infix)var", required: 1, types: [nameType]) { call in
                MacroEngine.normalize(variables(call).get(call.argument(0) ?? ""))
            })
            registry.register(MacroDefinition(name: "has\(infix)var", aliases: ["\(infix)varexists"], required: 1, types: [nameType]) { call in
                variables(call).has(call.argument(0) ?? "") ? "true" : "false"
            })
            registry.register(MacroDefinition(name: "delete\(infix)var", aliases: ["flush\(infix)var"], required: 1, types: [nameType]) { call in
                variables(call).delete(call.argument(0) ?? "")
                return ""
            })
            registry.register(MacroDefinition(
                name: "set\(infix)varkey", aliases: ["set\(infix)varindex"], required: 3, types: [nameType, valueType, valueType]
            ) { call in
                variables(call).set(call.argument(0) ?? "", .string(call.argument(2) ?? ""), index: call.argument(1))
                return ""
            })
            registry.register(MacroDefinition(
                name: "get\(infix)varkey", aliases: ["get\(infix)varindex"], required: 2, types: [nameType, valueType]
            ) { call in
                MacroEngine.normalize(variables(call).get(call.argument(0) ?? "", index: call.argument(1)))
            })
        }
    }

    // MARK: Instruct (instruct-macros.js)

    static func registerInstruct(_ registry: MacroRegistry) {
        func simple(_ names: [String], enabled: @escaping (JSONObject) -> Bool, value: @escaping (JSONObject) -> JSONValue?) {
            registry.register(MacroDefinition(name: names[0], aliases: Array(names.dropFirst())) { call in
                let powerUser = call.env.state.powerUser
                guard enabled(powerUser) else {
                    return ""
                }
                return value(powerUser).map { $0.isNull ? "" : $0.jsString } ?? ""
            })
        }
        let instruct: (JSONObject) -> Bool = { $0.value(atPath: "instruct.enabled").isTruthy }
        let sysprompt: (JSONObject) -> Bool = { $0.value(atPath: "sysprompt.enabled").isTruthy }
        func field(_ path: String) -> (JSONObject) -> JSONValue? { { $0.value(atPath: path) } }
        func field(_ path: String, or fallback: String) -> (JSONObject) -> JSONValue? {
            { $0.value(atPath: path).or($0.value(atPath: fallback) ?? "") }
        }

        simple(["instructStoryStringPrefix"], enabled: instruct, value: field("instruct.story_string_prefix"))
        simple(["instructStoryStringSuffix"], enabled: instruct, value: field("instruct.story_string_suffix"))
        simple(["instructUserPrefix", "instructInput"], enabled: instruct, value: field("instruct.input_sequence"))
        simple(["instructUserSuffix"], enabled: instruct, value: field("instruct.input_suffix"))
        simple(["instructAssistantPrefix", "instructOutput"], enabled: instruct, value: field("instruct.output_sequence"))
        simple(["instructAssistantSuffix", "instructSeparator"], enabled: instruct, value: field("instruct.output_suffix"))
        simple(["instructSystemPrefix"], enabled: instruct, value: field("instruct.system_sequence"))
        simple(["instructSystemSuffix"], enabled: instruct, value: field("instruct.system_suffix"))
        simple(["instructFirstAssistantPrefix", "instructFirstOutputPrefix"], enabled: instruct,
               value: field("instruct.first_output_sequence", or: "instruct.output_sequence"))
        simple(["instructLastAssistantPrefix", "instructLastOutputPrefix"], enabled: instruct,
               value: field("instruct.last_output_sequence", or: "instruct.output_sequence"))
        simple(["instructStop"], enabled: instruct, value: field("instruct.stop_sequence"))
        simple(["instructUserFiller"], enabled: instruct, value: field("instruct.user_alignment_message"))
        simple(["instructSystemInstructionPrefix"], enabled: instruct, value: field("instruct.last_system_sequence"))
        simple(["instructFirstUserPrefix", "instructFirstInput"], enabled: instruct,
               value: field("instruct.first_input_sequence", or: "instruct.input_sequence"))
        simple(["instructLastUserPrefix", "instructLastInput"], enabled: instruct,
               value: field("instruct.last_input_sequence", or: "instruct.input_sequence"))
        simple(["defaultSystemPrompt", "instructSystem", "instructSystemPrompt"], enabled: sysprompt, value: field("sysprompt.content"))
        simple(["exampleSeparator", "chatSeparator"], enabled: { _ in true }, value: field("context.example_separator"))
        simple(["chatStart"], enabled: { _ in true }, value: field("context.chat_start"))

        registry.register(MacroDefinition(name: "systemPrompt") { call in
            let powerUser = call.env.state.powerUser
            guard powerUser.value(atPath: "sysprompt.enabled").isTruthy else {
                return ""
            }
            if powerUser["prefer_character_prompt"].isTruthy, let prompt = call.env.character?["system"], !prompt.isEmpty {
                return prompt
            }
            return powerUser.value(atPath: "sysprompt.content")?.stringValue ?? ""
        })
    }
}

extension RegexHelper {
    /// `text.split(/pattern/)`.
    static func split(_ text: String, separatorPattern: String, caseInsensitive: Bool = false) -> [String] {
        guard let regex = regex(separatorPattern, caseInsensitive: caseInsensitive) else {
            return [text]
        }
        let source = text as NSString
        var parts: [String] = []
        var cursor = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            parts.append(source.substring(with: NSRange(location: cursor, length: match.range.location - cursor)))
            cursor = match.range.location + match.range.length
        }
        parts.append(source.substring(from: cursor))
        return parts
    }
}
