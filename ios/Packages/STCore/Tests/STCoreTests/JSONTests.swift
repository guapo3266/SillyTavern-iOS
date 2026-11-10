import Foundation
import Testing
@testable import STCore

@Suite("JSON matches JavaScript")
struct JSONTests {
    private var cases: [JSONValue] {
        TestSupport.goldenF1.required("json").arrayValue ?? []
    }

    @Test func goldenCasesRoundTripLikeJSONStringify() throws {
        #expect(cases.count > 40)
        for testCase in cases {
            let source = testCase.required("source").stringValue ?? ""
            let value = try JSON.parse(source)
            #expect(JSON.stringify(value) == testCase.required("compact").stringValue, "compact output of \(source)")
            #expect(JSON.stringify(value, indent: 4) == testCase.required("pretty").stringValue, "pretty output of \(source)")
        }
    }

    @Test func rejectsWhatJSONParseRejects() {
        let invalid = TestSupport.goldenF1.required("invalidJson").arrayValue ?? []
        #expect(invalid.count > 20)
        for sample in invalid {
            let source = sample.stringValue ?? ""
            #expect(throws: (any Error).self, "accepted \(source)") {
                _ = try JSON.parse(source)
            }
        }
    }

    @Test func keyOrderFollowsJavaScript() throws {
        let value = try JSON.parse(#"{"b":1,"a":2,"10":3,"2":4}"#)
        #expect(value.objectValue?.keys == ["2", "10", "b", "a"])

        var object = value.objectValue!
        object["b"] = 9 // existing key keeps its place
        object["c"] = 3 // new key goes last
        object["1"] = 0 // index keys sort first
        #expect(object.keys == ["1", "2", "10", "b", "a", "c"])
        object["a"] = nil
        #expect(object.keys == ["1", "2", "10", "b", "c"])
    }

    @Test func dottedPaths() {
        var object: JSONObject = ["data": ["name": "x"], "flat": "text"]
        #expect(object.value(atPath: "data.name") == "x")
        #expect(object.value(atPath: "data.missing") == nil)
        #expect(object.value(atPath: "flat.length") == nil)

        object.setValue(4, atPath: "data.extensions.depth_prompt.depth")
        #expect(object.value(atPath: "data.extensions.depth_prompt.depth") == 4)
        #expect(object["data"]?.objectValue?.keys == ["name", "extensions"])

        object.setValue(1, atPath: "flat.inner") // a non-object in the way becomes an object
        #expect(object.value(atPath: "flat.inner") == 1)

        #expect(object.removeValue(atPath: "data.name") == "x")
        #expect(object.value(atPath: "data.name") == nil)
    }

    @Test func javaScriptConversions() {
        #expect(JSONValue.string("").isTruthy == false)
        #expect(JSONValue.number(0).isTruthy == false)
        #expect(JSONValue.number(.nan).isTruthy == false)
        #expect(JSONValue.array([]).isTruthy == true)
        #expect(JSONValue.object(JSONObject()).isTruthy == true)

        #expect(JSONValue.string(" 12 ").jsNumber == 12)
        #expect(JSONValue.string("").jsNumber == 0)
        #expect(JSONValue.string("0x10").jsNumber == 16)
        #expect(JSONValue.string("1e3").jsNumber == 1000)
        #expect(JSONValue.string(".5").jsNumber == 0.5)
        #expect(JSONValue.string("5.").jsNumber == 5)
        #expect(JSONValue.string("12px").jsNumber.isNaN)
        #expect(JSONValue.null.jsNumber == 0)
        #expect(Optional<JSONValue>.none.jsNumber.isNaN)

        #expect(JSONValue.array([1, .null, "a"]).jsString == "1,,a")
        #expect(JSONValue.number(0.1).jsString == "0.1")
        #expect(Optional<JSONValue>.none.jsString == "undefined")

        #expect(JSONValue.string("true").looselyEquals("true"))
        #expect(!JSONValue.bool(true).looselyEquals("true"))
        #expect(JSONValue.array(["true"]).looselyEquals("true"))
    }

    @Test func toFixedRoundsLikeJavaScript() {
        #expect(JSNumberFormat.toFixed(1.125, fractionDigits: 2) == "1.13")
        #expect(JSNumberFormat.toFixed(1.005, fractionDigits: 2) == "1.00")
        #expect(JSNumberFormat.toFixed(0.5, fractionDigits: 0) == "1")
        #expect(JSNumberFormat.toFixed(2.5, fractionDigits: 0) == "3")
        #expect(JSNumberFormat.toFixed(123_456_789.0 / 1_048_576.0, fractionDigits: 2) == "117.74")
        #expect(JSNumberFormat.toFixed(0.001, fractionDigits: 2) == "0.00")
        #expect(JSNumberFormat.toFixed(-1.5, fractionDigits: 0) == "-2")
    }

    @Test func jsonLines() {
        let data = Data("{\"a\":1}\n\nnot json\r\n[2]\n".utf8)
        let lines = JSON.parseLines(data)
        #expect(lines.count == 5)
        #expect(lines[0] == ["a": 1])
        #expect(lines[1] == nil)
        #expect(lines[2] == nil)
        #expect(lines[3] == [2])
        #expect(lines[4] == nil)
    }

    @Test func byteOrderMarkIsSkipped() throws {
        #expect(try JSON.parse(Data([0xEF, 0xBB, 0xBF] + Array("{\"x\":true}".utf8))) == ["x": true])
    }

    @Test func deepNestingIsRefusedInsteadOfCrashing() {
        let deep = String(repeating: "[", count: 5000) + String(repeating: "]", count: 5000)
        #expect(throws: JSONParseError.tooDeep) {
            _ = try JSON.parse(deep)
        }
    }

    @Test func largeChatParsesQuickly() throws {
        var lines = [#"{"chat_metadata":{"integrity":"x"},"user_name":"unused","character_name":"unused"}"#]
        for index in 0..<5000 {
            lines.append(#"{"name":"User","is_user":\#(index % 2 == 0),"send_date":"2026-11-09T10:00:00.000Z","mes":"Mensaje número \#(index) con algo de texto para que pese un poco más, \"citas\" y saltos\nde línea.","extra":{"api":"deepseek","model":"deepseek-chat","reasoning":"thinking about \#(index)"}}"#)
        }
        let data = Data(lines.joined(separator: "\n").utf8)
        let clock = ContinuousClock()
        var chat = ChatFile()
        let elapsed = clock.measure {
            chat = ChatFile.parse(data)
        }
        #expect(chat.messages.count == 5000)
        #expect(chat.serialized() == data)
        // Generous bound for debug builds on CI; release builds are far faster.
        #expect(elapsed < .seconds(2), "parsing took \(elapsed)")
    }
}
