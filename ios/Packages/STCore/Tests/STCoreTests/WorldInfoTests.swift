import Foundation
import Testing
@testable import STCore

/// Hands out a fixed sequence of "random" numbers and counts the calls.
final class FixedRandom: @unchecked Sendable {
    private let values: [Double]
    private(set) var calls = 0

    init(_ values: [Double]) {
        self.values = values
    }

    func next() -> Double {
        defer { calls += 1 }
        return values.isEmpty ? 0 : values[calls % values.count]
    }
}

@Suite("World Info scan matches SillyTavern")
struct WorldInfoTests {
    /// Scenarios run through world-info.js's checkWorldInfo by ios/Tools/golden/world-info.mjs.
    private static let fixture: JSONValue = {
        let url = TestSupport.fixtures.appendingPathComponent("world-info.json")
        return (try? JSON.parse(Data(contentsOf: url))) ?? .null
    }()

    /// JSON with object keys sorted, to compare values regardless of key order.
    private func canonical(_ value: JSONValue?) -> String {
        func sorted(_ value: JSONValue) -> JSONValue {
            switch value {
            case .object(let object):
                return .object(JSONObject(object.entries.sorted { $0.key < $1.key }.map { ($0.key, sorted($0.value)) }))
            case .array(let array):
                return .array(array.map(sorted))
            default:
                return value
            }
        }
        return JSON.stringify(sorted(value ?? .null))
    }

    @Test func scenariosFromSillyTavernsCode() {
        let scenarios = Self.fixture["scenarios"]?.arrayValue ?? []
        #expect(scenarios.count >= 20)
        for scenario in scenarios {
            check(scenario)
        }
    }

    private func check(_ scenario: JSONValue) {
        let name = scenario["name"]?.stringValue ?? ""
        let settingsJSON = scenario["settings"]?.objectValue ?? JSONObject()
        let settings = WorldInfoSettings(settings: settingsJSON)
        var macros: [String: String] = [:]
        for (key, value) in scenario["macros"]?.objectValue?.entries ?? [] {
            macros[key] = value.stringValue
        }
        let substitute: (String) -> String = { text in
            RegexHelper.replace(#"\{\{([a-zA-Z]+)\}\}"#, in: text) { groups in
                macros[groups[1] ?? ""] ?? (groups[0] ?? "")
            }
        }

        let worlds = scenario["worlds"]?.objectValue ?? JSONObject()
        let character = scenario["character"]
        let fileName = "Seraphina"
        var characterWorlds: [String] = []
        if let world = character?["world"]?.stringValue, !world.isEmpty {
            characterWorlds.append(world)
        }
        characterWorlds += settings.characterLore[fileName] ?? []
        let chatWorld = scenario["chatWorld"]?.stringValue
        let personaWorld = scenario["personaWorld"]?.stringValue
        let entries = WorldInfoLibrary.sortedEntries(
            settings: settings,
            characterWorlds: characterWorlds,
            chatWorld: chatWorld?.isEmpty == true ? nil : chatWorld,
            personaWorld: personaWorld?.isEmpty == true ? nil : personaWorld,
            load: { worlds[$0]?.objectValue }
        )

        let random = FixedRandom((scenario["random"]?.arrayValue ?? []).compactMap(\.doubleValue))
        var context = WorldInfoScanContext(
            messages: (scenario["chat"]?.arrayValue ?? []).compactMap(\.stringValue),
            maxContext: scenario["maxContext"]?.intValue ?? 4096,
            settings: settings,
            entries: entries,
            timedEffects: scenario["timedWorldInfo"]?.objectValue ?? JSONObject(),
            countTokens: { ($0.utf16.count + 3) / 4 },
            evaluateMacros: substitute,
            applyRegex: { text, _ in text }
        )
        context.isDryRun = scenario["isDryRun"]?.boolValue ?? false
        context.random = { random.next() }
        context.characterFileName = fileName
        context.characterTagIDs = character?["tags"]?.arrayValue?.compactMap(\.stringValue) ?? []
        let scan = scenario["globalScanData"]
        context.globalScanData.personaDescription = scan?["personaDescription"]?.stringValue ?? ""
        context.globalScanData.characterDescription = scan?["characterDescription"]?.stringValue ?? ""
        context.globalScanData.characterPersonality = scan?["characterPersonality"]?.stringValue ?? ""
        context.globalScanData.characterDepthPrompt = scan?["characterDepthPrompt"]?.stringValue ?? ""
        context.globalScanData.scenario = scan?["scenario"]?.stringValue ?? ""
        context.globalScanData.creatorNotes = scan?["creatorNotes"]?.stringValue ?? ""
        context.globalScanData.trigger = scan?["trigger"]?.stringValue ?? "normal"
        context.injectedPrompts = (scenario["extensionPrompts"]?.arrayValue ?? [])
            .filter { $0["scan"]?.boolValue ?? false }
            .map { substitute($0["value"]?.stringValue ?? "") }
            .filter { !$0.isEmpty }

        let (result, timedEffects) = WorldInfoScanner.scan(context)
        let expected = scenario["expected"]

        #expect(result.before == expected?["worldInfoBefore"]?.stringValue, "\(name): before")
        #expect(result.after == expected?["worldInfoAfter"]?.stringValue, "\(name): after")
        #expect(result.authorsNoteTop == expected?["ANBeforeEntries"]?.arrayValue?.compactMap(\.stringValue), "\(name): AN top")
        #expect(result.authorsNoteBottom == expected?["ANAfterEntries"]?.arrayValue?.compactMap(\.stringValue), "\(name): AN bottom")

        let examples: JSONValue = .array(result.exampleEntries.map { ["position": .number(Double($0.position)), "content": .string($0.content)] })
        #expect(canonical(examples) == canonical(expected?["EMEntries"]), "\(name): example entries")

        let depth: JSONValue = .array(result.depthEntries.map { entry in
            [
                "depth": entry.depth.map { JSONValue.number(Double($0)) } ?? JSONValue.null,
                "entries": .array(entry.entries.map(JSONValue.string)),
                "role": .number(Double(entry.role)),
            ]
        })
        #expect(canonical(depth) == canonical(expected?["WIDepthEntries"]), "\(name): depth entries")

        var outlets = JSONObject()
        for (key, values) in result.outlets {
            outlets[key] = .array(values.map(JSONValue.string))
        }
        #expect(canonical(.object(outlets)) == canonical(expected?["outletEntries"]), "\(name): outlets")

        let activated = result.activatedEntries.map(\.key)
        #expect(activated == expected?["activated"]?.arrayValue?.compactMap(\.stringValue), "\(name): activated \(activated)")
        #expect(canonical(.object(timedEffects)) == canonical(expected?["timedWorldInfo"]), "\(name): timed effects")
        #expect(random.calls == expected?["randomCalls"]?.intValue, "\(name): random calls")
    }
}
