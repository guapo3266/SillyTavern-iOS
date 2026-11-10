import Foundation
import Testing
@testable import STCore

@Suite("Character cards match SillyTavern")
struct CharacterCardTests {
    private let golden = TestSupport.goldenF1
    private let png = TestSupport.goldenF1.required("png")

    private func data(base64 key: String) -> Data {
        Data(base64Encoded: png.required(key).stringValue ?? "") ?? Data()
    }

    // MARK: PNG

    @Test func writeIsByteIdenticalToSillyTavern() throws {
        let written = try CharacterCardPNG.write(data(base64: "base"), cardJSON: png.required("cardForWrite").stringValue ?? "")
        #expect(written == data(base64: "written"))
    }

    @Test func readPrefersTheV3Chunk() throws {
        let written = data(base64: "written")
        let json = try CharacterCardPNG.read(written)
        let card = try JSON.parse(json)
        #expect(card["spec"] == "chara_card_v3")
        #expect(card["name"] == "Añá 😀")
    }

    @Test func readsTheBundledSeraphinaCard() throws {
        let url = TestSupport.defaultContent.appendingPathComponent("default_Seraphina.png")
        let expected = png.required("seraphinaRaw").stringValue
        #expect(try CharacterCardPNG.read(Data(contentsOf: url)) == expected)
        // The streaming reader that skips image data gives the same result.
        #expect(try CharacterCardPNG.read(fileAt: url) == expected)
    }

    @Test func otherChunksSurviveARewrite() throws {
        let rewritten = try CharacterCardPNG.write(data(base64: "base"), cardJSON: #"{"name":"X"}"#)
        let chunks = try PNGChunks.extract(rewritten)
        #expect(chunks.map(\.name) == ["IHDR", "tEXt", "IDAT", "tEXt", "tEXt", "IEND"])
        let comment = try PNGText.decode(chunks[1].data)
        #expect(comment.keyword == "Comment")
        #expect(comment.text == "keep me")
    }

    @Test func corruptedPNGsAreRejected() throws {
        var bytes = [UInt8](data(base64: "base"))
        bytes[40] ^= 0xFF // inside a chunk body
        #expect(throws: (any Error).self) {
            _ = try PNGChunks.extract(Data(bytes))
        }
        #expect(throws: PNGError.invalidSignature) {
            _ = try PNGChunks.extract(Data("not a png".utf8))
        }
        let truncated = data(base64: "base").prefix(30)
        #expect(throws: (any Error).self) {
            _ = try PNGChunks.extract(truncated)
        }
    }

    @Test func pngWithoutCardData() throws {
        let plain = PNGChunks.encode([
            PNGChunk(name: "IHDR", data: [0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0]),
            PNGChunk(name: "IEND", data: []),
        ])
        #expect(throws: PNGError.noCharacterData) {
            _ = try CharacterCardPNG.read(plain)
        }
    }

    // MARK: Normalization

    @Test func normalizationMatchesGetCharaCardV2() throws {
        let cases = golden.required("normalizeCases").arrayValue ?? []
        #expect(cases.count == 6)
        for testCase in cases {
            let input = testCase.required("input").objectValue ?? JSONObject()
            let expected = testCase.required("output")
            let actual = JSONValue.object(CharacterCardFormat.normalize(input, humanizedNow: TestSupport.fixedHumanized))
            #expect(actual == expected, "\(JSON.stringify(actual)) ≠ \(JSON.stringify(expected))")
        }
    }

    @Test func editorFormMatchesCharaFormatData() throws {
        let cases = golden.required("formCases").arrayValue ?? []
        #expect(cases.count == 3)
        for testCase in cases {
            let input = testCase.required("input").objectValue ?? JSONObject()
            let expected = testCase.required("output")
            let actual = JSONValue.object(CharacterCardFormat.formatData(input, humanizedNow: TestSupport.fixedHumanized))
            #expect(actual == expected, "\(JSON.stringify(actual)) ≠ \(JSON.stringify(expected))")
        }
    }

    @Test func validatorMatchesTavernCardValidator() {
        let cases = golden.required("validatorCases").arrayValue ?? []
        #expect(cases.count == 9)
        for testCase in cases {
            var validator = TavernCardValidator(card: testCase.required("input").objectValue ?? JSONObject())
            let version = validator.validate()
            let expectedVersion = testCase.required("version").intValue
            #expect(version == expectedVersion, "version for \(testCase.required("input"))")
            let expectedError = testCase.required("error").stringValue
            #expect(validator.lastValidationError == expectedError, "error for \(testCase.required("input"))")
        }
    }

    // MARK: Model

    @Test func characterAccessors() throws {
        let raw = png.required("seraphinaRaw").stringValue ?? ""
        let card = CharacterCardFormat.normalize(try JSON.parse(raw).objectValue!, humanizedNow: "now")
        let character = TavernCharacter(avatar: "Seraphina.png", card: card, rawJSON: raw)
        #expect(character.name == "Seraphina")
        #expect(!character.firstMessage.isEmpty)
        #expect(character.chatFolderName == "Seraphina")
        #expect(character.talkativeness == 0.5)
        #expect(character.depthPrompt.depth == 4)
        #expect(TavernCharacter.chatFolderName(forAvatar: "a.png.png") == "a.png")
    }

    @Test func importOfV1JSON() throws {
        let v1: JSONObject = [
            "name": "Old/Name", "description": "d", "first_mes": "hi", "creator_notes": "Creator's notes go here. Real notes",
            "tags": "t1, t2",
        ]
        let card = try #require(CharacterImport.prepare(v1, isPNG: false, humanizedNow: "H", nowISO: "2026-01-01T00:00:00.000Z"))
        #expect(card["name"] == "OldName")
        #expect(card.value(atPath: "data.creator_notes") == " Real notes")
        #expect(card["tags"] == ["t1", "t2"])
        #expect(card["chat"] == "OldName - H")
        #expect(card["create_date"] == "2026-01-01T00:00:00.000Z")
        #expect(card["spec"] == "chara_card_v2")
    }

    @Test func importOfV2ClearsPrivateFields() throws {
        let v2: JSONObject = [
            "spec": "chara_card_v2", "spec_version": "2.0", "fav": true, "chat": "private",
            "data": ["name": "Shared?", "extensions": ["fav": true]],
        ]
        let card = try #require(CharacterImport.prepare(v2, isPNG: true, humanizedNow: "H", nowISO: "D"))
        #expect(card["name"] == "Shared")
        #expect(card["fav"] == false)
        #expect(card["chat"] == "Shared - H")
        #expect(CharacterImport.prepare(["random": 1], isPNG: false, humanizedNow: "H", nowISO: "D") == nil)
    }

    @Test func worldInfoToCharacterBook() {
        let entries: JSONObject = [
            "1": ["uid": 1, "key": ["b"], "content": "B", "order": 100, "position": 1, "disable": true],
            "0": ["uid": 0, "key": ["a"], "content": "A", "order": 50, "position": 0, "extensions": ["custom": 1]],
        ]
        let book = WorldInfoConversion.characterBook(name: "Book", entries: entries)
        let converted = book["entries"]?.arrayValue ?? []
        #expect(converted.count == 2)
        #expect(converted[0]["id"] == 0) // JavaScript visits index keys in numeric order
        #expect(converted[0]["position"] == "before_char")
        #expect(converted[0]["enabled"] == true)
        #expect(converted[0]["extensions"]?["custom"] == 1)
        #expect(converted[0]["extensions"]?["depth"] == 4)
        #expect(converted[1]["enabled"] == false)
        #expect(converted[1]["position"] == "after_char")
        #expect(book["name"] == "Book")
    }
}
