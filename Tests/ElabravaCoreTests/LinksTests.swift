import Foundation
import Testing

@testable import ElabravaCore

@Suite struct LinksTests {
    /// The URLs `Links.find` gives for one line of text, one cell per character.
    private func urls(_ text: String) -> [String] {
        Links.find(rows: [text.map { LinkCell(String($0)) }], wraps: [false]).map(\.url)
    }

    @Test func theFourSchemesAreLinksAndTextWithoutOneIsNot() {
        #expect(urls("open https://example.com/a?b=1#c now") == ["https://example.com/a?b=1#c"])
        #expect(urls("http://example.com") == ["http://example.com"])
        #expect(urls("write to mailto:someone@example.com") == ["mailto:someone@example.com"])
        #expect(urls("ls file:///tmp/notes.txt") == ["file:///tmp/notes.txt"])
        #expect(urls("HTTPS://Example.com/X") == ["HTTPS://Example.com/X"])
        #expect(urls("example.com/x and www.example.com").isEmpty)
        #expect(urls("ssh://host and ftp://host and javascript:alert(1)").isEmpty)
        // A scheme with nothing after it, or glued to a word, is not one.
        #expect(urls("http:// and xhttps://example.com").isEmpty)
        #expect(urls("two: https://a.example https://b.example") == ["https://a.example", "https://b.example"])
    }

    @Test func trailingPunctuationAndAnUnpairedBracketAreCut() {
        #expect(urls("see https://example.com/a.") == ["https://example.com/a"])
        #expect(urls("https://example.com/a, https://example.com/b;") == ["https://example.com/a", "https://example.com/b"])
        #expect(urls("is it https://example.com/a?!") == ["https://example.com/a"])
        #expect(urls("(see https://example.com/a)") == ["https://example.com/a"])
        #expect(urls("[https://example.com/a]") == ["https://example.com/a"])
        #expect(urls("(see https://en.wikipedia.org/wiki/Rust_(language)).") == ["https://en.wikipedia.org/wiki/Rust_(language)"])
        #expect(urls("\"https://example.com/q\"") == ["https://example.com/q"])
        #expect(urls("<https://example.com/a>") == ["https://example.com/a"])
    }

    @Test func persianTextAroundAURLIsFine() {
        #expect(urls("سلام https://example.com/x خداحافظ") == ["https://example.com/x"])
        #expect(urls("این را ببین: https://example.com/x، و بعد") == ["https://example.com/x"])
        #expect(urls("«https://example.com/x»") == ["https://example.com/x"])
        #expect(urls("آیا https://example.com/x؟") == ["https://example.com/x"])
        // A Persian path is part of the URL.
        #expect(urls("https://fa.wikipedia.org/wiki/ایران است") == ["https://fa.wikipedia.org/wiki/ایران"])
    }

    @Test func aLinkThatWrapsIsOneLink() {
        let rows = ["see https://ex", "ample.com/a b ", "next https://x"]
        let cells = rows.map { $0.map { LinkCell(String($0)) } }
        let links = Links.find(rows: cells, wraps: [true, false, false])
        #expect(links.map(\.url) == ["https://example.com/a", "https://x"])
        #expect(
            links.first?.spans == [Link.Span(row: 0, columns: 4...13), Link.Span(row: 1, columns: 0...10)])
        #expect(links.first?.contains(column: 3, row: 1) == true)
        #expect(links.first?.contains(column: 3, row: 0) == false)
        // A row that ends without wrapping ends the URL.
        #expect(Links.find(rows: cells, wraps: [false, false, false]).map(\.url) == ["https://ex", "https://x"])
    }

    @Test func aURLThatWrapsPastTheVisibleRowsIsReadWholeOrDropped() {
        let rows = ["above", "see https://good.example.co", "m/path more", "below"].map { $0.map { LinkCell(String($0)) } }
        let wraps = [false, true, false, false]
        // Only row 1 shows; row 2 finishes its URL, and the span is in the visible rows' count.
        let cut = Links.find(rows: rows, wraps: wraps, visible: 1..<2)
        #expect(cut.map(\.url) == ["https://good.example.com/path"])
        #expect(cut.first?.spans == [Link.Span(row: 0, columns: 4...26)])
        // Only row 2 shows: the same link, with the span of row 2.
        #expect(Links.find(rows: rows, wraps: wraps, visible: 2..<3).first?.spans == [Link.Span(row: 0, columns: 0...5)])
        // A link with no cell in the visible rows is not given.
        #expect(Links.find(rows: rows, wraps: wraps, visible: 3..<4).isEmpty)
        // A URL whose end is not read is dropped, not cut at another host.
        #expect(Links.find(rows: Array(rows[0...1]), wraps: [false, true]).isEmpty)
        // So is one whose start is not read: the row above may hold "https://a.example/?to=".
        let tail = [Array("https://b.example z".map { LinkCell(String($0)) })]
        #expect(Links.find(rows: tail, wraps: [false], continued: true).isEmpty)
        #expect(Links.find(rows: tail, wraps: [false]).map(\.url) == ["https://b.example"])
        // An OSC 8 link keeps its target whole, so it stays.
        let osc8 = [Array("ab".map { LinkCell(String($0), hyperlink: "https://example.com/x") })]
        #expect(Links.find(rows: osc8, wraps: [true]).map(\.url) == ["https://example.com/x"])
    }

    @Test func aScrolledViewportGivesAWrappedURLWhole() {
        let terminal = Terminal(columns: 20, rows: 3)
        // The URL is 40 characters, so it fills screen rows 2 and 3.
        terminal.write("zero\r\ntop\r\nhttps://good.example.com/some/long/path\r\na\r\nb\r\nc")
        terminal.scroll(rows: -4)
        // The URL's first row is the viewport's last.
        let bottom = terminal.links()
        #expect(bottom.map(\.url) == ["https://good.example.com/some/long/path"])
        #expect(bottom.first?.spans == [Link.Span(row: 2, columns: 0...19)])
        #expect(terminal.link(at: GridLocation(x: 3.5, y: 2.5))?.url == "https://good.example.com/some/long/path")
        terminal.scroll(rows: 3)
        // The URL's second row is the viewport's first.
        let top = terminal.links()
        #expect(top.map(\.url) == ["https://good.example.com/some/long/path"])
        #expect(top.first?.spans == [Link.Span(row: 0, columns: 0...18)])
    }

    @Test func onlyWebMailAndLocalFilesHaveATarget() {
        #expect(Links.target("https://example.com/a") == .open(URL(string: "https://example.com/a")!))
        #expect(Links.target("HTTP://example.com") == .open(URL(string: "HTTP://example.com")!))
        #expect(Links.target("mailto:someone@example.com") == .open(URL(string: "mailto:someone@example.com")!))
        // A file shows in the Finder, never opens, so nothing in it runs.
        #expect(Links.target("file:///tmp/a%20b.txt") == .reveal(URL(filePath: "/tmp/a b.txt")))
        #expect(
            Links.target("file://localhost/Applications/Calculator.app") == .reveal(URL(filePath: "/Applications/Calculator.app"))
        )
        #expect(Links.target("file://LOCALHOST/tmp") == .reveal(URL(filePath: "/tmp")))
        #expect(Links.target("file://server.example/share/x") == nil)
        // GNU ls --hyperlink names this Mac's own host.
        let here: Set<String> = ["localhost", "mac.local", "mac"]
        #expect(Links.target("file://Mac.local/tmp/a", localHosts: here) == .reveal(URL(filePath: "/tmp/a")))
        #expect(Links.target("file://mac/tmp/a", localHosts: here) == .reveal(URL(filePath: "/tmp/a")))
        #expect(Links.target("file://other.local/tmp/a", localHosts: here) == nil)
        #expect(Links.localHosts.contains("localhost"))
        let name = try! #require(Links.localHosts.first { $0 != "localhost" })
        #expect(Links.target("file://\(name)/tmp") == .reveal(URL(filePath: "/tmp")))
        #expect(Links.target("https://") == nil)
        #expect(Links.target("mailto:") == nil)
        for refused in ["ssh://host", "javascript:alert(1)", "x-man-page://ls", "vscode://file/x", "smb://server/x", "tel:123"] {
            #expect(Links.target(refused) == nil, "\(refused)")
        }
    }

    @Test func theTerminalGivesItsLinksWithTheirCells() {
        let terminal = Terminal(columns: 20, rows: 4)
        terminal.write("日本 https://example.com/abc\r\nok")
        let links = terminal.links()
        // The URL wraps from row 0 into row 1; the wide letters take two cells each.
        #expect(links.map(\.url) == ["https://example.com/abc"])
        #expect(links.first?.spans == [Link.Span(row: 0, columns: 5...19), Link.Span(row: 1, columns: 0...7)])
        #expect(terminal.link(at: GridLocation(x: 2.5, y: 1.5))?.url == "https://example.com/abc")
        #expect(terminal.link(at: GridLocation(x: 1.5, y: 0.5)) == nil)
        #expect(terminal.link(at: GridLocation(x: 25, y: 0.5)) == nil)
        #expect(terminal.link(at: GridLocation(x: 2, y: -1)) == nil)
        #expect(terminal.activeLinks() == links)
    }

    @Test func anOSC8LinkKeepsItsTargetApartFromItsText() {
        let terminal = Terminal(columns: 40, rows: 3)
        terminal.write("go \u{1b}]8;;https://example.com/real\u{1b}\\click here\u{1b}]8;;\u{1b}\\ or https://example.com/b")
        let links = terminal.links()
        #expect(links.count == 2)
        let osc8 = try! #require(links.first)
        #expect(osc8.url == "https://example.com/real")
        #expect(osc8.text == "click here")
        #expect(osc8.isHyperlink)
        #expect(osc8.spans == [Link.Span(row: 0, columns: 3...12)])
        #expect(osc8.hiddenTarget == "https://example.com/real")
        #expect(links.last?.url == "https://example.com/b")
        #expect(links.last?.hiddenTarget == nil)
        // An OSC 8 link that shows its own target hides nothing.
        let plain = Terminal(columns: 40, rows: 2)
        plain.write("\u{1b}]8;;https://example.com/\u{1b}\\https://example.com/\u{1b}]8;;\u{1b}\\")
        #expect(plain.links().first?.isHyperlink == true)
        #expect(plain.links().first?.hiddenTarget == nil)
    }

    @Test func theSocketListsTheLinks() throws {
        let request = try Control.parse(#"{"id":1,"method":"links","params":{"tab":3}}"#).get()
        #expect(request.call == .links(tab: 3))
        #expect(request.call.tab == 3)
        let link = Link(
            url: "https://example.com", text: "https://exa\u{2026}", spans: [Link.Span(row: 2, columns: 4...9)],
            isHyperlink: true)
        #expect(
            Control.links([link]).line
                == #"{"links":[{"hyperlink":true,"spans":[{"columns":[4,9],"row":2}],"text":"https://exa…","url":"https://example.com"}]}"#
        )
        #expect(ControlCommand.request(["links", "tab=3"]).map { $0.contains(#""method":"links""#) } == .success(true))
    }

    @Test func aFileWithALineIsALinkButAPathAloneIsNot() {
        let links = Links.find(
            rows: ["see https://example.com/a.rs:3 and src/a.rs:12:5 or /etc/hosts".map { LinkCell(String($0)) }],
            wraps: [false])
        #expect(links.map(\.url) == ["https://example.com/a.rs:3", "src/a.rs:12:5"])
        #expect(links.map(\.location) == [nil, FileLocation(path: "src/a.rs", line: 12, column: 5)])
        #expect(links.last?.spans == [Link.Span(row: 0, columns: 35...47)])
        // Inside an OSC 8 link, the link's target wins.
        let osc8 = "a.c:1".map { LinkCell(String($0), hyperlink: "https://example.com/x") }
        #expect(Links.find(rows: [osc8], wraps: [false]).map(\.url) == ["https://example.com/x"])
    }
}
