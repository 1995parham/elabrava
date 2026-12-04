import Foundation

/// The fonts the app carries and how the terminal chooses among them, as
/// plain data; ElabravaUI makes the Core Text fonts from it.
public enum Typeface {
    /// The family that an empty `font.family`, or one that is not installed,
    /// falls back to.
    public static let defaultFamily = "JetBrains Mono"

    /// The main families the app carries, the default first: one of them
    /// draws even on a Mac that has none of them installed.
    public static let families = [defaultFamily, "Maple Mono"]

    /// The family of Persian and Arabic letters.
    public static let persian = "Vazir Code WOL"

    /// The family of the icons in shell prompts (powerline, devicons).
    public static let symbols = "Symbols Nerd Font Mono"

    /// The families a character goes to when the main family has no glyph
    /// for it, in order, before macOS's own fallback.
    public static let cascade = [persian, symbols]

    /// The font files in `Sources/ElabravaUI/Fonts`, which the app registers
    /// for its own process when it starts.
    public static let files = [
        "JetBrainsMono-Regular.ttf", "JetBrainsMono-Bold.ttf", "JetBrainsMono-Italic.ttf",
        "JetBrainsMono-BoldItalic.ttf", "MapleMono-Regular.ttf", "MapleMono-Bold.ttf", "MapleMono-Italic.ttf",
        "MapleMono-BoldItalic.ttf", "MapleMono-Medium.ttf", "MapleMono-MediumItalic.ttf", "Vazir-Code-WOL.ttf",
        "SymbolsNerdFontMono-Regular.ttf",
    ]

    /// The heights a line may have (`font.line_height`), as a factor of the
    /// font's own: below 1 the letters of two rows would overlap.
    public static let lineHeights = 1.0...2.0

    /// A cell's height for `font.line_height` and the space above its text:
    /// `natural` (the font's ascent, descent and leading, in whole points)
    /// grows by the factor to whole points, and the text sits in the middle,
    /// so the extra space is half above and half below it.
    public static func cellHeight(natural: Double, lineHeight: Double) -> (height: Double, inset: Double) {
        let height = max(natural, (natural * lineHeight).rounded(.up))
        return (height, ((height - natural) / 2).rounded(.down))
    }

    /// The OpenType features of the main family's faces (`font.features`):
    /// the configured ones, and the ligatures off unless one of them names
    /// them, because a cell draws its own letter when the list is empty.
    /// An empty list gives none: the view then needs no shaping.
    public static func featureSettings(_ features: [FontFeature]) -> [FontFeature] {
        guard !features.isEmpty else { return [] }
        let named = Set(features.map(\.tag))
        return features + ["calt", "liga", "clig"].filter { !named.contains($0) }.map { FontFeature(tag: $0, value: 0) }
    }

    /// The family to draw with: the configured one when it is installed,
    /// else the default.
    public static func family(_ configured: String, installed: (String) -> Bool) -> String {
        let name = configured.trimmingCharacters(in: .whitespaces)
        return name.isEmpty || !installed(name) ? defaultFamily : name
    }

    /// The scale of the Persian font, so that its letters fill the grid's
    /// cells: across, its advance becomes the cell's width; up and down, it
    /// grows as much as the main font is wider than it, so the letters keep
    /// close to their shape. `advance` is the Persian font's advance and
    /// `mainAdvance` the main font's, both at the size of the text.
    public static func persianScale(cellWidth: Double, advance: Double, mainAdvance: Double) -> (x: Double, y: Double) {
        guard advance > 0, cellWidth > 0, mainAdvance > 0 else { return (1, 1) }
        return (cellWidth / advance, mainAdvance / advance)
    }

    /// The slant of italic and bold italic Persian: Vazir Code has no
    /// italic face, so the italic faces' cascade gives it an oblique matrix,
    /// which moves a point this much to the right for each point up.
    public static let italicSlant = 0.2

    /// The stroke of bold Persian, in percent of the font size: Vazir Code
    /// has no bold face, so the view draws its glyphs with a stroke of their
    /// own colour around the fill. Negative, as `strokeWidth` wants for a
    /// stroke and a fill.
    public static let boldStroke = -5.0

    /// The matrix of Vazir Code in a face's cascade, as the a, b, c and d
    /// of an affine transform: the scale of `persianScale`, slanted by
    /// `italicSlant` in an italic face. A slant does not change an advance,
    /// so the letters keep their cells.
    public static func persianMatrix(scale: (x: Double, y: Double), italic: Bool)
        -> (a: Double, b: Double, c: Double, d: Double)
    {
        (scale.x, 0, italic ? italicSlant * scale.y : 0, scale.y)
    }

    /// Whether a grapheme is an icon of Symbols Nerd Font Mono: its first
    /// scalar is in a private use area (U+E000 to U+F8FF, planes 15 and 16).
    public static func isSymbol(_ text: String) -> Bool {
        guard let scalar = text.unicodeScalars.first else { return false }
        return (0xE000...0xF8FF).contains(scalar.value) || (0xF0000...0x10FFFD).contains(scalar.value)
    }

    /// The scale of the icons in the cascade, the same across and up and
    /// down: an icon `advance` wide (Symbols Nerd Font Mono is 1 em, about
    /// 1.5 cells) shrinks to one cell; a narrower one keeps its size.
    public static func symbolScale(cellWidth: Double, advance: Double) -> Double {
        guard advance > 0, cellWidth > 0 else { return 1 }
        return min(1, cellWidth / advance)
    }

    /// How the view draws an icon in its cells, about the start of its
    /// baseline: scaled by `scale`, moved right by `offset` and up by `lift`
    /// (in points).
    public struct SymbolPlace: Equatable, Sendable {
        public var scale: Double
        public var offset: Double
        public var lift: Double
    }

    /// Where an icon goes in `columns` cells (two for a cell the terminal
    /// marks wide). `width` is the icon as Core Text lays it out, with the
    /// cascade's matrix when macOS applies it (macOS 26 does not): wider
    /// than its cells, it is scaled down, keeping its aspect. It is centred
    /// across its cells, and its em box is centred up and down on the cell,
    /// whose baseline is `baseline` below its top. `em` is the symbols
    /// font's advance, ascent and descent at the size of the text, unscaled.
    public static func symbolPlace(
        width: Double, columns: Int, cellWidth: Double, cellHeight: Double, baseline: Double,
        em: (advance: Double, ascent: Double, descent: Double)
    ) -> SymbolPlace {
        let room = Double(max(columns, 1)) * cellWidth
        guard width > 0, room > 0, em.advance > 0 else { return SymbolPlace(scale: 1, offset: 0, lift: 0) }
        let scale = min(1, room / width)
        let drawn = width * scale
        let size = drawn / em.advance
        let lift = (baseline - cellHeight / 2) - size * (em.ascent - em.descent) / 2
        return SymbolPlace(scale: scale, offset: (room - drawn) / 2, lift: lift)
    }
}

/// One OpenType feature of `font.features`, as Ghostty writes it: `calt`
/// or `+calt` turns it on, `-calt` off, and `cv04=2` picks a value.
public struct FontFeature: Equatable, Hashable, Sendable {
    /// The feature's four letters, such as `calt` or `cv04`.
    public var tag: String
    /// 0 turns it off, 1 on; some features take a higher value.
    public var value: Int

    public init(tag: String, value: Int) {
        self.tag = tag
        self.value = value
    }

    /// Reads `calt`, `+calt`, `-calt` or `cv04=2`; nil for anything else.
    public init?(_ text: String) {
        var name = Substring(text.trimmingCharacters(in: .whitespaces))
        var value = 1
        if let equals = name.firstIndex(of: "=") {
            guard let number = Int(name[name.index(after: equals)...]), number >= 0 else { return nil }
            value = number
            name = name[..<equals]
        } else if name.first == "-" || name.first == "+" {
            value = name.first == "-" ? 0 : 1
            name = name.dropFirst()
        }
        guard name.count == 4, name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        self.init(tag: String(name), value: value)
    }

    /// Every entry of `texts` read, or nil when one is not a feature.
    public static func list(_ texts: [String]) -> [FontFeature]? {
        let features = texts.compactMap(FontFeature.init)
        return features.count == texts.count ? features : nil
    }
}
