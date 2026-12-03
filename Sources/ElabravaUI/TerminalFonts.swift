import AppKit
import CoreText
import ElabravaCore

/// The four faces of the terminal's family, each with the cascade of
/// `Typeface`: a character the family has no glyph for goes to Vazir Code,
/// then to Symbols Nerd Font Mono, then to macOS's own fallback.
struct TerminalFonts {
    let regular: NSFont
    let bold: NSFont
    let italic: NSFont
    let boldItalic: NSFont
    /// The size of one cell, from the regular face.
    let cell: CGSize

    init(family configured: String, size: CGFloat) {
        let family = Typeface.family(configured, installed: Self.installed)
        let main = CTFontCreateWithFontDescriptor(
            CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: family] as CFDictionary), size, nil)
        let mainAdvance = Self.advance(of: "M", in: main)
        cell = CGSize(
            width: ceil(mainAdvance), height: ceil(CTFontGetAscent(main) + CTFontGetDescent(main) + CTFontGetLeading(main)))

        // By its family, as the main face: `CTFontCreateWithName` wants a
        // font's own name, and on the CI runner it gave a fallback with no
        // Persian letters, so the scale stayed 1.
        let persian = CTFontCreateWithFontDescriptor(
            CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: Typeface.persian] as CFDictionary), size, nil)
        let scale = Typeface.persianScale(
            cellWidth: cell.width, advance: Self.advance(of: "\u{0627}", in: persian), mainAdvance: mainAdvance)
        let matrix = CGAffineTransform(scaleX: scale.x, y: scale.y)
        let cascade = Typeface.cascade.map { name in
            var attributes: [CFString: Any] = [kCTFontFamilyNameAttribute: name]
            if name == Typeface.persian {
                attributes[kCTFontMatrixAttribute] = withUnsafeBytes(of: matrix) { Data($0) }
            }
            return CTFontDescriptorCreateWithAttributes(attributes as CFDictionary)
        }

        func face(_ traits: CTFontSymbolicTraits) -> NSFont {
            let font = traits.isEmpty ? main : CTFontCreateCopyWithSymbolicTraits(main, size, nil, traits, traits) ?? main
            let system = CTFontCopyDefaultCascadeListForLanguages(font, nil) as? [CTFontDescriptor] ?? []
            let descriptor = CTFontDescriptorCreateCopyWithAttributes(
                CTFontCopyFontDescriptor(font), [kCTFontCascadeListAttribute: cascade + system] as CFDictionary)
            return CTFontCreateWithFontDescriptor(descriptor, size, nil) as NSFont
        }
        regular = face([])
        bold = face(.traitBold)
        italic = face(.traitItalic)
        boldItalic = face([.traitBold, .traitItalic])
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
        let urls = Typeface.files.compactMap {
            Bundle.module.url(forResource: $0, withExtension: nil, subdirectory: "Fonts")
        }
        // With the process scope the fonts are there when the call returns.
        CTFontManagerRegisterFontURLs(urls as CFArray, .process, true, nil)
        return ([Typeface.defaultFamily] + Typeface.cascade).filter { !installed($0) }
    }

    /// Whether a font family is there to draw with, the app's own included.
    static func installed(_ family: String) -> Bool {
        let wanted = CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: family] as CFDictionary)
        return CTFontDescriptorCreateMatchingFontDescriptor(wanted, Set([kCTFontFamilyNameAttribute as String]) as CFSet) != nil
    }

    private static func advance(of character: Character, in font: CTFont) -> CGFloat {
        var characters = Array(String(character).utf16)
        var glyphs = [CGGlyph](repeating: 0, count: characters.count)
        guard CTFontGetGlyphsForCharacters(font, &characters, &glyphs, characters.count) else { return 0 }
        return CGFloat(CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, nil, 1))
    }
}
