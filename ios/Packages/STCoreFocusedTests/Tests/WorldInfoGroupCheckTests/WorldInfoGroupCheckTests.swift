import Foundation
import STCore
import Testing

/// Inclusion groups used as categories (`WorldInfoGroupCheck.swift`), checked
/// through the real scanner: how many entries reach the prompt before and
/// after «Quitar de esos grupos».
///
/// Every line starting with `[GROUPCHECK]` goes to the Codemagic log artifact.
@Suite("Inclusion groups used as categories", .serialized)
struct WorldInfoGroupCheckTests {
    static func log(_ line: String) {
        print("[GROUPCHECK] \(line)")
    }

    /// Repository root, from this file's path.
    static let root: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<6 {
            url.deleteLastPathComponent()
        }
        return url
    }()

    /// Scans one book as a character's lorebook, with SillyTavern's default
    /// settings (scan depth 2, recursion on, whole words) and a fixed roll, and
    /// returns the markers of the entries that reached the prompt.
    static func activated(_ book: WorldInfoBook, chat: [String] = [], markers: [String]) -> [String] {
        let settings = WorldInfoSettings(settings: [
            "world_info_depth": .number(2),
            "world_info_budget": .number(100),
            "world_info_recursive": .bool(true),
            "world_info_match_whole_words": .bool(true),
        ])
        let raw = book.serialized()
        let entries = WorldInfoLibrary.sortedEntries(
            settings: settings,
            characterWorlds: ["Libro"],
            chatWorld: nil,
            personaWorld: nil,
            load: { $0 == "Libro" ? raw : nil }
        )
        var context = WorldInfoScanContext(
            messages: chat,
            maxContext: 100_000,
            settings: settings,
            entries: entries,
            timedEffects: JSONObject(),
            countTokens: { ($0.utf16.count + 3) / 4 },
            evaluateMacros: { $0 },
            applyRegex: { text, _ in text }
        )
        context.random = { 0 }
        let (result, _) = WorldInfoScanner.scan(context)
        let text = result.before + "\n" + result.after
        return markers.filter { text.contains($0) }
    }

    /// Adds an entry whose content is a unique marker, and returns the marker.
    @discardableResult
    static func add(_ name: String, group: String, constant: Bool = false, keys: [String]? = nil,
                    to book: inout WorldInfoBook, configure: (inout WorldInfoEditableEntry) -> Void = { _ in }) -> String {
        var entry = book.createEntry()
        entry.comment = name
        entry.key = keys ?? [name]
        entry.content = "LORE[\(name)]"
        entry.constant = constant
        entry.group = group
        configure(&entry)
        book.updateEntry(entry)
        return entry.content
    }

    /// The shape of the user's Astolfo and Remielle books: constant entries
    /// filed by category, plus two groups with a single entry each.
    @Test func constantEntriesFiledByCategory() {
        var book = WorldInfoBook()
        var markers: [String] = []
        for name in ["Sieg", "Jeanne", "Mordred", "Chiron", "Fran", "Vlad", "Avicebron", "Karna", "Roland", "Bradamante", "Carlomagno", "Chaldea"] {
            markers.append(Self.add(name, group: "characters", constant: true, to: &book))
        }
        markers.append(Self.add("Trifas", group: "setting", constant: true, to: &book))
        markers.append(Self.add("Grial", group: "setting", constant: true, to: &book))
        markers.append(Self.add("Hipogrifo", group: "abilities", constant: true, to: &book))
        markers.append(Self.add("Luna", group: "behavior", constant: true, to: &book))

        let before = Self.activated(book, markers: markers)
        Self.log("constantes por categoría | antes: entran \(before.count) de \(markers.count) -> \(before.joined(separator: ", "))")
        let flagged = book.categoryLikeGroups
        Self.log("constantes por categoría | grupos marcados: \(flagged.sorted()), entradas marcadas: \(book.entriesInCategoryLikeGroups.count)")
        #expect(before.count == 4)
        #expect(flagged == ["characters", "setting"])
        #expect(book.entriesInCategoryLikeGroups.count == 14)

        let changed = book.removeCategoryLikeGroups()
        let after = Self.activated(book, markers: markers)
        Self.log("constantes por categoría | después de «Quitar de esos grupos»: cambiaron \(changed), entran \(after.count) de \(markers.count)")
        #expect(changed == 14)
        #expect(after.count == markers.count)
        #expect(book.categoryLikeGroups.isEmpty)
    }

    /// Keyword entries about different people in one group: with two of them
    /// named in the chat, only one gets in until the group goes.
    @Test func keywordEntriesFiledByCategory() {
        var book = WorldInfoBook()
        let markers = ["Demiurge", "Shalltear", "Cocytus"].map { Self.add($0, group: "people", to: &book) }
        let chat = ["Demiurge y Shalltear discutieron otra vez.", "¿Y Cocytus qué opina?"]

        let before = Self.activated(book, chat: chat, markers: markers)
        Self.log("claves por categoría | antes: entran \(before.count) de \(markers.count) -> \(before.joined(separator: ", "))")
        #expect(before.count == 1)
        #expect(book.categoryLikeGroups == ["people"])

        let changed = book.removeCategoryLikeGroups()
        let after = Self.activated(book, chat: chat, markers: markers)
        Self.log("claves por categoría | después: cambiaron \(changed), entran \(after.count) de \(markers.count)")
        #expect(changed == 3)
        #expect(after.count == 3)
    }

    /// Real alternatives share a trigger: one of them is meant to win, and the
    /// check leaves them alone.
    @Test func alternativesForTheSameMomentAreNotFlagged() {
        var book = WorldInfoBook()
        let markers = [
            Self.add("Sol", group: "clima", keys: ["clima", "sol"], to: &book),
            Self.add("Lluvia", group: "clima", keys: ["clima", "lluvia"], to: &book),
            Self.add("Niebla", group: "clima", keys: ["clima", "niebla"], to: &book),
        ]
        let active = Self.activated(book, chat: ["¿Cómo está el clima hoy?"], markers: markers)
        Self.log("alternativas | entran \(active.count) de \(markers.count) (se espera 1), grupos marcados: \(book.categoryLikeGroups.sorted())")
        #expect(active.count == 1)
        #expect(book.categoryLikeGroups.isEmpty)
        #expect(book.removeCategoryLikeGroups() == 0)
    }

    /// Priority, group scoring and custom weights mean the author wants the group.
    @Test func deliberateGroupsAreNotFlagged() {
        var book = WorldInfoBook()
        Self.add("Taberna", group: "lugar", to: &book) { $0.groupOverride = true }
        Self.add("Castillo", group: "lugar", to: &book)
        Self.add("Duelo", group: "pelea", to: &book) { $0.useGroupScoring = true }
        Self.add("Asedio", group: "pelea", to: &book)
        Self.add("Tormenta", group: "evento", to: &book) { $0.groupWeight = 70 }
        Self.add("Niebla", group: "evento", to: &book) { $0.groupWeight = 30 }
        Self.log("usos deliberados | grupos marcados: \(book.categoryLikeGroups.sorted()) (se espera ninguno)")
        #expect(book.categoryLikeGroups.isEmpty)
    }

    /// An entry in two groups loses only the category one.
    @Test func otherGroupsOfAnEntryStay() {
        var book = WorldInfoBook()
        Self.add("Ainz", group: "characters", constant: true, to: &book)
        Self.add("Albedo", group: "characters, guardianes", constant: true, to: &book)
        let changed = book.removeCategoryLikeGroups()
        let groups = book.entries.map { "\($0.comment)=«\($0.group)»" }
        Self.log("varios grupos | cambiaron \(changed): \(groups.joined(separator: ", "))")
        #expect(changed == 2)
        #expect(book.entries.first { $0.comment == "Albedo" }?.group == "guardianes")
        #expect(book.entries.first { $0.comment == "Ainz" }?.group == "")
    }

    /// SillyTavern's own lorebooks: the bundled Eldoria and the worlds of the
    /// golden World Info scenarios. The «inclusion groups» scenario uses groups
    /// on purpose (weights, priority, scoring), so nothing there may be flagged.
    @Test func sillyTavernsOwnLorebooks() throws {
        let eldoria = try JSON.parse(Data(contentsOf: Self.root.appendingPathComponent("default/content/Eldoria.json")))
        let eldoriaBook = WorldInfoBook(raw: eldoria.objectValue ?? JSONObject())
        Self.log("Eldoria (contenido de ST) | entradas \(eldoriaBook.entries.count), grupos marcados: \(eldoriaBook.categoryLikeGroups.sorted())")
        #expect(eldoriaBook.categoryLikeGroups.isEmpty)

        let fixture = Self.root.appendingPathComponent("ios/Packages/STCore/Tests/STCoreTests/Fixtures/world-info.json")
        let scenarios = try JSON.parse(Data(contentsOf: fixture))["scenarios"]?.arrayValue ?? []
        // Every scenario names its books «Global», «Seraphina Lore»…: look at
        // each scenario's books, not each name once.
        var withGroups = 0
        for scenario in scenarios {
            let scenarioName = scenario["name"]?.stringValue ?? "?"
            for (name, world) in scenario["worlds"]?.objectValue?.entries ?? [] {
                let book = WorldInfoBook(raw: world.objectValue ?? JSONObject())
                let groups = Set(book.entries.flatMap(WorldInfoBook.inclusionGroups(of:)))
                guard !groups.isEmpty else { continue }
                withGroups += 1
                let flagged = book.categoryLikeGroups
                Self.log("golden «\(scenarioName)» / «\(name)» | grupos: \(groups.sorted()), marcados: \(flagged.sorted())")
                #expect(flagged.isEmpty, "\(scenarioName) / \(name)")
            }
        }
        Self.log("golden | libros con grupos revisados: \(withGroups)")
        #expect(withGroups >= 1)
    }
}
