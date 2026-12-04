import Foundation

/// One line of tmux control mode (`tmux -CC`, CONTROL MODE in tmux(1)):
/// a notification, or the reply to a command, which comes as a block of
/// lines between `%begin` and `%end` or `%error`. The ids are tmux's own
/// numbers without their sigil: `@1` is window 1, `%2` pane 2, `$0`
/// session 0.
public enum TmuxMessage: Equatable, Sendable {
    case reply(TmuxReply)
    /// `%output` and `%extended-output`: what a pane's program wrote, its
    /// octal escapes decoded.
    case output(pane: Int, data: Data)
    case pause(pane: Int)
    case resume(pane: Int)
    case windowAdd(Int)
    case windowClose(Int)
    case windowRenamed(Int, name: String)
    case windowPaneChanged(window: Int, pane: Int)
    case unlinkedWindowAdd(Int)
    case unlinkedWindowClose(Int)
    case unlinkedWindowRenamed(Int, name: String)
    /// The window's layout and the part of it this client sees (nil when
    /// the text is not a layout), and its flags (`*` for the active window).
    case layoutChange(window: Int, layout: TmuxLayout?, visible: TmuxLayout?, flags: String)
    case sessionChanged(id: Int, name: String)
    case sessionRenamed(String)
    case sessionsChanged
    case sessionWindowChanged(session: Int, window: Int)
    case clientSessionChanged(client: String, session: Int, name: String)
    case clientDetached(String)
    case paneModeChanged(pane: Int)
    case message(String)
    case configError(String)
    /// The client leaves control mode, with tmux's reason when it gave one.
    case exit(reason: String?)
    /// A notification this app does not know, kept whole.
    case unknown(String)
}

/// The reply to one command: its number, whether it answers a command
/// this client wrote (flags 1) or one tmux ran itself (flags 0: the
/// command that started control mode, the rest of its command list, a
/// hook), whether it ended with `%end` (true) or `%error`, and its lines,
/// as bytes (a `capture-pane -e` line carries escape sequences).
public struct TmuxReply: Equatable, Sendable {
    public var number: Int
    public var client: Bool
    public var succeeded: Bool
    public var lines: [Data]

    public init(number: Int, client: Bool, succeeded: Bool, lines: [Data]) {
        self.number = number
        self.client = client
        self.succeeded = succeeded
        self.lines = lines
    }

    /// The lines as text, for the replies of `list-windows` and `display-message`.
    public var text: [String] { lines.map { String(decoding: $0, as: UTF8.self) } }
}

/// A tab's output, split between the screen and tmux control mode. `tmux
/// -CC` writes `ESC P 1000 p`, then the protocol one line at a time, and
/// leaves with `%exit` and `ESC \`. Before the start and after the end the
/// bytes are the screen's. Pure: the view feeds it every chunk it reads.
public struct TmuxStream: Sendable {
    public enum Event: Equatable, Sendable {
        /// Bytes for the screen.
        case terminal(Data)
        /// Control mode began: the lines after this are tmux's.
        case started
        case message(TmuxMessage)
        /// Control mode is over; `cleanly` is false when the protocol
        /// stopped with no `%exit` (the client was killed, ssh dropped).
        case ended(cleanly: Bool)
    }

    /// The DCS that `tmux -CC` starts with.
    public static let start: [UInt8] = Array("\u{1b}P1000p".utf8)
    /// The string terminator that ends it.
    public static let end: [UInt8] = [0x1b, 0x5c]

    /// Whether the bytes are tmux's now.
    public private(set) var active = false
    /// Outside control mode with nothing held: a chunk with no escape
    /// in it is all the screen's.
    public var idle: Bool { !active && held.isEmpty }
    /// Outside: the end of the last chunk that may begin `start`. Inside:
    /// the line that has not ended yet.
    private var held: [UInt8] = []
    /// The reply being read: its number, its flags and its lines so far.
    private var block: (number: Int, client: Bool, lines: [Data])?
    /// `%exit` came: the next bytes are the string terminator.
    private var exited = false

    public init() {}

    /// The events in `data`, in order.
    public mutating func feed(_ data: Data) -> [Event] {
        var events: [Event] = []
        var bytes = held + Array(data)
        held = []
        while !bytes.isEmpty {
            if active {
                bytes = control(bytes, events: &events)
            } else {
                bytes = outside(bytes, events: &events)
            }
        }
        return events
    }

    /// The screen's bytes up to the start of control mode; what follows it.
    private mutating func outside(_ bytes: [UInt8], events: inout [Event]) -> [UInt8] {
        if let start = Self.find(Self.start, in: bytes) {
            if start > 0 { events.append(.terminal(Data(bytes[..<start]))) }
            events.append(.started)
            active = true
            exited = false
            block = nil
            return Array(bytes[(start + Self.start.count)...])
        }
        // A start split between two reads: keep the end that may begin it.
        let keep = Self.partialStart(at: bytes)
        if bytes.count > keep { events.append(.terminal(Data(bytes[..<(bytes.count - keep)]))) }
        held = Array(bytes.suffix(keep))
        return []
    }

    /// One line of control mode, or the end of it; what is left.
    private mutating func control(_ bytes: [UInt8], events: inout [Event]) -> [UInt8] {
        if exited, block == nil, bytes.first == 0x1b {
            guard bytes.count >= Self.end.count else {
                held = bytes
                return []
            }
            active = false
            events.append(.ended(cleanly: true))
            return Array(bytes.dropFirst(bytes[1] == Self.end[1] ? Self.end.count : 1))
        }
        // Outside a reply every line starts with `%`. Anything else means the
        // client is gone, and the shell's prompt is for the screen.
        if block == nil, let first = bytes.first, first != UInt8(ascii: "%"), first != 0x0d, first != 0x0a {
            active = false
            events.append(.ended(cleanly: false))
            return bytes
        }
        guard let newline = bytes.firstIndex(of: 0x0a) else {
            held = bytes
            return []
        }
        var line = Array(bytes[..<newline])
        if line.last == 0x0d { line.removeLast() }
        if let message = read(line) {
            events.append(.message(message))
            if case .exit = message { exited = true }
        }
        return Array(bytes[(newline + 1)...])
    }

    /// One line: a message, or nil inside a reply and for an empty line.
    private mutating func read(_ line: [UInt8]) -> TmuxMessage? {
        if var reply = block {
            let words = Self.words(line, count: 4)
            if words.count >= 3, words[0] == "%end" || words[0] == "%error", Int(words[2]) == reply.number {
                block = nil
                return .reply(
                    TmuxReply(
                        number: reply.number, client: reply.client, succeeded: words[0] == "%end", lines: reply.lines))
            }
            reply.lines.append(Data(line))
            block = reply
            return nil
        }
        guard !line.isEmpty else { return nil }
        let words = Self.words(line, count: 4)
        if words.first == "%begin", words.count >= 3, let number = Int(words[2]) {
            block = (number, words.count > 3 && words[3] == "1", [])
            return nil
        }
        return Self.notification(line)
    }

    // MARK: Notifications

    /// A line outside a reply.
    static func notification(_ line: [UInt8]) -> TmuxMessage {
        let text = String(decoding: line, as: UTF8.self)
        let words = Self.words(line, count: 3)
        let name = words.first ?? ""
        /// The text after the first `count` words.
        func rest(after count: Int) -> String {
            String(decoding: Self.after(words: count, in: line), as: UTF8.self)
        }
        func id(_ word: String?) -> Int? { word.flatMap { Int($0.dropFirst()) } }
        let argument = words.count > 1 ? words[1] : nil
        switch name {
        case "%output":
            guard let pane = id(argument) else { break }
            return .output(pane: pane, data: unescape(Self.after(words: 2, in: line)))
        case "%extended-output":
            // `%extended-output %1 12 ... : value`: the value follows the lone colon.
            guard let pane = id(argument), let colon = Self.loneColon(in: line) else { break }
            return .output(pane: pane, data: unescape(Array(line[colon...])))
        case "%pause": if let pane = id(argument) { return .pause(pane: pane) }
        case "%continue": if let pane = id(argument) { return .resume(pane: pane) }
        case "%window-add": if let window = id(argument) { return .windowAdd(window) }
        case "%window-close": if let window = id(argument) { return .windowClose(window) }
        case "%window-renamed": if let window = id(argument) { return .windowRenamed(window, name: rest(after: 2)) }
        case "%unlinked-window-add": if let window = id(argument) { return .unlinkedWindowAdd(window) }
        case "%unlinked-window-close": if let window = id(argument) { return .unlinkedWindowClose(window) }
        case "%unlinked-window-renamed":
            if let window = id(argument) { return .unlinkedWindowRenamed(window, name: rest(after: 2)) }
        case "%window-pane-changed":
            let parts = Self.words(line, count: 3)
            if parts.count == 3, let window = id(parts[1]), let pane = id(parts[2]) {
                return .windowPaneChanged(window: window, pane: pane)
            }
        case "%layout-change":
            let parts = Self.words(line, count: 5)
            if parts.count >= 3, let window = id(parts[1]) {
                return .layoutChange(
                    window: window, layout: TmuxLayout(parts[2]), visible: parts.count > 3 ? TmuxLayout(parts[3]) : nil,
                    flags: parts.count > 4 ? parts[4] : "")
            }
        case "%session-changed": if let session = id(argument) { return .sessionChanged(id: session, name: rest(after: 2)) }
        case "%session-renamed": return .sessionRenamed(rest(after: 1))
        case "%sessions-changed": return .sessionsChanged
        case "%session-window-changed":
            let parts = Self.words(line, count: 3)
            if parts.count == 3, let session = id(parts[1]), let window = id(parts[2]) {
                return .sessionWindowChanged(session: session, window: window)
            }
        case "%client-session-changed":
            let parts = Self.words(line, count: 4)
            if parts.count >= 3, let session = id(parts[2]) {
                return .clientSessionChanged(client: parts[1], session: session, name: rest(after: 3))
            }
        case "%client-detached": return .clientDetached(rest(after: 1))
        case "%pane-mode-changed": if let pane = id(argument) { return .paneModeChanged(pane: pane) }
        case "%message": return .message(rest(after: 1))
        case "%config-error": return .configError(rest(after: 1))
        case "%exit":
            let reason = rest(after: 1)
            return .exit(reason: reason.isEmpty ? nil : reason)
        default: break
        }
        return .unknown(text)
    }

    /// Decodes tmux's escapes: a backslash and three octal digits are one
    /// byte (`\033` is ESC, `\134` the backslash); every other byte is itself.
    public static func unescape(_ bytes: [UInt8]) -> Data {
        var out = Data(capacity: bytes.count)
        var index = 0
        func octal(_ byte: UInt8) -> UInt8? { (0x30...0x37).contains(byte) ? byte - 0x30 : nil }
        while index < bytes.count {
            let byte = bytes[index]
            if byte == 0x5c, index + 3 < bytes.count, let a = octal(bytes[index + 1]), let b = octal(bytes[index + 2]),
                let c = octal(bytes[index + 3])
            {
                out.append(UInt8(truncatingIfNeeded: Int(a) << 6 | Int(b) << 3 | Int(c)))
                index += 4
            } else {
                out.append(byte)
                index += 1
            }
        }
        return out
    }

    // MARK: Bytes

    /// The first `count` words of a line split at spaces; the last one keeps
    /// the rest of the line.
    static func words(_ line: [UInt8], count: Int) -> [String] {
        line.split(separator: 0x20, maxSplits: count - 1, omittingEmptySubsequences: false).map {
            String(decoding: $0, as: UTF8.self)
        }
    }

    /// The bytes after the first `count` words and their spaces.
    private static func after(words count: Int, in line: [UInt8]) -> [UInt8] {
        var index = line.startIndex
        for _ in 0..<count {
            guard let space = line[index...].firstIndex(of: 0x20) else { return [] }
            index = space + 1
        }
        return Array(line[index...])
    }

    /// Where the value of `%extended-output` starts: after the first word
    /// that is a lone `:` and its space.
    private static func loneColon(in line: [UInt8]) -> Int? {
        var index = 0
        while index < line.count {
            if line[index] == UInt8(ascii: ":"), index > 0, line[index - 1] == 0x20,
                index + 1 == line.count || line[index + 1] == 0x20
            {
                return min(index + 2, line.count)
            }
            index += 1
        }
        return nil
    }

    private static func find(_ needle: [UInt8], in bytes: [UInt8]) -> Int? {
        guard bytes.count >= needle.count else { return nil }
        var index = 0
        while let first = bytes[index...].firstIndex(of: needle[0]) {
            guard first + needle.count <= bytes.count else { return nil }
            if bytes[first..<(first + needle.count)].elementsEqual(needle) { return first }
            index = first + 1
        }
        return nil
    }

    /// How many bytes at the end of `bytes` are the beginning of `start`.
    private static func partialStart(at bytes: [UInt8]) -> Int {
        for count in stride(from: min(start.count - 1, bytes.count), to: 0, by: -1)
        where bytes.suffix(count).elementsEqual(start.prefix(count)) {
            return count
        }
        return 0
    }
}
