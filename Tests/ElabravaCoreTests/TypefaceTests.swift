import Testing

@testable import ElabravaCore

@Suite struct TypefaceTests {
    @Test func theDefaultIsJetBrainsMono() {
        #expect(Settings.defaults.fontFamily == "JetBrains Mono")
        #expect(Typeface.defaultFamily == Settings.defaults.fontFamily)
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
}
