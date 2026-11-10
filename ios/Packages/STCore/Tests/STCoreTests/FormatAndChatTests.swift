import Foundation
import Testing
@testable import STCore

@Suite("Formatting helpers match SillyTavern")
struct FormatTests {
    private let golden = TestSupport.goldenF1

    @Test func backupKeys() {
        for testCase in golden.required("backupKeys").arrayValue ?? [] {
            let name = testCase.required("name").stringValue ?? ""
            #expect(STFormat.backupKey(for: name) == testCase.required("key").stringValue, "key for \(name)")
        }
    }

    @Test func sanitizedFileNames() {
        for testCase in golden.required("sanitized").arrayValue ?? [] {
            let input = testCase.required("input").stringValue ?? ""
            #expect(STFormat.sanitizeFileName(input) == testCase.required("output").stringValue, "sanitize \(input.prefix(20))")
        }
    }

    @Test func byteSizes() {
        for testCase in golden.required("byteSizes").arrayValue ?? [] {
            let value = testCase.required("value").doubleValue ?? 0
            #expect(STFormat.formatBytes(value) == testCase.required("text").stringValue, "bytes \(value)")
        }
    }

    @Test func humanizedDates() {
        for testCase in golden.required("humanized").arrayValue ?? [] {
            let milliseconds = Int64(testCase.required("timestamp").doubleValue ?? 0)
            let text = STFormat.humanizedDateTime(millisecondsSince1970: milliseconds, timeZone: TestSupport.utc)
            #expect(text == testCase.required("text").stringValue)
        }
    }

    @Test func isoDates() {
        #expect(STFormat.isoString(millisecondsSince1970: 1_762_689_600_123) == "2025-11-09T12:00:00.123Z")
        let date = STFormat.date(from: "2025-11-09T12:00:00.123Z")
        #expect(date.map(STFormat.isoString) == "2025-11-09T12:00:00.123Z")
        #expect(STFormat.date(from: .number(1_762_689_600_123)).map(STFormat.isoString) == "2025-11-09T12:00:00.123Z")
        #expect(STFormat.date(from: "yesterday") == nil)
        let timestamp = STFormat.timestamp(Date(timeIntervalSince1970: 1_762_689_600), timeZone: TestSupport.utc)
        #expect(timestamp == "20251109-120000")
    }

    @Test func sha256() {
        #expect(SHA256.hexDigest("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(SHA256.hexDigest("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        let long = String(repeating: "a", count: 1000)
        #expect(SHA256.hexDigest(long) == "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3")
    }

    @Test func lenientBase64() {
        #expect(String(decoding: LenientBase64.decode("aGVsbG8"), as: UTF8.self) == "hello")
        #expect(String(decoding: LenientBase64.decode("aGVs\nbG8=ignored"), as: UTF8.self) == "hello")
        // URL-safe alphabet: "_" is 63 and "-" is 62.
        #expect(LenientBase64.decode("_-8") == Data([0xFF, 0xEF]))
        #expect(LenientBase64.decode("/+8") == Data([0xFF, 0xEF]))
    }
}

@Suite("Chat files match SillyTavern")
struct ChatFileTests {
    @Test func chatListEntriesMatchGetChatInfo() {
        let cases = TestSupport.goldenF1.required("chatInfos").arrayValue ?? []
        #expect(cases.count == 4)
        for testCase in cases {
            let name = testCase.required("name").stringValue ?? ""
            let content = testCase.required("content").stringValue ?? ""
            let expected = testCase.required("info")
            let info = ChatInfo.summarize(fileName: name, data: Data(content.utf8), modificationDate: Date(), includeMetadata: true)
            #expect(info.fileID == expected.required("file_id").stringValue, "\(name) id")
            #expect(info.fileName == expected.required("file_name").stringValue, "\(name) file name")
            #expect(info.formattedSize == expected.required("file_size").stringValue, "\(name) size")
            #expect(info.messageCount == expected.required("chat_items").intValue, "\(name) count")
            #expect(info.lastMessage == expected.required("mes").stringValue, "\(name) last message")
            #expect(info.metadata.map(JSONValue.object) == expected["chat_metadata"], "\(name) metadata")
        }
    }

    @Test func parseAndSerializeRoundTrip() {
        let text = [
            #"{"chat_metadata":{"integrity":"abc","custom":[1,2]},"user_name":"unused","character_name":"unused"}"#,
            #"{"name":"User","is_user":true,"is_system":false,"send_date":"2026-11-09T10:00:00.000Z","mes":"hola","extra":{}}"#,
            #"{"name":"Bot","is_user":false,"mes":"adiós","swipes":["adiós","otro"],"swipe_id":0,"extra":{"reasoning":"r","unknown":{"x":1}}}"#,
        ].joined(separator: "\n")
        let chat = ChatFile.parse(Data(text.utf8))
        #expect(chat.integrity == "abc")
        #expect(chat.messages.count == 2)
        #expect(chat.messages[0].isUser)
        #expect(chat.messages[1].swipes == ["adiós", "otro"])
        #expect(chat.messages[1].reasoning == "r")
        #expect(String(decoding: chat.serialized(), as: UTF8.self) == text)
    }

    @Test func invalidLinesAreDroppedAndFirstLineIsTheHeader() {
        let text = "\n{\"chat_metadata\":{}}\nbroken{\n0\n\"\"\n{\"name\":\"A\",\"mes\":\"x\"}\n"
        let chat = ChatFile.parse(Data(text.utf8))
        #expect(chat.metadata == JSONObject())
        #expect(chat.messages.map(\.text) == ["x"])
    }

    @Test func newMessage() {
        var message = ChatMessage(name: "Me", isUser: true, text: "Hi", sendDate: Date(timeIntervalSince1970: 1))
        #expect(JSON.stringify(.object(message.raw)) == #"{"name":"Me","is_user":true,"is_system":false,"send_date":"1970-01-01T00:00:01.000Z","mes":"Hi","extra":{}}"#)
        message.reasoning = "because"
        #expect(message.extra["reasoning"] == "because")
    }
}
