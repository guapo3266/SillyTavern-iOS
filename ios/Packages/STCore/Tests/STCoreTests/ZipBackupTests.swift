import Foundation
import Testing
@testable import STCore

@Suite("ZIP archive, full backup/restore, and chat backups browser")
struct ZipBackupTests {
    private func makeStore(now: Date = Date(timeIntervalSince1970: 1_762_689_600)) throws -> (DataStore, URL) {
        let root = try TestSupport.temporaryDirectory()
        let store = DataStore(
            root: root,
            now: { now },
            timeZone: TestSupport.utc
        )
        try store.directories.createMissing()
        return (store, root)
    }

    @Test func zipArchiveRoundTripsStoredAndDeflatedUTF8Entries() throws {
        let repeatedText = String(repeating: "SillyTavern native iOS backup line.\n", count: 80)
        let entries = [
            ZipEntry(path: "settings.json", data: Data(#"{"username":"María"}"#.utf8), modified: Date(timeIntervalSince1970: 1_762_689_600)),
            ZipEntry(path: "chats/María 🌸/Sesión 1.jsonl", data: Data(repeatedText.utf8), modified: Date(timeIntervalSince1970: 1_762_689_602)),
            ZipEntry(path: "empty.txt", data: Data(), modified: Date(timeIntervalSince1970: 1_762_689_604)),
            ZipEntry(path: "tiny.bin", data: Data([0x01, 0x02, 0x03]), modified: Date(timeIntervalSince1970: 1_762_689_606)),
        ]

        let storedZip = try ZipArchive.encode(entries, compress: false)
        let deflatedZip = try ZipArchive.encode(entries, compress: true)

        // Signature present; deflate shrinks compressible text where it exists.
        #expect(deflatedZip.starts(with: [0x50, 0x4B, 0x03, 0x04]))
        #if os(iOS) || os(macOS) || os(tvOS) || os(watchOS) || os(visionOS)
        #expect(deflatedZip.count < storedZip.count)
        #else
        #expect(deflatedZip == storedZip)
        #endif

        let decodedStored = try ZipArchive.decode(storedZip)
        let decodedDeflated = try ZipArchive.decode(deflatedZip)

        #expect(decodedStored.map(\.path) == entries.map(\.path))
        #expect(decodedDeflated.map(\.path) == entries.map(\.path))
        #expect(decodedStored.map(\.data) == entries.map(\.data))
        #expect(decodedDeflated.map(\.data) == entries.map(\.data))
        #expect(decodedDeflated[0].modified == Date(timeIntervalSince1970: 1_762_689_600))
    }

    @Test func zipArchiveRejectsUnsafePathsCorruptCRCAndInvalidArchives() throws {
        for badPath in ["../secret.txt", "a/../../secret.txt", "/etc/passwd", "\\Windows\\win.ini", "C:\\evil.txt", "a/./b"] {
            #expect(throws: ZipError.unsafePath(badPath)) {
                _ = try ZipArchive.encode([ZipEntry(path: badPath, data: Data("x".utf8))])
            }
        }

        // Flip a byte inside a stored payload to trigger CRC mismatch.
        var zip = try ZipArchive.encode([ZipEntry(path: "hello.txt", data: Data("hello world".utf8))], compress: false)
        let payloadOffset = 30 + "hello.txt".utf8.count
        zip[payloadOffset] ^= 0xFF
        #expect {
            _ = try ZipArchive.decode(zip)
        } throws: { error in
            if case ZipError.crcMismatch(entry: "hello.txt", _, _) = error {
                return true
            }
            return false
        }

        // Craft a raw central-directory entry containing `../evil.txt` to verify decode-side zip-slip protection.
        let unsafeBytes = try ZipArchive.encode([ZipEntry(path: "safe_name_len", data: Data("x".utf8))], compress: false)
        var tampered = Array(unsafeBytes)
        let needle = Array("safe_name_len".utf8)
        let replacement = Array("../evil_entry".utf8)
        precondition(replacement.count == needle.count)
        for index in 0...(tampered.count - needle.count) where Array(tampered[index..<(index + needle.count)]) == needle {
            tampered.replaceSubrange(index..<(index + needle.count), with: replacement)
        }
        #expect(throws: ZipError.unsafePath("../evil_entry")) {
            _ = try ZipArchive.decode(Data(tampered))
        }

        #expect(throws: ZipError.invalidArchive) {
            _ = try ZipArchive.decode(Data("not a zip".utf8))
        }
    }

    @Test func exportAndImportBackupZipMergeAndReplaceModes() throws {
        let (sourceStore, sourceRoot) = try makeStore()
        defer { try? FileManager.default.removeItem(at: sourceRoot) }

        let image = try Data(contentsOf: TestSupport.repositoryRoot.appendingPathComponent("public/img/ai4.png"))
        try sourceStore.saveSettings(["username": "Elena", "main_api": "openai"])
        let alice = try sourceStore.createCharacter(form: ["ch_name": "Alice", "first_mes": "Hi!"], image: image)
        try sourceStore.saveChat(
            ChatFile(messages: [ChatMessage(name: "Alice", isUser: false, text: "Hi!")]),
            avatar: alice.avatar,
            chat: "Session 1"
        )
        try sourceStore.saveWorld(["entries": ["0": ["uid": 0, "key": ["magic"]]]], named: "Eldoria")
        try sourceStore.save(["temp_openai": 0.8], named: "Story", in: .chatCompletionPresets)
        try sourceStore.save(["name": "Midnight"], named: "Midnight", in: .themes)
        _ = try sourceStore.saveBackground(image, named: "sky.png")
        try sourceStore.savePersonaAvatar(image, named: "elena.png", overwrite: false)
        try sourceStore.save(["id": "g1", "name": "Party"], named: "g1", in: .groups)

        // Verify nested `user/images` and `user/files` are packed only once (no duplicate ZIP entries).
        let userImage = sourceStore.directories.userImages.appendingPathComponent("pic.png")
        try image.write(to: userImage)
        let userFile = sourceStore.directories.files.appendingPathComponent("note.txt")
        try Data("hello".utf8).write(to: userFile)

        let zipData = try sourceStore.exportBackupZip()
        let zipEntries = try ZipArchive.decode(zipData)
        let paths = zipEntries.map(\.path)
        #expect(Set(paths).count == paths.count)
        #expect(paths.contains("settings.json"))
        #expect(paths.contains("user/images/pic.png"))
        #expect(paths.contains("user/files/note.txt"))

        // Merge into target store that already has `settings.json` and an existing extra world.
        let (targetStore, targetRoot) = try makeStore()
        defer { try? FileManager.default.removeItem(at: targetRoot) }

        try targetStore.saveSettings(["username": "LocalUser"])
        try targetStore.saveWorld(["entries": [:]], named: "LocalOnly")

        let mergeSummary = try targetStore.importBackupZip(zipData, replaceExisting: false)
        #expect(mergeSummary.skippedFiles == 1) // existing settings.json kept
        #expect(mergeSummary.settingsRestored == false)
        #expect(mergeSummary.characters == 1)
        #expect(mergeSummary.chats == 1)
        #expect(mergeSummary.worlds == 1)
        #expect(mergeSummary.presets == 1)
        #expect(mergeSummary.themes == 1)
        #expect(mergeSummary.backgrounds == 1)
        #expect(mergeSummary.personas == 1)
        #expect(mergeSummary.groups == 1)
        #expect(try targetStore.loadSettings()?["username"] == "LocalUser")
        #expect(targetStore.worldNames().sorted() == ["Eldoria", "LocalOnly"])
        #expect(targetStore.loadCharacters().characters.map(\.avatar) == ["Alice.png"])

        // Replace mode wipes local-only files and restores backup state exactly.
        let replaceSummary = try targetStore.importBackupZip(zipData, replaceExisting: true)
        #expect(replaceSummary.skippedFiles == 0)
        #expect(replaceSummary.settingsRestored == true)
        #expect(try targetStore.loadSettings()?["username"] == "Elena")
        #expect(targetStore.worldNames() == ["Eldoria"])
        #expect(targetStore.names(in: .chatCompletionPresets) == ["Story"])
        #expect(targetStore.names(in: .themes) == ["Midnight"])
        #expect(targetStore.backgroundNames() == ["sky.png"])
        #expect(targetStore.personaAvatarNames() == ["elena.png"])
        #expect(try String(contentsOf: targetStore.directories.files.appendingPathComponent("note.txt"), encoding: .utf8) == "hello")
    }

    @Test func replaceRefusesArchivesThatAreNotFullBackups() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try store.saveSettings(["username": "LocalUser"])
        try store.saveWorld(["entries": [:]], named: "LocalOnly")

        let empty = try ZipArchive.encode([], compress: true)
        let foreign = try ZipArchive.encode([ZipEntry(path: "photos/cat.jpg", data: Data([1, 2, 3]), modified: Date())], compress: true)
        let noSettings = try ZipArchive.encode([ZipEntry(path: "worlds/Other.json", data: Data("{}".utf8), modified: Date())], compress: true)
        let conflictingPaths = try ZipArchive.encode([
            ZipEntry(path: "settings.json", data: Data(#"{"username":"BackupUser"}"#.utf8)),
            ZipEntry(path: "characters/New.png", data: Data([1, 2, 3])),
            ZipEntry(path: "characters", data: Data([4]))
        ], compress: false)

        #expect(throws: ZipError.notABackup) { try store.importBackupZip(empty, replaceExisting: true) }
        #expect(throws: ZipError.notABackup) { try store.importBackupZip(foreign, replaceExisting: true) }
        #expect(throws: ZipError.incompleteBackup) { try store.importBackupZip(noSettings, replaceExisting: true) }
        #expect(throws: ZipError.conflictingPath("characters")) {
            try store.importBackupZip(conflictingPaths, replaceExisting: true)
        }

        // Nothing was touched.
        #expect(try store.loadSettings()?["username"] == "LocalUser")
        #expect(store.worldNames() == ["LocalOnly"])
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix(".re") }
        #expect(leftovers.isEmpty)
    }

    @Test func chatBackupsListLoadAndDelete() throws {
        let root = try TestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let storeEarly = DataStore(root: root, now: { Date(timeIntervalSince1970: 1_762_689_600) }, timeZone: TestSupport.utc)
        let storeLate = DataStore(root: root, now: { Date(timeIntervalSince1970: 1_762_689_660) }, timeZone: TestSupport.utc)
        try storeEarly.directories.createMissing()

        let anaEarly = ChatFile(messages: [ChatMessage(name: "Ana", isUser: false, text: "First")])
        let anaLate = ChatFile(messages: [
            ChatMessage(name: "Ana", isUser: false, text: "First"),
            ChatMessage(name: "User", isUser: true, text: "Latest"),
        ])
        let bobChat = ChatFile(messages: [ChatMessage(name: "Bob", isUser: false, text: "Hey")])

        try storeEarly.writeChatBackup(anaEarly.serialized(), avatar: "Ana.png")
        try storeLate.writeChatBackup(anaLate.serialized(), avatar: "Ana.png")
        try storeEarly.writeChatBackup(bobChat.serialized(), avatar: "Bob.png")

        // Ensure distinct mtimes so sort order is deterministic.
        let anaEarlyURL = storeEarly.directories.backups.appendingPathComponent("chat_ana_20251109-120000.jsonl")
        let anaLateURL = storeLate.directories.backups.appendingPathComponent("chat_ana_20251109-120100.jsonl")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000)], ofItemAtPath: anaEarlyURL.path)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 2_000)], ofItemAtPath: anaLateURL.path)

        let allBackups = storeLate.listChatBackups(avatar: nil)
        #expect(allBackups.count == 3)

        let anaBackups = storeLate.listChatBackups(avatar: "Ana.png")
        #expect(anaBackups.count == 2)
        #expect(anaBackups[0].fileName == "chat_ana_20251109-120100.jsonl")
        #expect(anaBackups[0].messageCount == 2)
        #expect(anaBackups[0].lastMessage == "Latest")
        #expect(anaBackups[0].backupKey == "ana")
        #expect(anaBackups[1].fileName == "chat_ana_20251109-120000.jsonl")

        let loaded = try storeLate.loadChatBackup(named: anaBackups[0].fileName)
        #expect(loaded == anaLate)

        try storeLate.deleteChatBackup(named: anaBackups[1].fileName)
        #expect(storeLate.listChatBackups(avatar: "Ana.png").count == 1)

        #expect(throws: DataStoreError.invalidName("../settings.json")) {
            _ = try storeLate.loadChatBackup(named: "../settings.json")
        }
        #expect(throws: DataStoreError.invalidName("other.jsonl")) {
            try storeLate.deleteChatBackup(named: "other.jsonl")
        }
    }
}
