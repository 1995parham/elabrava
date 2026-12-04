import Foundation

/// Whether a program may use the clipboard (`[clipboard] write` and `read`).
public enum ClipboardAccess: String, Sendable, CaseIterable {
    case allow
    /// Ask the person on the tab's window first; only `read` takes it.
    case ask
    case deny
}

/// Which clipboard a program names. OSC 52 writes `c` for the standard one,
/// `s` for the selection and `p` for the primary selection, which X11 has
/// and macOS does not.
public enum ClipboardLocation: Sendable, Equatable {
    case standard
    case selection
    case primary
}

/// The rules for a program's clipboard requests (OSC 52, OSC 1337 Copy and
/// the kitty clipboard protocol, which libghostty-vt parses and decodes):
/// what a write puts on the pasteboard, whether a read is served, and the
/// bytes that answer a read the person allowed later. Only the standard
/// clipboard is the pasteboard; a request for the selection or the primary
/// selection is refused, so a program that copies on every selection (as on
/// X11) cannot replace what the person copied.
public enum Clipboard {
    /// The most text a program may write or read at once: 1 MiB of UTF-8.
    public static let maxBytes = 1 << 20

    /// The `[clipboard]` settings.
    public struct Options: Sendable, Equatable {
        /// A program may put text on the pasteboard: `.allow` or `.deny`.
        public var write: ClipboardAccess
        /// A program may read the pasteboard: `.allow`, `.ask` or `.deny`.
        public var read: ClipboardAccess
        /// A finished mouse selection is copied at once.
        public var copyOnSelect: Bool
        /// Show "Copied N characters" in the tab for a moment after a copy.
        public var notice: Bool
        /// Ask before a paste that could run or change commands (`PasteProtection`).
        public var pasteProtection: Bool

        public init(
            write: ClipboardAccess, read: ClipboardAccess, copyOnSelect: Bool, notice: Bool, pasteProtection: Bool = true
        ) {
            self.write = write
            self.read = read
            self.copyOnSelect = copyOnSelect
            self.notice = notice
            self.pasteProtection = pasteProtection
        }
    }

    /// One representation of a write, as the library decoded it.
    public struct Content: Sendable, Equatable {
        public var mime: String
        public var data: Data

        public init(mime: String, data: Data) {
            self.mime = mime
            self.data = data
        }
    }

    /// What to do with a program's write.
    public enum Write: Sendable, Equatable {
        /// Put this text on the pasteboard.
        case set(String)
        /// Empty the pasteboard (OSC 52 with no data).
        case clear
        case refused(Refusal)
    }

    /// Why a write is not taken.
    public enum Refusal: Sendable, Equatable {
        /// `[clipboard] write = "deny"`.
        case denied
        /// The selection or the primary selection, or no text representation.
        case unsupported
        /// More than `maxBytes`, or text that is not UTF-8.
        case invalid
    }

    /// The decision for a write of `contents` to `location`: the first text
    /// representation, if the settings allow it and it is valid UTF-8 of at
    /// most `maxBytes`. No contents at all clears the pasteboard.
    public static func write(_ contents: [Content], to location: ClipboardLocation, options: Options) -> Write {
        guard options.write == .allow else { return .refused(.denied) }
        guard location == .standard else { return .refused(.unsupported) }
        if contents.isEmpty { return .clear }
        guard let text = contents.first(where: { isText($0.mime) }) else { return .refused(.unsupported) }
        guard text.data.count <= maxBytes, let string = String(validating: text.data, as: UTF8.self) else {
            return .refused(.invalid)
        }
        return .set(string)
    }

    /// What to do with a program's read.
    public enum Read: Sendable, Equatable {
        /// Answer with the pasteboard's text now.
        case serve
        /// Answer empty now and ask the person; see `ReadRequest`.
        case ask
        /// Answer empty (OSC 52) or refuse (kitty).
        case refuse
    }

    /// The decision for a read of `location`. `granted` is the library's
    /// word that the person already agreed (a kitty paste event's follow-up
    /// read), which is served whatever the settings say.
    public static func read(from location: ClipboardLocation, granted: Bool, options: Options) -> Read {
        guard location == .standard else { return .refuse }
        if granted { return .serve }
        switch options.read {
        case .allow: return .serve
        case .ask: return .ask
        case .deny: return .refuse
        }
    }

    /// The pasteboard's text as a read may send it: nil when there is none
    /// or it is longer than `maxBytes`.
    public static func readable(_ text: String?) -> String? {
        guard let text, text.utf8.count <= maxBytes else { return nil }
        return text
    }

    /// The notice after a copy (`[clipboard] notice`): "Copied 12 characters",
    /// counted as the person sees them (grapheme clusters).
    public static func notice(for text: String) -> String {
        text.count == 1 ? "Copied 1 character" : "Copied \(text.count) characters"
    }

    /// The MIME types that name plain text, as libghostty-vt's
    /// `clipboard.isTextMime` takes them.
    public static func isText(_ mime: String) -> Bool {
        ["text/plain", "text/plain;charset=utf-8", "UTF8_STRING", "TEXT", "STRING"].contains(mime)
    }

    /// An OSC 52 read that waits for the person. libghostty-vt answers a
    /// read before its callback returns, and an empty answer when the
    /// callback gives none; the terminal holds that empty answer back and
    /// keeps it here, so the program hears nothing until the person decides.
    /// The answer then names the same clipboard and ends with the same
    /// terminator (BEL or ST) as the request.
    public struct ReadRequest: Sendable, Equatable {
        /// The clipboard's letter from the request: `c`, `s` or `p`.
        public let kind: Character
        /// BEL or ESC \, as the request ended.
        public let terminator: String

        private static let start = "\u{1b}]52;"

        /// The request behind the library's empty answer `ESC ] 52 ; k ;`
        /// and a terminator; nil for any other bytes, such as a kitty
        /// protocol answer.
        public init?(emptyAnswer: Data) {
            guard let text = String(data: emptyAnswer, encoding: .utf8), text.hasPrefix(Self.start) else { return nil }
            let rest = text.dropFirst(Self.start.count)
            guard let kind = rest.first, rest.dropFirst().first == ";" else { return nil }
            let terminator = String(rest.dropFirst(2))
            guard terminator == "\u{07}" || terminator == "\u{1b}\\" else { return nil }
            self.kind = kind
            self.terminator = terminator
        }

        /// The answer to send: the text in base64, or the empty answer when
        /// the person said no (nil).
        public func answer(_ text: String?) -> Data {
            let payload = Data((text ?? "").utf8).base64EncodedString()
            return Data((Self.start + String(kind) + ";" + payload + terminator).utf8)
        }
    }
}
