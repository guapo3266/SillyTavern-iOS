import Foundation
import Testing
@testable import STCore

@Suite("Group library and speaker selection")
struct GroupLibraryTests {
    private func makeCharacter(
        name: String,
        avatar: String,
        talkativeness: Double = 0.5,
        description: String = "",
        personality: String = "",
        scenario: String = "",
        examples: String = "",
        firstMessage: String = "",
        depthPrompt: String = ""
    ) -> TavernCharacter {
        var extensions = JSONObject()
        extensions["talkativeness"] = .string(String(talkativeness))
        if !depthPrompt.isEmpty {
            extensions["depth_prompt"] = .object([
                "prompt": .string(depthPrompt),
                "depth": .number(4),
                "role": .string("system"),
            ])
        }

        var data = JSONObject()
        data["name"] = .string(name)
        data["description"] = .string(description)
        data["personality"] = .string(personality)
        data["scenario"] = .string(scenario)
        data["mes_example"] = .string(examples)
        data["first_mes"] = .string(firstMessage)
        data["extensions"] = .object(extensions)

        var card = JSONObject()
        card["name"] = .string(name)
        card["description"] = .string(description)
        card["personality"] = .string(personality)
        card["scenario"] = .string(scenario)
        card["mes_example"] = .string(examples)
        card["first_mes"] = .string(firstMessage)
        card["talkativeness"] = .number(talkativeness)
        card["data"] = .object(data)

        return TavernCharacter(avatar: avatar, card: card, rawJSON: JSON.stringify(.object(card)))
    }

    @Test func groupAndGroupChatCRUDAndLegacyNumericIDs() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("stcore-groups-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = DataStore(root: root)
        var group = TavernGroup(
            id: "1700000000100",
            name: "Taberna",
            members: ["Alice.png", "Bob.png"],
            activationStrategy: .pooled,
            generationMode: .append,
            allowSelfResponses: true,
            disabledMembers: ["Bob.png"],
            fav: true,
            chatID: "chat-1",
            chats: ["chat-1", "chat-2"],
            autoModeDelay: 7,
            generationModeJoinPrefix: "### {{char}} (<FIELDNAME>):\n",
            generationModeJoinSuffix: "\n"
        )
        group.raw["custom_plugin_flag"] = .string("keep-me")

        let saved = try store.saveGroup(group)
        #expect(saved.id == "1700000000100")

        // Create two group chat files.
        var chat1 = ChatFile(
            metadata: ["integrity": .string("sig-1"), "scenario": .string("Noche")],
            messages: [ChatMessage(name: "Alice", isUser: false, text: "Bienvenidos.")]
        )
        chat1.messages[0].raw["original_avatar"] = .string("Alice.png")
        try store.saveGroupChat(chat1, id: "chat-1")

        let chat2 = ChatFile(
            metadata: [:],
            messages: [ChatMessage(name: "Bob", isUser: false, text: "Segunda ronda.")]
        )
        try store.saveGroupChat(chat2, id: "chat-2")

        // Integrity conflict should fail when expected integrity does not match disk.
        let wrongIntegrity = ChatFile(metadata: ["integrity": .string("wrong-sig")], messages: [])
        #expect(throws: DataStoreError.self) {
            try store.saveGroupChat(wrongIntegrity, id: "chat-1")
        }

        let loadedGroups = store.loadGroups()
        #expect(loadedGroups.count == 1)
        let loaded = try #require(loadedGroups.first)
        #expect(loaded.name == "Taberna")
        #expect(loaded.members == ["Alice.png", "Bob.png"])
        #expect(loaded.activationStrategy == .pooled)
        #expect(loaded.generationMode == .append)
        #expect(loaded.allowSelfResponses == true)
        #expect(loaded.disabledMembers == ["Bob.png"])
        #expect(loaded.isFavorite == true)
        #expect(loaded.autoModeDelay == 7)
        #expect(loaded.raw["custom_plugin_flag"]?.stringValue == "keep-me")
        #expect(loaded.chatSize > 0)

        let listedChats = store.listGroupChats(group: loaded)
        #expect(listedChats.count == 2)

        let loadedChat1 = try store.loadGroupChat(id: "chat-1")
        #expect(loadedChat1.messages.count == 1)
        #expect(loadedChat1.messages[0].originalAvatar == "Alice.png")

        // Delete a single group chat and verify group updates.
        var mutableLoaded = loaded
        try store.deleteGroupChat(id: "chat-1", from: &mutableLoaded)
        #expect(mutableLoaded.chats == ["chat-2"])
        #expect(mutableLoaded.chatID == "chat-2")
        #expect(store.listGroupChats(group: mutableLoaded).map(\.fileName) == ["chat-2.jsonl"])

        // Legacy numeric group JSON coercion check.
        let legacyURL = store.directories.groups.appendingPathComponent("987654321.json")
        try store.writePrettyJSON([
            "id": .number(987654321),
            "name": .string("Legacy"),
            "members": .array([.string("Alice.png")]),
            "chat_id": .number(111),
            "chats": .array([.number(111)]),
        ], to: legacyURL)

        let allAfterLegacy = store.loadGroups()
        let legacy = try #require(allAfterLegacy.first(where: { $0.id == "987654321" }))
        #expect(legacy.chatID == "111")
        #expect(legacy.chats == ["111"])

        // Delete group with deleteChats: false vs true.
        try store.deleteGroup(id: "987654321", deleteChats: false)
        #expect(!store.fileExists(legacyURL))

        try store.deleteGroup(id: "1700000000100", deleteChats: true)
        #expect(!store.fileExists(store.directories.groupChats.appendingPathComponent("chat-2.jsonl")))
    }

    @Test func speakerSelectionNaturalMentionsTalkativenessAndSelfResponses() {
        let alice = makeCharacter(name: "Alice", avatar: "Alice.png", talkativeness: 0.9)
        let bob = makeCharacter(name: "Bob", avatar: "Bob.png", talkativeness: 0.0)
        let carol = makeCharacter(name: "Carol", avatar: "Carol.png", talkativeness: 1.0)
        let members = [alice, bob, carol]

        var group = TavernGroup(
            id: "g1",
            name: "Party",
            members: ["Alice.png", "Bob.png", "Carol.png"],
            activationStrategy: .natural,
            allowSelfResponses: false,
            disabledMembers: ["Carol.png"]
        )

        // Mentions trigger in order and skip muted Carol.
        let mentioned = GroupLibrary.selectNextSpeakers(
            group: group,
            members: members,
            chat: [],
            lastUserText: "Bob and Carol, ask Alice!",
            random: { 0.95 }
        )
        #expect(mentioned.map(\.avatar) == ["Bob.png", "Alice.png"])

        // Talkativeness triggers Alice (0.9 >= 0.5) and not Bob (0.0).
        let chatty = GroupLibrary.selectNextSpeakers(
            group: group,
            members: members,
            chat: [],
            lastUserText: "Good morning everyone",
            random: { 0.5 }
        )
        #expect(chatty.map(\.avatar) == ["Alice.png"])

        // Disallow self response after Alice just spoke (empty lastUserText).
        let aliceMsg = GroupLibrary.buildGroupMessage(from: alice, text: "I volunteer!")
        let afterAlice = GroupLibrary.selectNextSpeakers(
            group: group,
            members: members,
            chat: [aliceMsg],
            lastUserText: "",
            random: { 0.1 }
        )
        #expect(afterAlice.map(\.avatar) == ["Bob.png"])

        // Allow self response permits Alice to respond to herself.
        group.allowSelfResponses = true
        let selfAllowed = GroupLibrary.selectNextSpeakers(
            group: group,
            members: [alice, bob, carol],
            chat: [aliceMsg],
            lastUserText: "",
            random: { 0.1 }
        )
        #expect(selfAllowed.contains(where: { $0.avatar == "Alice.png" }))
    }

    @Test func speakerSelectionListManualAndPooled() {
        let alice = makeCharacter(name: "Alice", avatar: "Alice.png")
        let bob = makeCharacter(name: "Bob", avatar: "Bob.png")
        let carol = makeCharacter(name: "Carol", avatar: "Carol.png")
        let members = [alice, bob, carol]

        // List order skips disabled member and preserves order.
        var group = TavernGroup(
            id: "g2",
            name: "Ordered",
            members: ["Bob.png", "Carol.png", "Alice.png"],
            activationStrategy: .list,
            disabledMembers: ["Carol.png"]
        )
        let listSpeakers = GroupLibrary.selectNextSpeakers(group: group, members: members, chat: [], lastUserText: "Hi")
        #expect(listSpeakers.map(\.avatar) == ["Bob.png", "Alice.png"])

        // Manual returns empty on user input, 1 member when auto-triggered without user input.
        group.activationStrategy = .manual
        #expect(GroupLibrary.selectNextSpeakers(group: group, members: members, chat: [], lastUserText: "Hi").isEmpty)
        let manualAuto = GroupLibrary.selectNextSpeakers(group: group, members: members, chat: [], lastUserText: "", random: { 0.0 })
        #expect(manualAuto.map(\.avatar) == ["Bob.png"])

        // Pooled prioritizes members who have not spoken since last user turn.
        group.activationStrategy = .pooled
        let userMsg = ChatMessage(name: "User", isUser: true, text: "Round 1")
        let bobMsg = GroupLibrary.buildGroupMessage(from: bob, text: "Bob here")
        let pooledNext = GroupLibrary.selectNextSpeakers(
            group: group,
            members: members,
            chat: [userMsg, bobMsg],
            lastUserText: "",
            random: { 0.0 }
        )
        #expect(pooledNext.map(\.avatar) == ["Alice.png"])

        // Once both spoke after user, avoids repeating last speaker (Alice) when possible.
        let aliceMsg = GroupLibrary.buildGroupMessage(from: alice, text: "Alice here")
        let pooledWrap = GroupLibrary.selectNextSpeakers(
            group: group,
            members: members,
            chat: [userMsg, bobMsg, aliceMsg],
            lastUserText: "",
            random: { 0.9 }
        )
        #expect(pooledWrap.map(\.avatar) == ["Bob.png"])
    }

    @Test func generationCharacterSynthesisSwapAndJoinModes() {
        let alice = makeCharacter(
            name: "Alice",
            avatar: "Alice.png",
            description: "{{char}} wields a sword.",
            personality: "Brave",
            scenario: "Castle gate",
            examples: "{{user}}: Ready?\n{{char}}: Always.",
            firstMessage: "Halt, {{user}}!"
        )
        let bob = makeCharacter(
            name: "Bob",
            avatar: "Bob.png",
            description: "{{char}} casts spells.",
            personality: "Clever",
            scenario: "Tower library",
            examples: "<START>\n{{char}}: Watch this."
        )
        let carol = makeCharacter(
            name: "Carol",
            avatar: "Carol.png",
            description: "{{char}} hides in shadows."
        )
        let members = [alice, bob, carol]

        var group = TavernGroup(
            id: "g3",
            name: "Quest",
            members: ["Alice.png", "Bob.png", "Carol.png"],
            generationMode: .swap,
            disabledMembers: ["Carol.png"],
            generationModeJoinPrefix: "[<FIELDNAME> - {{char}}]: ",
            generationModeJoinSuffix: " [end]"
        )

        // Swap mode returns speaker untouched.
        let swapped = GroupLibrary.makeGenerationCharacter(for: alice, group: group, members: members)
        #expect(swapped.description == "{{char}} wields a sword.")

        // Append mode joins active members, replaces <FIELDNAME> and {{char}}, adds <START>, omits muted Carol.
        group.generationMode = .append
        let joinedExcludeMuted = GroupLibrary.makeGenerationCharacter(for: alice, group: group, members: members)
        #expect(joinedExcludeMuted.name == "Alice")
        #expect(joinedExcludeMuted.avatar == "Alice.png")
        #expect(joinedExcludeMuted.description == """
        [Description - Alice]: Alice wields a sword. [end]
        [Description - Bob]: Bob casts spells. [end]
        """)
        #expect(joinedExcludeMuted.personality == """
        [Personality - Alice]: Brave [end]
        [Personality - Bob]: Clever [end]
        """)
        #expect(joinedExcludeMuted.exampleMessages.contains("<START>\n{{user}}: Ready?\nAlice: Always."))
        #expect(!joinedExcludeMuted.description.contains("shadows"))

        // AppendIncludeDisabled includes muted Carol as well.
        group.generationMode = .appendIncludeDisabled
        let joinedAll = GroupLibrary.makeGenerationCharacter(for: alice, group: group, members: members)
        #expect(joinedAll.description.contains("[Description - Carol]: Carol hides in shadows. [end]"))

        // Group nudge formatting and member reordering helpers.
        let nudge = GroupLibrary.formatGroupNudge(speaker: bob, userName: "Hero")
        #expect(nudge == "[Write the next reply only as Bob.]")

        var reordered = group
        reordered.moveMembers(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        #expect(reordered.members == ["Carol.png", "Alice.png", "Bob.png"])

        let initialChat = GroupLibrary.newGroupChatFile(for: group, members: members, userName: "Hero")
        #expect(initialChat.messages.count == 1)
        #expect(initialChat.messages[0].text == "Halt, Hero!")
        #expect(initialChat.messages[0].originalAvatar == "Alice.png")
    }
}
