import Foundation

/// One line of the command palette: a menu action, an open tab or an action
/// of the palette's own.
public struct PaletteItem: Sendable, Equatable, Identifiable {
    /// What names it across openings, for the recently used ones.
    public var id: String
    /// What the line says, and what the query is matched to first.
    public var title: String
    /// The grey text beside it: the menu, or the tab's folder.
    public var detail: String
    /// The key equivalent as the menu shows it (⇧⌘P), or empty.
    public var shortcut: String
    /// Other words it is found by ("zoom in" for Bigger); never highlighted.
    public var keywords: [String]
    /// The title in grey too: a line that asks for nothing (an idle agent).
    public var dimmed: Bool
    /// The picture before the title (⌘T's lines); nil for none.
    public var icon: PaletteIcon?
    /// The colour of the icon and of the right side; nil for grey.
    public var tint: TabColors.Color?

    public init(
        id: String, title: String, detail: String = "", shortcut: String = "", keywords: [String] = [], dimmed: Bool = false,
        icon: PaletteIcon? = nil, tint: TabColors.Color? = nil
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.shortcut = shortcut
        self.keywords = keywords
        self.dimmed = dimmed
        self.icon = icon
        self.tint = tint
    }
}

/// The picture before a palette line's title, as a rule writes it in one
/// word: a path to an image file (it starts with `/` or `~`), an SF Symbol's
/// name (lower-case letters, digits and dots, such as `server.rack`), or
/// else text, such as an emoji, drawn as it is.
public enum PaletteIcon: Sendable, Equatable {
    case image(path: String)
    case symbol(String)
    case text(String)

    /// Nil for an empty word.
    public init?(_ word: String) {
        let word = word.trimmingCharacters(in: .whitespaces)
        guard !word.isEmpty else { return nil }
        if word.hasPrefix("/") || word.hasPrefix("~") {
            self = .image(path: word)
        } else if word.first?.isLetter == true,
            word.unicodeScalars.allSatisfy({ ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "." })
        {
            self = .symbol(word)
        } else {
            self = .text(word)
        }
    }
}

/// The ranking of the command palette: which items a query finds, in which
/// order, and which letters to highlight.
public enum Palette {
    /// An item the query found, with the places of the matched letters in
    /// its title and in its detail (offsets of `Character`s).
    public struct Row: Sendable, Equatable {
        public var item: PaletteItem
        public var score: Int
        public var titleMatches: [Int]
        public var detailMatches: [Int]
    }

    /// What a match in the keywords or in the detail costs against the
    /// same match in the title.
    static let keywordCost = 8
    static let detailCost = 16

    /// The items `query` finds, best first. An empty query keeps every item:
    /// the recently used first (`recent`, the latest first), then the rest
    /// in their order. Otherwise the score decides, then the recent use,
    /// then the shorter title, then the order. An item is matched in its
    /// title, else in its keywords or detail, which score a little less.
    public static func rank(_ items: [PaletteItem], query: String, recent: [String] = []) -> [Row] {
        let used = Dictionary(recent.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let found = items.enumerated().compactMap { index, item -> (Row, Int)? in
            row(item, query: query).map { ($0, index) }
        }
        return found.sorted { left, right in
            let (a, aIndex) = left
            let (b, bIndex) = right
            if a.score != b.score { return a.score > b.score }
            let aUsed = used[a.item.id] ?? Int.max
            let bUsed = used[b.item.id] ?? Int.max
            if aUsed != bUsed { return aUsed < bUsed }
            if !query.isEmpty, a.item.title.count != b.item.title.count { return a.item.title.count < b.item.title.count }
            return aIndex < bIndex
        }.map(\.0)
    }

    /// One item's row for `query`, or nil when the query does not find it.
    static func row(_ item: PaletteItem, query: String) -> Row? {
        let title = Fuzzy.match(query, in: item.title)
        let keyword = item.keywords.compactMap { Fuzzy.match(query, in: $0) }.map(\.score).max().map { $0 - keywordCost }
        let detail = item.detail.isEmpty ? nil : Fuzzy.match(query, in: item.detail)
        let detailScore = detail.map { $0.score - detailCost }
        let best = [title?.score, keyword, detailScore].compactMap(\.self).max()
        guard let best else { return nil }
        if let title, title.score == best {
            return Row(item: item, score: best, titleMatches: title.positions, detailMatches: [])
        }
        if let detail, detailScore == best {
            return Row(item: item, score: best, titleMatches: [], detailMatches: detail.positions)
        }
        return Row(item: item, score: best, titleMatches: [], detailMatches: [])
    }

    /// Other words for the menu's items, by their title: the palette finds
    /// Bigger by "zoom in" too.
    public static func keywords(forMenuTitle title: String) -> [String] {
        switch title {
        case "Bigger": ["Zoom In", "Increase Font Size"]
        case "Smaller": ["Zoom Out", "Decrease Font Size"]
        case "Actual Size": ["Reset Zoom", "Reset Font Size"]
        case "Reload Configuration": ["Settings", "Preferences", "Refresh Config"]
        case "Close Tab": ["Exit"]
        case "Find…": ["Search"]
        case "Agents…": ["Program Status", "Blocked Agents", "Coding Agents"]
        default: []
        }
    }

    /// A folder as the palette shows it: the home folder as ~.
    public static func abbreviate(_ folder: String, home: String) -> String {
        guard !home.isEmpty, home != "/" else { return folder }
        let base = home.hasSuffix("/") ? String(home.dropLast()) : home
        if folder == base { return "~" }
        if folder.hasPrefix(base + "/") { return "~" + folder.dropFirst(base.count) }
        return folder
    }
}

/// The palette's recently used items, the latest first.
public struct PaletteHistory: Sendable, Equatable {
    /// The most it keeps.
    public static let limit = 30
    public private(set) var ids: [String] = []

    public init() {}

    /// `id` was used: it goes first.
    public mutating func use(_ id: String) {
        ids.removeAll { $0 == id }
        ids.insert(id, at: 0)
        if ids.count > Self.limit { ids.removeLast(ids.count - Self.limit) }
    }
}

/// A key equivalent as a menu shows it: the modifiers in the order ⌃⌥⇧⌘,
/// then the key. A menu item's upper-case letter means Shift.
public struct Shortcut: Sendable, Equatable {
    public var key: String
    public var control: Bool
    public var option: Bool
    public var shift: Bool
    public var command: Bool

    public init(key: String, control: Bool = false, option: Bool = false, shift: Bool = false, command: Bool = false) {
        self.key = key
        self.control = control
        self.option = option
        self.shift = shift
        self.command = command
    }

    /// The text, such as ⇧⌘P; empty when there is no key.
    public var text: String {
        guard let first = key.unicodeScalars.first else { return "" }
        let letter = key.count == 1 && first.properties.isAlphabetic
        let shifted = shift || (letter && key != key.lowercased())
        var text = ""
        if control { text += "⌃" }
        if option { text += "⌥" }
        if shifted { text += "⇧" }
        if command { text += "⌘" }
        return text + Self.name(key)
    }

    static func name(_ key: String) -> String {
        switch key {
        case "\r": "↩"
        case "\t": "⇥"
        case "\u{1B}": "⎋"
        case " ": "Space"
        case "\u{08}", "\u{7F}": "⌫"
        case "\u{F728}": "⌦"
        case "\u{F700}": "↑"
        case "\u{F701}": "↓"
        case "\u{F702}": "←"
        case "\u{F703}": "→"
        case "\u{F72C}": "⇞"
        case "\u{F72D}": "⇟"
        case "\u{F729}": "↖"
        case "\u{F72B}": "↘"
        default:
            if let scalar = key.unicodeScalars.first, key.unicodeScalars.count == 1,
                (0xF704...0xF70F).contains(scalar.value)
            {
                "F\(scalar.value - 0xF704 + 1)"
            } else {
                key.uppercased()
            }
        }
    }
}
