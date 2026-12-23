import Foundation
@testable import STCore

/// `TavernCardValidator`: which character card spec a JSON object follows.
struct TavernCardValidator {
    let card: JSONObject
    private(set) var lastValidationError: String?

    init(card: JSONObject) {
        self.card = card
    }

    /// 1, 2 or 3 for the matching spec version, `nil` when none matches.
    mutating func validate() -> Int? {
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
