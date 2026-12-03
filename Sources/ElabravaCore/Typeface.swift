import Foundation

/// The fonts the app carries and how the terminal chooses among them, as
/// plain data; ElabravaUI makes the Core Text fonts from it.
public enum Typeface {
    /// The family that an empty `font.family`, or one that is not installed,
    /// falls back to.
    public static let defaultFamily = "JetBrains Mono"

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
        "JetBrainsMono-BoldItalic.ttf", "Vazir-Code-WOL.ttf", "SymbolsNerdFontMono-Regular.ttf",
    ]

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
}
