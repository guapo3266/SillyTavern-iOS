import Foundation

// The STscript executor: command dispatch.

extension RuntimeEnvironment {
    // MARK: Command Dispatch

    mutating func dispatch(
        command: STScriptCommand,
        named: [String: EvaluatedArg],
        unnamed: [EvaluatedArg],
        hasUnnamed: Bool,
        scopeID: Int,
        scopes: inout ScopeStack
    ) async throws -> String {
        let joinedText = unnamed.map(\.asString).joined(separator: " ")
        let singleText = unnamed.first?.asString ?? ""

        switch command.name {
        // MARK: Variables (Local & Global & Scoped)
        case "setvar", "setchatvar":
            let key = named["key"]?.asString ?? named["name"]?.asString ?? ""
            guard !key.isEmpty else {
                throw STScriptError.invalidArgument("Falta el argumento key= en /setvar.")
            }
            let val = unnamed.map(\.asString).joined()
            setStoreVar(name: key, value: val, index: named["index"]?.asString, as: named["as"]?.asString, isGlobal: false)
            return val

        case "getvar", "getchatvar":
            let key = named["key"]?.asString ?? singleText
            return getStoreVar(name: key, index: named["index"]?.asString, isGlobal: false)

        case "addvar", "addchatvar":
            let key = named["key"]?.asString ?? named["name"]?.asString ?? ""
            guard !key.isEmpty else {
                throw STScriptError.invalidArgument("Falta el argumento key= en /addvar.")
            }
            return addStoreVar(name: key, value: unnamed.map(\.asString).joined(), isGlobal: false)

        case "incvar", "incchatvar":
            return addStoreVar(name: singleText, value: "1", isGlobal: false)

        case "decvar", "decchatvar":
            return addStoreVar(name: singleText, value: "-1", isGlobal: false)

        case "flushvar", "flushchatvar", "deletevar":
            let target = try await resolveClosureIfNeeded(unnamed.first, scopeID: scopeID, scopes: &scopes)
            deleteStoreVar(name: target, isGlobal: false)
            return ""

        case "setglobalvar":
            let key = named["key"]?.asString ?? named["name"]?.asString ?? ""
            guard !key.isEmpty else {
                throw STScriptError.invalidArgument("Falta el argumento key= en /setglobalvar.")
            }
            let val = unnamed.map(\.asString).joined()
            setStoreVar(name: key, value: val, index: named["index"]?.asString, as: named["as"]?.asString, isGlobal: true)
            return val

        case "getglobalvar":
            let key = named["key"]?.asString ?? singleText
            return getStoreVar(name: key, index: named["index"]?.asString, isGlobal: true)

        case "addglobalvar":
            let key = named["key"]?.asString ?? named["name"]?.asString ?? ""
            guard !key.isEmpty else {
                throw STScriptError.invalidArgument("Falta el argumento key= en /addglobalvar.")
            }
            return addStoreVar(name: key, value: unnamed.map(\.asString).joined(), isGlobal: true)

        case "incglobalvar":
            return addStoreVar(name: singleText, value: "1", isGlobal: true)

        case "decglobalvar":
            return addStoreVar(name: singleText, value: "-1", isGlobal: true)

        case "flushglobalvar", "deleteglobalvar":
            let target = try await resolveClosureIfNeeded(unnamed.first, scopeID: scopeID, scopes: &scopes)
            deleteStoreVar(name: target, isGlobal: true)
            return ""

        case "let":
            return try handleLet(named: named, unnamed: unnamed, hasUnnamed: hasUnnamed, scopeID: scopeID, scopes: &scopes)

        case "var":
            return try handleVar(named: named, unnamed: unnamed, hasUnnamed: hasUnnamed, scopeID: scopeID, scopes: &scopes)

        // MARK: Control Flow
        case "if":
            return try await handleIf(named: named, unnamed: unnamed, scopeID: scopeID, scopes: &scopes)

        case "while":
            return try await handleWhile(named: named, unnamed: unnamed, scopeID: scopeID, scopes: &scopes)

        case "times":
            return try await handleTimes(named: named, unnamed: unnamed, scopeID: scopeID, scopes: &scopes)

        case "return", "pass":
            return unnamed.count > 1 ? joinedText : (unnamed.first?.asString ?? "")

        case "abort":
            let quiet = named["quiet"].map { !isFalseBoolean($0.asString) } ?? true
            let reason = unnamed.map(\.asString).joined()
            isAborted = true
            isQuietlyAborted = quiet
            abortReason = reason.isEmpty ? "/abort" : reason
            return ""

        case "delay", "wait", "sleep":
            let ms = JSNumberFormat.parse(singleText)
            if ms.isFinite, ms > 0 {
                let cappedMs = min(ms, 30_000)
                try? await Task.sleep(nanoseconds: UInt64(cappedMs * 1_000_000))
            }
            return ""

        case "run":
            return try await handleRun(named: named, unnamed: unnamed, scopeID: scopeID, scopes: &scopes)

        case "/", "#", "*", "breakpoint", "parser-flag":
            return ""

        // MARK: App Commands
        case "echo":
            let text = unnamed.map(\.asString).joined()
            guard !text.isEmpty else { return "" }
            let severity = named["severity"]?.asString.lowercased() ?? "info"
            let validSeverity = ["error", "warning", "success", "info"].contains(severity) ? severity : "info"
            let title = named["title"]?.asString
            echoMessages.append(STScriptEcho(text: text, severity: validSeverity, title: title))
            await actions.echo?(text, validSeverity, title)
            return text

        case "send":
            let text = jsTrim(unnamed.map(\.asString).joined())
            let compact = isTrueBoolean(named["compact"]?.asString)
            let name = named["name"]?.asString
            let at = parsedIndex(named["at"]?.asString)
            if let handler = actions.send {
                return await handler(text, name, at, compact)
            }
            return text

        case "sendas":
            let text = jsTrim(unnamed.map(\.asString).joined())
            let name = jsTrim(named["name"]?.asString ?? "").isEmpty ? context.characterName : jsTrim(named["name"]!.asString)
            let avatar = named["avatar"]?.asString
            let compact = isTrueBoolean(named["compact"]?.asString)
            let at = parsedIndex(named["at"]?.asString)
            if let handler = actions.sendAs {
                return await handler(text, name, avatar, at, compact)
            }
            return text

        case "sys", "nar":
            let text = jsTrim(unnamed.map(\.asString).joined())
            let compact = isTrueBoolean(named["compact"]?.asString)
            let name = named["name"]?.asString
            let at = parsedIndex(named["at"]?.asString)
            if let handler = actions.sendSystem {
                return await handler(text, name, at, compact)
            }
            return text

        case "input", "prompt":
            let promptText = unnamed.map(\.asString).joined()
            let defaultValue = named["default"]?.asString ?? ""
            if let handler = actions.input {
                return await handler(promptText, defaultValue)
            }
            return defaultValue

        case "trigger":
            let member = jsTrim(singleText).isEmpty ? nil : jsTrim(singleText)
            let shouldAwait = isTrueBoolean(named["await"]?.asString)
            await actions.trigger?(member, shouldAwait)
            return ""

        case "continue":
            let prompt = jsTrim(unnamed.map(\.asString).joined())
            let shouldAwait = isTrueBoolean(named["await"]?.asString)
            await actions.continueGeneration?(prompt.isEmpty ? nil : prompt, shouldAwait)
            return ""

        case "swipe":
            let dir = (named["direction"]?.asString ?? singleText).lowercased() == "left" ? "left" : "right"
            let shouldAwait = isTrueBoolean(named["await"]?.asString)
            await actions.swipe?(dir, shouldAwait)
            return ""

        case "regenerate":
            let shouldAwait = isTrueBoolean(named["await"]?.asString)
            await actions.regenerate?(shouldAwait)
            return ""

        case "impersonate", "imp":
            let prompt = jsTrim(unnamed.map(\.asString).joined())
            let shouldAwait = isTrueBoolean(named["await"]?.asString)
            await actions.impersonate?(prompt.isEmpty ? nil : prompt, shouldAwait)
            return ""

        case "cut":
            let range = jsTrim(unnamed.map(\.asString).joined())
            return await actions.cutMessages?(range) ?? ""

        case "del", "delete", "delmode":
            let trimmed = jsTrim(singleText)
            if trimmed.isEmpty {
                return await actions.deleteMessages?(nil) ?? ""
            }
            guard let count = Int(exactly: JSNumberFormat.parse(trimmed)) else { return "" }
            return await actions.deleteMessages?(count) ?? ""

        case "edit", "message-edit", "mes-edit":
            let at = parsedIndex(named["at"]?.asString)
            let newText = unnamed.map(\.asString).joined()
            if let handler = actions.editMessage {
                return await handler(at, newText)
            }
            return newText

        case "note":
            let newText = unnamed.map(\.asString).joined()
            let valueToSet: String? = (hasUnnamed && !newText.isEmpty) ? newText : (named["text"]?.asString)
            if let valueToSet {
                context.chatMetadata[AuthorsNote.Key.prompt] = .string(valueToSet)
            }
            if let handler = actions.getOrSetNote {
                return await handler(valueToSet)
            }
            return context.chatMetadata[AuthorsNote.Key.prompt]?.stringValue ?? ""

        case "depth", "note-depth":
            let trimmed = jsTrim(singleText)
            let parsedDepth: Int? = trimmed.isEmpty ? nil : abs(JSNumberFormat.parse(trimmed)).clampedInt
            if let parsedDepth {
                context.chatMetadata[AuthorsNote.Key.depth] = .number(Double(parsedDepth))
            }
            if let handler = actions.getOrSetNoteDepth {
                return await handler(parsedDepth)
            }
            let current = context.chatMetadata[AuthorsNote.Key.depth]?.intValue ?? Int(AuthorsNoteSettings().defaultDepth)
            return String(current)

        case "freq", "note-frequency", "note-freq":
            let trimmed = jsTrim(singleText)
            let parsedFreq: Int? = trimmed.isEmpty ? nil : abs(JSNumberFormat.parse(trimmed)).clampedInt
            if let parsedFreq {
                context.chatMetadata[AuthorsNote.Key.interval] = .number(Double(parsedFreq))
            }
            if let handler = actions.getOrSetNoteFrequency {
                return await handler(parsedFreq)
            }
            let current = context.chatMetadata[AuthorsNote.Key.interval]?.intValue ?? Int(AuthorsNoteSettings().defaultInterval)
            return String(current)

        case "role", "note-role":
            let trimmed = jsTrim(singleText).lowercased()
            let roleArg = trimmed.isEmpty ? nil : trimmed
            if let roleArg, let numeric = Self.noteRoleNumber(for: roleArg) {
                context.chatMetadata[AuthorsNote.Key.role] = .number(Double(numeric))
            }
            if let handler = actions.getOrSetNoteRole {
                return await handler(roleArg)
            }
            return Self.noteRoleString(for: context.chatMetadata[AuthorsNote.Key.role]?.intValue ?? 0)

        case "message-role":
            let at = parsedIndex(named["at"]?.asString)
            let trimmed = jsTrim(singleText).lowercased()
            return await actions.getOrSetMessageRole?(at, trimmed.isEmpty ? nil : trimmed) ?? ""

        case "persona", "persona-set", "name":
            let target = jsTrim(unnamed.map(\.asString).joined())
            let mode = named["mode"]?.asString.lowercased() ?? "all"
            if let handler = actions.selectPersona {
                return await handler(target, mode)
            }
            return target

        case "char", "go":
            let target = jsTrim(unnamed.map(\.asString).joined())
            if let handler = actions.selectCharacter {
                return await handler(target)
            }
            return target

        case "qr":
            let target = jsTrim(unnamed.map(\.asString).joined())
            var callArgs: [String: String] = [:]
            for (k, v) in named {
                callArgs[k] = v.asString
            }
            return await actions.runQuickReply?(nil, target, callArgs) ?? ""

        case "qr-set":
            let name = jsTrim(unnamed.map(\.asString).joined())
            let visible = named["visible"].map { isTrueBoolean($0.asString) }
            await actions.toggleQuickReplySet?(name, .global, visible, nil)
            return ""

        case "qr-set-on":
            let name = jsTrim(unnamed.map(\.asString).joined())
            let visible = named["visible"].map { isTrueBoolean($0.asString) } ?? true
            await actions.toggleQuickReplySet?(name, .global, visible, true)
            return ""

        case "qr-set-off":
            let name = jsTrim(unnamed.map(\.asString).joined())
            await actions.toggleQuickReplySet?(name, .global, nil, false)
            return ""

        case "qr-chat-set":
            let name = jsTrim(unnamed.map(\.asString).joined())
            let visible = named["visible"].map { isTrueBoolean($0.asString) }
            await actions.toggleQuickReplySet?(name, .chat, visible, nil)
            return ""

        case "qr-chat-set-on":
            let name = jsTrim(unnamed.map(\.asString).joined())
            let visible = named["visible"].map { isTrueBoolean($0.asString) } ?? true
            await actions.toggleQuickReplySet?(name, .chat, visible, true)
            return ""

        case "qr-chat-set-off":
            let name = jsTrim(unnamed.map(\.asString).joined())
            await actions.toggleQuickReplySet?(name, .chat, nil, false)
            return ""

        case "summarize":
            let text = jsTrim(unnamed.map(\.asString).joined())
            let quiet = isTrueBoolean(named["quiet"]?.asString)
            let source = named["source"]?.asString
            let prompt = named["prompt"]?.asString
            return await actions.summarize?(text.isEmpty ? nil : text, quiet, source, prompt) ?? ""

        default:
            // Out-of-scope commands (TTS, image gen, DOM, etc.) cleanly no-op without throwing.
            return ""
        }
    }

}
