import Testing

@testable import ElabravaCore

/// Mode 2027 and mode 2026, as `Terminal+Hold` sets them up.
@Suite struct GraphemeTests {
    @Test func aFlagIsOneWideCell() {
        let terminal = Terminal(columns: 20, rows: 2)
        terminal.write("🇮🇷🇪🇸x")
        let row = terminal.screen().rows[0]
        #expect(row[0].text == "🇮🇷")
        #expect(row[0].wide)
        #expect(row[2].text == "🇪🇸")
        #expect(row[4].text == "x")
    }

    @Test func anEmojiWithASkinToneAndAZWJSequenceAreOneCell() {
        let terminal = Terminal(columns: 20, rows: 2)
        terminal.write("👍🏽|👨‍👩‍👧|")
        let row = terminal.screen().rows[0]
        #expect(row[0].text == "👍🏽")
        #expect(row[2].text == "|")
        #expect(row[3].text == "👨‍👩‍👧")
        #expect(row[5].text == "|")
    }

    @Test func aResetKeepsGraphemeClusters() {
        let terminal = Terminal(columns: 20, rows: 2)
        terminal.write("\u{1b}[?2027l\u{1b}c🇮🇷")
        #expect(terminal.screen().rows[0][0].text == "🇮🇷")
    }

    @Test func synchronizedOutputHoldsAndReleases() {
        let terminal = Terminal(columns: 20, rows: 2)
        var holds: [Bool] = []
        terminal.onRenderHold = { holds.append($0) }
        terminal.write("\u{1b}[?2026h")
        #expect(terminal.isHeld)
        terminal.write("frame\u{1b}[?2026l")
        #expect(!terminal.isHeld)
        #expect(holds == [true, false])
    }
}
