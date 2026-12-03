import Testing

@testable import ElabravaCore

/// The rows the view redraws after output: only the ones that changed.
@Suite struct ChangedRowsTests {
    @Test func outputOnOneRowChangesThatRowOnly() {
        let terminal = Terminal(columns: 20, rows: 5)
        terminal.write("one\r\ntwo\r\nthree")
        _ = terminal.screen()
        #expect(terminal.changedRows() == .none)

        terminal.write("\u{1b}[2;1Hxyz")
        guard case .rows(let rows) = terminal.changedRows() else {
            Issue.record("a write on one row is not a partial change")
            return
        }
        #expect(rows.contains(1))
        #expect(rows.allSatisfy { $0 <= 2 })
        // Read again without a frame: the same change, not consumed.
        #expect(terminal.changedRows() == .rows(rows))
        _ = terminal.screen()
        #expect(terminal.changedRows() == .none)
    }

    @Test func aResizeChangesEverything() {
        let terminal = Terminal(columns: 20, rows: 5)
        terminal.write("hello")
        _ = terminal.screen()
        terminal.resize(columns: 30, rows: 6, cellWidth: 8, cellHeight: 16)
        #expect(terminal.changedRows() == .all)
    }
}
