import AppKit
import CoreText
import ElabravaCore
import Testing

@testable import ElabravaUI

@Suite struct TerminalFontsTests {
    init() { TerminalFonts.register() }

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

    private func faces(for text: String, in font: NSFont) -> [String] {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        return (CTLineGetGlyphRuns(line) as? [CTRun] ?? []).map { run in
            let attributes = CTRunGetAttributes(run) as NSDictionary
            return CTFontCopyPostScriptName(attributes[kCTFontAttributeName] as! CTFont) as String
        }
    }
}
