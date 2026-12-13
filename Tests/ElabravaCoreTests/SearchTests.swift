import Foundation
import Testing

@testable import ElabravaCore

@Suite struct SearchTests {
    private func at(_ column: Int, _ row: Int) -> GridPoint { GridPoint(column: column, row: row) }

    private func terminal(_ text: String, columns: Int = 20, rows: Int = 4) -> Terminal {
        let terminal = Terminal(columns: columns, rows: rows)
        terminal.resize(columns: columns, rows: rows, cellWidth: 8, cellHeight: 16)
        terminal.write(text)
        return terminal
    }

    @Test func smartCaseLooksAtTheQuery() {
        #expect(!Search.isCaseSensitive("error"))
        #expect(Search.isCaseSensitive("Error"))
        #expect(!Search.isCaseSensitive("سلام 42"))
    }

    @Test func theColoursComeFromTheSearchSection() {
        let settings = Settings(config: ConfigFile(text: "[search]\nmatch = \"#336699\"\ncurrent = \"red\"\n"))
        #expect(settings.searchMatch == RGBA(color: RGB(red: 0x33, green: 0x66, blue: 0x99), alpha: 255))
        #expect(settings.searchCurrent == Settings.defaults.searchCurrent)
        #expect(settings.refused == ["search.current"])
    }

    @Test func theCountReadsAsTheBarShowsIt() {
        #expect(Search.count(current: 2, total: 12, query: "a") == "3 of 12")
        #expect(Search.count(current: nil, total: 0, query: "a") == "No matches")
        #expect(Search.count(current: nil, total: 0, query: "") == "")
    }

    @Test func aMatchThatWrapsCoversTheEndOfOneRowAndTheStartOfTheNext() {
        let match = SearchMatch(start: at(17, 3), end: at(1, 5))
        #expect(match.columns(onRow: 2, width: 20) == nil)
        #expect(match.columns(onRow: 3, width: 20) == 17...19)
        #expect(match.columns(onRow: 4, width: 20) == 0...19)
        #expect(match.columns(onRow: 5, width: 20) == 0...1)
    }

    @Test func highlightsAreByViewportRow() {
        let matches = [SearchMatch(start: at(2, 11), end: at(4, 11)), SearchMatch(start: at(18, 9), end: at(1, 10))]
        let rows = Search.highlights(matches, current: 1, top: 10, rows: 3, columns: 20)
        #expect(
            rows == [
                [SearchHighlight(columns: 0...1, current: true)], [SearchHighlight(columns: 2...4, current: false)], [],
            ])
    }

    @Test func aMatchOutOfViewGoesToTheMiddle() {
        let match = SearchMatch(start: at(0, 40), end: at(3, 40))
        #expect(Search.reveal(match, top: 38, rows: 10) == nil)
        #expect(Search.reveal(match, top: 100, rows: 10) == 35)
        #expect(Search.reveal(SearchMatch(start: at(0, 2), end: at(1, 2)), top: 50, rows: 10) == 0)
    }

    @Test func aMatchUnderTheFindBarIsRevealed() {
        // The bar covers the first two rows from column 12 on.
        let cover = SearchCover(rows: 2, column: 12)
        let under = SearchMatch(start: at(14, 41), end: at(17, 41))
        #expect(Search.reveal(under, top: 40, rows: 10, columns: 20) == nil)
        #expect(Search.reveal(under, top: 40, rows: 10, columns: 20, cover: cover) == 36)
        // Left of the bar, or on the third row, it shows.
        #expect(Search.reveal(SearchMatch(start: at(2, 41), end: at(5, 41)), top: 40, rows: 10, cover: cover) == nil)
        #expect(Search.reveal(SearchMatch(start: at(14, 42), end: at(17, 42)), top: 40, rows: 10, cover: cover) == nil)
        // A match that wraps from under the bar is under it too.
        let wrapped = SearchMatch(start: at(18, 41), end: at(1, 42))
        #expect(Search.reveal(wrapped, top: 40, rows: 10, columns: 20, cover: cover) == 36)
    }

    @Test func theCoverIsEveryCellTheBarTouches() {
        // Cells of 8 by 16 points: a bar from x 100 down to y 40.
        #expect(SearchCover(left: 100, bottom: 40, cellWidth: 8, cellHeight: 16) == SearchCover(rows: 3, column: 12))
        #expect(SearchCover(left: -4, bottom: -2, cellWidth: 8, cellHeight: 16) == SearchCover(rows: 0, column: 0))
    }

    @Test func aLongSearchWaitsLongerAfterOutput() {
        #expect(Search.refreshDelay(cost: 0) == 100)
        #expect(Search.refreshDelay(cost: 0.01) == 100)
        #expect(Search.refreshDelay(cost: 0.05) == 200)
    }

    @Test func itFindsTheHistoryAndTheScreenNewestFirst() {
        let terminal = terminal((1...10).map { "error \($0)" }.joined(separator: "\r\n"))
        let matches = terminal.search("error")
        #expect(matches.count == 10)
        // Rows 0 to 9 of the whole screen; the newest, the bottom row, first.
        #expect(matches.first == SearchMatch(start: at(0, 9), end: at(4, 9)))
        #expect(matches.last == SearchMatch(start: at(0, 0), end: at(4, 0)))
        #expect(terminal.search("").isEmpty)
        #expect(terminal.search("nada").isEmpty)
    }

    @Test func smartCaseKeepsTheCaseOfAnUpperCaseQuery() {
        let terminal = terminal("Error error ERROR")
        #expect(terminal.search("error").count == 3)
        #expect(terminal.search("Error") == [SearchMatch(start: at(0, 0), end: at(4, 0))])
        #expect(terminal.search("ERROR") == [SearchMatch(start: at(12, 0), end: at(16, 0))])
        // A space at the end is part of the text, not trimmed away.
        #expect(terminal.search("Error ") == [SearchMatch(start: at(0, 0), end: at(5, 0))])
    }

    @Test func aMatchGoesOnAcrossARowThatWrapped() {
        // 20 columns: "Brava" starts at column 18 and wraps.
        let terminal = terminal("costa mar ola sol Brava")
        #expect(terminal.search("brava") == [SearchMatch(start: at(18, 0), end: at(2, 1))])
        // Smart case reads the match's text across the wrap too.
        #expect(terminal.search("Brava") == [SearchMatch(start: at(18, 0), end: at(2, 1))])
    }

    @Test func persianMatchesOnItsCells() {
        let terminal = terminal("hola سلام دنیا")
        // The program's columns; the view mirrors them in the run (`Bidi`).
        #expect(terminal.search("دنیا") == [SearchMatch(start: at(10, 0), end: at(13, 0))])
        let runs = Bidi.runs(terminal.screen().rows[0].map(\.text))
        #expect(Bidi.visualColumns(10...13, in: runs) == [5...8])
    }

    @Test func nextGoesUpAndScrollsTheMatchIntoView() {
        let terminal = terminal((1...30).map { $0 % 10 == 0 ? "mark \($0)" : "line \($0)" }.joined(separator: "\r\n"))
        let search = TerminalSearch(terminal)
        search.find("mark")
        #expect(search.matches.count == 3)
        #expect(search.current == 0)
        #expect(search.count == "1 of 3")
        // "mark 30" is on the screen; the viewport stays at the bottom.
        search.reveal()
        #expect(terminal.isAtBottom)
        search.next()
        #expect(search.count == "2 of 3")
        #expect(terminal.screen().lines.contains("mark 20"))
        let highlighted = search.highlights().enumerated().filter { !$0.element.isEmpty }
        #expect(highlighted.count == 1)
        #expect(highlighted.first?.element == [SearchHighlight(columns: 0...3, current: true)])
        #expect(terminal.screen().lines[highlighted.first!.offset] == "mark 20")
        search.next()
        #expect(terminal.screen().lines.contains("mark 10"))
        // Round to the newest, and back.
        search.next()
        #expect(search.count == "1 of 3")
        search.previous()
        #expect(search.count == "3 of 3")
    }

    @Test func refreshKeepsTheCurrentMatch() {
        let terminal = terminal("find one\r\nfind two")
        let search = TerminalSearch(terminal)
        search.find("find")
        search.next()
        let current = search.matches[search.current!]
        terminal.write("\r\nfind three")
        search.refresh()
        #expect(search.matches.count == 3)
        #expect(search.matches[search.current!] == current)
        #expect(search.count == "3 of 3")
    }

    /// The line of the viewport that the current match is drawn on.
    private func currentLine(_ terminal: Terminal, _ search: TerminalSearch) -> String? {
        let row = search.highlights().firstIndex { $0.contains { $0.current } }
        return row.map { terminal.screen().lines[$0] }
    }

    @Test func theMatchesFollowTheRowsAFullHistoryDrops() {
        // The default history keeps 10,000 rows; the library drops its
        // oldest rows a page at a time when it is full.
        let terminal = terminal("")
        var written = 0
        func write(until dropped: Int) {
            var drops = 0
            var rows = terminal.historyRows
            while drops < dropped {
                written += 1
                terminal.write((written % 100 == 0 ? "mark \(written)" : "line \(written)") + "\r\n")
                if terminal.historyRows < rows { drops += 1 }
                rows = terminal.historyRows
            }
        }
        write(until: 1)
        for _ in 0..<500 {
            written += 1
            terminal.write((written % 100 == 0 ? "mark \(written)" : "line \(written)") + "\r\n")
        }
        let search = TerminalSearch(terminal)
        search.find("mark")
        search.next()
        search.next()
        let picked = try! #require(currentLine(terminal, search))
        // The history drops its oldest rows: every row moves up.
        write(until: 1)
        #expect(currentLine(terminal, search) == picked)
        search.refresh()
        #expect(currentLine(terminal, search) == picked)
    }

    @Test func aNewWidthHidesTheMatchesUntilTheyCatchUp() {
        let terminal = terminal("find costa brava one\r\nfind two")
        let search = TerminalSearch(terminal)
        search.find("find")
        search.next()
        #expect(currentLine(terminal, search) == "find costa brava one")
        // Ten columns: the first line wraps, and the rows move.
        terminal.resize(columns: 10, rows: 4, cellWidth: 8, cellHeight: 16)
        #expect(search.highlights().isEmpty)
        // A newer match comes before the current one, which stays current.
        terminal.write("\r\nfind three")
        search.refresh()
        #expect(search.count == "3 of 3")
        #expect(search.matches[2] == SearchMatch(start: at(0, 0), end: at(3, 0)))
        search.reveal()
        #expect(currentLine(terminal, search) == "find costa")
    }

    @Test func theControlSocketSearches() throws {
        let call = try Control.parse(#"{"id":1,"method":"search","params":{"tab":2,"text":"سلام","show":true}}"#).get()
        #expect(call.call == .search(tab: 2, text: "سلام", show: true, regex: false))
        #expect(call.call.tab == 2)
        let plain = try Control.parse(#"{"id":1,"method":"search","params":{"tab":2,"text":"a"}}"#).get()
        #expect(plain.call == .search(tab: 2, text: "a", show: false, regex: false))
        for bad in [
            #"{"id":1,"method":"search","params":{"tab":2}}"#, #"{"id":1,"method":"search","params":{"tab":2,"text":""}}"#,
            #"{"id":1,"method":"search","params":{"tab":2,"text":"a","show":"yes"}}"#,
        ] {
            guard case .failure(let response) = Control.parse(bad) else {
                Issue.record("\(bad) parsed")
                continue
            }
            #expect(response.line.contains("bad_request"))
        }
        let request = try ControlCommand.request(["search", "tab=1", "text=42", "show=true"]).get()
        #expect(request.contains(#""text":"42""#) && request.contains(#""show":true"#))
    }

    @Test func theSearchResultCountsRowsFromTheHistory() {
        let terminal = terminal((1...6).map { "error \($0)" }.joined(separator: "\r\n"))
        let result = Control.search("error", matches: terminal.search("error"), history: terminal.historyRows)
        #expect(result["total"] == 6)
        #expect(result["history"] == 2)
        #expect(result["matches"]?.array?.first == ["start": ["row": 5, "column": 0], "end": ["row": 5, "column": 4]])
    }
}
