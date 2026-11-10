import Foundation

/// New chats (`getFirstMessage` and the new-chat naming in public/script.js).
public enum ChatFactory {
    /// `{name} - {humanizedDateTime}`.
    public static func newChatName(characterName: String, now: Date = Date(), timeZone: TimeZone = .current) -> String {
        "\(characterName) - \(STFormat.humanizedDateTime(now, timeZone: timeZone))"
    }

    /// `getFirstMessage`: the greeting, with alternate greetings as swipes. The text
    /// keeps its macros; they are substituted when shown and when prompting.
    public static func greeting(for character: TavernCharacter, now: Date = Date(), applyRegex: (String) -> String = { $0 }) -> ChatMessage {
        let sendDate = JSONValue.string(STFormat.isoString(now))
        var message = ChatMessage(raw: [
            "name": .string(character.name),
            "is_user": false,
            "is_system": false,
            "send_date": sendDate,
            "mes": .string(applyRegex(character.firstMessage)),
            "extra": .object(JSONObject()),
        ])
        let alternates = character.alternateGreetings
        if !alternates.isEmpty {
            var swipes = [message.text] + alternates.map(applyRegex)
            if message.text.isEmpty {
                swipes.removeFirst()
                message.text = swipes[0]
            }
            message.raw["swipe_id"] = 0
            message.raw["swipes"] = .array(swipes.map(JSONValue.string))
            message.raw["swipe_info"] = .array(swipes.map { _ in
                ["send_date": sendDate, "extra": .object(JSONObject())]
            })
        }
        return message
    }

    /// A chat with just the greeting (or empty when the card has none).
    public static func newChat(for character: TavernCharacter, now: Date = Date(), applyRegex: (String) -> String = { $0 }) -> ChatFile {
        let greeting = greeting(for: character, now: now, applyRegex: applyRegex)
        let hasGreeting = !greeting.text.isEmpty || (greeting.swipes?.contains { !$0.isEmpty } ?? false)
        return ChatFile(metadata: JSONObject(), messages: hasGreeting ? [greeting] : [])
    }
}
