import Foundation
import Testing
@testable import STCore

@Suite("Chat attachments, branching, search, and transcript export")
struct ChatToolsTests {
    @Test func saveChatImageAndLoadInlineImageReadsPNGDimensionsAndRejectsTraversal() throws {
        let root = try TestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DataStore(root: root)
        try store.directories.createMissing()

        let png = try Data(contentsOf: TestSupport.defaultContent.appendingPathComponent("user-default.png"))
        let firstPath = try store.saveChatImage(png, fileName: "shot.png", characterFolder: "Seraphina")
        let secondPath = try store.saveChatImage(png, fileName: "shot.png", characterFolder: "Seraphina")

        #expect(firstPath == "user/images/Seraphina/shot.png")
        #expect(secondPath == "user/images/Seraphina/shot-1.png")

        let inline = try #require(store.loadInlineImage(path: firstPath))
        #expect(inline.dataURL.hasPrefix("data:image/png;base64,"))
        #expect((inline.width ?? 0) > 0)
        #expect((inline.height ?? 0) > 0)

        let leadingSlash = try #require(store.loadInlineImage(path: "/" + firstPath))
        #expect(leadingSlash.dataURL == inline.dataURL)

        let relativeToImages = try #require(store.loadInlineImage(path: "Seraphina/shot.png"))
        #expect(relativeToImages.dataURL == inline.dataURL)

        try store.saveSettings(["secret": "do-not-read"])
        #expect(store.loadInlineImage(path: "settings.json") == nil)
        #expect(store.loadInlineImage(path: "../settings.json") == nil)
        #expect(store.loadInlineImage(path: "user/images/../../settings.json") == nil)
    }

    @Test func saveUserFileAndMessageWithAttachmentsIntegrateWithPromptAssembler() throws {
        let root = try TestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DataStore(root: root)
        try store.directories.createMissing()

        let png = try Data(contentsOf: TestSupport.defaultContent.appendingPathComponent("user-default.png"))
        let attachments: [ChatAttachment] = [
            .image(data: png, mimeType: "image/png", fileName: "map.png", title: "World map"),
            .file(data: Data("Line 1\nLine 2".utf8), fileName: "notes.txt", textContent: "Line 1\nLine 2"),
        ]
        let stored = try store.storeAttachments(attachments, characterFolder: "Seraphina")
        #expect(stored.count == 2)

        let base = ChatMessage(name: "Alex", isUser: true, text: "Check these:")
        let attached = store.messageWithAttachments(base, attachments: stored)

        #expect(attached.text == "Check these:\n\nLine 1\nLine 2")
        #expect(attached.extra["image"]?.stringValue == "user/images/Seraphina/map.png")
        #expect(attached.extra["inline_image"] == true)
        #expect(attached.extra["media_index"] == 0)
        #expect(attached.extra["file"]?["name"] == "notes.txt")

        let extractedImages = ChatBranchAndSearch.messageImages(in: attached)
        #expect(extractedImages.count == 1)
        #expect(extractedImages[0].url == "user/images/Seraphina/map.png")
        #expect(extractedImages[0].title == "World map")

        let extractedFiles = ChatBranchAndSearch.messageFiles(in: attached)
        #expect(extractedFiles.count == 1)
        #expect(extractedFiles[0].name == "notes.txt")
        #expect(extractedFiles[0].text == "Line 1\nLine 2")

        let history = ChatHistoryFormatting.historyPrompts(
            from: [attached],
            namesBehavior: .default,
            isGroup: false,
            userName: "Alex"
        )
        #expect(history.count == 1)
        #expect(history[0].media == [ChatMediaItem(url: "user/images/Seraphina/map.png", type: "image")])

        var oai = ChatCompletionSettings.defaults
        oai["chat_completion_source"] = "custom"
        oai["media_inlining"] = true
        var environment = ChatCompletionEnvironment(
            settings: ChatCompletionSettings(oai),
            promptManager: PromptManagerState(settings: oai),
            counter: ChatMessageTokenCounter(tokenizer: nil, tiktokenRules: false)
        ) { text, _, _ in text ?? "" }
        environment.imageInlining = true
        environment.loadImage = { store.loadInlineImage(path: $0) }

        var input = ChatCompletionInput()
        input.messages = history
        let result = ChatCompletionAssembler(environment: environment).assemble(input)
        let userMessage = try #require(result.messages.last)
        let parts = try #require(userMessage["content"]?.arrayValue)
        #expect(parts.contains { $0["type"] == "image_url" })
    }

    @Test func createBranchSlicesMessagesAndSetsBookmarkLink() throws {
        let root = try TestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DataStore(root: root)
        try store.directories.createMissing()

        let m0 = ChatMessage(name: "Seraphina", isUser: false, text: "Hello!")
        let m1 = ChatMessage(name: "Alex", isUser: true, text: "Let's go left.")
        let m2 = ChatMessage(name: "Seraphina", isUser: false, text: "Right path.")
        let original = ChatFile(metadata: ["integrity": "orig-id", "note_prompt": "keep"], messages: [m0, m1, m2])

        let (branchName, branchFile, updatedSource) = ChatBranchAndSearch.createBranch(
            from: original,
            upToMessageIndex: 1,
            characterName: "Seraphina",
            sourceChatName: "Main Chat",
            existingNames: ["Main Chat", "Main Chat - Branch #1"]
        )

        #expect(branchName == "Main Chat - Branch #2")
        #expect(branchFile.messages.count == 2)
        #expect(branchFile.messages.map(\.text) == ["Hello!", "Let's go left."])
        #expect(branchFile.metadata["main_chat"] == "Main Chat")
        #expect(branchFile.metadata["note_prompt"] == "keep")
        #expect(branchFile.metadata["integrity"] != "orig-id")
        #expect(updatedSource.messages[1].extra["bookmark_link"] == .string(branchName))
        #expect(updatedSource.messages[1].extra["branches"] == [.string(branchName)])

        try store.saveChat(original, avatar: "Seraphina.png", chat: "Main Chat", force: true)
        let persisted = try store.createBranch(
            from: original,
            avatar: "Seraphina.png",
            sourceChatName: "Main Chat",
            upToMessageIndex: 1,
            characterName: "Seraphina"
        )
        let chats = store.listChats(avatar: "Seraphina.png").map(\.fileID)
        #expect(chats.contains(persisted.branchName))
        let loadedBranch = try store.loadChat(avatar: "Seraphina.png", chat: persisted.branchName)
        #expect(loadedBranch.messages.count == 2)
    }

    @Test func exportPlainTextJSONLImportRenameDeleteAndSearch() throws {
        let root = try TestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DataStore(root: root)
        try store.directories.createMissing()

        var hidden = ChatMessage(name: "System", isUser: false, text: "Hidden note")
        hidden.isSystem = true
        let m1 = ChatMessage(name: "Alex", isUser: true, text: "Where is the silver key?")
        let m2 = ChatMessage(name: "Seraphina", isUser: false, text: "In the library.\r\nLook behind the clock.")
        let chat = ChatFile(metadata: [:], messages: [hidden, m1, m2])

        let txt = ChatBranchAndSearch.exportPlainText(from: chat)
        #expect(!txt.contains("Hidden note"))
        #expect(txt == "Alex: Where is the silver key?\n\nSeraphina: In the library.\nLook behind the clock.\n\n")

        let jsonl = ChatBranchAndSearch.exportJSONL(from: chat)
        let importedID = try store.importChat(jsonl, avatar: "Seraphina.png", fileName: "Library Run.jsonl")
        #expect(importedID == "Library Run")

        let secondID = try store.importChat(jsonl, avatar: "Seraphina.png", fileName: "Library Run.jsonl")
        #expect(secondID == "Library Run 1")

        let hits = store.searchChats(avatar: "Seraphina.png", query: "silver key")
        #expect(hits.count == 2)
        #expect(hits.allSatisfy { $0.messageIndex == 1 && $0.senderName == "Alex" })

        let renamed = try store.renameChat(avatar: "Seraphina.png", from: secondID, to: "Clock Clue")
        #expect(renamed == "Clock Clue")
        #expect(store.listChats(avatar: "Seraphina.png").map(\.fileID).contains("Clock Clue"))

        try store.deleteChat(avatar: "Seraphina.png", chat: renamed)
        #expect(!store.listChats(avatar: "Seraphina.png").map(\.fileID).contains("Clock Clue"))

        #expect(throws: DataStoreError.invalidFile("bad.jsonl")) {
            _ = try store.importChat(Data("not json at all".utf8), avatar: "Seraphina.png", fileName: "bad.jsonl")
        }
    }
}
