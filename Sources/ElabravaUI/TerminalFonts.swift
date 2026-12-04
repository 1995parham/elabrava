import AppKit
import CoreText
import ElabravaCore

/// The four faces of the terminal's family, each with the cascade of
/// `Typeface`: a character the family has no glyph for goes to Vazir Code,
/// then to Symbols Nerd Font Mono, then to macOS's own fallback. Vazir Code
/// has no bold or italic: the italic faces slant it, and the view strokes
/// it in bold cells (`strokesBold`).
struct TerminalFonts {
    let regular: NSFont
    let bold: NSFont
    let italic: NSFont
    let boldItalic: NSFont
    /// The size of one cell, from the regular face and `font.line_height`.
    let cell: CGSize
    /// The space above the text in a cell: half of what `font.line_height`
    /// adds, so the text sits in the middle of a taller cell.
    let inset: CGFloat
    /// The shaper of the cells' letters when `font.features` names any, so
    /// that ligatures and character variants apply; nil draws each letter
    /// with its plain glyph.
    let shaper: GlyphShaper?
    /// The icons' font at the size of the text, without the cascade's
    /// scale: its advance (1 em), ascent and descent, for `Typeface.symbolPlace`.
    let symbolEm: (advance: Double, ascent: Double, descent: Double)
    /// Vazir Code at the size of the text, for the letters it covers.
    private let persian: CTFont
    /// Vazir Code fitted to the cell and slanted, for an italic cell: the
    /// cascade's matrix does the same on macOS 27, but macOS 26 ignores
    /// it, and Persian italic stayed upright there (2026-12-03).
    private let persianItalic: NSFont

    /// The fonts of `settings` (`[font]`) at `size`, which zoom changes.
    init(_ settings: Settings, size: CGFloat) {
        self.init(
            family: settings.fontFamily, size: size, style: settings.fontStyle, lineHeight: settings.lineHeight,
            features: settings.fontFeatures)
    }

    init(family configured: String, size: CGFloat, style: String = "", lineHeight: Double = 1, features: [FontFeature] = []) {
        let family = Typeface.family(configured, installed: Self.installed)
        let main = Self.font(family: family, style: style, size: size)
        let mainAdvance = Self.advance(of: "M", in: main)
        let natural = ceil(CTFontGetAscent(main) + CTFontGetDescent(main) + CTFontGetLeading(main))
        let height = Typeface.cellHeight(natural: Double(natural), lineHeight: lineHeight)
        cell = CGSize(width: ceil(mainAdvance), height: CGFloat(height.height))
        inset = CGFloat(height.inset)
        let settings = Typeface.featureSettings(features).map { feature -> [CFString: Any] in
            [kCTFontOpenTypeFeatureTag: feature.tag, kCTFontOpenTypeFeatureValue: feature.value]
        }
        shaper = settings.isEmpty ? nil : GlyphShaper()

        // By its family, as the main face: `CTFontCreateWithName` wants a
        // font's own name, and on the CI runner it gave a fallback with no
        // Persian letters, so the scale stayed 1.
        let persian = Self.font(family: Typeface.persian, size: size)
        self.persian = persian
        let scale = Typeface.persianScale(
            cellWidth: cell.width, advance: Self.advance(of: "\u{0627}", in: persian), mainAdvance: mainAdvance)
        let slant = Typeface.persianMatrix(scale: scale, italic: true)
        var matrix = CGAffineTransform(a: slant.a, b: slant.b, c: slant.c, d: slant.d, tx: 0, ty: 0)
        persianItalic = CTFontCreateWithFontDescriptor(CTFontCopyFontDescriptor(persian), size, &matrix) as NSFont
        let symbols = Self.font(family: Typeface.symbols, size: size)
        symbolEm = (
            Double(Self.advance(of: "\u{F121}", in: symbols)), Double(CTFontGetAscent(symbols)),
            Double(CTFontGetDescent(symbols))
        )
        let symbolScale = Typeface.symbolScale(cellWidth: cell.width, advance: symbolEm.advance)

        // Vazir Code fitted to the cell, and slanted in the italic faces
        // (it has no italic); the icons shrunk to one cell.
        func cascade(italic: Bool) -> [CTFontDescriptor] {
            Typeface.cascade.map { name in
                var attributes: [CFString: Any] = [kCTFontFamilyNameAttribute: name]
                var matrix: CGAffineTransform?
                if name == Typeface.persian {
                    let m = Typeface.persianMatrix(scale: scale, italic: italic)
                    matrix = CGAffineTransform(a: m.a, b: m.b, c: m.c, d: m.d, tx: 0, ty: 0)
                } else if name == Typeface.symbols {
                    matrix = CGAffineTransform(scaleX: symbolScale, y: symbolScale)
                }
                if let matrix { attributes[kCTFontMatrixAttribute] = withUnsafeBytes(of: matrix) { Data($0) } }
                return CTFontDescriptorCreateWithAttributes(attributes as CFDictionary)
            }
        }

        func face(_ traits: CTFontSymbolicTraits) -> NSFont {
            let font = traits.isEmpty ? main : CTFontCreateCopyWithSymbolicTraits(main, size, nil, traits, traits) ?? main
            let system = CTFontCopyDefaultCascadeListForLanguages(font, nil) as? [CTFontDescriptor] ?? []
            var attributes: [CFString: Any] = [
                kCTFontCascadeListAttribute: cascade(italic: traits.contains(.traitItalic)) + system
            ]
            if !settings.isEmpty { attributes[kCTFontFeatureSettingsAttribute] = settings }
            let descriptor = CTFontDescriptorCreateCopyWithAttributes(
                CTFontCopyFontDescriptor(font), attributes as CFDictionary)
            return CTFontCreateWithFontDescriptor(descriptor, size, nil) as NSFont
        }
        regular = face([])
        bold = face(.traitBold)
        italic = face(.traitItalic)
        boldItalic = face([.traitBold, .traitItalic])
    }

    /// Whether `text` in a bold cell gets the stroke of `Typeface.boldStroke`:
    /// the bold face has no glyph for it, and Vazir Code, which has no bold,
    /// draws it.
    func strokesBold(_ text: String) -> Bool {
        !Self.covers(bold, text) && Self.covers(persian, text)
    }

    /// The face of `text` in a cell of these traits: the family's, or the
    /// slanted Vazir Code when the cell is italic and Vazir Code draws it.
    func font(for text: String, bold isBold: Bool, italic isItalic: Bool) -> NSFont {
        let face = font(bold: isBold, italic: isItalic)
        guard isItalic, !Self.covers(face, text), Self.covers(persian, text) else { return face }
        return persianItalic
    }

    /// Whether Symbols Nerd Font Mono draws `text`: an icon that the main
    /// family has no glyph for. JetBrains Mono (U+E0A0 to U+E0B3) and
    /// Maple Mono (U+E0A0 to U+E0A2, U+E0B0 to U+E0B7) have Powerline icons
    /// of their own, one cell wide.
    func drawsSymbol(_ text: String) -> Bool {
        Typeface.isSymbol(text) && !Self.covers(regular, text)
    }

    func font(bold isBold: Bool, italic isItalic: Bool) -> NSFont {
        switch (isBold, isItalic) {
        case (false, false): regular
        case (true, false): bold
        case (false, true): italic
        case (true, true): boldItalic
        }
    }

    /// Registers the fonts the app carries, for this process only, so the
    /// person's own fonts do not change. Returns the families that are still
    /// not there; none is expected.
    @discardableResult
    static func register() -> [String] {
        let urls: [URL] =
            if let folder = fontsFolder(resources: Bundle.main.resourceURL) {
                Typeface.files.map { folder.appending(path: $0) }
            } else {
                // `swift test` and `swift run`: no app around the binary.
                Typeface.files.compactMap {
                    Bundle.module.url(forResource: $0, withExtension: nil, subdirectory: "Fonts")
                }
            }
        // With the process scope the fonts are there when the call returns.
        CTFontManagerRegisterFontURLs(urls as CFArray, .process, true, nil)
        return (Typeface.families + Typeface.cascade).filter { !installed($0) }
    }

    /// The fonts folder of the resource bundle in the app's
    /// Contents/Resources, where `just app` copies it, or nil. The app does
    /// not use `Bundle.module` for it: the accessor that SwiftPM generates
    /// differs between toolchains, and the one on the CI runner looks only
    /// at the top of the app folder and at the runner's build folder, then
    /// stops the app (0.2.1 crashed at launch). The bundle keeps the fonts
    /// in Contents/Resources/Fonts with the command line tools, and in Fonts
    /// with Xcode's SwiftPM.
    static func fontsFolder(resources: URL?) -> URL? {
        guard let bundle = resources?.appending(path: "Elabrava_ElabravaUI.bundle") else { return nil }
        return [bundle.appending(path: "Contents/Resources/Fonts"), bundle.appending(path: "Fonts")].first {
            FileManager.default.fileExists(atPath: $0.appending(path: Typeface.files[0]).path)
        }
    }

    /// Whether a font family is there to draw with, the app's own included.
    static func installed(_ family: String) -> Bool {
        let wanted = CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: family] as CFDictionary)
        return CTFontDescriptorCreateMatchingFontDescriptor(wanted, Set([kCTFontFamilyNameAttribute as String]) as CFSet) != nil
    }

    private static func font(family: String, size: CGFloat) -> CTFont {
        CTFontCreateWithFontDescriptor(
            CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: family] as CFDictionary), size, nil)
    }

    /// The face of `family` in `style` (`font.style`, such as "Medium"),
    /// or its Regular when the style is empty or the family lacks it.
    static func font(family: String, style: String, size: CGFloat) -> CTFont {
        let name = style.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return font(family: family, size: size) }
        let wanted = CTFontDescriptorCreateWithAttributes(
            [kCTFontFamilyNameAttribute: family, kCTFontStyleNameAttribute: name] as CFDictionary)
        let mandatory = Set([kCTFontFamilyNameAttribute as String, kCTFontStyleNameAttribute as String]) as CFSet
        guard let found = CTFontDescriptorCreateMatchingFontDescriptor(wanted, mandatory) else {
            return font(family: family, size: size)
        }
        return CTFontCreateWithFontDescriptor(found, size, nil)
    }

    /// Whether the font itself, not its cascade, has a glyph for each character.
    private static func covers(_ font: CTFont, _ text: String) -> Bool {
        var characters = Array(text.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: characters.count)
        return !characters.isEmpty && CTFontGetGlyphsForCharacters(font, &characters, &glyphs, characters.count)
    }

    private static func advance(of character: Character, in font: CTFont) -> CGFloat {
        var characters = Array(String(character).utf16)
        var glyphs = [CGGlyph](repeating: 0, count: characters.count)
        guard CTFontGetGlyphsForCharacters(font, &characters, &glyphs, characters.count) else { return 0 }
        return CGFloat(CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, nil, 1))
    }
}

/// The glyphs of a run of letters in one face, shaped by Core Text with the
/// face's features (`font.features`): a ligature or a character variant
/// changes a glyph, not where it goes, so each glyph keeps the cell of the
/// letter it came from. Shaped once for each text and face, as
/// `ShapedLines` does for right-to-left runs. A new `TerminalFonts` makes a
/// new shaper, so a cached run never outlives its faces.
final class GlyphShaper {
    private struct Key: Hashable {
        let text: [UInt16]
        let font: String
    }

    private var runs: [Key: [(glyph: CGGlyph, index: Int)]] = [:]

    /// The glyphs of `text` in `font`, each with the UTF-16 offset of the
    /// letter it starts at.
    func glyphs(_ text: [UInt16], font: NSFont) -> [(glyph: CGGlyph, index: Int)] {
        let key = Key(text: text, font: font.fontName)
        if let shaped = runs[key] { return shaped }
        if runs.count >= 2000 { runs = [:] }
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: String(utf16CodeUnits: text, count: text.count), attributes: [.font: font]))
        var shaped: [(glyph: CGGlyph, index: Int)] = []
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            // A letter the face lacks would come from another font, whose
            // glyphs mean nothing in this one; the row gives none such.
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let face = attributes[kCTFontAttributeName],
                CTFontCopyPostScriptName(face as! CTFont) as String == font.fontName
            else { continue }
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var indices = [CFIndex](repeating: 0, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            CTRunGetStringIndices(run, CFRange(location: 0, length: count), &indices)
            for (glyph, index) in zip(glyphs, indices) where glyph != 0 { shaped.append((glyph, index)) }
        }
        runs[key] = shaped
        return shaped
    }
}
