import Foundation

/// The card conversions of `importFromPng` and `importFromJson` in
/// `src/endpoints/characters.js`.
public enum CharacterImport {
    /// Turns an imported card's JSON into the card SillyTavern would store.
    /// Returns `nil` for JSON that is not a character card.
    /// - Parameter isPNG: PNG and JSON imports differ slightly in field order.
    public static func prepare(_ json: JSONObject, isPNG: Bool, humanizedNow: String, nowISO: String) -> JSONObject? {
        var json = json

        func sanitizeNames() {
            if let dataName = json.value(atPath: "data.name"), dataName.isTruthy {
                json.setValue(.string(STFormat.sanitizeFileName(dataName.jsString)), atPath: "data.name")
            }
            let preferred = json.value(atPath: "data.name").or(json["name"] ?? .null)
            json["name"] = .string(STFormat.sanitizeFileName(preferred.isNull ? "undefined" : preferred.jsString))
        }

        if isPNG {
            sanitizeNames()
        }

        if json["spec"] != nil {
            json = CharacterCardFormat.removingPrivateFields(json)
            if !isPNG {
                sanitizeNames()
            }
            json = CharacterCardFormat.readFromV2(json, humanizedNow: humanizedNow)
            json["create_date"] = .string(nowISO)
            return json
        }

        if json["name"] != nil {
            if !isPNG {
                json["name"] = .string(STFormat.sanitizeFileName(json["name"].jsString))
            }
            let name = json["name"] ?? .null
            let card = legacyCard(
                name: name,
                description: json["description"],
                creatorComment: json["creatorcomment"] ?? creatorNotes(json),
                personality: json["personality"],
                firstMessage: json["first_mes"],
                chat: "\(name.jsString) - \(humanizedNow)",
                exampleMessages: json["mes_example"],
                scenario: json["scenario"],
                json: json,
                nowISO: nowISO
            )
            return CharacterCardFormat.convertToV2(card, humanizedNow: humanizedNow)
        }

        if !isPNG, json["char_name"] != nil {
            // Pygmalion / Gradio JSON
            let name = JSONValue.string(STFormat.sanitizeFileName(json["char_name"].jsString))
            let card = legacyCard(
                name: name,
                description: json["char_persona"],
                creatorComment: json["creatorcomment"] ?? creatorNotes(json),
                personality: "",
                firstMessage: json["char_greeting"],
                chat: "\(json["name"].jsString) - \(humanizedNow)",
                exampleMessages: json["example_dialogue"],
                scenario: json["world_scenario"],
                json: json,
                nowISO: nowISO
            )
            return CharacterCardFormat.convertToV2(card, humanizedNow: humanizedNow)
        }
        return nil
    }

    private static func creatorNotes(_ json: JSONObject) -> JSONValue? {
        guard let notes = json["creator_notes"] else {
            return nil
        }
        guard case .string(let text) = notes, let range = text.range(of: "Creator's notes go here.") else {
            return notes
        }
        return .string(text.replacingCharacters(in: range, with: ""))
    }

    private static func legacyCard(
        name: JSONValue,
        description: JSONValue?,
        creatorComment: JSONValue?,
        personality: JSONValue?,
        firstMessage: JSONValue?,
        chat: String,
        exampleMessages: JSONValue?,
        scenario: JSONValue?,
        json: JSONObject,
        nowISO: String
    ) -> JSONObject {
        [
            "name": name,
            "description": description.coalesce(""),
            "creatorcomment": creatorComment.coalesce(""),
            "personality": personality.coalesce(""),
            "first_mes": firstMessage.coalesce(""),
            "avatar": "none",
            "chat": .string(chat),
            "mes_example": exampleMessages.coalesce(""),
            "scenario": scenario.coalesce(""),
            "create_date": .string(nowISO),
            "talkativeness": json["talkativeness"].coalesce(0.5),
            "creator": json["creator"].coalesce(""),
            "tags": json["tags"].coalesce(""),
        ]
    }
}

/// World Info ↔ character book conversions.
public enum WorldInfoConversion {
    /// `convertWorldInfoToCharacterBook` in `src/endpoints/characters.js`.
    public static func characterBook(name: String, entries: JSONObject) -> JSONObject {
        var bookEntries: [JSONValue] = []
        for entryValue in entries.values {
            let entry = entryValue.objectValue ?? JSONObject()
            var extensions = entry["extensions"]?.objectValue ?? JSONObject()
            func set(_ key: String, _ value: JSONValue?) {
                extensions[key] = value
            }
            set("position", entry["position"])
            set("exclude_recursion", entry["excludeRecursion"])
            set("display_index", entry["displayIndex"])
            set("probability", entry["probability"].coalesce(.null))
            set("useProbability", entry["useProbability"].coalesce(false))
            set("depth", entry["depth"].coalesce(4))
            set("selectiveLogic", entry["selectiveLogic"].coalesce(0))
            set("outlet_name", entry["outletName"].coalesce(""))
            set("group", entry["group"].coalesce(""))
            set("group_override", entry["groupOverride"].coalesce(false))
            set("group_weight", entry["groupWeight"].coalesce(.null))
            set("prevent_recursion", entry["preventRecursion"].coalesce(false))
            set("delay_until_recursion", entry["delayUntilRecursion"].coalesce(false))
            set("scan_depth", entry["scanDepth"].coalesce(.null))
            set("match_whole_words", entry["matchWholeWords"].coalesce(.null))
            set("use_group_scoring", entry["useGroupScoring"].coalesce(false))
            set("case_sensitive", entry["caseSensitive"].coalesce(.null))
            set("automation_id", entry["automationId"].coalesce(""))
            set("role", entry["role"].coalesce(0))
            set("vectorized", entry["vectorized"].coalesce(false))
            set("sticky", entry["sticky"].coalesce(.null))
            set("cooldown", entry["cooldown"].coalesce(.null))
            set("delay", entry["delay"].coalesce(.null))
            set("match_persona_description", entry["matchPersonaDescription"].coalesce(false))
            set("match_character_description", entry["matchCharacterDescription"].coalesce(false))
            set("match_character_personality", entry["matchCharacterPersonality"].coalesce(false))
            set("match_character_depth_prompt", entry["matchCharacterDepthPrompt"].coalesce(false))
            set("match_scenario", entry["matchScenario"].coalesce(false))
            set("match_creator_notes", entry["matchCreatorNotes"].coalesce(false))
            set("triggers", entry["triggers"].coalesce(.array([])))
            set("ignore_budget", entry["ignoreBudget"].coalesce(false))

            var bookEntry = JSONObject()
            bookEntry["id"] = entry["uid"]
            bookEntry["keys"] = entry["key"]
            bookEntry["secondary_keys"] = entry["keysecondary"]
            bookEntry["comment"] = entry["comment"]
            bookEntry["content"] = entry["content"]
            bookEntry["constant"] = entry["constant"]
            bookEntry["selective"] = entry["selective"]
            bookEntry["insertion_order"] = entry["order"]
            bookEntry["enabled"] = .bool(!entry["disable"].isTruthy)
            // Loose equality: `null == 0` is false, `"0" == 0` is true.
            let isBefore = entry["position"].map { !$0.isNull && $0.jsNumber == 0 } ?? false
            bookEntry["position"] = isBefore ? "before_char" : "after_char"
            bookEntry["use_regex"] = true
            bookEntry["extensions"] = .object(extensions)
            bookEntries.append(.object(bookEntry))
        }
        return ["entries": .array(bookEntries), "name": .string(name)]
    }
}
