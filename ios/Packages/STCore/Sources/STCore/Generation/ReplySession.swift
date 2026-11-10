import Foundation

/// Where reasoning stands for the message being generated (`ReasoningState`).
public enum ReasoningPhase: String, Sendable {
    case none
    case thinking
    case done
    case hidden
}

/// Writes a generation's output into the chat, the way `StreamingProcessor`,
/// `ReasoningHandler` and `saveReply` do in public/script.js and reasoning.js.
///
/// Feed it the accumulated text and reasoning as they stream in (`update`), then
/// call `finish`. Without streaming, call `finish` once with the whole reply.
public final class ReplySession {
    public let type: String
    public private(set) var chat: [ChatMessage]
    /// The message being written; `nil` for impersonation and quiet generations.
    public private(set) var messageIndex: Int?
    /// The impersonated user reply, for `impersonate`.
    public private(set) var impersonation = ""
    public private(set) var reasoning = ""
    public private(set) var reasoningPhase: ReasoningPhase = .none
    /// Reasoning time in milliseconds, once known.
    public var reasoningDuration: Double? {
        guard let start = reasoningStart, let end = reasoningEnd else { return nil }
        return (end.timeIntervalSince(start) * 1000).rounded()
    }

    private let prepared: PreparedGeneration
    private let cleanup: MessageCleanup
    private let reasoningSettings: ReasoningSettings
    private let trimSpaces: Bool
    private let api: String
    private let started: Date
    private let now: () -> Date
    private let applyReasoningRegex: (String) -> String
    private var reasoningStart: Date?
    private var reasoningEnd: Date?
    private var reasoningType: ReasoningType = .model
    private var isParsingReasoning = false
    private var parsedContentStart: Int?
    private var firstTokenAt: Date?

    public init(
        prepared: PreparedGeneration,
        type: String,
        chat: [ChatMessage],
        cleanup: MessageCleanup,
        reasoningSettings: ReasoningSettings,
        api: String,
        trimSpaces: Bool = true,
        started: Date = Date(),
        now: @escaping () -> Date = Date.init,
        applyReasoningRegex: @escaping (String) -> String = { $0 }
    ) {
        self.prepared = prepared
        self.type = type
        self.chat = chat
        self.cleanup = cleanup
        self.reasoningSettings = reasoningSettings
        self.api = api
        self.trimSpaces = trimSpaces
        self.started = started
        self.now = now
        self.applyReasoningRegex = applyReasoningRegex
    }

    private var isContinue: Bool { type == "continue" }
    private var isImpersonate: Bool { type == "impersonate" }

    // MARK: Streaming

    /// `onStartStreaming`: creates (or prepares) the message the reply streams into.
    public func begin() {
        let promptReasoning = prepared.promptReasoning
        if isContinue, !promptReasoning.prefixReasoning.isEmpty {
            reasoning = promptReasoning.prefixReasoning
            reasoningPhase = promptReasoning.prefixIncomplete ? .none : .done
            reasoningStart = started
            reasoningEnd = promptReasoning.prefixDuration.map { started.addingTimeInterval($0 / 1000) }
        }
        guard !isImpersonate, type != "quiet" else { return }
        saveReply(type: type, text: isContinue ? "" : "...", reasoning: "")
        messageIndex = chat.count - 1
    }

    /// `onProgressStreaming` with the stream's text and reasoning so far.
    public func update(text: String, reasoning modelReasoning: String, isFinal: Bool = false) {
        if firstTokenAt == nil {
            firstTokenAt = now()
        }
        if !modelReasoning.isEmpty {
            reasoning = modelReasoning
        }
        let raw = isContinue ? prepared.continueMessage + text : text
        var processed = cleanup.cleanUp(
            raw,
            isImpersonate: isImpersonate,
            isContinue: isContinue,
            displayIncompleteSentences: !isFinal,
            stoppingStrings: prepared.stoppingStrings,
            keepSpaces: prepared.promptReasoning.prefixIncomplete
        )
        if !isFinal {
            for mark in ["*", "\"", "```", "~~~"] where Self.countOccurrences(of: mark, in: processed) % 2 == 1 {
                processed = jsTrimEnd(processed) + (mark.count > 1 ? "\n" : "") + mark
            }
        }

        if isImpersonate {
            impersonation = processed
            return
        }
        guard let index = messageIndex else { return }
        let changed = chat[index].text != processed
        chat[index].text = processed
        chat[index].raw["gen_started"] = .string(STFormat.isoString(started))
        chat[index].raw["gen_finished"] = .string(STFormat.isoString(now()))
        var extra = chat[index].extra
        extra["time_to_first_token"] = firstTokenAt.map { JSONValue.number(($0.timeIntervalSince(started) * 1000).rounded()) } ?? .null
        chat[index].extra = extra

        processReasoning(at: index, messageChanged: changed)

        if type == "swipe" || isContinue, let swipeID = chat[index].swipeID {
            storeSwipe(at: index, swipeID: swipeID)
        }
        if type != "swipe", chat[index].swipes?.count == 1, chat[index].swipeID == 0 {
            storeSwipe(at: index, swipeID: 0)
        }
    }

    /// `onFinishStreaming` / the non-streamed path.
    public func finish(text: String, reasoning modelReasoning: String) {
        if messageIndex == nil, !isImpersonate, type != "quiet" {
            // Not streamed: save the whole reply at once.
            reasoning = applyReasoningRegex(modelReasoning)
            if trimSpaces { reasoning = jsTrim(reasoning) }
            let body = isContinue ? prepared.continueMessage + text : text
            let cleaned = cleanup.cleanUp(body, isImpersonate: false, isContinue: isContinue, stoppingStrings: prepared.stoppingStrings)
            saveReply(type: isContinue ? "appendFinal" : type, text: cleaned, reasoning: reasoning)
            messageIndex = chat.count - 1
            return
        }
        update(text: text, reasoning: modelReasoning, isFinal: true)
        if let index = messageIndex {
            finishReasoning(at: index)
            if let swipeID = chat[index].swipeID {
                storeSwipe(at: index, swipeID: swipeID)
            }
        }
    }

    // MARK: Reasoning

    private func processReasoning(at index: Int, messageChanged: Bool) {
        var changed = messageChanged
        if reasoningSettings.autoParse {
            changed = autoParse(at: index, messageChanged: changed)
        }
        guard !reasoning.isEmpty else { return }
        let reasoningChanged = persistReasoning(at: index)
        if reasoningChanged, reasoningPhase == .none {
            reasoningPhase = .thinking
            reasoningStart = started
        }
        if !reasoningChanged, changed, reasoningPhase == .thinking {
            reasoningEnd = now()
            finishReasoning(at: index)
        }
    }

    /// `#autoParseReasoningFromMessage`: moves a leading `prefix…suffix` block out of the text.
    private func autoParse(at index: Int, messageChanged: Bool) -> Bool {
        let template = reasoningSettings.template
        guard !template.prefix.isEmpty, !template.suffix.isEmpty else { return messageChanged }
        let promptReasoning = prepared.promptReasoning
        let target = promptReasoning.prefixIncomplete ? promptReasoning.prefixReasoningFormatted + chat[index].text : chat[index].text
        let units = Array(target.utf16)
        let prefixLength = template.prefix.utf16.count

        if let start = parsedContentStart {
            chat[index].text = trimmed(String(decoding: units[min(start, units.count)...], as: UTF16.self))
            return messageChanged
        }
        if reasoningPhase == .none, ChatHistoryFormatting.startsWith(target, template.prefix), units.count > prefixLength {
            isParsingReasoning = true
            reasoningPhase = .thinking
            reasoningStart = reasoningStart ?? started
            reasoningEnd = nil
        }
        guard isParsingReasoning else { return messageChanged }

        reasoningType = .parsed
        var parsed = String(decoding: units[min(prefixLength, units.count)...], as: UTF16.self)
        chat[index].text = ""
        let suffixRange = (parsed as NSString).range(of: template.suffix, options: .literal)
        if suffixRange.location != NSNotFound {
            parsed = (parsed as NSString).substring(to: suffixRange.location)
            let end = prefixLength + suffixRange.location + suffixRange.length
            parsedContentStart = end
            chat[index].text = trimmed(String(decoding: units[min(end, units.count)...], as: UTF16.self))
            isParsingReasoning = false
        }
        reasoning = parsed
        return chat[index].text.isEmpty ? false : messageChanged
    }

    /// `updateReasoning(..., { persist: true })`. Returns whether the stored reasoning changed.
    @discardableResult
    private func persistReasoning(at index: Int) -> Bool {
        let value = applyReasoningRegex(trimmed(reasoning))
        var extra = chat[index].extra
        let changed = extra["reasoning"]?.stringValue != value
        reasoning = value
        extra["reasoning"] = .string(value)
        extra["reasoning_duration"] = reasoningDuration.map(JSONValue.number) ?? .null
        extra["reasoning_type"] = .string(reasoningType.rawValue)
        chat[index].extra = extra
        return changed
    }

    private func finishReasoning(at index: Int) {
        guard reasoningPhase != .none else { return }
        if reasoningStart != nil, reasoningEnd == nil {
            reasoningEnd = now()
        }
        if reasoningPhase == .thinking {
            reasoningPhase = .done
            persistReasoning(at: index)
        }
    }

    private func trimmed(_ text: String) -> String {
        trimSpaces ? jsTrim(text) : text
    }

    // MARK: saveReply

    private func storeSwipe(at index: Int, swipeID: Int) {
        var message = chat[index]
        var swipes = message.raw["swipes"]?.arrayValue ?? []
        var info = message.raw["swipe_info"]?.arrayValue ?? []
        while swipes.count <= swipeID { swipes.append(.null) }
        while info.count <= swipeID { info.append(.null) }
        swipes[swipeID] = .string(message.text)
        info[swipeID] = Self.swipeInfo(of: message)
        message.raw["swipes"] = .array(swipes)
        message.raw["swipe_info"] = .array(info)
        chat[index] = message
    }

    public static func swipeInfo(of message: ChatMessage) -> JSONValue {
        [
            "send_date": message.raw["send_date"] ?? .null,
            "gen_started": message.raw["gen_started"] ?? .null,
            "gen_finished": message.raw["gen_finished"] ?? .null,
            "extra": .object(message.extra),
        ]
    }

    /// `saveReply`.
    private func saveReply(type requested: String, text: String, reasoning: String) {
        var type = requested
        let finished = now()
        if let last = chat.last, !["append", "continue", "appendFinal"].contains(type),
           last.raw["swipe_id"] == nil || last.isUser {
            type = "normal"
        }
        if !chat.isEmpty {
            var extra = chat[chat.count - 1].extra
            if !(extra["reasoning"]?.isTruthy ?? false) {
                extra["reasoning"] = ""
            }
            chat[chat.count - 1].extra = extra
        }

        func stamp(_ message: inout ChatMessage, reasoningMode: String) {
            message.raw["gen_started"] = .string(STFormat.isoString(started))
            message.raw["gen_finished"] = .string(STFormat.isoString(finished))
            message.raw["send_date"] = .string(STFormat.isoString(finished))
            var extra = message.extra
            extra["api"] = .string(api)
            extra["model"] = .string(prepared.model)
            switch reasoningMode {
            case "append": extra["reasoning"] = .string((extra["reasoning"]?.stringValue ?? "") + reasoning)
            default:
                extra["reasoning"] = .string(reasoning)
                extra["reasoning_duration"] = .null
            }
            extra["reasoning_signature"] = .null
            message.extra = extra
        }

        switch type {
        case "swipe":
            var last = chat[chat.count - 1]
            var swipes = last.raw["swipes"]?.arrayValue ?? []
            swipes.append(.null)
            last.raw["swipes"] = .array(swipes)
            if last.swipeID == swipes.count - 1 {
                last.raw["title"] = ""
                last.text = text
                stamp(&last, reasoningMode: "set")
            } else {
                last.text = text
            }
            chat[chat.count - 1] = last
        case "append", "continue":
            var last = chat[chat.count - 1]
            last.raw["title"] = ""
            last.text += text
            stamp(&last, reasoningMode: "set")
            chat[chat.count - 1] = last
        case "appendFinal":
            var last = chat[chat.count - 1]
            last.raw["title"] = ""
            last.text = text
            stamp(&last, reasoningMode: "append")
            chat[chat.count - 1] = last
        default:
            var message = ChatMessage(raw: JSONObject())
            message.raw["extra"] = .object([
                "api": .string(api),
                "model": .string(prepared.model),
                "reasoning": .string(reasoning),
                "reasoning_duration": .null,
                "reasoning_signature": .null,
            ])
            message.raw["name"] = .string(prepared.characterName)
            message.raw["is_user"] = false
            message.raw["send_date"] = .string(STFormat.isoString(finished))
            message.raw["mes"] = .string(trimSpaces ? jsTrim(text) : text)
            message.raw["title"] = ""
            message.raw["gen_started"] = .string(STFormat.isoString(started))
            message.raw["gen_finished"] = .string(STFormat.isoString(finished))
            chat.append(message)
        }

        var item = chat[chat.count - 1]
        if item.raw["swipe_info"] == nil {
            item.raw["swipe_info"] = []
        }
        chat[chat.count - 1] = item
        if let swipeID = item.swipeID {
            storeSwipe(at: chat.count - 1, swipeID: swipeID)
        } else {
            item.raw["swipe_id"] = 0
            item.raw["swipes"] = .array([.string(item.text)])
            item.raw["swipe_info"] = .array([Self.swipeInfo(of: item)])
            chat[chat.count - 1] = item
        }
    }

    static func countOccurrences(of needle: String, in text: String) -> Int {
        guard !needle.isEmpty else { return 0 }
        return text.components(separatedBy: needle).count - 1
    }
}
