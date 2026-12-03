import Testing

@testable import ElabravaCore

@Suite struct DecorationTests {
    /// The first cell of a row that a program wrote `sgr` and "x" to.
    private func cell(_ sgr: String) -> Cell {
        let terminal = Terminal(columns: 10, rows: 2)
        terminal.write("\u{1b}[\(sgr)mx\u{1b}[0my")
        let screen = terminal.screen()
        #expect(screen.rows[0][1].underline == .none)
        return screen.rows[0][0]
    }

    @Test func eachUnderlineStyleReachesTheCell() {
        #expect(cell("4").underline == .single)
        #expect(cell("21").underline == .double)
        #expect(cell("4:2").underline == .double)
        #expect(cell("4:3").underline == .curly)
        #expect(cell("4:4").underline == .dotted)
        #expect(cell("4:5").underline == .dashed)
        #expect(cell("4:0").underline == .none)
        #expect(cell("1").underline == .none)
    }

    @Test func theUnderlineColourIsResolved() {
        #expect(cell("4;58:2::10:20:30").underlineColor == RGB(red: 10, green: 20, blue: 30))
        #expect(cell("4;58:5:1").underlineColor == Settings.defaults.palette[1])
        #expect(cell("4").underlineColor == nil)
    }

    @Test func eachFlagReachesTheCell() {
        #expect(cell("1").bold && !cell("1").italic)
        #expect(cell("3").italic)
        #expect(cell("2").faint)
        #expect(cell("5").blink)
        #expect(cell("7").inverse)
        #expect(cell("8").invisible)
        #expect(cell("9").strikethrough)
        #expect(cell("53").overline)
        let plain = cell("0")
        #expect(!plain.faint && !plain.blink && !plain.inverse && !plain.invisible)
        #expect(!plain.strikethrough && !plain.overline && plain.underline == .none)
    }

    @Test func inverseSwapsTheColours() {
        let screen = Settings.defaults.background
        let red = Settings.defaults.palette[1]
        let green = Settings.defaults.palette[2]
        // The library gives the colours as set; the swap is the cell's.
        let both = cell("7;31;42")
        #expect(both.foreground == red && both.background == green)
        #expect(both.colors(on: screen).foreground == green)
        #expect(both.colors(on: screen).background == red)
        // With no background of its own, the text takes the screen's.
        let plain = cell("7")
        #expect(plain.colors(on: screen).foreground == screen)
        #expect(plain.colors(on: screen).background == Settings.defaults.foreground)
        #expect(cell("0").colors(on: screen).background == nil)
    }

    @Test func theGlyphUnderTheCursorTakesTheCellsBackground() {
        let screen = Settings.defaults.background
        let cursor = Settings.defaults.cursor
        #expect(cell("0").cursorText(on: screen, cursor: cursor) == screen)
        #expect(cell("40").cursorText(on: screen, cursor: cursor) == Settings.defaults.palette[0])
        #expect(cell("7").cursorText(on: screen, cursor: RGB(hex: "#1d5f9e")!) == Settings.defaults.foreground)
    }

    @Test func theGlyphUnderACursorOfAColourCloseToItsBackgroundIsBlackOrWhite() {
        let screen = Settings.defaults.background
        let black = RGB(red: 0, green: 0, blue: 0)
        let white = RGB(red: 255, green: 255, blue: 255)
        // A dark cursor on the night sea, as a program's OSC 12 can set it.
        #expect(cell("0").cursorText(on: screen, cursor: RGB(hex: "#102030")!) == white)
        // Inverse text has the sand as its background: on the orange cursor
        // the letter is black.
        #expect(cell("7").cursorText(on: screen, cursor: Settings.defaults.cursor) == black)
    }
}
