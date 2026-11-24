import Testing
import STCore

@Suite("Server-sent event parser")
struct ServerSentEventParserTests {
    private func parse(_ chunks: String...) -> [ServerSentEvent] {
        var parser = ServerSentEventParser()
        var events: [ServerSentEvent] = []
        for chunk in chunks {
            events += parser.feed(Array(chunk.utf8))
        }
        return events
    }

    @Test func singleEvent() {
        #expect(parse("data: hello\n\n") == [ServerSentEvent(data: "hello")])
    }

    @Test func severalEventsInOneChunk() {
        let events = parse("data: one\n\ndata: two\n\ndata: [DONE]\n\n")
        #expect(events.map(\.data) == ["one", "two", "[DONE]"])
    }

    @Test func incompleteEventIsNotDispatched() {
        #expect(parse("data: pending\n").isEmpty)
        #expect(parse("data: pending").isEmpty)
    }

    @Test func finishFlushesTrailingEventAtEOF() {
        var withNewline = ServerSentEventParser()
        #expect(withNewline.feed(Array("data: pending\n".utf8)).isEmpty)
        #expect(withNewline.finish() == ServerSentEvent(data: "pending"))

        var withoutNewline = ServerSentEventParser()
        #expect(withoutNewline.feed(Array("data: pending".utf8)).isEmpty)
        #expect(withoutNewline.finish() == ServerSentEvent(data: "pending"))
        #expect(withoutNewline.finish() == nil)
    }

    @Test func eventSplitAcrossChunks() {
        let events = parse("da", "ta: hel", "lo\n", "\n")
        #expect(events == [ServerSentEvent(data: "hello")])
    }

    @Test func multiByteCharacterSplitAcrossChunks() {
        // "ñ" is 0xC3 0xB1; the two bytes arrive in different chunks.
        var parser = ServerSentEventParser()
        var events = parser.feed([UInt8]("data: a".utf8) + [0xC3])
        events += parser.feed([0xB1] + [UInt8]("o\n\n".utf8))
        #expect(events == [ServerSentEvent(data: "año")])
    }

    @Test func carriageReturnLineFeed() {
        let events = parse("data: one\r\n\r\ndata: two\r\n\r\n")
        #expect(events.map(\.data) == ["one", "two"])
    }

    @Test func carriageReturnLineFeedSplitAcrossChunks() {
        let events = parse("data: one\r", "\n\r", "\ndata: two\r\n\r\n")
        #expect(events.map(\.data) == ["one", "two"])
    }

    @Test func bareCarriageReturn() {
        #expect(parse("data: one\r\r").map(\.data) == ["one"])
    }

    @Test func multipleDataLinesAreJoinedWithLineFeeds() {
        #expect(parse("data: first\ndata: second\n\n").map(\.data) == ["first\nsecond"])
    }

    @Test func onlyOneLeadingSpaceIsStripped() {
        #expect(parse("data:  two spaces\n\n").map(\.data) == [" two spaces"])
        #expect(parse("data:none\n\n").map(\.data) == ["none"])
    }

    @Test func emptyDataLineStillDispatches() {
        #expect(parse("data:\n\n") == [ServerSentEvent(data: "")])
    }

    @Test func commentsAndUnknownFieldsAreIgnored() {
        let events = parse(": OPENROUTER PROCESSING\n\nretry: 500\nfoo: bar\ndata: x\n\n")
        #expect(events == [ServerSentEvent(data: "x")])
    }

    @Test func eventTypeAndIdentifier() {
        let events = parse("event: ping\nid: 7\ndata: a\n\ndata: b\n\n")
        #expect(events == [
            ServerSentEvent(type: "ping", data: "a", lastEventID: "7"),
            // The type resets after each dispatch; the last event id persists.
            ServerSentEvent(type: "message", data: "b", lastEventID: "7"),
        ])
    }

    @Test func eventWithoutDataIsSkipped() {
        #expect(parse("event: ping\n\n").isEmpty)
    }

    @Test func fieldWithoutColonHasEmptyValue() {
        #expect(parse("data\n\n") == [ServerSentEvent(data: "")])
    }

    @Test func byteOrderMarkIsStripped() {
        var parser = ServerSentEventParser()
        let events = parser.feed([0xEF, 0xBB, 0xBF] + [UInt8]("data: x\n\n".utf8))
        #expect(events == [ServerSentEvent(data: "x")])
    }
}
