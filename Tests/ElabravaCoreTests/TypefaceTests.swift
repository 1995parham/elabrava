import Testing

@testable import ElabravaCore

@Suite struct TypefaceTests {
    @Test func theDefaultIsJetBrainsMono() {
        #expect(Settings.defaults.fontFamily == "JetBrains Mono")
        #expect(Typeface.defaultFamily == Settings.defaults.fontFamily)
    }

    @Test func theDefaultIsTheFirstCarriedFamily() {
        #expect(Typeface.families == ["JetBrains Mono", "Maple Mono"])
    }

    @Test func anInstalledFamilyIsTaken() {
        #expect(Typeface.family("Menlo", installed: { $0 == "Menlo" }) == "Menlo")
        #expect(Typeface.family("  Menlo ", installed: { $0 == "Menlo" }) == "Menlo")
    }

    @Test func anEmptyOrMissingFamilyFallsBackToTheDefault() {
        #expect(Typeface.family("", installed: { _ in true }) == "JetBrains Mono")
        #expect(Typeface.family("   ", installed: { _ in true }) == "JetBrains Mono")
        #expect(Typeface.family("No Such Font", installed: { _ in false }) == "JetBrains Mono")
    }

    @Test func persianComesBeforeTheIcons() {
        #expect(Typeface.cascade == ["Vazir Code WOL", "Symbols Nerd Font Mono"])
    }

    @Test func everyFamilyHasAFile() {
        #expect(Typeface.files.count == Set(Typeface.files).count)
        #expect(Typeface.files.filter { $0.hasPrefix("JetBrainsMono-") }.count == 4)
        #expect(Typeface.files.filter { $0.hasPrefix("MapleMono-") }.count == 6)
        #expect(Typeface.files.contains("Vazir-Code-WOL.ttf"))
        #expect(Typeface.files.contains("SymbolsNerdFontMono-Regular.ttf"))
    }

    @Test func persianLettersFillTheCell() {
        // JetBrains Mono at 14 points: 8.4 across, a cell of 9; Vazir Code: 7.
        let scale = Typeface.persianScale(cellWidth: 9, advance: 7, mainAdvance: 8.4)
        #expect(abs(scale.x * 7 - 9) < 1e-9)
        #expect(abs(scale.y - 1.2) < 1e-9)
    }

    @Test func aMissingAdvanceLeavesTheFontAsItIs() {
        #expect(Typeface.persianScale(cellWidth: 9, advance: 0, mainAdvance: 8.4) == (1, 1))
        #expect(Typeface.persianScale(cellWidth: 0, advance: 7, mainAdvance: 8.4) == (1, 1))
    }

    @Test func italicPersianIsSlantedAndKeepsItsScale() {
        let upright = Typeface.persianMatrix(scale: (1.3, 1.2), italic: false)
        #expect(upright == (1.3, 0, 0, 1.2))
        let italic = Typeface.persianMatrix(scale: (1.3, 1.2), italic: true)
        #expect(italic.a == 1.3 && italic.b == 0 && italic.d == 1.2)
        // A point one unit up moves 0.2 units right, after the scale.
        #expect(abs(italic.c / italic.d - Typeface.italicSlant) < 1e-9)
    }

    @Test func boldPersianIsStrokedAndFilled() {
        #expect(Typeface.boldStroke < 0)
    }

    @Test func theIconsAreThePrivateUseAreas() {
        #expect(Typeface.isSymbol("\u{E0A0}"))
        #expect(Typeface.isSymbol("\u{F121}"))
        #expect(Typeface.isSymbol("\u{F8FF}"))
        #expect(Typeface.isSymbol("\u{F0001}"))
        #expect(Typeface.isSymbol("\u{10FFFD}"))
        #expect(!Typeface.isSymbol("a"))
        #expect(!Typeface.isSymbol("\u{0633}"))
        #expect(!Typeface.isSymbol("\u{2500}"))
        #expect(!Typeface.isSymbol(""))
    }

    @Test func anIconShrinksToOneCellInTheCascade() {
        // Symbols Nerd Font Mono at 14 points: 14 across, a cell of 9.
        #expect(abs(Typeface.symbolScale(cellWidth: 9, advance: 14) * 14 - 9) < 1e-9)
        #expect(Typeface.symbolScale(cellWidth: 9, advance: 8) == 1)
        #expect(Typeface.symbolScale(cellWidth: 9, advance: 0) == 1)
    }

    /// Symbols Nerd Font Mono at 14 points, JetBrains Mono's cell of 9 by 19.
    private func place(width: Double, columns: Int = 1) -> Typeface.SymbolPlace {
        Typeface.symbolPlace(
            width: width, columns: columns, cellWidth: 9, cellHeight: 19, baseline: 14.28,
            em: (advance: 14, ascent: 11.2, descent: 2.8))
    }

    @Test func anIconTooWideForItsCellIsScaledDown() {
        // macOS 26 ignores the cascade's matrix: the icon is 14 across.
        let wide = place(width: 14)
        #expect(abs(14 * wide.scale - 9) < 1e-9)
        #expect(abs(wide.offset) < 1e-9)
        // macOS 27 applies it: the icon already fills its cell.
        let fitted = place(width: 9)
        #expect(fitted.scale == 1)
        #expect(abs(fitted.lift - wide.lift) < 1e-9)
    }

    @Test func anIconIsCentredUpAndDown() {
        let icon = place(width: 14)
        let size = 9.0 / 14
        // The em box's middle, lifted, is the cell's middle.
        let middle = icon.lift + size * (11.2 - 2.8) / 2
        #expect(abs(middle - (14.28 - 19.0 / 2)) < 1e-9)
    }

    @Test func aWideIconMayTakeTwoCells() {
        let icon = place(width: 14, columns: 2)
        #expect(icon.scale == 1)
        #expect(abs(icon.offset - 2) < 1e-9)
        // Fitted to one cell by the cascade, it is centred in the two.
        #expect(abs(place(width: 9, columns: 2).offset - 4.5) < 1e-9)
    }

    @Test func aFeatureIsReadAsGhosttyWritesIt() {
        #expect(FontFeature("calt") == FontFeature(tag: "calt", value: 1))
        #expect(FontFeature("+liga") == FontFeature(tag: "liga", value: 1))
        #expect(FontFeature("-calt") == FontFeature(tag: "calt", value: 0))
        #expect(FontFeature(" cv04=2 ") == FontFeature(tag: "cv04", value: 2))
        for wrong in ["", "cal", "calts", "cv04=", "cv04=-1", "cv04=x", "-cv04=1", "ca t"] {
            #expect(FontFeature(wrong) == nil, "\(wrong)")
        }
        #expect(FontFeature.list(["calt", "cv04"])?.count == 2)
        #expect(FontFeature.list(["calt", "nope!"]) == nil)
        #expect(FontFeature.list([]) == [])
    }

    @Test func theLigaturesAreOffUnlessAFeatureNamesThem() {
        #expect(Typeface.featureSettings([]).isEmpty)
        let variant = Typeface.featureSettings([FontFeature(tag: "cv04", value: 1)])
        #expect(variant.map(\.tag) == ["cv04", "calt", "liga", "clig"])
        #expect(variant.dropFirst().allSatisfy { $0.value == 0 })
        let ligatures = Typeface.featureSettings([FontFeature(tag: "calt", value: 1)])
        #expect(
            ligatures == [
                FontFeature(tag: "calt", value: 1), FontFeature(tag: "liga", value: 0), FontFeature(tag: "clig", value: 0),
            ])
    }

    @Test func aTallerLineKeepsTheTextInTheMiddle() {
        #expect(Typeface.cellHeight(natural: 19, lineHeight: 1) == (19, 0))
        // A tenth more: 20.9 grows to 21, one point above the text, one below.
        #expect(Typeface.cellHeight(natural: 19, lineHeight: 1.1) == (21, 1))
        // An odd extra point goes below the text.
        #expect(Typeface.cellHeight(natural: 19, lineHeight: 1.15) == (22, 1))
        #expect(Typeface.cellHeight(natural: 19, lineHeight: 2) == (38, 9))
    }

    @Test func aNarrowIconIsCentredInItsCell() {
        let icon = place(width: 7)
        #expect(icon.scale == 1)
        #expect(abs(icon.offset - 1) < 1e-9)
    }
}
