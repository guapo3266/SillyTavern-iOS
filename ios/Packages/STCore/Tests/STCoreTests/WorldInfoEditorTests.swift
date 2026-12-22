import Foundation
import Testing
@testable import STCore

@Suite("World Info editor")
struct WorldInfoEditorTests {
    @Test func bookCreationDefaultsAndEntryLifecycle() throws {
        var book = WorldInfoBook()
        #expect(book.entries.isEmpty)
        #expect(book.serialized()["entries"]?.objectValue?.isEmpty == true)

        let first = book.createEntry()
        #expect(first.uid == 0)
        #expect(first.displayIndex == 0)

        // Verify SillyTavern's defaultWorldInfoEntry fields on creation.
        #expect(first.key == [])
        #expect(first.keysecondary == [])
        #expect(first.comment == "")
        #expect(first.content == "")
        #expect(first.constant == false)
        #expect(first.vectorized == false)
        #expect(first.selective == true)
        #expect(first.selectiveLogic == 0)
        #expect(first.addMemo == true)
        #expect(first.order == 100)
        #expect(first.position == 0)
        #expect(first.disable == false)
        #expect(first.excludeRecursion == false)
        #expect(first.preventRecursion == false)
        #expect(first.delayUntilRecursion == false)
        #expect(first.probability == 100)
        #expect(first.useProbability == true)
        #expect(first.depth == 4)
        #expect(first.group == "")
        #expect(first.groupOverride == false)
        #expect(first.groupWeight == 100)
        #expect(first.raw["scanDepth"] == .null)
        #expect(first.raw["caseSensitive"] == .null)
        #expect(first.raw["matchWholeWords"] == .null)
        #expect(first.raw["useGroupScoring"] == .null)
        #expect(first.automationId == "")
        #expect(first.raw["role"] == .null)
        #expect(first.sticky == 0)
        #expect(first.cooldown == 0)
        #expect(first.delay == 0)
        #expect(first.triggers == [])
        #expect(first.outletName == "")

        var second = book.createEntry { entry in
            entry.key = ["eldoria", "forest"]
            entry.comment = "Eldoria"
            entry.content = "Ancient woodland"
            entry.position = WorldInfoPosition.atDepth.rawValue
            entry.depth = 2
            entry.role = 1
            entry.caseSensitive = true
            entry.triggers = ["normal", "continue"]
            entry.characterFilter = WorldInfoCharacterFilter(isExclude: true, names: ["Seraphina"], tags: ["t1"])
        }
        #expect(second.uid == 1)
        #expect(second.displayIndex == 1)

        // Update entry.
        second.content = "Updated woodland"
        second.delayUntilRecursionLevel = 3
        let updatedSecond = book.updateEntry(second)
        #expect(updatedSecond)
        #expect(book.entry(uid: 1)?.content == "Updated woodland")
        #expect(book.entry(uid: 1)?.delayUntilRecursion == true)
        #expect(book.entry(uid: 1)?.delayUntilRecursionLevel == 3)
        #expect(book.entry(uid: 1)?.characterFilter == WorldInfoCharacterFilter(isExclude: true, names: ["Seraphina"], tags: ["t1"]))

        // Duplicate entry gets next uid & displayIndex while copying fields.
        let duplicate = book.duplicateEntry(uid: 1)
        let duplicated = try #require(duplicate)
        #expect(duplicated.uid == 2)
        #expect(duplicated.displayIndex == 2)
        #expect(duplicated.comment == "Eldoria")
        #expect(duplicated.content == "Updated woodland")
        #expect(duplicated.key == ["eldoria", "forest"])

        // Delete middle entry; next entry increments without reusing deleted uid.
        let deletedSecond = book.deleteEntry(uid: 1)
        #expect(deletedSecond)
        #expect(book.entry(uid: 1) == nil)
        let updatedDeleted = book.updateEntry(second)
        #expect(!updatedDeleted)
        #expect(book.entries.map(\.uid) == [0, 2])

        let third = book.createEntry()
        #expect(third.uid == 3)
        #expect(third.displayIndex == 3)

        // Reorder and move entries.
        book.moveEntries(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        #expect(book.entries.map(\.uid) == [3, 0, 2])
        #expect(book.entries.map(\.displayIndex) == [0, 1, 2])

        book.reorderEntries(uids: [2, 3, 0])
        #expect(book.entries.map(\.uid) == [2, 3, 0])

        // Serialize back to JSONObject keyed by String(uid).
        let serialized = book.serialized()
        let entriesObj = try #require(serialized["entries"]?.objectValue)
        #expect(Set(entriesObj.keys) == ["0", "2", "3"])
        #expect(entriesObj["2"]?["content"] == "Updated woodland")
    }

    @Test func preservesUnknownTopLevelAndEntryFieldsAndRoundTripsOnDisk() throws {
        let root = try TestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DataStore(root: root)
        try store.directories.createMissing()

        let initial: JSONObject = [
            "name": "Custom Lore",
            "originalData": ["name": "Embedded", "entries": []],
            "customTopLevel": ["version": 7, "flag": true],
            "entries": [
                "4": [
                    "uid": 4,
                    "displayIndex": 0,
                    "key": ["dragon"],
                    "comment": "Dragon",
                    "content": "Fire-breathing beast",
                    "position": 0,
                    "unknownEntryField": ["nested": "keep-me"],
                ],
            ],
        ]
        try store.saveWorld(initial, named: "Myth")

        var book = WorldInfoBook(raw: try store.loadWorld(named: "Myth"))
        var entry = try #require(book.entry(uid: 4))
        entry.order = 250
        let updatedEntry = book.updateEntry(entry)
        #expect(updatedEntry)

        let duplicate = book.duplicateEntry(uid: 4)
        let dup = try #require(duplicate)
        #expect(dup.uid == 5)
        #expect(dup.raw["unknownEntryField"]?["nested"] == "keep-me")

        try store.saveWorld(book.serialized(), named: "Myth")
        let reloaded = try store.loadWorld(named: "Myth")

        #expect(reloaded["customTopLevel"]?["version"] == 7)
        #expect(reloaded["customTopLevel"]?["flag"] == true)
        #expect(reloaded["originalData"]?["name"] == "Embedded")
        #expect(reloaded["entries"]?["4"]?["unknownEntryField"]?["nested"] == "keep-me")
        #expect(reloaded["entries"]?["4"]?["order"] == 250)
        #expect(reloaded["entries"]?["5"]?["unknownEntryField"]?["nested"] == "keep-me")

        // Verify edited book scans cleanly with WorldInfoLibrary + WorldInfoScanner.
        var wiSettings = WorldInfoSettings()
        wiSettings.globalSelect = ["Myth"]
        let sorted = WorldInfoLibrary.sortedEntries(
            settings: wiSettings,
            characterWorlds: [],
            chatWorld: nil,
            personaWorld: nil
        ) { name in
            try? store.loadWorld(named: name)
        }
        let scanContext = WorldInfoScanContext(
            messages: ["Watch out for the dragon!"],
            maxContext: 4096,
            settings: wiSettings,
            entries: sorted,
            timedEffects: JSONObject(),
            countTokens: { $0.count },
            evaluateMacros: { $0 },
            applyRegex: { text, _ in text }
        )
        let (result, _) = WorldInfoScanner.scan(scanContext)
        #expect(result.before.contains("Fire-breathing beast"))
    }

    @Test func keywordSplittingAndImports() throws {
        let parsed = WorldInfoBook.splitKeywords(#"eldoria, /shadow\s+fang,forest/gi, /a\/b,c/, glade"#)
        #expect(parsed == ["eldoria", #"/shadow\s+fang,forest/gi"#, #"/a\/b,c/"#, "glade"])

        let bookJSON = Data(#"{"entries":[{"id":10,"keys":["knight"],"content":"Sir Lancelot","enabled":true,"insertion_order":42,"position":"before_char"}]}"#.utf8)
        let importedBook = try WorldInfoBook.importData(bookJSON)
        #expect(importedBook.entries.count == 1)
        #expect(importedBook.entries.first?.uid == 10)
        #expect(importedBook.entries.first?.key == ["knight"])
        #expect(importedBook.entries.first?.content == "Sir Lancelot")
        #expect(importedBook.entries.first?.order == 42)
        #expect(importedBook.entries.first?.disable == false)

        #expect(throws: DataStoreError.invalidFile("World Info")) {
            try WorldInfoBook.importData(Data(#"{"notAWorld":true}"#.utf8))
        }
    }

    @Test func settingsEditorMutationsAndPreservation() throws {
        var settings: JSONObject = [
            "main_api": "openai",
            "world_info_settings": [
                "world_info_overflow_alert": true,
                "world_info": [
                    "globalSelect": ["OldBook"],
                    "charLore": [
                        ["name": "OtherChar", "extraBooks": ["KeepBook"], "customKey": "preserved"],
                    ],
                ],
            ],
        ]

        // Mutate globalSelect.
        WorldInfoSettingsEditor.setGlobalSelect(["Eldoria", "Lore2", "Eldoria", ""], in: &settings)
        #expect(WorldInfoSettings(settings: settings).globalSelect == ["Eldoria", "Lore2"])
        WorldInfoSettingsEditor.toggleGlobalBook("Lore2", in: &settings)
        #expect(WorldInfoSettings(settings: settings).globalSelect == ["Eldoria"])

        // Mutate charLore.
        WorldInfoSettingsEditor.setExtraBooks(["BookA", "BookB"], forCharacterFile: "default_Seraphina", in: &settings)
        WorldInfoSettingsEditor.toggleExtraBook("BookC", forCharacterFile: "default_Seraphina", in: &settings)
        let wiAfterExtra = WorldInfoSettings(settings: settings)
        #expect(wiAfterExtra.characterLore["default_Seraphina"] == ["BookA", "BookB", "BookC"])
        #expect(wiAfterExtra.characterLore["OtherChar"] == ["KeepBook"])

        // Unknown field on OtherChar survives.
        let charLoreArray = try #require(settings["world_info_settings"]?["world_info"]?["charLore"]?.arrayValue)
        #expect(charLoreArray.first?["customKey"] == "preserved")

        // Rename book updates both globalSelect and charLore.
        WorldInfoSettingsEditor.renameBookReferences(from: "Eldoria", to: "NewEldoria", in: &settings)
        WorldInfoSettingsEditor.renameBookReferences(from: "BookB", to: "BookB2", in: &settings)
        let wiAfterRename = WorldInfoSettings(settings: settings)
        #expect(wiAfterRename.globalSelect == ["NewEldoria"])
        #expect(wiAfterRename.characterLore["default_Seraphina"] == ["BookA", "BookB2", "BookC"])

        // Removing all extra books for a character deletes its charLore item cleanly.
        WorldInfoSettingsEditor.setExtraBooks([], forCharacterFile: "default_Seraphina", in: &settings)
        #expect(WorldInfoSettings(settings: settings).characterLore["default_Seraphina"] == nil)
        #expect(settings["world_info_settings"]?["world_info"]?["charLore"]?.arrayValue?.count == 1)

        // Removing a deleted book strips references from globalSelect and charLore.
        WorldInfoSettingsEditor.removeBookReferences(named: "KeepBook", in: &settings)
        #expect(settings["world_info_settings"]?["world_info"]?["charLore"]?.arrayValue?.isEmpty == true)

        // Mutate all 12 scan parameters.
        var scan = WorldInfoSettings()
        scan.depth = 6
        scan.budget = 40
        scan.budgetCap = 2048
        scan.minActivations = 2
        scan.minActivationsDepthMax = 12
        scan.maxRecursionSteps = 4
        scan.includeNames = false
        scan.recursive = true
        scan.caseSensitive = true
        scan.matchWholeWords = true
        scan.useGroupScoring = true
        scan.characterStrategy = 2

        WorldInfoSettingsEditor.applyScanSettings(scan, to: &settings)
        let reloaded = WorldInfoSettings(settings: settings)
        #expect(reloaded.depth == 6)
        #expect(reloaded.budget == 40)
        #expect(reloaded.budgetCap == 2048)
        #expect(reloaded.minActivations == 2)
        #expect(reloaded.minActivationsDepthMax == 12)
        #expect(reloaded.maxRecursionSteps == 4)
        #expect(reloaded.includeNames == false)
        #expect(reloaded.recursive == true)
        #expect(reloaded.caseSensitive == true)
        #expect(reloaded.matchWholeWords == true)
        #expect(reloaded.useGroupScoring == true)
        #expect(reloaded.characterStrategy == 2)

        // Preserves unrelated root and world_info_settings keys.
        #expect(settings["main_api"] == "openai")
        #expect(settings["world_info_settings"]?["world_info_overflow_alert"] == true)
    }

    @Test func flagsInclusionGroupsUsedAsCategories() {
        var book = WorldInfoBook()
        func add(_ keys: [String], group: String, constant: Bool = false, configure: (inout WorldInfoEditableEntry) -> Void = { _ in }) -> Int {
            var entry = book.createEntry()
            entry.key = keys
            entry.group = group
            entry.constant = constant
            configure(&entry)
            book.updateEntry(entry)
            return entry.uid
        }
        // A shared lorebook that labels entries by category: constant entries
        // and entries about different people in the same group.
        let ainz = add(["Ainz"], group: "characters", constant: true)
        let tabula = add(["Tabula"], group: "characters", constant: true)
        let demiurge = add(["Demiurge"], group: "people")
        let shalltear = add(["Shalltear"], group: "people, nazarick")
        // Real alternatives: same trigger, one of them should win.
        let sunny = add(["weather", "sun"], group: "weather")
        let rainy = add(["weather", "rain"], group: "weather")
        // Deliberate uses: priority or group scoring.
        let first = add(["tavern"], group: "place") { $0.groupOverride = true }
        let second = add(["castle"], group: "place")
        let scoredA = add(["duel"], group: "fight") { $0.useGroupScoring = true }
        let scoredB = add(["siege"], group: "fight")
        let weightedA = add(["storm"], group: "event") { $0.groupWeight = 70 }
        let weightedB = add(["fog"], group: "event") { $0.groupWeight = 30 }
        // A group with a single entry loses nothing.
        let alone = add(["Cocytus"], group: "solo", constant: true)
        // Disabled entries don't take part.
        _ = add(["Mare"], group: "twins")
        _ = add(["Aura"], group: "twins") { $0.disable = true }

        #expect(book.categoryLikeGroups == ["characters", "people"])
        #expect(book.entriesInCategoryLikeGroups == [ainz, tabula, demiurge, shalltear])

        #expect(book.removeCategoryLikeGroups() == 4)
        #expect(book.categoryLikeGroups.isEmpty)
        #expect(book.entry(uid: ainz)?.group == "")
        #expect(book.entry(uid: demiurge)?.group == "")
        // Other groups of the same entry stay.
        #expect(book.entry(uid: shalltear)?.group == "nazarick")
        for uid in [sunny, rainy] { #expect(book.entry(uid: uid)?.group == "weather") }
        for uid in [first, second] { #expect(book.entry(uid: uid)?.group == "place") }
        for uid in [scoredA, scoredB] { #expect(book.entry(uid: uid)?.group == "fight") }
        for uid in [weightedA, weightedB] { #expect(book.entry(uid: uid)?.group == "event") }
        #expect(book.entry(uid: alone)?.group == "solo")
        #expect(book.removeCategoryLikeGroups() == 0)
    }
}
