import AppKit
import CoreText
import ElabravaCore
import Testing

@testable import ElabravaUI

@Suite struct TerminalFontsTests {
    init() { _ = Self.ready }

    /// The fonts registered and a first set of faces made once, before the
    /// tests make theirs in parallel: when every test was the first to do
    /// so at the same time, each waited on fontd for good (2026-12-05).
    static let ready: Bool = {
        TerminalFonts.register()
        _ = TerminalFonts(family: "JetBrains Mono", size: 14)
        return true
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
        #expect(fonts.cell.width == 8.5)
    }

    @Test func mapleMonoIsCarriedWithItsFourFaces() {
        let fonts = TerminalFonts(family: "Maple Mono", size: 14)
        #expect(fonts.regular.fontName == "MapleMono-Regular")
        #expect(fonts.bold.fontName == "MapleMono-Bold")
        #expect(fonts.italic.fontName == "MapleMono-Italic")
        #expect(fonts.boldItalic.fontName == "MapleMono-BoldItalic")
        // 0.6 em, as JetBrains Mono: 8.4 points across at 14, a cell of 8.5 on
        // a Retina display.
        #expect(fonts.cell.width == 8.5)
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
        // In device pixels, two to the point: whole ones.
        #expect(tall.cell.height * 2 == ceil(plain.cell.height * 2 * 1.1))
        #expect(tall.inset * 2 == floor(tall.cell.height - plain.cell.height))
    }

    /// The cell is the letter's advance (0.6 em) and the font's height (1.32
    /// em) rounded up to whole device pixels, not to whole points.
    @Test(arguments: [
        (9.0, 2.0, 5.5, 12.0), (10, 2, 6, 13.5), (11, 2, 7, 15), (12, 2, 7.5, 16), (14, 2, 8.5, 18.5),
        (9, 1, 6, 12), (10, 1, 6, 14), (12, 1, 8, 16), (14, 1, 9, 19),
    ])
    func theCellIsWholeDevicePixels(size: Double, scale: Double, width: Double, height: Double) {
        for family in ["JetBrains Mono", "Maple Mono"] {
            let fonts = TerminalFonts(family: family, size: size, scale: scale)
            #expect(fonts.cell == CGSize(width: width, height: height), "\(family)")
        }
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
        // The cascade's matrix fits each letter to its cell.
        #expect(abs(width - 4 * cell) < 0.01, "\(width) for cells of \(cell)")
        #expect(abs(Bidi.fit(width: width, columns: 4, cellWidth: cell) - 1) < 1e-9)
        // A space of the main family is narrower than its cell, so a run
        // with one still needs the view's scale.
        let words = NSAttributedString(string: "\u{0633}\u{0644}\u{0627}\u{0645} \u{0633}", attributes: [.font: fonts.regular])
        #expect(Double(words.size().width) < 6 * cell - 0.1)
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

    @Test func italicPersianIsSlantedAndKeepsItsWidth() {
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

    /// Italic Persian comes from the italic faces' cascade alone: Vazir
    /// Code there is slanted and fitted to the cell.
    @Test func italicPersianIsSlantedInTheCascade() throws {
        let fonts = TerminalFonts(family: "JetBrains Mono", size: 14)
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: "\u{0627}\u{0627}\u{0627}", attributes: [.font: fonts.italic]))
        let run = try #require((CTLineGetGlyphRuns(line) as? [CTRun])?.first)
        let face = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
        #expect(CTFontCopyPostScriptName(face) as String == "Vazir-Code-WOL")
        #expect(CTFontGetMatrix(face).c > 0.1)
        #expect(abs(CTLineGetTypographicBounds(line, nil, nil, nil) - 3 * fonts.cell.width) < 0.01)
    }

    @Test func iconsShrinkToOneCellInTheCascade() {
        let fonts = TerminalFonts(family: "JetBrains Mono", size: 14)
        #expect(fonts.symbolEm.advance == 14)
        let width = NSAttributedString(string: "\u{F121}", attributes: [.font: fonts.regular]).size().width
        #expect(abs(width - fonts.cell.width) < 0.01)
    }

    /// The view does not scale an icon, so none may be wider than its cell.
    @Test func noIconIsWiderThanItsCell() {
        let fonts = TerminalFonts(family: "JetBrains Mono", size: 14)
        let symbols = TerminalFonts.font(family: Typeface.symbols, style: "", size: 14)
        var checked = 0
        for value in Array(0xE000...0xF8FF) + Array(0xF0000...0xF1AF0) {
            guard let scalar = Unicode.Scalar(value) else { continue }
            var units = Array(String(scalar).utf16)
            var glyphs = [CGGlyph](repeating: 0, count: units.count)
            let text = String(scalar)
            guard CTFontGetGlyphsForCharacters(symbols, &units, &glyphs, units.count), fonts.drawsSymbol(text) else { continue }
            let width = NSAttributedString(string: text, attributes: [.font: fonts.regular]).size().width
            #expect(width <= fonts.cell.width + 0.01, "U+\(String(value, radix: 16, uppercase: true)) is \(width) wide")
            checked += 1
        }
        #expect(checked > 5000)
    }

    private func faces(for text: String, in font: NSFont) -> [String] {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        return (CTLineGetGlyphRuns(line) as? [CTRun] ?? []).map { run in
            let attributes = CTRunGetAttributes(run) as NSDictionary
            return CTFontCopyPostScriptName(attributes[kCTFontAttributeName] as! CTFont) as String
        }
    }
}
