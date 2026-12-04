import AppKit
import CoreText
import ElabravaCore
import Testing

@testable import ElabravaUI

@Suite struct TerminalFontsTests {
    init() { TerminalFonts.register() }

    /// Whether Core Text applies the matrix of a font in a cascade: macOS 27
    /// does, macOS 26 (the CI runner) does not, and the view's scales stand
    /// in for it there.
    static let cascadeMatrixApplied: Bool = {
        TerminalFonts.register()
        let fonts = TerminalFonts(family: "JetBrains Mono", size: 14)
        let width = NSAttributedString(string: "\u{0627}", attributes: [.font: fonts.regular]).size().width
        return abs(width - fonts.cell.width) < 0.01
    }()

    @Test func theFontsAreFoundInTheAppsResourcesInBothBundleLayouts() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "elabrava-fonts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(TerminalFonts.fontsFolder(resources: root) == nil)
        #expect(TerminalFonts.fontsFolder(resources: nil) == nil)
        for layout in ["Contents/Resources/Fonts", "Fonts"] {
            let resources = root.appending(path: layout.replacingOccurrences(of: "/", with: "-"))
            let folder = resources.appending(path: "Elabrava_ElabravaUI.bundle/\(layout)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data().write(to: folder.appending(path: Typeface.files[0]))
            #expect(TerminalFonts.fontsFolder(resources: resources)?.standardizedFileURL == folder.standardizedFileURL)
        }
    }

    @Test func everyFileIsInTheResourceBundle() {
        for file in Typeface.files {
            #expect(Bundle.module.url(forResource: file, withExtension: nil, subdirectory: "Fonts") != nil, "\(file)")
        }
    }

    @Test func theCarriedFontsAreRegistered() {
        #expect(TerminalFonts.register().isEmpty)
    }

    @Test func theFacesAreJetBrainsMonoByDefault() {
        let fonts = TerminalFonts(family: "", size: 14)
        #expect(fonts.regular.familyName == "JetBrains Mono")
        #expect(fonts.bold.fontName == "JetBrainsMono-Bold")
        #expect(fonts.italic.fontName == "JetBrainsMono-Italic")
        #expect(fonts.boldItalic.fontName == "JetBrainsMono-BoldItalic")
        #expect(fonts.cell.width == 9)
    }

    @Test func mapleMonoIsCarriedWithItsFourFaces() {
        let fonts = TerminalFonts(family: "Maple Mono", size: 14)
        #expect(fonts.regular.fontName == "MapleMono-Regular")
        #expect(fonts.bold.fontName == "MapleMono-Bold")
        #expect(fonts.italic.fontName == "MapleMono-Italic")
        #expect(fonts.boldItalic.fontName == "MapleMono-BoldItalic")
        // 0.6 em, as JetBrains Mono: 8.4 points across at 14, a cell of 9.
        #expect(fonts.cell.width == 9)
        #expect(faces(for: "\u{0633}\u{0644}\u{0627}\u{0645}", in: fonts.regular) == ["Vazir-Code-WOL"])
    }

    @Test func aStyleGivesTheRegularAndItalicFacesItsWeight() {
        let fonts = TerminalFonts(family: "Maple Mono", size: 14, style: "Medium")
        #expect(fonts.regular.fontName == "MapleMono-Medium")
        #expect(fonts.italic.fontName == "MapleMono-MediumItalic")
        #expect(fonts.bold.fontName == "MapleMono-Bold")
        #expect(fonts.boldItalic.fontName == "MapleMono-BoldItalic")
        // A style the family lacks is its Regular.
        #expect(TerminalFonts(family: "Maple Mono", size: 14, style: "Nope").regular.fontName == "MapleMono-Regular")
    }

    @Test func aTallerLineMakesATallerCellWithTheTextInTheMiddle() {
        let plain = TerminalFonts(family: "Maple Mono", size: 14)
        let tall = TerminalFonts(family: "Maple Mono", size: 14, lineHeight: 1.1)
        #expect(plain.inset == 0)
        #expect(tall.cell.width == plain.cell.width)
        #expect(tall.cell.height == ceil(plain.cell.height * 1.1))
        #expect(tall.inset == floor((tall.cell.height - plain.cell.height) / 2))
    }

    @Test func theShaperAppliesTheConfiguredFeatures() throws {
        #expect(TerminalFonts(family: "Maple Mono", size: 14).shaper == nil)
        let features = try #require(FontFeature.list(["calt", "cv04"]))
        let fonts = TerminalFonts(family: "Maple Mono", size: 14, features: features)
        let shaper = try #require(fonts.shaper)
        let plain = { (text: String) -> [CGGlyph] in
            var units = Array(text.utf16)
            var glyphs = [CGGlyph](repeating: 0, count: units.count)
            _ = CTFontGetGlyphsForCharacters(fonts.regular, &units, &glyphs, units.count)
            return glyphs
        }
        // cv04: an `l` with a foot, at the cell of the `l`.
        let shaped = shaper.glyphs(Array("l".utf16), font: fonts.regular)
        #expect(shaped.map(\.index) == [0])
        #expect(shaped.map(\.glyph) != plain("l"))
        // calt: the arrow's glyphs change, and each keeps its letter's cell.
        let arrow = shaper.glyphs(Array("a->b".utf16), font: fonts.regular)
        #expect(arrow.map(\.index) == [0, 1, 2, 3])
        #expect(arrow.map(\.glyph) != plain("a->b"))
        // Without calt in the list, the ligatures stay off.
        let variantOnly = TerminalFonts(family: "Maple Mono", size: 14, features: [FontFeature(tag: "cv04", value: 1)])
        #expect(variantOnly.shaper?.glyphs(Array("->".utf16), font: variantOnly.regular).map(\.glyph) == plain("->"))
    }

    @Test func aFamilyThatIsNotInstalledIsJetBrainsMono() {
        #expect(TerminalFonts(family: "No Such Font Elabrava", size: 14).regular.familyName == "JetBrains Mono")
    }

    @Test func persianLettersAndIconsComeFromTheCascade() {
        let fonts = TerminalFonts(family: "JetBrains Mono", size: 14)
        #expect(faces(for: "\u{0633}\u{0644}\u{0627}\u{0645}", in: fonts.regular) == ["Vazir-Code-WOL"])
        #expect(faces(for: "\u{06F1}\u{06F2}", in: fonts.bold) == ["Vazir-Code-WOL"])
        #expect(faces(for: "\u{F121}", in: fonts.italic) == ["SymbolsNFM"])
    }

    @Test func persianLettersFillTheirCells() {
        let fonts = TerminalFonts(family: "JetBrains Mono", size: 14)
        let text = NSAttributedString(string: "\u{0633}\u{0644}\u{0627}\u{0645}", attributes: [.font: fonts.regular])
        let width = Double(text.size().width)
        let cell = Double(fonts.cell.width)
        // The font fits them on macOS 27; on macOS 26 the view's scale does.
        #expect(
            abs(width * Bidi.fit(width: width, columns: 4, cellWidth: cell) - 4 * cell) < 0.01, "\(width) for cells of \(cell)")
        #expect(width > 2 * cell, "the letters come from Vazir Code, not from a font that draws nothing")
    }

    @Test func theSymbolsFontDrawsOnlyTheIconsTheFamilyLacks() {
        let fonts = TerminalFonts(family: "JetBrains Mono", size: 14)
        #expect(fonts.drawsSymbol("\u{F121}"))
        #expect(fonts.drawsSymbol("\u{F0004}"))
        // JetBrains Mono's own Powerline branch.
        #expect(!fonts.drawsSymbol("\u{E0A0}"))
        #expect(!fonts.drawsSymbol("a"))
    }

    @Test func boldPersianIsStrokedAndBoldLatinIsNot() {
        let fonts = TerminalFonts(family: "JetBrains Mono", size: 14)
        #expect(fonts.strokesBold("\u{0633}"))
        #expect(fonts.strokesBold("\u{06F1}"))
        #expect(!fonts.strokesBold("a"))
        #expect(!fonts.strokesBold(" "))
        #expect(!fonts.strokesBold("\u{F121}"))
    }

    @Test(.enabled(if: cascadeMatrixApplied)) func italicPersianIsSlantedAndKeepsItsWidth() {
        let fonts = TerminalFonts(family: "JetBrains Mono", size: 14)
        let text = "\u{0633}\u{0644}\u{0627}\u{0645}"
        func line(_ font: NSFont) -> CTLine {
            CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        }
        let upright = line(fonts.regular)
        let width = CTLineGetTypographicBounds(upright, nil, nil, nil)
        for face in [fonts.italic, fonts.boldItalic] {
            #expect(abs(CTLineGetTypographicBounds(line(face), nil, nil, nil) - width) < 0.01)
            #expect(CTLineGetImageBounds(line(face), nil).width > CTLineGetImageBounds(upright, nil).width + 1)
        }
        #expect(abs(CTLineGetImageBounds(line(fonts.bold), nil).width - CTLineGetImageBounds(upright, nil).width) < 0.01)
    }

    /// The view draws an italic Persian cell with a slanted Vazir Code of
    /// its own, not the cascade's, so it slants also on macOS 26.
    @Test func italicPersianHasASlantedFaceOfItsOwn() {
        let fonts = TerminalFonts(family: "JetBrains Mono", size: 14)
        let face = fonts.font(for: "\u{0633}", bold: false, italic: true)
        #expect(CTFontGetMatrix(face).c > 0.1)
        #expect(fonts.font(for: "\u{0633}", bold: true, italic: true) === face)
        #expect(fonts.font(for: "a", bold: false, italic: true) === fonts.italic)
        #expect(fonts.font(for: "\u{0633}", bold: false, italic: false) === fonts.regular)
        #expect(fonts.font(for: "\u{F121}", bold: false, italic: true) === fonts.italic)
        // Fitted to the cells, as the cascade fits it on macOS 27.
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: "\u{0627}\u{0627}\u{0627}", attributes: [.font: face]))
        #expect(abs(CTLineGetTypographicBounds(line, nil, nil, nil) - 3 * fonts.cell.width) < 0.05)
    }

    @Test(.enabled(if: cascadeMatrixApplied)) func iconsShrinkToOneCellInTheCascade() {
        let fonts = TerminalFonts(family: "JetBrains Mono", size: 14)
        #expect(fonts.symbolEm.advance == 14)
        let width = NSAttributedString(string: "\u{F121}", attributes: [.font: fonts.regular]).size().width
        #expect(abs(width - fonts.cell.width) < 0.01)
    }

    private func faces(for text: String, in font: NSFont) -> [String] {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        return (CTLineGetGlyphRuns(line) as? [CTRun] ?? []).map { run in
            let attributes = CTRunGetAttributes(run) as NSDictionary
            return CTFontCopyPostScriptName(attributes[kCTFontAttributeName] as! CTFont) as String
        }
    }
}
