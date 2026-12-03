import Testing

@testable import ElabravaCore

@Suite struct BidiTests {
    func cells(_ text: String) -> [String] { text.map(String.init) }

    @Test func aLatinRowIsOneRun() {
        #expect(Bidi.runs(cells("ls -la")) == [.init(columns: 0..<6, rightToLeft: false)])
    }

    @Test func persianWordsAndTheSpaceBetweenAreOneRun() {
        // "echo سلام دنیا!": the space inside the Persian belongs to it; the "!" does not.
        let row = cells("echo سلام دنیا!")
        #expect(
            Bidi.runs(row) == [
                .init(columns: 0..<5, rightToLeft: false),
                .init(columns: 5..<14, rightToLeft: true),
                .init(columns: 14..<15, rightToLeft: false),
            ])
    }

    @Test func persianDigitsAreNotLetters() {
        #expect(Bidi.direction("۱") == .neutral)
        #expect(Bidi.direction("٣") == .neutral)
        #expect(Bidi.direction("ی") == .rightToLeft)
        #expect(Bidi.direction("") == .neutral)
    }

    @Test func aBorderEndsARightToLeftRun() {
        // Two tmux panes with Persian on both sides of the border: "سلام   │دنیا".
        let row = cells("سلام   │دنیا")
        #expect(
            Bidi.runs(row) == [
                .init(columns: 0..<4, rightToLeft: true),
                .init(columns: 4..<8, rightToLeft: false),
                .init(columns: 8..<12, rightToLeft: true),
            ])
        #expect(Bidi.direction("█") == .leftToRight)
        #expect(Bidi.direction("\u{E0B0}") == .leftToRight)
    }

    @Test func blankCellsAndAnEmptyRow() {
        #expect(Bidi.runs([]) == [])
        #expect(Bidi.runs(["", "", ""]) == [.init(columns: 0..<3, rightToLeft: false)])
    }
}
