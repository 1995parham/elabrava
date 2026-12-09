import Foundation

/// A colour for each tab, by rules (`[tab_colors]`): a tab of a production
/// host red, the `Main` tmux session orange, a work folder blue. The rules
/// are read, matched and picked here; the view draws the colour as a strip
/// under the tab bar and as a square in the tab's title.
public enum TabColors {
    /// What a rule looks at.
    public enum Kind: String, Sendable, CaseIterable {
        /// The ssh host the tab is on.
        case host
        /// The tmux session the tab's client shows (`[tmux] tabs`).
        case session
        /// The shell's folder on this Mac.
        case folder
        /// The tab's title.
        case title
    }

    /// A colour as a rule or `ctl color` writes it: `#rgb`, `#rrggbb`, or a
    /// name of the theme's 16 colours, which follows the theme.
    public enum Color: Sendable, Equatable {
        case rgb(RGB)
        /// 0 to 15: black, red, green, yellow, blue, magenta, cyan, white,
        /// then the bright eight.
        case palette(Int)

        public static let names = ["black", "red", "green", "yellow", "blue", "magenta", "cyan", "white"]

        /// Nil for anything else; case is ignored.
        public init?(_ text: String) {
            let text = text.lowercased()
            if text.hasPrefix("#") {
                let digits = text.dropFirst()
                guard digits.count == 3 || digits.count == 6, digits.allSatisfy(\.isHexDigit) else { return nil }
                let full = digits.count == 3 ? String(digits.flatMap { [$0, $0] }) : String(digits)
                guard let rgb = RGB(hex: "#" + full) else { return nil }
                self = .rgb(rgb)
            } else if let index = Self.names.firstIndex(of: text) {
                self = .palette(index)
            } else if text.hasPrefix("bright-"), let index = Self.names.firstIndex(of: String(text.dropFirst(7))) {
                self = .palette(index + 8)
            } else {
                return nil
            }
        }

        /// The colour in `theme`.
        public func resolved(in theme: Theme) -> RGB {
            switch self {
            case .rgb(let rgb): rgb
            case .palette(let index): index < theme.palette.count ? theme.palette[index] : theme.foreground
            }
        }
    }

    /// One rule: `kind:pattern colour`, such as `host:prod-* #e5484d`.
    public struct Rule: Sendable, Equatable {
        public var kind: Kind
        public var pattern: String
        public var color: Color

        public init(kind: Kind, pattern: String, color: Color) {
            self.kind = kind
            self.pattern = pattern
            self.color = color
        }

        /// The colour is the last word; the kind runs to the first `:`, and
        /// the pattern is what is between, so a title's pattern may hold
        /// spaces.
        public init(_ text: String) throws(Problem) {
            let text = text.trimmingCharacters(in: .whitespaces)
            guard let space = text.lastIndex(where: { $0 == " " || $0 == "\t" }) else {
                throw Problem("a rule is \"kind:pattern colour\"")
            }
            let head = text[..<space].trimmingCharacters(in: .whitespaces)
            let word = String(text[text.index(after: space)...])
            guard let colon = head.firstIndex(of: ":") else { throw Problem("a rule is \"kind:pattern colour\"") }
            guard let kind = Kind(rawValue: head[..<colon].lowercased()) else {
                throw Problem("the kind is host, session, folder or title")
            }
            let pattern = head[head.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !pattern.isEmpty else { throw Problem("the pattern is empty") }
            guard let color = Color(word) else {
                throw Problem("the colour is #rgb, #rrggbb or a name such as red or bright-blue")
            }
            self.init(kind: kind, pattern: pattern, color: color)
        }

        /// Whether the rule's pattern matches what `subject` has of its kind.
        public func matches(_ subject: Subject, home: String) -> Bool {
            switch kind {
            case .host: subject.hosts.contains { Glob.matches(pattern, $0, folders: false) }
            case .session: subject.session.map { Glob.matches(pattern, $0, folders: false) } ?? false
            case .title: subject.title.map { !$0.isEmpty && Glob.matches(pattern, $0, folders: false) } ?? false
            case .folder: subject.folder.map { Glob.folder(pattern, matches: $0, home: home) } ?? false
            }
        }
    }

    /// Why a rule cannot be read.
    public struct Problem: Error, Sendable, Equatable {
        public var message: String
        public init(_ message: String) { self.message = message }
    }

    /// The rules of `[tab_colors] rules`, or the first that cannot be read,
    /// as "rule 2, \"hots:prod red\": the kind is …".
    public static func rules(_ texts: [String]) -> Result<[Rule], Problem> {
        var rules: [Rule] = []
        for (index, text) in texts.enumerated() {
            do {
                rules.append(try Rule(text))
            } catch {
                return .failure(Problem("rule \(index + 1), \"\(text)\": \(error.message)"))
            }
        }
        return .success(rules)
    }

    /// Where the colour shows (`[tab_colors] style`).
    public enum Style: String, Sendable, CaseIterable {
        /// A strip under the tab bar, over the terminal.
        case strip
        /// A coloured square before the tab's title, which the tab bar shows.
        case title
        case both

        public var showsStrip: Bool { self != .title }
        public var showsTitle: Bool { self != .strip }
    }

    /// `[tab_colors]`.
    public struct Options: Sendable, Equatable {
        public var rules: [Rule]
        public var style: Style
        /// A program may colour its tab with iTerm2's OSC 6 when no rule does.
        public var fromPrograms: Bool
        /// An icon at the end of each tab in the tab bar (`TabIcon`), which
        /// takes the colour's square, the program status and the progress
        /// out of the title while the tab bar shows.
        public var icons: Bool

        public init(rules: [Rule] = [], style: Style = .both, fromPrograms: Bool = true, icons: Bool = true) {
            self.rules = rules
            self.style = style
            self.fromPrograms = fromPrograms
            self.icons = icons
        }
    }

    /// What the rules look at in one tab.
    public struct Subject: Sendable, Equatable {
        /// The tmux session its client shows.
        public var session: String?
        /// The hosts it is on: the one ⌘T opened it for, the one its shell
        /// reports (OSC 7), the one of the ssh command it runs. A host rule
        /// matches any of them.
        public var hosts: [String]
        /// The shell's folder on this Mac.
        public var folder: String?
        /// The title the tab shows, before the marks.
        public var title: String?

        public init(session: String? = nil, hosts: [String] = [], folder: String? = nil, title: String? = nil) {
            self.session = session
            self.hosts = hosts
            self.folder = folder
            self.title = title
        }
    }

    /// The colour of a tab: the one `ctl color` chose, else the first rule
    /// that matches, else the program's (OSC 6) when `fromPrograms`; nil
    /// for none. A rule's theme name is the colour of `theme`.
    public static func color(
        _ options: Options, subject: Subject, chosen: Color?, program: RGB?, theme: Theme, home: String
    ) -> RGB? {
        if let chosen { return chosen.resolved(in: theme) }
        if let rule = options.rules.first(where: { $0.matches(subject, home: home) }) {
            return rule.color.resolved(in: theme)
        }
        return options.fromPrograms ? program : nil
    }

    // MARK: The title's mark

    /// The coloured squares a title can carry, since a tab's title is
    /// plain text: each with a colour near the emoji's own.
    static let marks: [(mark: String, color: RGB)] = [
        ("🟥", RGB(red: 0xe0, green: 0x39, blue: 0x3e)), ("🟧", RGB(red: 0xf4, green: 0x90, blue: 0x0c)),
        ("🟨", RGB(red: 0xfd, green: 0xcb, blue: 0x58)), ("🟩", RGB(red: 0x78, green: 0xb1, blue: 0x59)),
        ("🟦", RGB(red: 0x55, green: 0xac, blue: 0xee)), ("🟪", RGB(red: 0xaa, green: 0x8e, blue: 0xd6)),
        ("🟫", RGB(red: 0xc1, green: 0x69, blue: 0x4f)), ("⬛", RGB(red: 0x31, green: 0x37, blue: 0x3d)),
        ("⬜", RGB(red: 0xe6, green: 0xe7, blue: 0xe8)),
    ]

    /// The square nearest to `color` (by the "redmean" distance, which
    /// weighs red, green and blue as the eye does, roughly).
    public static func mark(for color: RGB) -> String {
        func distance(_ a: RGB, _ b: RGB) -> Double {
            let mean = (Double(a.red) + Double(b.red)) / 2
            let (red, green, blue) = (
                Double(a.red) - Double(b.red), Double(a.green) - Double(b.green), Double(a.blue) - Double(b.blue)
            )
            return (2 + mean / 256) * red * red + 4 * green * green + (2 + (255 - mean) / 256) * blue * blue
        }
        return marks.min { distance($0.color, color) < distance($1.color, color) }!.mark
    }

    /// A tab's title with its colour's square in front.
    public static func title(_ title: String, mark: String?) -> String {
        mark.map { "\($0) \(title)" } ?? title
    }

    /// A title without the square in front, as a session or a closed tab
    /// keeps it: the colour comes from the rules again.
    public static func withoutMark(_ title: String) -> String {
        for (mark, _) in marks where title.hasPrefix(mark + " ") { return String(title.dropFirst(mark.count + 1)) }
        return title
    }

    // MARK: OSC 6

    /// iTerm2's tab colour, OSC 6: `6;1;bg;red;brightness;N` (and `green`,
    /// `blue`), each 0 to 255, sets one part of the colour, the parts not
    /// set yet being 0; `6;1;bg;*;default` takes it away. Anything else is
    /// not this report.
    public enum ProgramReport: Sendable, Equatable {
        case part(Part, UInt8)
        case reset

        public enum Part: String, Sendable { case red, green, blue }

        public init?(_ content: String) {
            let fields = content.split(separator: ";", omittingEmptySubsequences: false)
            guard fields.count >= 5, fields[0] == "6", fields[1] == "1", fields[2] == "bg" else { return nil }
            if fields.count == 5, fields[3] == "*", fields[4] == "default" {
                self = .reset
                return
            }
            guard fields.count == 6, fields[4] == "brightness", let part = Part(rawValue: String(fields[3])),
                let value = Int(fields[5]), (0...255).contains(value)
            else { return nil }
            self = .part(part, UInt8(value))
        }

        /// The colour after the report, from the one before.
        public func applied(to color: RGB?) -> RGB? {
            switch self {
            case .reset: return nil
            case .part(let part, let value):
                var color = color ?? RGB(red: 0, green: 0, blue: 0)
                switch part {
                case .red: color.red = value
                case .green: color.green = value
                case .blue: color.blue = value
                }
                return color
            }
        }
    }
}

extension RGB {
    /// `#rrggbb`, as the control socket gives it.
    public var hex: String { String(format: "#%02x%02x%02x", red, green, blue) }
}

/// The patterns of `[tab_colors] rules`: `*` is any run of characters, `?`
/// one character, case ignored. In a folder `*` and `?` stay inside one
/// folder's name, `**` crosses folders, a `~` at the start is the home
/// folder, and a pattern that ends in `/**` matches that folder too. A
/// character is a Unicode scalar, not a grapheme: the zero-width
/// non-joiner of a Persian name joins its letter into one grapheme, and
/// `کار*` must still match `کار‌ها`.
enum Glob {
    private enum Token: Equatable {
        case scalar(Unicode.Scalar)
        case one
        case some
        case any
    }

    static func matches(_ pattern: String, _ text: String, folders: Bool) -> Bool {
        let tokens = self.tokens(pattern.lowercased(), folders: folders)
        let text = Array(text.lowercased().unicodeScalars)
        // `match[i][j]`: whether the first i tokens match the first j
        // characters.
        var match = [[Bool]](repeating: [Bool](repeating: false, count: text.count + 1), count: tokens.count + 1)
        match[0][0] = true
        for (i, token) in tokens.enumerated() {
            for j in 0...text.count {
                switch token {
                case .some, .any:
                    // Nothing more, or one more character that it may take.
                    let more = j > 0 && match[i + 1][j - 1] && (token == .any || !folders || text[j - 1] != "/")
                    match[i + 1][j] = match[i][j] || more
                case .one:
                    match[i + 1][j] = j > 0 && match[i][j - 1] && (!folders || text[j - 1] != "/")
                case .scalar(let scalar):
                    match[i + 1][j] = j > 0 && match[i][j - 1] && text[j - 1] == scalar
                }
            }
        }
        return match[tokens.count][text.count]
    }

    /// Whether a folder pattern matches `folder`, an absolute path.
    static func folder(_ pattern: String, matches folder: String, home: String) -> Bool {
        var pattern = pattern
        if pattern == "~" || pattern.hasPrefix("~/") { pattern = home + pattern.dropFirst() }
        let folder = trimmed(folder)
        if matches(trimmed(pattern), folder, folders: true) { return true }
        // `~/work/**` is `~/work` and every folder in it.
        return pattern.hasSuffix("/**") && matches(trimmed(String(pattern.dropLast(3))), folder, folders: true)
    }

    /// A path without the slash at its end, but `/`.
    private static func trimmed(_ path: String) -> String {
        var path = path
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }

    private static func tokens(_ pattern: String, folders: Bool) -> [Token] {
        var tokens: [Token] = []
        var characters = Substring(pattern).unicodeScalars
        while let character = characters.first {
            characters = characters.dropFirst()
            switch character {
            case "*":
                let double = characters.first == "*"
                if double { characters = characters.dropFirst() }
                let token: Token = double || !folders ? .any : .some
                // Stars in a row are one.
                if let last = tokens.last, last == .some || last == .any {
                    tokens[tokens.count - 1] = last == .any || token == .any ? .any : .some
                } else {
                    tokens.append(token)
                }
            case "?": tokens.append(.one)
            default: tokens.append(.scalar(character))
            }
        }
        return tokens
    }
}
