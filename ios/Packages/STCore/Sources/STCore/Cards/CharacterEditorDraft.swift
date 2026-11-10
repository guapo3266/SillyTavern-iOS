import Foundation

/// The fields submitted by SillyTavern's character editor to `/api/characters/edit`.
/// Populate every field that `charaFormatData` overwrites, even when the native
/// editor leaves it untouched. The original JSON is supplied by `saveCharacter`.
public struct CharacterEditorDraft: Sendable, Equatable {
    public var form: JSONObject

    public init(character: TavernCharacter? = nil) {
        form = [
            "ch_name": .string(character?.name ?? ""),
            "description": .string(character?.description ?? ""),
            "personality": .string(character?.personality ?? ""),
            "scenario": .string(character?.scenario ?? ""),
            "first_mes": .string(character?.firstMessage ?? ""),
            "mes_example": .string(character?.exampleMessages ?? ""),
            "creator_notes": .string(character?.creatorNotes ?? ""),
            "system_prompt": .string(character?.systemPrompt ?? ""),
            "post_history_instructions": .string(character?.postHistoryInstructions ?? ""),
            "creator": .string(character?.creator ?? ""),
            "character_version": .string(character?.characterVersion ?? ""),
            "tags": .array((character?.tags ?? []).map(JSONValue.string)),
            "alternate_greetings": .array((character?.alternateGreetings ?? []).map(JSONValue.string)),
            "talkativeness": .number(character?.talkativeness ?? 0.5),
            "fav": .string(character?.isFavorite == true ? "true" : "false"),
            "world": .string(character?.world ?? ""),
            "depth_prompt_prompt": .string(character?.depthPrompt.prompt ?? ""),
            "depth_prompt_depth": .number(Double(character?.depthPrompt.depth ?? 4)),
            "depth_prompt_role": .string(character?.depthPrompt.role ?? "system"),
        ]
    }
}
