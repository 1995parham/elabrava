import Foundation
import Testing

@testable import ElabravaCore

@Suite struct CursorTests {
    private func settings(_ cursor: String) -> Settings { Settings(config: ConfigFile(text: "[cursor]\n" + cursor)) }

    @Test func theDefaultIsABlinkingBlock() {
        #expect(Settings.defaults.cursorOptions == CursorOptions(style: .block, blink: true))
        let screen = Terminal(columns: 10, rows: 2).screen()
        #expect(screen.cursorShape == .block)
        #expect(screen.cursorBlinks)
    }

    @Test func theConfigSetsTheShapeAndTheBlink() {
        let bar = settings("style = \"bar\"\nblink = false\n")
        #expect(bar.cursorOptions == CursorOptions(style: .bar, blink: false))
        #expect(bar.refused.isEmpty)
        let screen = Terminal(columns: 10, rows: 2, settings: bar).screen()
        #expect(screen.cursorShape == .bar)
        #expect(!screen.cursorBlinks)
        #expect(settings("style = \"underline\"\n").cursorOptions.style == .underline)
    }

    @Test func aShapeTheConfigDoesNotHaveIsRefused() {
        let broken = settings("style = \"block_hollow\"\nblink = \"yes\"\n")
        #expect(broken.cursorOptions == Settings.defaults.cursorOptions)
        #expect(broken.refused == ["cursor.style", "cursor.blink"])
        #expect(settings("style = \"beam\"\n").refused == ["cursor.style"])
    }

    @Test func decscusrSetsEachShapeBlinkingOrSteady() {
        let terminal = Terminal(columns: 10, rows: 2)
        let expected: [(Int, CursorShape, Bool)] = [
            (1, .block, true), (2, .block, false), (3, .underline, true), (4, .underline, false), (5, .bar, true),
            (6, .bar, false),
        ]
        for (number, shape, blinks) in expected {
            terminal.write("\u{1b}[\(number) q")
            let screen = terminal.screen()
            #expect(screen.cursorShape == shape, "CSI \(number) SP q")
            #expect(screen.cursorBlinks == blinks, "CSI \(number) SP q")
            #expect(terminal.cursorBlinks == blinks)
        }
    }

    @Test func aResetGoesBackToTheConfigsCursor() {
        let terminal = Terminal(columns: 10, rows: 2, settings: settings("style = \"underline\"\nblink = false\n"))
        terminal.write("\u{1b}[5 q")
        #expect(terminal.screen().cursorShape == .bar)
        terminal.write("\u{1b}[0 q")
        #expect(terminal.screen().cursorShape == .underline)
        #expect(!terminal.screen().cursorBlinks)
    }

    @Test func aNewConfigKeepsTheShapeAProgramSet() {
        let terminal = Terminal(columns: 10, rows: 2)
        terminal.apply(CursorOptions(style: .bar, blink: false))
        #expect(terminal.screen().cursorShape == .bar)
        terminal.write("\u{1b}[4 q")
        terminal.apply(CursorOptions(style: .block, blink: true))
        #expect(terminal.screen().cursorShape == .underline)
    }

    @Test func aNewConfigDuringAFullScreenProgramReachesTheShell() {
        let terminal = Terminal(columns: 10, rows: 2)
        terminal.write("\u{1b}[?1049h")
        terminal.apply(CursorOptions(style: .bar, blink: false))
        #expect(terminal.screen().cursorShape == .bar)
        terminal.write("\u{1b}[?1049l")
        #expect(terminal.screen().cursorShape == .bar)
        #expect(!terminal.screen().cursorBlinks)
        terminal.write("\u{1b}[?47h")
        terminal.apply(CursorOptions(style: .underline, blink: true))
        terminal.write("\u{1b}[?47l")
        #expect(terminal.screen().cursorShape == .underline)
    }

    @Test func leavingTheAlternateScreenKeepsAShapeAProgramSet() {
        let terminal = Terminal(columns: 10, rows: 2)
        terminal.write("\u{1b}[?1049h\u{1b}[6 q")
        terminal.apply(CursorOptions(style: .underline, blink: true))
        terminal.write("\u{1b}[?1049l")
        #expect(terminal.screen().cursorShape == .block)
    }

    @Test func aHiddenCursorDoesNotBlink() {
        let terminal = Terminal(columns: 10, rows: 2)
        terminal.write("\u{1b}[?25l")
        _ = terminal.screen()
        #expect(!terminal.cursorBlinks)
    }

    @Test func aWindowBehindShowsAHollowBlockAndNoBlink() {
        for shape in [CursorShape.block, .bar, .underline] {
            #expect(shape.shown(focused: false, blinkOn: false) == .hollow)
            #expect(shape.shown(focused: false, blinkOn: true) == .hollow)
            #expect(shape.shown(focused: true, blinkOn: true) == shape)
            #expect(shape.shown(focused: true, blinkOn: false) == nil)
        }
        #expect(!CursorBlink.blinks(requested: true, focused: false, reduceMotion: false))
        #expect(!CursorBlink.blinks(requested: true, focused: true, reduceMotion: true))
        #expect(!CursorBlink.blinks(requested: false, focused: true, reduceMotion: false))
        #expect(CursorBlink.blinks(requested: true, focused: true, reduceMotion: false))
    }

    @Test func theBlinkAlternatesAndAKeyStartsItOn() {
        var blink = CursorBlink(start: 10)
        let half = CursorBlink.interval
        #expect(blink.isOn(at: 10))
        #expect(blink.isOn(at: 10 + half * 0.9))
        #expect(!blink.isOn(at: 10 + half * 1.1))
        #expect(blink.isOn(at: 10 + half * 2.1))
        #expect(blink.isOn(at: 5))
        #expect(blink.nextChange(after: 10) == 10 + half)
        #expect(blink.nextChange(after: 10 + half * 1.5) == 10 + half * 2)
        // A key while it is off: on at once, and on for a whole half.
        blink.restart(at: 10 + half * 1.5)
        #expect(blink.isOn(at: 10 + half * 1.5))
        #expect(blink.isOn(at: 10 + half * 2.4))
        #expect(blink.nextChange(after: 10 + half * 1.5) == 10 + half * 2.5)
        // Solid for about half a second after the key.
        #expect(half >= 0.5)
    }

    private let metrics = Decoration.Metrics(
        width: 16, height: 34, baseline: 26, underline: 3, strikethrough: 8, overline: 22, thickness: 2)

    @Test func eachShapeHasItsPieces() {
        #expect(CursorShape.block.pieces(metrics) == [BoxDrawing.Rect(x: 0, y: 0, width: 16, height: 34)])
        #expect(CursorShape.bar.pieces(metrics) == [BoxDrawing.Rect(x: 0, y: 0, width: 2, height: 34)])
        // In a right-to-left run the bar is on the right, where text goes in.
        #expect(
            CursorShape.bar.pieces(metrics, rightToLeft: true) == [BoxDrawing.Rect(x: 14, y: 0, width: 2, height: 34)])
        // The underline is at the font's underline, below the letters.
        #expect(CursorShape.underline.pieces(metrics) == [BoxDrawing.Rect(x: 0, y: 29, width: 16, height: 2)])
        let hollow = CursorShape.hollow.pieces(metrics)
        #expect(hollow.count == 4)
        // Only the edges: the middle of the cell, where the letter is, stays.
        #expect(!hollow.contains { $0.x <= 8 && 8 < $0.x + $0.width && $0.y <= 17 && 17 < $0.y + $0.height })
        // A thin font line still gives a bar of two pixels; an underline low
        // in its cell stays inside it.
        var thin = metrics
        thin.thickness = 0.5
        thin.underline = 20
        #expect(CursorShape.bar.pieces(thin).first?.width == 2)
        #expect(CursorShape.underline.pieces(thin) == [BoxDrawing.Rect(x: 0, y: 32, width: 16, height: 2)])
    }

    @Test func aProgramSetsTheCursorsColourAndResetsIt() {
        let terminal = Terminal(columns: 10, rows: 2)
        var replies = Data()
        terminal.onReply = { replies.append($0) }
        #expect(terminal.screen().cursorColor == Settings.standard.cursor)
        terminal.write("\u{1b}]12;#ff0000\u{1b}\\")
        #expect(terminal.screen().cursorColor == RGB(red: 255, green: 0, blue: 0))
        // A query gets the colour that shows.
        terminal.write("\u{1b}]12;?\u{1b}\\")
        #expect(String(decoding: replies, as: UTF8.self).contains("12;rgb:ffff/0000/0000"))
        replies = Data()
        // A new theme keeps the program's colour; OSC 112 gives the theme's back.
        terminal.apply(Theme.day)
        #expect(terminal.screen().cursorColor == RGB(red: 255, green: 0, blue: 0))
        terminal.write("\u{1b}]112\u{1b}\\")
        #expect(terminal.screen().cursorColor == Theme.day.cursor)
        terminal.write("\u{1b}]12;?\u{1b}\\")
        let day = Theme.day.cursor
        let osc = [day.red, day.green, day.blue].map { String(format: "%02x%02x", $0, $0) }.joined(separator: "/")
        #expect(String(decoding: replies, as: UTF8.self).contains("12;rgb:\(osc)"))
    }

    @Test func theBarGoesRightInPersianText() {
        let terminal = Terminal(columns: 20, rows: 2)
        terminal.write("سلام دنیا\u{1b}[3D")
        #expect(terminal.screen().cursorRightToLeft)
        terminal.write("\r\necho")
        #expect(!terminal.screen().cursorRightToLeft)
    }
}
