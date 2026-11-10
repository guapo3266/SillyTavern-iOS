import Foundation

/// Ports of the character card conversions in `src/endpoints/characters.js`.
///
/// SillyTavern keeps a character as one JSON object holding both the old spec V1
/// fields at the top level and the spec V2 `data` object. These functions produce
/// exactly that shape, quirks included, so cards written here read the same in
/// SillyTavern and the other way round.
public enum CharacterCardFormat {
    /// `getCharaCardV2`: brings any card to the in-memory V2 shape.
    /// - Parameters:
    ///   - humanizedNow: `humanizedDateTime()` at the time of the call, used to name a
    ///     chat when the card has none.
    ///   - hoistDateISO: when set, a V1 card without `create_date` gets this date.
    public static func normalize(_ card: JSONObject, humanizedNow: String, hoistDateISO: String? = nil) -> JSONObject {
        if card["spec"] == nil {
            var result = convertToV2(card, humanizedNow: humanizedNow)
            if let hoistDateISO, !result["create_date"].isTruthy {
                result["create_date"] = .string(hoistDateISO)
            }
            return result
        }
        return readFromV2(card, humanizedNow: humanizedNow)
    }

    /// `convertToV2`: a spec V1 card through the editor's save path.
    static func convertToV2(_ card: JSONObject, humanizedNow: String) -> JSONObject {
        var form = JSONObject()
        form["json_data"] = .string(JSON.stringify(.object(card)))
        form["ch_name"] = card["name"]
        form["description"] = card["description"]
        form["personality"] = card["personality"]
        form["scenario"] = card["scenario"]
        form["first_mes"] = card["first_mes"]
        form["mes_example"] = card["mes_example"]
        form["creator_notes"] = card["creatorcomment"]
        form["talkativeness"] = card["talkativeness"]
        form["fav"] = card["fav"]
        form["creator"] = card["creator"]
        form["tags"] = card["tags"]
        form["depth_prompt_prompt"] = card["depth_prompt_prompt"]
        form["depth_prompt_depth"] = card["depth_prompt_depth"]
        form["depth_prompt_role"] = card["depth_prompt_role"]

        var result = formatData(form, humanizedNow: humanizedNow)
        if let chat = card["chat"], !chat.isNull {
            result["chat"] = chat
        } else {
            result["chat"] = .string("\(card["name"].jsString) - \(humanizedNow)")
        }
        result["create_date"] = card["create_date"]
        return result
    }

    /// `readFromV2`: copies the V2 `data` fields over the V1 top-level ones.
    static func readFromV2(_ card: JSONObject, humanizedNow: String) -> JSONObject {
        guard let dataValue = card["data"] else {
            return card
        }
        var char = card
        char.removeValue(forKey: "json_data")
        let data = dataValue.objectValue ?? JSONObject()

        let mappings: [(field: String, path: String)] = [
            ("name", "name"),
            ("description", "description"),
            ("personality", "personality"),
            ("scenario", "scenario"),
            ("first_mes", "first_mes"),
            ("mes_example", "mes_example"),
            ("talkativeness", "extensions.talkativeness"),
            ("fav", "extensions.fav"),
            ("tags", "tags"),
        ]
        for (field, path) in mappings {
            if let value = data.value(atPath: path) {
                char[field] = value
            } else if field == "talkativeness" || field == "fav" {
                // SillyTavern assigns a default and then overwrites it with `undefined`,
                // so the field ends up absent.
                char[field] = nil
            }
        }

        if char["chat"] == nil || char["chat"]?.isNull == true {
            char["chat"] = .string("\(char["name"].jsString) - \(humanizedNow)")
        }
        return char
    }

    /// `charaFormatData`: builds a card from the character editor's fields.
    ///
    /// `form` uses the editor's field names (`ch_name`, `creator_notes`, `json_data`,
    /// ...). `json_data`, the card as it was before editing, keeps every key the
    /// editor does not know about.
    /// - Parameter worldBook: Looks up a World Info file by name, for embedding it as
    ///   the card's `character_book`.
    public static func formatData(
        _ form: JSONObject,
        humanizedNow: String,
        worldBook: (String) -> JSONValue? = { _ in nil }
    ) -> JSONObject {
        var char = JSONObject()
        if let jsonData = form["json_data"]?.stringValue, case .object(let parsed) = JSON.tryParse(jsonData) {
            char = parsed
        }
        char.removeValue(forKey: "json_data")

        let tags = tagList(form["tags"])
        let alternateGreetings: JSONValue = {
            switch form["alternate_greetings"] {
            case .array(let greetings)?: .array(greetings)
            case .string(let greeting)?: .array([.string(greeting)])
            default: .array([])
            }
        }()
        let talkativeness = form["talkativeness"].or(0.5)
        let isFavorite = JSONValue.bool(form["fav"]?.looselyEquals("true") ?? false)

        // Spec V1 fields
        char.setValue(form["ch_name"], atPath: "name")
        char.setValue(form["description"].or(""), atPath: "description")
        char.setValue(form["personality"].or(""), atPath: "personality")
        char.setValue(form["scenario"].or(""), atPath: "scenario")
        char.setValue(form["first_mes"].or(""), atPath: "first_mes")
        char.setValue(form["mes_example"].or(""), atPath: "mes_example")

        // Old SillyTavern extension fields
        char.setValue(form["creator_notes"].or(""), atPath: "creatorcomment")
        char.setValue("none", atPath: "avatar")
        char.setValue(.string("\(form["ch_name"].jsString) - \(humanizedNow)"), atPath: "chat")
        char.setValue(talkativeness, atPath: "talkativeness")
        char.setValue(isFavorite, atPath: "fav")
        char.setValue(tags, atPath: "tags")

        // Spec V2 fields
        char.setValue("chara_card_v2", atPath: "spec")
        char.setValue("2.0", atPath: "spec_version")
        char.setValue(form["ch_name"], atPath: "data.name")
        char.setValue(form["description"].or(""), atPath: "data.description")
        char.setValue(form["personality"].or(""), atPath: "data.personality")
        char.setValue(form["scenario"].or(""), atPath: "data.scenario")
        char.setValue(form["first_mes"].or(""), atPath: "data.first_mes")
        char.setValue(form["mes_example"].or(""), atPath: "data.mes_example")

        char.setValue(form["creator_notes"].or(""), atPath: "data.creator_notes")
        char.setValue(form["system_prompt"].or(""), atPath: "data.system_prompt")
        char.setValue(form["post_history_instructions"].or(""), atPath: "data.post_history_instructions")
        char.setValue(tags, atPath: "data.tags")
        char.setValue(form["creator"].or(""), atPath: "data.creator")
        char.setValue(form["character_version"].or(""), atPath: "data.character_version")
        char.setValue(alternateGreetings, atPath: "data.alternate_greetings")

        char.setValue(talkativeness, atPath: "data.extensions.talkativeness")
        char.setValue(isFavorite, atPath: "data.extensions.fav")
        char.setValue(form["world"].or(""), atPath: "data.extensions.world")

        // Depth prompt extension
        let depthNumber = form["depth_prompt_depth"].jsNumber
        let depth: JSONValue = depthNumber.isNaN ? 4 : .number(depthNumber)
        char.setValue(form["depth_prompt_prompt"].coalesce(""), atPath: "data.extensions.depth_prompt.prompt")
        char.setValue(depth, atPath: "data.extensions.depth_prompt.depth")
        char.setValue(form["depth_prompt_role"].coalesce("system"), atPath: "data.extensions.depth_prompt.role")

        if let world = form["world"], world.isTruthy, let book = worldBook(world.jsString) {
            char.setValue(book, atPath: "data.character_book")
        }

        if let extensionsText = form["extensions"], extensionsText.isTruthy,
           let extensions = JSON.tryParse(extensionsText.jsString) {
            let current = char.value(atPath: "data.extensions") ?? .null
            char.setValue(deepMerge(current, extensions), atPath: "data.extensions")
        }
        return char
    }

    /// Tags as the editor sends them: a comma-separated string or an array.
    private static func tagList(_ value: JSONValue?) -> JSONValue {
        if case .string(let text)? = value {
            let tags = text.split(separator: ",", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .map(JSONValue.string)
            return .array(tags)
        }
        return value.or(.array([]))
    }

    /// `deepMerge` in `src/util.js`.
    public static func deepMerge(_ target: JSONValue, _ source: JSONValue) -> JSONValue {
        var output = JSONObject()
        switch target {
        case .object(let object):
            output = object
        case .string(let text):
            // Object.assign({}, "ab") copies the characters as indexed properties.
            for (index, character) in text.utf16.enumerated() {
                output[String(index)] = .string(String(decoding: [character], as: UTF16.self))
            }
        case .array(let elements):
            for (index, element) in elements.enumerated() {
                output[String(index)] = element
            }
        default:
            break
        }
        guard case .object(let targetObject) = target, case .object(let sourceObject) = source else {
            return .object(output)
        }
        for (key, value) in sourceObject.entries {
            if case .object = value {
                if let existing = targetObject[key] {
                    output[key] = deepMerge(existing, value)
                } else {
                    output[key] = value
                }
            } else {
                output[key] = value
            }
        }
        return .object(output)
    }

    /// `unsetPrivateFields`: what is cleared before a card is exported.
    public static func removingPrivateFields(_ card: JSONObject) -> JSONObject {
        var char = card
        char.setValue(false, atPath: "fav")
        char.setValue(false, atPath: "data.extensions.fav")
        char.removeValue(atPath: "chat")
        return char
    }
}

/// `TavernCardValidator`: which character card spec a JSON object follows.
public struct TavernCardValidator {
    public let card: JSONObject
    public private(set) var lastValidationError: String?

    public init(card: JSONObject) {
        self.card = card
    }

    /// 1, 2 or 3 for the matching spec version, `nil` when none matches.
    public mutating func validate() -> Int? {
        lastValidationError = nil
        if validateV1() { return 1 }
        if validateV2() { return 2 }
        if validateV3() { return 3 }
        return nil
    }

    private mutating func requireFields(_ fields: [String], in object: JSONObject, prefix: String = "") -> Bool {
        for field in fields where !object.contains(field) {
            lastValidationError = prefix + field
            return false
        }
        return true
    }

    private mutating func validateV1() -> Bool {
        requireFields(["name", "description", "personality", "scenario", "first_mes", "mes_example"], in: card)
    }

    private mutating func validateV2() -> Bool {
        guard card["spec"] == .string("chara_card_v2") else {
            lastValidationError = "spec"
            return false
        }
        guard card["spec_version"] == .string("2.0") else {
            lastValidationError = "spec_version"
            return false
        }
        guard let dataValue = card["data"], dataValue.isTruthy else {
            lastValidationError = "No tavern card data found"
            return false
        }
        // `typeof x === 'object'` is also true for null and arrays.
        func isObjectType(_ value: JSONValue?) -> Bool {
            switch value {
            case .object?, .array?, .null?: true
            default: false
            }
        }
        let data = dataValue.objectValue ?? JSONObject()
        let required = [
            "name", "description", "personality", "scenario", "first_mes", "mes_example", "creator_notes", "system_prompt",
            "post_history_instructions", "alternate_greetings", "tags", "creator", "character_version", "extensions",
        ]
        guard requireFields(required, in: data, prefix: "data."),
              data["alternate_greetings"]?.arrayValue != nil,
              data["tags"]?.arrayValue != nil,
              isObjectType(data["extensions"]) else {
            return false
        }

        guard let bookValue = data["character_book"], bookValue.isTruthy else {
            return true
        }
        let book = bookValue.objectValue ?? JSONObject()
        return requireFields(["extensions", "entries"], in: book, prefix: "data.character_book.")
            && book["entries"]?.arrayValue != nil
            && isObjectType(book["extensions"])
    }

    private mutating func validateV3() -> Bool {
        guard card["spec"] == .string("chara_card_v3") else {
            lastValidationError = "spec"
            return false
        }
        let version = card["spec_version"].jsNumber
        if version < 3 || version >= 4 {
            lastValidationError = "spec_version"
            return false
        }
        switch card["data"] {
        case .object?, .array?:
            return true
        default:
            lastValidationError = "No tavern card data found"
            return false
        }
    }
}
