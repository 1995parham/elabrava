import Foundation
import Testing

@testable import ElabravaCore

@Suite struct FuzzyTests {
    @Test func theLettersMustComeInOrder() {
        #expect(Fuzzy.match("nt", in: "New Tab")?.positions == [0, 4])
        #expect(Fuzzy.match("tn", in: "New Tab") == nil)
        #expect(Fuzzy.match("x", in: "New Tab") == nil)
        #expect(Fuzzy.match("New Tabs", in: "New Tab") == nil)
    }

    @Test func anEmptyQueryMatchesEverything() {
        #expect(Fuzzy.match("", in: "New Tab") == Fuzzy.Match(score: 0, positions: []))
        #expect(Fuzzy.match("  ", in: "") == Fuzzy.Match(score: 0, positions: []))
    }

    @Test func caseAndSpacesInTheQueryDoNotCount() {
        #expect(Fuzzy.match("ZOOM IN", in: "zoom in")?.positions == [0, 1, 2, 3, 5, 6])
        #expect(Fuzzy.match("zoomin", in: "Zoom In")?.positions == [0, 1, 2, 3, 5, 6])
        #expect(Fuzzy.match("cafe", in: "Café")?.positions == [0, 1, 2, 3])
    }

    @Test func aPrefixBeatsAWordStartAndAWordStartBeatsTheMiddle() {
        let prefix = Fuzzy.match("tab", in: "Tab Bar")!.score
        let word = Fuzzy.match("tab", in: "New Tab")!.score
        let middle = Fuzzy.match("tab", in: "Notable")!.score
        #expect(prefix > word)
        #expect(word > middle)
    }

    @Test func lettersThatFollowEachOtherBeatScatteredOnes() {
        let together = Fuzzy.match("clo", in: "Unclosed")!.score
        let scattered = Fuzzy.match("clo", in: "Cancel Load")!.score
        #expect(Fuzzy.match("clo", in: "Unclosed")?.positions == [2, 3, 4])
        #expect(together > Fuzzy.match("clo", in: "cxlxo")!.score)
        // Two word starts can beat a run in the middle of a word.
        #expect(scattered > together)
    }

    @Test func theBestPlaceIsFoundNotTheFirst() {
        // The first "t" is in "Select", but the word start of "Tab" scores more.
        #expect(Fuzzy.match("st", in: "Select Tab")?.positions == [0, 7])
        #expect(Fuzzy.match("ft", in: "Find Next Tab")?.positions == [0, 10])
    }

    @Test func aCamelCaseHumpIsAWordStart() {
        #expect(Fuzzy.match("fb", in: "showFindBar")?.positions == [4, 8])
    }

    @Test func persianLettersMatchAcrossTheJoinerAndTheArabicForms() {
        // "می‌خواهم" with a zero-width non-joiner after "می".
        #expect(Fuzzy.match("میخ", in: "می\u{200C}خواهم")?.positions == [0, 1, 2])
        // The Arabic yeh and kaf find the Persian ی and ک, and back.
        #expect(Fuzzy.match("علي", in: "علی") != nil)
        #expect(Fuzzy.match("کتاب", in: "كتاب") != nil)
        // The harakat are left out.
        #expect(Fuzzy.match("سلام", in: "سَلام")?.positions == [0, 1, 2, 3])
        // A word start after a space counts in Persian too.
        let word = Fuzzy.match("دن", in: "سلام دنیا")!
        #expect(word.positions == [5, 6])
        #expect(word.score > Fuzzy.match("دن", in: "سلامدنیا")!.score)
    }

    @Test func theRangesAreInUTF16AndJoinNeighbours() {
        #expect(
            Fuzzy.utf16Ranges(of: [0, 1, 4], in: "New Tab") == [NSRange(location: 0, length: 2), NSRange(location: 4, length: 1)])
        // "👋" is two UTF-16 units, "é" written as e and a combining accent too.
        #expect(Fuzzy.utf16Ranges(of: [1, 2], in: "👋e\u{301}x") == [NSRange(location: 2, length: 3)])
        // The grapheme "ی" with the joiner after it is two units.
        #expect(Fuzzy.utf16Ranges(of: [2], in: "می\u{200C}خ") == [NSRange(location: 3, length: 1)])
    }
}

@Suite struct PaletteTests {
    private let items = [
        PaletteItem(id: "menu:New Tab", title: "New Tab", detail: "Shell", shortcut: "⌘T"),
        PaletteItem(id: "menu:Find Next", title: "Find Next", detail: "Edit", shortcut: "⌘G"),
        PaletteItem(
            id: "menu:Bigger", title: "Bigger", detail: "View", shortcut: "⌘+",
            keywords: Palette.keywords(forMenuTitle: "Bigger")),
        PaletteItem(id: "tab:1", title: "Go to Tab: vim", detail: "~/src/elabrava"),
        PaletteItem(id: "tab:2", title: "Go to Tab: سلام دنیا", detail: "~/نامه‌ها"),
    ]

    private func titles(_ query: String, recent: [String] = []) -> [String] {
        Palette.rank(items, query: query, recent: recent).map(\.item.title)
    }

    @Test func anEmptyQueryShowsTheRecentFirstThenTheOrder() {
        #expect(titles("") == items.map(\.title))
        #expect(
            titles("", recent: ["tab:1", "menu:Bigger", "gone"]) == [
                "Go to Tab: vim", "Bigger", "New Tab", "Find Next", "Go to Tab: سلام دنیا",
            ])
    }

    @Test func theBestMatchComesFirst() {
        // Bigger by its keyword "Increase Font Size", below the titles.
        #expect(titles("nt") == ["New Tab", "Find Next", "Bigger"])
        #expect(titles("vim") == ["Go to Tab: vim"])
        #expect(titles("qq").isEmpty)
    }

    @Test func aRecentItemWinsATie() {
        #expect(titles("go to tab").first == "Go to Tab: vim")
        #expect(titles("go to tab", recent: ["tab:2"]).first == "Go to Tab: سلام دنیا")
    }

    @Test func keywordsFindAnItemWithoutAHighlight() {
        let rows = Palette.rank(items, query: "zoom in")
        #expect(rows.first?.item.title == "Bigger")
        #expect(rows.first?.titleMatches == [])
    }

    @Test func theDetailFindsATabByItsFolder() {
        let rows = Palette.rank(items, query: "elabrava")
        #expect(rows.map(\.item.id) == ["tab:1"])
        #expect(rows[0].detailMatches.count == 8)
        #expect(Palette.rank(items, query: "نامه").map(\.item.id) == ["tab:2"])
    }

    @Test func aPersianTitleIsHighlightedOnItsLetters() {
        let row = Palette.rank(items, query: "دنیا").first
        #expect(row?.item.id == "tab:2")
        #expect(row?.titleMatches == [16, 17, 18, 19])
    }

    @Test func theHistoryKeepsTheLatestFirstAndALimit() {
        var history = PaletteHistory()
        history.use("a")
        history.use("b")
        history.use("a")
        #expect(history.ids == ["a", "b"])
        for index in 0..<40 { history.use("x\(index)") }
        #expect(history.ids.count == PaletteHistory.limit)
        #expect(history.ids.first == "x39")
    }

    @Test func aFolderInTheHomeFolderStartsWithATilde() {
        #expect(Palette.abbreviate("/Users/ela/src", home: "/Users/ela") == "~/src")
        #expect(Palette.abbreviate("/Users/ela", home: "/Users/ela/") == "~")
        #expect(Palette.abbreviate("/Users/elaheh", home: "/Users/ela") == "/Users/elaheh")
        #expect(Palette.abbreviate("/tmp", home: "") == "/tmp")
    }

    @Test func aShortcutReadsAsTheMenuShowsIt() {
        #expect(Shortcut(key: "P", command: true).text == "⇧⌘P")
        #expect(Shortcut(key: "p", command: true).text == "⌘P")
        #expect(Shortcut(key: ",", shift: true, command: true).text == "⇧⌘,")
        #expect(Shortcut(key: "\u{F700}", option: true, command: true).text == "⌥⌘↑")
        #expect(Shortcut(key: "f", control: true, command: true).text == "⌃⌘F")
        #expect(Shortcut(key: "\u{F704}").text == "F1")
        #expect(Shortcut(key: "\r", command: true).text == "⌘↩")
        #expect(Shortcut(key: "").text == "")
    }

    @Test func theControlSocketAsksForThePalette() throws {
        let show = try Control.parse(#"{"id":1,"method":"palette","params":{"tab":2,"text":"zoom","show":true}}"#).get()
        #expect(show.call == .palette(tab: 2, text: "zoom", show: true))
        #expect(show.call.tab == 2)
        let rank = try Control.parse(#"{"id":2,"method":"palette","params":{"tab":1}}"#).get()
        #expect(rank.call == .palette(tab: 1, text: "", show: nil))
        guard case .failure = Control.parse(#"{"id":3,"method":"palette","params":{"tab":1,"show":"yes"}}"#) else {
            Issue.record("`show` must be a flag")
            return
        }
        let rows = Palette.rank(items, query: "nt")
        #expect(
            Control.palette(Array(rows.prefix(1)), open: true).line
                == #"{"items":[{"detail":"Shell","id":"menu:New Tab","matches":[0,4],"shortcut":"⌘T","title":"New Tab"}],"open":true}"#
        )
    }
}
