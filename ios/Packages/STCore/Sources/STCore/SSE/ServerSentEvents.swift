/// One dispatched event of a `text/event-stream` response.
public struct ServerSentEvent: Equatable, Sendable {
    public var type: String
    public var data: String
    public var lastEventID: String

    public init(type: String = "message", data: String, lastEventID: String = "") {
        self.type = type
        self.data = data
        self.lastEventID = lastEventID
    }
}

/// Incremental `text/event-stream` parser.
///
/// Native counterpart of `EventSourceStream` in `public/scripts/sse-stream.js`.
/// It works on raw bytes, so a multi-byte character or a line ending split across
/// two network chunks is handled correctly. An event that is still incomplete when
/// the stream ends is dropped, as the SSE specification requires.
public struct ServerSentEventParser: Sendable {
    private var line: [UInt8] = []
    private var previousWasCarriageReturn = false
    private var isFirstLine = true
    private var eventType = ""
    private var dataBuffer = ""
    private var lastEventID = ""

    public init() {}

    /// Feeds one byte. Returns an event when this byte completes one.
    public mutating func feed(_ byte: UInt8) -> ServerSentEvent? {
        switch byte {
        case 0x0A: // LF
            if previousWasCarriageReturn {
                // Second half of a CRLF pair: the line was already handled at the CR.
                previousWasCarriageReturn = false
                return nil
            }
            return endLine()
        case 0x0D: // CR
            previousWasCarriageReturn = true
            return endLine()
        default:
            previousWasCarriageReturn = false
            line.append(byte)
            return nil
        }
    }

    /// Feeds a chunk of bytes. Returns every event completed by the chunk, in order.
    public mutating func feed<Bytes: Sequence>(_ bytes: Bytes) -> [ServerSentEvent] where Bytes.Element == UInt8 {
        var events: [ServerSentEvent] = []
        for byte in bytes {
            if let event = feed(byte) {
                events.append(event)
            }
        }
        return events
    }

    /// Flushes any trailing line and buffered event when the underlying stream
    /// reaches EOF without a closing blank line.
    public mutating func finish() -> ServerSentEvent? {
        if !line.isEmpty {
            _ = endLine()
        }
        return dispatch()
    }

    private mutating func endLine() -> ServerSentEvent? {
        defer {
            line.removeAll(keepingCapacity: true)
            isFirstLine = false
        }

        var bytes = line[...]
        if isFirstLine, bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            bytes = bytes.dropFirst(3) // UTF-8 byte order mark
        }

        if bytes.isEmpty {
            return dispatch()
        }

        if bytes.first == 0x3A { // ":" starts a comment line (keep-alives and the like)
            return nil
        }

        let field: String
        var value = ""
        if let colon = bytes.firstIndex(of: 0x3A) {
            field = String(decoding: bytes[..<colon], as: UTF8.self)
            var rest = bytes[bytes.index(after: colon)...]
            if rest.first == 0x20 { // a single leading space is not part of the value
                rest = rest.dropFirst()
            }
            value = String(decoding: rest, as: UTF8.self)
        } else {
            field = String(decoding: bytes, as: UTF8.self)
        }

        switch field {
        case "event":
            eventType = value
        case "data":
            dataBuffer += value
            dataBuffer += "\n"
        case "id":
            if !value.unicodeScalars.contains("\u{0}") {
                lastEventID = value
            }
        default:
            break // "retry" and unknown fields are ignored
        }
        return nil
    }

    private mutating func dispatch() -> ServerSentEvent? {
        defer {
            eventType = ""
            dataBuffer = ""
        }
        guard !dataBuffer.isEmpty else {
            return nil
        }
        var data = dataBuffer
        data.removeLast() // only the final line feed is trimmed
        return ServerSentEvent(
            type: eventType.isEmpty ? "message" : eventType,
            data: data,
            lastEventID: lastEventID
        )
    }
}
