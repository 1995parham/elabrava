import Foundation

/// The look of ⌘T's lines: an icon and a colour for each, from the
/// person's rules (`[tmux] picker`), else the tab's colour rule
/// (`[tab_colors]`) for its colour, else the kind's own.
extension TmuxPicker {
    /// What a rule looks at.
    public enum Kind: String, Sendable, CaseIterable {
        /// A running session, by its name; also "New Session".
        case session
        /// A tmuxp layout, by its file's name or its session.
        case layout
        /// An ssh host, by its name.
        case host
        /// Shell Tab.
        case shell
    }

    /// One rule: `kind:pattern icon`, with a colour after it or not, such as
    /// `host:prod-* server.rack red` or `layout:main 🏠`. The pattern is a
    /// tab colour rule's (`*` any text, `?` one character, case ignored).
    public struct Rule: Sendable, Equatable {
        public var kind: Kind
        public var pattern: String
        public var icon: PaletteIcon
        public var color: TabColors.Color?

        public init(kind: Kind, pattern: String, icon: PaletteIcon, color: TabColors.Color? = nil) {
            self.kind = kind
            self.pattern = pattern
            self.icon = icon
            self.color = color
        }

        /// The icon is the last word, or the one before a last word that is
        /// a colour; the kind runs to the first `:`, and the pattern is what
        /// is between, so it may hold spaces ("Avee Health").
        public init(_ text: String) throws(TabColors.Problem) {
            let form = "a rule is \"kind:pattern icon\" or \"kind:pattern icon colour\""
            var words = text.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            var color: TabColors.Color?
            if words.count >= 3, let last = TabColors.Color(words[words.count - 1]) {
                color = last
                words.removeLast()
            }
            guard words.count >= 2, let icon = PaletteIcon(words.removeLast()) else { throw TabColors.Problem(form) }
            let head = words.joined(separator: " ")
            guard let colon = head.firstIndex(of: ":") else { throw TabColors.Problem(form) }
            guard let kind = Kind(rawValue: head[..<colon].lowercased()) else {
                throw TabColors.Problem("the kind is session, layout, host or shell")
            }
            let pattern = head[head.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !pattern.isEmpty else { throw TabColors.Problem("the pattern is empty") }
            self.init(kind: kind, pattern: pattern, icon: icon, color: color)
        }

        func matches(_ kind: Kind, _ names: [String]) -> Bool {
            kind == self.kind && names.contains { Glob.matches(pattern, $0, folders: false) }
        }
    }

    /// The rules of `[tmux] picker`, or the first that cannot be read, as
    /// "rule 2, \"hots:prod x\": the kind is …".
    public static func rules(_ texts: [String]) -> Result<[Rule], TabColors.Problem> {
        var rules: [Rule] = []
        for (index, text) in texts.enumerated() {
            do {
                rules.append(try Rule(text))
            } catch {
                return .failure(TabColors.Problem("rule \(index + 1), \"\(text)\": \(error.message)"))
            }
        }
        return .success(rules)
    }

    /// What decides the lines' look.
    public struct Style: Sendable, Equatable {
        /// `[tmux] picker`.
        public var rules: [Rule]
        /// `[tab_colors] rules`: a session's or a host's line takes the
        /// colour its tab would take.
        public var tabColors: [TabColors.Rule]

        public init(rules: [Rule] = [], tabColors: [TabColors.Rule] = []) {
            self.rules = rules
            self.tabColors = tabColors
        }

        /// The icon and the colour of a line of `kind` for `names` (the
        /// first is the line's own), with `subject` for the tab colour rules.
        func look(_ kind: Kind, _ names: [String], subject: TabColors.Subject?, default given: Look) -> Look {
            let rule = rules.first { $0.matches(kind, names) }
            let tab = subject.flatMap { subject in
                tabColors.first { $0.kind != .folder && $0.kind != .title && $0.matches(subject, home: "") }?.color
            }
            return Look(icon: rule?.icon ?? given.icon, tint: rule?.color ?? tab ?? given.tint)
        }
    }

    /// A line's icon and colour.
    struct Look: Equatable {
        var icon: PaletteIcon
        var tint: TabColors.Color?
    }

    /// Each kind's own look; the theme's colours, so they follow light and dark.
    static let sessionLook = Look(icon: .symbol("terminal.fill"), tint: .palette(2))
    static let newSessionLook = Look(icon: .symbol("plus.circle.fill"), tint: .palette(2))
    static let layoutLook = Look(icon: .symbol("square.grid.2x2.fill"), tint: .palette(3))
    static let hostLayoutLook = Look(icon: .symbol("desktopcomputer"), tint: .palette(5))
    static let hostLook = Look(icon: .symbol("network"), tint: .palette(4))
    static let shellLook = Look(icon: .symbol("apple.terminal"), tint: .palette(6))
}
