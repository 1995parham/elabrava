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

    @Test func aRightToLeftRunIsMirroredOnScreen() {
        // "echo سلام دنیا!": "سلام" is in columns 5 to 8 and shows at 10 to 13.
        let runs = Bidi.runs(cells("echo سلام دنیا!"))
        #expect(Bidi.visualColumn(5, in: runs) == 13)
        #expect(Bidi.visualColumn(13, in: runs) == 5)
        #expect(Bidi.visualColumn(2, in: runs) == 2)
        #expect(Bidi.visualColumn(14, in: runs) == 14)
        // A click on the right half of column 12 is on the left half of column 6.
        #expect(Bidi.logicalX(12.75, in: runs) == 6.25)
        #expect(Bidi.logicalX(5, in: runs) < 14)
        #expect(Bidi.logicalX(5, in: runs) >= 13)
        #expect(Bidi.logicalX(2.5, in: runs) == 2.5)
        // "سلام" selected shows where it is drawn; "o سل" splits in two.
        #expect(Bidi.visualColumns(5...8, in: runs) == [10...13])
        #expect(Bidi.visualColumns(3...6, in: runs) == [3...4, 12...13])
        #expect(Bidi.visualColumns(0...14, in: runs) == [0...14])
    }

    @Test func aCursorInPersianTextShowsOnItsLetter() {
        // "سلام دنیا" then three cells to the left: the cursor is on "ن"
        // (column 6), which shows at column 2; at the end it is past the run.
        let runs = Bidi.runs(cells("سلام دنیا"))
        #expect(Bidi.rightToLeftRun(containing: 6, in: runs) == .init(columns: 0..<9, rightToLeft: true))
        #expect(Bidi.visualColumn(6, in: runs) == 2)
        #expect(Bidi.rightToLeftRun(containing: 9, in: runs) == nil)
        #expect(Bidi.visualColumn(9, in: runs) == 9)
        // A Latin column is in no right-to-left run.
        #expect(Bidi.rightToLeftRun(containing: 1, in: Bidi.runs(cells("echo سلام"))) == nil)
    }

    @Test func anIconInPersianTextStaysInTheRunAndShowsMirrored() {
        // "سل <folder icon> م": the icon is neutral, so the run goes on past it.
        let row = ["س", "ل", " ", "\u{F07B}", " ", "م"]
        let runs = Bidi.runs(row)
        #expect(runs == [.init(columns: 0..<6, rightToLeft: true)])
        #expect(Bidi.visualStart(3, width: 1, in: runs) == 2)
        // A wide icon in columns 1 and 2 of a four-cell run shows at 1 and 2.
        let wide = Bidi.runs(["س", "\u{F07B}", "", "ل"])
        #expect(Bidi.visualStart(1, width: 2, in: wide) == 1)
        // Outside a right-to-left run a cell shows at its own column.
        let latin = Bidi.runs(cells("ls a"))
        #expect(Bidi.visualStart(2, width: 2, in: latin) == 2)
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

    @Test func anImagePlaceholderEndsARightToLeftRun() {
        // "س", two cells of an image (placeholder, row and column diacritics), "دنیا".
        let image = "\u{10EEEE}\u{0305}\u{0305}"
        let row = ["س", image, image] + cells("دنیا")
        #expect(
            Bidi.runs(row) == [
                .init(columns: 0..<1, rightToLeft: true),
                .init(columns: 1..<3, rightToLeft: false),
                .init(columns: 3..<7, rightToLeft: true),
            ])
        #expect(Bidi.visualColumn(1, in: Bidi.runs(row)) == 1)
    }

    @Test func blankCellsAndAnEmptyRow() {
        #expect(Bidi.runs([]) == [])
        #expect(Bidi.runs(["", "", ""]) == [.init(columns: 0..<3, rightToLeft: false)])
    }

    @Test func aLineIsScaledToFillItsCells() {
        #expect(Bidi.fit(width: 28, columns: 4, cellWidth: 9) == 36.0 / 28)
        #expect(Bidi.fit(width: 40, columns: 4, cellWidth: 8) == 0.8)
        #expect(Bidi.fit(width: 32, columns: 4, cellWidth: 8) == 1)
        #expect(Bidi.fit(width: 0, columns: 4, cellWidth: 8) == 1)
    }
}
