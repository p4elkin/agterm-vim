import Foundation

/// ControlPageInboxMessage is one value the host pushed to a page, numbered from 1 in push order.
public struct ControlPageInboxMessage: Codable, Sendable, Equatable {
    public let seq: Int
    public let value: String

    public init(seq: Int, value: String) {
        self.seq = seq
        self.value = value
    }
}

/// ControlPageInbox is the wire payload of `session.overlay.pull`: the kept messages after the cursor, oldest first,
/// `last` the seq of the last one carried (the newest when none is), and `newest` the seq of the newest pushed.
/// A `last` below `newest` means the answer was cut at its byte limit, so the page pulls again at once.
public struct ControlPageInbox: Codable, Sendable, Equatable {
    public let messages: [ControlPageInboxMessage]
    public let last: Int
    public let newest: Int

    public init(messages: [ControlPageInboxMessage], last: Int, newest: Int) {
        self.messages = messages
        self.last = last
        self.newest = newest
    }
}

/// PageInboxFailure is why a push was refused.
public enum PageInboxFailure: Error, Equatable, Sendable {
    /// No pending page with that id here: never opened, ended, or served by another host.
    case unknownPage
    case tooLarge
    /// The id is this Mac's own for a page another Mac or a server opened; that page reads the origin's inbox.
    case replica
    /// The page has no control bridge, so nothing on it could read the inbox.
    case noBridge

    public var message: String {
        switch self {
        case .unknownPage: return OverlayHtmlError.unknownPage
        case .tooLarge: return OverlayHtmlError.pushTooLarge
        case .replica: return OverlayHtmlError.replicaPush
        case .noBridge: return OverlayHtmlError.pushNoBridge
        }
    }
}

/// PageInbox is the queue of values the host pushed to one open page, for `session.overlay.push` and `pull`. A pull
/// never removes anything, so a page that reloads reads the kept history again; the oldest go first past
/// `keptMessages` messages or `keptBytes` of values. `HtmlPageOutcomes` and the headless `HeadlessPages` each keep one
/// per open page and drop it when the page ends.
///
/// Every size is `measure`d: a value's length once JSON-escaped, not its raw bytes. A pull answered to a page shown on
/// another Mac crosses the page channel (`PageServeStream`): the `ControlResponse` is JSON-encoded, and that text is
/// encoded again as a string in a `reply` frame of under `PageServeCodec.maxFrameBytes` (256 KiB). The second pass at
/// most doubles each byte of the first (`\` and `"` and `/` become two bytes, everything else stays one), so an answer
/// of at most `answerBytes` measured bytes, overhead included, takes at most 2 × 120 KiB = 240 KiB in the frame,
/// which leaves 16 KiB for the frame and response envelope (a few hundred bytes). One value of at most `valueBytes`
/// (64 KiB) plus its overhead always fits one answer.
public struct PageInbox: Sendable {
    public static let keptMessages = 200
    /// keptBytes bounds the measured values one page keeps.
    static let keptBytes = 2 * 1024 * 1024
    /// valueBytes bounds one pushed value, measured.
    public static let valueBytes = 64 * 1024
    /// answerBytes bounds one pull: each message's measured value plus `messageOverhead`.
    static let answerBytes = 120 * 1024
    /// messageOverhead covers a message's own JSON around its value, `{"seq":N,"value":""},` with a ten-digit seq.
    static let messageOverhead = 32

    private var kept: [(message: ControlPageInboxMessage, size: Int)] = []
    private var keptSize = 0
    private var newest = 0

    public init() {}

    /// measure is `value`'s length as the body of a JSON string: `"`, `\` and `/` count 2 bytes, each control
    /// character below U+0020 counts 6 (`\u001b`; the short escapes such as `\n` are shorter), and every other
    /// character counts its UTF-8 bytes. It is never below what `JSONEncoder` writes, which escapes `/` too.
    static func measure(_ value: String) -> Int {
        value.unicodeScalars.reduce(0) { total, scalar in
            switch scalar.value {
            case 0x22, 0x2F, 0x5C: return total + 2
            case ..<0x20: return total + 6
            default: return total + UTF8.width(scalar)
            }
        }
    }

    /// cursor is a pull's `after`: the decimal string `events.read` also carries its cursor in, 0 when absent, nil when
    /// it is not a whole number of 0 or more. The control request and the page server's `?after=` both read it here.
    public static func cursor(_ text: String?) -> Int? {
        guard let text else { return 0 }
        return Int(text).flatMap { $0 >= 0 ? $0 : nil }
    }

    /// push queues `value` and answers its seq, refused over `valueBytes` measured.
    public mutating func push(_ value: String) -> Result<Int, PageInboxFailure> {
        let size = Self.measure(value)
        guard size <= Self.valueBytes else { return .failure(.tooLarge) }
        newest += 1
        kept.append((ControlPageInboxMessage(seq: newest, value: value), size))
        keptSize += size
        while kept.count > Self.keptMessages || keptSize > Self.keptBytes {
            keptSize -= kept.removeFirst().size
        }
        return .success(newest)
    }

    /// pull answers the kept messages with a seq above `after`, oldest first, up to `answerBytes` measured.
    public func pull(after: Int) -> ControlPageInbox {
        var messages: [ControlPageInboxMessage] = []
        var size = 0
        for (message, measured) in kept where message.seq > after {
            let next = measured + Self.messageOverhead
            if !messages.isEmpty, size + next > Self.answerBytes { break }
            messages.append(message)
            size += next
        }
        return ControlPageInbox(messages: messages, last: messages.last?.seq ?? newest, newest: newest)
    }
}
