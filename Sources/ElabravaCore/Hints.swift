import Darwin
import Foundation

/// A match on the screen that hints label: a URL or an OSC 8 link, a file
/// (with or without a line), a git hash, an IP address, or the text of a
/// pattern of `[hints] patterns`. Its cells are in the program's columns,
/// as a link's are.
public struct Hint: Sendable, Equatable {
    public enum Kind: String, Sendable, Equatable, CaseIterable {
        case url, file, hash, ip, pattern
    }

    public var kind: Kind
    /// What the cells show.
    public var text: String
    /// What a pick copies or pastes: the text, but `path:line` for a
    /// Python traceback's file, whose cells show only the path.
    public var value: String
    /// A URL's target: an OSC 8 link's URI, else the text.
    public var url: String?
    /// A file's path, line and column.
    public var location: FileLocation?
    public var spans: [Link.Span]
    /// The keys that pick it; equal matches share one.
    public var label = ""
    /// An OSC 8 link, whose URI is whole even when its cells go on past
    /// the rows read.
    var isHyperlink = false

    public init(
        kind: Kind, text: String, value: String? = nil, url: String? = nil, location: FileLocation? = nil,
        spans: [Link.Span], label: String = ""
    ) {
        self.kind = kind
        self.text = text
        self.value = value ?? text
        self.url = url
        self.location = location
        self.spans = spans
        self.label = label
    }
}

/// Hints: short labels over the matches of the screen, so a few keys copy,
/// open or paste one with no mouse.
public enum Hints {
    /// `[hints]`.
    public struct Options: Sendable, Equatable {
        /// The keys of the labels, lower-case letters, each once.
        public var alphabet: String
        /// Regular expressions whose matches are hints too; a pattern with
        /// a group gives the group's text.
        public var patterns: [String]

        public init(alphabet: String = Hints.alphabet, patterns: [String] = []) {
            self.alphabet = alphabet
            self.patterns = patterns
        }
    }

    /// The home row.
    public static let alphabet = "asdfghjkl"

    /// Whether `[hints] alphabet` can be one: two letters or more from a to
    /// z, each once, so that Shift makes each one upper case.
    public static func validAlphabet(_ text: String) -> Bool {
        text.count >= 2 && text.allSatisfy { $0.isASCII && $0.isLowercase && $0.isLetter } && Set(text).count == text.count
    }

    /// A pattern of `[hints] patterns`: a regular expression of at most
    /// 1000 characters that cannot match an empty text.
    public static func pattern(_ source: String) -> NSRegularExpression? {
        guard !source.isEmpty, source.count <= 1000, let expression = try? NSRegularExpression(pattern: source),
            expression.firstMatch(in: "", range: NSRange(location: 0, length: 0)) == nil
        else { return nil }
        return expression
    }

    // MARK: Finding

    /// The matches of the rows, read as `Links.find` reads them (`wraps`,
    /// `visible`, `continued`), in reading order, with no labels. The kinds
    /// claim text in this order, and a later one does not take a character
    /// an earlier one took: links and URLs, the matches of `[links] rules`
    /// (`rules`, as URLs), files with a line, paths, IPv6 and IPv4
    /// addresses, git hashes, then `patterns`.
    public static func find(
        rows: [[LinkCell]], wraps: [Bool], visible: Range<Int>? = nil, continued: Bool = false, patterns: [String] = [],
        rules: [LinkRule] = []
    ) -> [Hint] {
        let visible = visible ?? 0..<rows.count
        let openEnd = wraps.indices.contains(rows.count - 1) && wraps[rows.count - 1]
        let expressions = patterns.compactMap(pattern)
        var hints: [Hint] = []
        var row = 0
        while row < rows.count {
            var last = row
            while last + 1 < rows.count, wraps.indices.contains(last), wraps[last] { last += 1 }
            for hint in find(in: Links.characters(rows, from: row, through: last), patterns: expressions, rules: rules) {
                let touchesEdge = hint.spans.contains {
                    (continued && $0.row == 0) || (openEnd && $0.row == rows.count - 1)
                }
                // A match that may go on past the rows read is cut; an OSC 8
                // link keeps its URI whole.
                if touchesEdge, !hint.isHyperlink { continue }
                let spans = hint.spans.filter { visible.contains($0.row) }
                    .map { Link.Span(row: $0.row - visible.lowerBound, columns: $0.columns) }
                guard !spans.isEmpty else { continue }
                var kept = hint
                kept.spans = spans
                hints.append(kept)
            }
            row = last + 1
        }
        return hints
    }

    private static func find(in line: [Links.Glyph], patterns: [NSRegularExpression], rules: [LinkRule]) -> [Hint] {
        let urls = Links.urls(in: line)
        var taken = line.map { $0.hyperlink != nil }
        for found in urls { for index in found.glyphs { taken[index] = true } }
        var found: [(start: Int, hint: Hint)] = urls.map {
            var hint = Hint(kind: .url, text: $0.link.text, url: $0.link.url, spans: $0.link.spans)
            hint.isHyperlink = $0.link.isHyperlink
            return ($0.glyphs.lowerBound, hint)
        }
        let text = LineText(line)
        for named in Links.ruled(text, rules: rules, taken: &taken) {
            found.append(
                (
                    named.glyphs.lowerBound,
                    // Copying gives the URL: the text is on the screen already.
                    Hint(
                        kind: .url, text: named.link.text, value: named.link.url, url: named.link.url, spans: named.link.spans)
                ))
        }
        for file in FileLocations.find(in: text, taken: taken, plain: true) {
            for index in file.glyphs { taken[index] = true }
            let spans = Links.link(line[file.glyphs], url: "", isHyperlink: false).spans
            found.append(
                (
                    file.glyphs.lowerBound,
                    Hint(kind: .file, text: file.text, value: file.copied, location: file.location, spans: spans)
                ))
        }
        func claim(_ kind: Hint.Kind, _ expression: NSRegularExpression, group: Bool, valid: (String) -> Bool) {
            for match in text.matches(expression) {
                let range =
                    group && match.numberOfRanges > 1 && match.range(at: 1).location != NSNotFound
                    ? match.range(at: 1) : match.range
                guard let glyphs = text.characters(of: range), !glyphs.contains(where: { taken[$0] }) else { continue }
                let shown = text.text(of: glyphs)
                guard valid(shown) else { continue }
                for index in glyphs { taken[index] = true }
                let spans = Links.link(line[glyphs], url: "", isHyperlink: false).spans
                found.append((glyphs.lowerBound, Hint(kind: kind, text: shown, spans: spans)))
            }
        }
        claim(.ip, ipv6, group: false, valid: isIPv6)
        claim(.ip, ipv4, group: false) { _ in true }
        claim(.hash, hash, group: false) { $0.contains(where: \.isLetter) && $0.contains(where: \.isNumber) }
        for expression in patterns { claim(.pattern, expression, group: true) { !$0.isEmpty } }
        return found.sorted { $0.start < $1.start }.map(\.hint)
    }

    private static let octet = #"(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)"#
    /// Four numbers from 0 to 255; not part of a longer dotted number.
    nonisolated(unsafe) private static let ipv4 = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}_.])"# + "(?:\(octet)\\.){3}\(octet)" + #"(?![\p{L}\p{N}_]|\.\d)"#)
    /// Hex digits and colons, with at least one colon, and an IPv4 tail;
    /// `isIPv6` decides.
    nonisolated(unsafe) private static let ipv6 = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}_:.])[0-9A-Fa-f]*:[0-9A-Fa-f:]*(?:\d+\.\d+\.\d+\.\d+)?(?![\p{L}\p{N}_:]|\.\d)"#)
    /// 7 to 40 lower-case hex digits; `find` asks for a letter and a digit.
    nonisolated(unsafe) private static let hash = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}_])[0-9a-f]{7,40}(?![\p{L}\p{N}_])"#)

    /// An IPv6 address as `inet_pton` reads it, with at least two colons
    /// and a hex digit: `12:30` and `::` are not.
    static func isIPv6(_ text: String) -> Bool {
        guard text.count(where: { $0 == ":" }) >= 2, text.contains(where: \.isHexDigit) else { return false }
        var address = in6_addr()
        return inet_pton(AF_INET6, text, &address) == 1
    }

    // MARK: Labels

    /// `count` labels of `alphabet`, none the start of another, the
    /// shortest first: a label that would be the start of others is
    /// replaced by them, one more letter each, until there are enough.
    public static func labels(count: Int, alphabet: String = alphabet) -> [String] {
        let keys = Array(alphabet).map(String.init)
        guard count > 0, keys.count >= 2 else { return [] }
        var labels = keys
        var next = 0
        while labels.count - next < count {
            labels += keys.map { labels[next] + $0 }
            next += 1
        }
        return Array(labels[next..<(next + count)])
    }

    /// The hints with their labels: equal matches (the same kind, value
    /// and URL) share one, and the matches nearest the cursor's row get the
    /// shortest; on the same distance, the lower row and then the later
    /// column first, since the newest output is below.
    public static func labelled(_ hints: [Hint], cursorRow: Int, alphabet: String = alphabet) -> [Hint] {
        struct Key: Hashable {
            var kind: Hint.Kind
            var value: String
            /// Two OSC 8 links may show one text and open two URLs.
            var url: String?

            init(_ hint: Hint) {
                kind = hint.kind
                value = hint.value
                url = hint.url
            }
        }
        func distance(_ hint: Hint) -> (Int, Int, Int) {
            let row = hint.spans.map(\.row).min { abs($0 - cursorRow) < abs($1 - cursorRow) } ?? 0
            return (abs(row - cursorRow), -row, -(hint.spans.first?.columns.lowerBound ?? 0))
        }
        var order: [Key] = []
        var best: [Key: (Int, Int, Int)] = [:]
        for hint in hints {
            let key = Key(hint)
            let place = distance(hint)
            if let known = best[key] {
                if place < known { best[key] = place }
            } else {
                best[key] = place
                order.append(key)
            }
        }
        order.sort { best[$0]! < best[$1]! }
        let labels = Dictionary(uniqueKeysWithValues: zip(order, Self.labels(count: order.count, alphabet: alphabet)))
        return hints.map { hint in
            var hint = hint
            hint.label = labels[Key(hint)] ?? ""
            return hint
        }
    }

    // MARK: Keys

    /// Hints on the screen and the keys typed so far.
    public struct Session: Sendable, Equatable {
        public private(set) var hints: [Hint]
        public private(set) var typed = ""
        /// A key was typed with Shift: the pick opens or pastes.
        public private(set) var opens = false

        public init(hints: [Hint]) {
            self.hints = hints
        }

        /// What a key does.
        public enum Step: Sendable, Equatable {
            /// The keys so far start some labels: wait for the next.
            case more
            /// The keys are a label: hints leave, and the match is picked;
            /// `open` when a key had Shift.
            case pick(Hint, open: Bool)
            /// Escape, or a key that starts no label: hints leave.
            case leave
        }

        /// The hints whose labels start with the keys typed so far.
        public var shown: [Hint] { hints.filter { $0.label.hasPrefix(typed) && !$0.label.isEmpty } }

        /// A key of the keyboard as a letter of the US layout (nil for
        /// any other key), with or without Shift.
        public mutating func type(_ letter: Character?, shift: Bool) -> Step {
            guard let letter else { return .leave }
            let next = typed + String(letter).lowercased()
            guard hints.contains(where: { $0.label.hasPrefix(next) }) else { return .leave }
            typed = next
            opens = opens || shift
            if let hint = hints.first(where: { $0.label == next }) { return .pick(hint, open: opens) }
            return .more
        }
    }

    /// The letters of the US layout by the Mac's key code, so the labels
    /// work with a Persian input source too.
    public static func letter(keyCode: UInt16) -> Character? {
        let letters: [UInt16: Character] = [
            0: "a", 1: "s", 2: "d", 3: "f", 4: "h", 5: "g", 6: "z", 7: "x", 8: "c", 9: "v", 11: "b", 12: "q", 13: "w",
            14: "e", 15: "r", 16: "y", 17: "t", 31: "o", 32: "u", 34: "i", 35: "p", 37: "l", 38: "j", 40: "k", 45: "n",
            46: "m",
        ]
        return letters[keyCode]
    }

    // MARK: A pick

    /// What a pick does.
    public enum Action: Sendable, Equatable {
        /// The text goes on the pasteboard.
        case copy(String)
        /// The text goes to the program as a paste.
        case paste(String)
        /// The browser, the mail app or the Finder (`Links.target`).
        case open(Links.Target)
        /// The editor opens a file at a line.
        case edit(arguments: [String], folder: String)
    }

    /// What picking `hint` does: without Shift it copies; with Shift a URL
    /// opens as a click opens it, a file of this Mac opens in the editor
    /// (with a line and `editor`) or shows in the Finder
    /// (`FileLocation.action`), and anything else, also a URL or a file
    /// that cannot open, is pasted. `folder` is the shell's folder on this
    /// Mac (nil on another host, or not known).
    public static func action(
        for hint: Hint, open: Bool, editor: EditorCommand?, folder: String?, home: String = NSHomeDirectory(),
        exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> Action {
        guard open else { return .copy(hint.value) }
        if let url = hint.url, let target = Links.target(url) { return .open(target) }
        if let location = hint.location {
            switch location.action(editor: editor, folder: folder, home: home, exists: exists) {
            case .edit(let arguments, let folder)?: return .edit(arguments: arguments, folder: folder)
            case .reveal(let url)?: return .open(.reveal(url))
            case nil: break
            }
        }
        return .paste(hint.value)
    }
}
