import Foundation
import Testing

@testable import ElabravaCore

/// Find's own search: folded text, regular expressions, and their cells.
/// The text is synthetic.
@Suite struct SearchTextTests {
    private func at(_ column: Int, _ row: Int) -> GridPoint { GridPoint(column: column, row: row) }
    private func place(_ row: Int, _ scalar: Int) -> TextPlace { TextPlace(row: row, scalar: scalar) }

    private func terminal(_ text: String, columns: Int = 20, rows: Int = 4) -> Terminal {
        let terminal = Terminal(columns: columns, rows: rows)
        terminal.resize(columns: columns, rows: rows, cellWidth: 8, cellHeight: 16)
        terminal.write(text)
        return terminal
    }

    /// The matches of `query` in rows that do not wrap.
    private func find(_ query: String, regex: Bool = false, in rows: [String], wraps: [Bool]? = nil) -> [TextMatch] {
        SearchText.find(SearchQuery(query, regex: regex), rows: rows, wraps: wraps ?? rows.map { _ in false }).matches
    }

    private func match(_ row: Int, _ first: Int, _ last: Int) -> TextMatch {
        TextMatch(start: place(row, first), end: place(row, last))
    }

    // MARK: Folding

    @Test func arabicKafAndYehFindThePersianLetters() {
        #expect(find("كتاب", in: ["یک کتاب"]) == [match(0, 3, 6)])
        #expect(find("کتاب", in: ["كتاب"]) == [match(0, 0, 3)])
        #expect(find("ايران", in: ["سفر به ایران"]) == [match(0, 7, 11)])
        // ى (alef maksura) is ی too.
        #expect(find("موسی", in: ["موسى"]) == [match(0, 0, 3)])
    }

    @Test func harakatAreIgnoredAndStayInTheMatch() {
        // مُحَمَّد: four letters and four harakat, eight scalars.
        let text = "نام مُحَمَّد"
        #expect(find("محمد", in: [text]) == [match(0, 4, 11)])
        // A query with harakat finds the text without them.
        #expect(find("مُحَمَّد", in: ["محمد"]) == [match(0, 0, 3)])
    }

    @Test func theZeroWidthNonJoinerIsLeftOut() {
        // می‌خواهم: the ZWNJ after ی is the third scalar.
        #expect(find("میخواهم", in: ["می\u{200C}خواهم"]) == [match(0, 0, 7)])
        #expect(find("می\u{200C}خواهم", in: ["میخواهم"]) == [match(0, 0, 6)])
        // The tatweel too.
        #expect(find("سلام", in: ["سـلام"]) == [match(0, 0, 4)])
    }

    @Test func latinDiacriticsAndWidthFold() {
        #expect(find("cafe", in: ["un Café"]) == [match(0, 3, 6)])
        // A decomposed é: the mark stays in the match.
        #expect(find("cafe", in: ["cafe\u{301}"]) == [match(0, 0, 4)])
        #expect(find("ab", in: ["ＡＢ"]) == [match(0, 0, 1)])
    }

    @Test func smartCaseStillFolds() {
        #expect(find("Café", in: ["café Café CAFE"]) == [match(0, 5, 8)])
        #expect(find("Cafe", in: ["café Café"]) == [match(0, 5, 8)])
        #expect(find("café", in: ["CAFÉ"]) == [match(0, 0, 3)])
    }

    @Test func theNewestMatchComesFirst() {
        #expect(find("ab", in: ["ab ab", "ab"]) == [match(1, 0, 1), match(0, 3, 4), match(0, 0, 1)])
        // Matches do not overlap.
        #expect(find("aa", in: ["aaaa"]) == [match(0, 2, 3), match(0, 0, 1)])
    }

    @Test func aMatchGoesOnAcrossAWrappedRowButNotPastItsLine() {
        #expect(
            find("brava", in: ["costa bra", "va"], wraps: [true, false])
                == [TextMatch(start: place(0, 6), end: place(1, 1))])
        #expect(find("brava", in: ["costa bra", "va"]).isEmpty)
        #expect(find("a.v", regex: true, in: ["costa bra", "va"]).isEmpty)
        #expect(find("a\\s*v", regex: true, in: ["costa bra", "va"]).isEmpty)
        #expect(
            find("a.?v", regex: true, in: ["costa bra", "va"], wraps: [true, false])
                == [TextMatch(start: place(0, 8), end: place(1, 0))])
    }

    // MARK: Regular expressions

    @Test func aRegularExpressionFindsTheFoldedText() {
        #expect(find("err(or)?\\b", regex: true, in: ["err error errors"]) == [match(0, 4, 8), match(0, 0, 2)])
        #expect(find("\\d+", regex: true, in: ["a 12 b 345"]) == [match(0, 7, 9), match(0, 2, 3)])
        // The pattern is folded too: ك finds ک, and the text's harakat go.
        #expect(find("ك.اب", regex: true, in: ["کِتاب"]) == [match(0, 0, 4)])
        // ^ and $ hold at each line.
        #expect(find("^ok$", regex: true, in: ["ok", "not ok", "ok"]) == [match(2, 0, 1), match(0, 0, 1)])
        // An empty match is no match.
        #expect(find("x*", regex: true, in: ["abc"]).isEmpty)
    }

    @Test func smartCaseOfARegularExpressionSkipsEscapes() {
        #expect(!Search.isCaseSensitive(pattern: "\\d+\\S"))
        #expect(Search.isCaseSensitive(pattern: "Error\\d"))
        #expect(find("\\w+", regex: true, in: ["Hola"]) == [match(0, 0, 3)])
        #expect(find("error", regex: true, in: ["ERROR"]) == [match(0, 0, 4)])
        #expect(find("Error", regex: true, in: ["ERROR error"]).isEmpty)
    }

    @Test func aPatternThatDoesNotCompileFindsNothing() {
        let broken = SearchQuery("(error", regex: true)
        #expect(broken.problem != nil)
        #expect(SearchText.find(broken, rows: ["(error"], wraps: [false]).matches.isEmpty)
        let long = SearchQuery(String(repeating: "a", count: Control.Pattern.longestRegex + 1), regex: true)
        #expect(long.problem?.contains("1000") == true)
        // As text, the same query is fine.
        #expect(SearchQuery("(error").problem == nil)
        #expect(find("(error", in: ["(error"]) == [match(0, 0, 5)])
        #expect(SearchQuery("", regex: true).problem == nil)
    }

    @Test func aRegularExpressionStopsWhenItsTimeIsUp() {
        let rows = (0..<200).map { "row \($0)" }
        let quick = SearchText.find(SearchQuery("row", regex: true), rows: rows, wraps: rows.map { _ in false })
        #expect(quick.complete && quick.matches.count == 200)
        let late = SearchText.find(
            SearchQuery("row", regex: true), rows: rows, wraps: rows.map { _ in false }, budget: -1)
        // The one piece of lines did not finish, so nothing is kept: the
        // matches are never the oldest ones with a gap above them.
        #expect(!late.complete)
        #expect(late.matches.isEmpty)
    }

    @Test func theCountSaysWhenTheSearchStoppedOrCannotRun() {
        #expect(Search.count(current: 0, total: 4, query: "a", complete: false) == "1 of 4+")
        #expect(Search.count(current: nil, total: 0, query: "a", complete: false) == "No matches yet")
        #expect(Search.count(current: nil, total: 0, query: "(", problem: "Not a regular expression.") == "Not valid")
    }

    // MARK: Cells

    @Test func persianFoldingHighlightsTheCellsOfTheText() {
        let terminal = terminal("hola كتاب")
        #expect(terminal.search("کتاب") == [SearchMatch(start: at(5, 0), end: at(8, 0))])
        // Harakat share their letter's cell.
        let named = self.terminal("نام مُحَمَّد x")
        #expect(named.search("محمد") == [SearchMatch(start: at(4, 0), end: at(7, 0))])
        // The ZWNJ shares ی's cell: seven letters, seven cells.
        let wants = self.terminal("می\u{200C}خواهم بروم")
        #expect(wants.search("میخواهم") == [SearchMatch(start: at(0, 0), end: at(6, 0))])
        #expect(wants.search("بروم") == [SearchMatch(start: at(8, 0), end: at(11, 0))])
    }

    @Test func wideCellsAreCoveredWhole() {
        let terminal = terminal("日本語 テスト ok")
        // Each letter is two cells: テスト is columns 7 to 12.
        #expect(terminal.search("テスト") == [SearchMatch(start: at(7, 0), end: at(12, 0))])
        #expect(terminal.search("ok") == [SearchMatch(start: at(14, 0), end: at(15, 0))])
        #expect(terminal.search("本.", regex: true) == [SearchMatch(start: at(2, 0), end: at(5, 0))])
    }

    @Test func aPersianMatchWrapsToTheNextRow() {
        // Ten columns: "کتاب" starts at column 9 and wraps.
        let terminal = terminal("abcdefgh كتاب", columns: 10)
        #expect(terminal.search("کتاب") == [SearchMatch(start: at(9, 0), end: at(2, 1))])
    }

    @Test func theTextGivesTheCellsWhereItCan() {
        // Latin with a mark, Persian with harakat and a ZWNJ, Hebrew, a dash.
        let text = "e\u{301}x مُحَمَّد می\u{200C}خواهم שלום – ok"
        let terminal = terminal(text, columns: 40)
        let read = terminal.scalarCells(row: 0).map(\.column)
        let predicted = try! #require(SearchCells.columns(text.unicodeScalars)).map(\.column)
        #expect(predicted == Array(read.prefix(predicted.count)))
        // An emoji or a wide letter is read from the cells instead.
        #expect(SearchCells.columns("ok 😀".unicodeScalars) == nil)
        #expect(SearchCells.columns("日本".unicodeScalars) == nil)
        #expect(SearchCells.columns("\u{301}a".unicodeScalars) == nil)
    }

    @Test func aRegularExpressionInTheTerminal() {
        let terminal = terminal("error 1\r\nwarn 22\r\nerror 333")
        #expect(
            terminal.search("error \\d+", regex: true) == [
                SearchMatch(start: at(0, 2), end: at(8, 2)), SearchMatch(start: at(0, 0), end: at(6, 0)),
            ])
        let search = TerminalSearch(terminal)
        search.find("error (", regex: true)
        #expect(search.problem != nil)
        #expect(search.matches.isEmpty)
        #expect(search.count == "Not valid")
        search.find("error (", regex: false)
        #expect(search.problem == nil)
        #expect(search.count == "No matches")
        search.find("\\d{2,}", regex: true)
        #expect(search.regex)
        #expect(search.count == "1 of 2")
        // A refresh keeps the regular expression.
        terminal.write("\r\nok 44")
        search.refresh()
        #expect(search.count == "2 of 3")
    }

    // MARK: The control socket

    @Test func theControlSocketTakesARegularExpression() throws {
        let call = try Control.parse(#"{"id":1,"method":"search","params":{"tab":2,"text":"e\\d+","regex":true}}"#).get()
        #expect(call.call == .search(tab: 2, text: "e\\d+", show: false, regex: true))
        for bad in [
            #"{"id":1,"method":"search","params":{"tab":2,"text":"(","regex":true}}"#,
            #"{"id":1,"method":"search","params":{"tab":2,"text":"a","regex":"yes"}}"#,
        ] {
            guard case .failure(let response) = Control.parse(bad) else {
                Issue.record("\(bad) parsed")
                continue
            }
            #expect(response.line.contains("bad_request"))
        }
        // As text, "(" is fine.
        #expect(try Control.parse(#"{"id":1,"method":"search","params":{"tab":2,"text":"("}}"#).get().call.tab == 2)
        let result = Control.search("e", matches: [], history: 0, regex: true, complete: false)
        #expect(result["regex"] == true)
        #expect(result["complete"] == false)
        let tool = try #require(MCPServer.tools.first { $0.name == "elabrava_search" })
        #expect(tool.properties["regex"] != nil)
    }

    @Test func aRegexThatRunsPastItsLineHidesNoMatchInsideALine() {
        // `a\\s*b` first matches over the line end, which is no match.
        #expect(find("a\\s*b|b", regex: true, in: ["a", "b"]) == [match(1, 0, 0)])
        #expect(find("o\\s+", regex: true, in: ["foo  ", "bar", "o x"]) == [match(2, 0, 1), match(0, 2, 4)])
        // `^` and `$` are still the ends of the lines.
        #expect(find("^\\s*b$|x$", regex: true, in: ["", "b", "ax"]) == [match(2, 1, 1), match(1, 0, 0)])
    }

    @Test func aMatchInALongWrappedLineHasItsRow() {
        let rows = ["abc", "", "xabcx", "ab"]
        #expect(
            find("abc", in: rows, wraps: [true, true, true, false])
                == [TextMatch(start: place(2, 1), end: place(2, 3)), match(0, 0, 2)])
    }
}
