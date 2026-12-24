import Foundation
import Testing

@testable import ElabravaCore

/// Hints: what they find on synthetic lines, their labels, the keys, and
/// what a pick does.
@Suite struct HintsTests {
    private func cells(_ text: String) -> [LinkCell] { text.map { LinkCell(String($0)) } }

    /// The matches of one line, as kind and value.
    private func found(_ text: String, patterns: [String] = []) -> [String] {
        Hints.find(rows: [cells(text)], wraps: [false], patterns: patterns).map { "\($0.kind.rawValue) \($0.value)" }
    }

    @Test func compilerAndToolOutputGivesFilesWithTheirLines() {
        #expect(found("Sources/A.swift:12:5: error: no such module") == ["file Sources/A.swift:12:5"])
        #expect(found("  --> src/main.rs:4:20") == ["file src/main.rs:4:20"])
        #expect(found("./main.go:12:5: undefined: x") == ["file ./main.go:12:5"])
        #expect(found("src/lib.rs:12:fn main() {") == ["file src/lib.rs:12"])
        #expect(found("Program.cs(12,5): error CS1002") == ["file Program.cs(12,5)"])
        #expect(found("    main_test.go:31: got 1") == ["file main_test.go:31"])
        #expect(found("    at run (/srv/app/index.js:10:15)") == ["file /srv/app/index.js:10:15"])
        // Python's traceback shows the path; a pick copies path:line.
        let python = Hints.find(rows: [cells("  File \"/srv/x.py\", line 12, in main")], wraps: [false])
        #expect(python.map(\.text) == ["/srv/x.py"])
        #expect(python.first?.value == "/srv/x.py:12")
        #expect(python.first?.location == FileLocation(path: "/srv/x.py", line: 12))
        #expect(python.first?.spans == [Link.Span(row: 0, columns: 8...16)])
    }

    @Test func textThatOnlyLooksLikeAFileIsNotOne() {
        #expect(found("at 12:30:45 the error:3 came").isEmpty)
        #expect(found("on 2026/12/08 it ran").isEmpty)
        #expect(found("see ~/notes/todo.md and /etc/hosts.") == ["file ~/notes/todo.md", "file /etc/hosts"])
        #expect(found("ok //comment").isEmpty)
    }

    @Test func persianTextAroundAPathIsFine() {
        #expect(found("فایل /tmp/a.txt را ببین") == ["file /tmp/a.txt"])
        #expect(found("خطا در src/a.rs:3:1، دوباره") == ["file src/a.rs:3:1"])
        #expect(found("«/tmp/x/y.md»؟") == ["file /tmp/x/y.md"])
    }

    @Test func urlsComeFirstWithTheirOwnRules() {
        #expect(found("see (https://example.com/a/b:12).") == ["url https://example.com/a/b:12"])
        #expect(found("[https://example.com/x] then src/a.c:1") == ["url https://example.com/x", "file src/a.c:1"])
        let osc8 = [LinkCell("d", hyperlink: "https://example.com/real"), LinkCell("o", hyperlink: "https://example.com/real")]
        let hint = Hints.find(rows: [osc8], wraps: [false]).first
        #expect(hint?.url == "https://example.com/real")
        #expect(hint?.text == "do")
    }

    @Test func hashesAndAddresses() {
        #expect(found("commit 3f2a9c1 fixes it") == ["hash 3f2a9c1"])
        #expect(found("3f2a9c1e5b7d9f0a1c3e5b7d9f0a1c3e5b7d9f0a") == ["hash 3f2a9c1e5b7d9f0a1c3e5b7d9f0a1c3e5b7d9f0a"])
        // Only digits, only letters, too short, or upper case: not a hash.
        #expect(found("1234567 deadbeef abc12 3F2A9C1").isEmpty)
        #expect(found("ping 10.0.0.1, then 192.168.1.255.") == ["ip 10.0.0.1", "ip 192.168.1.255"])
        #expect(found("version 1.2.3.4.5 and 300.1.1.1").isEmpty)
        #expect(found("route fe80::1 and 2001:db8::8a2e:370:7334 now") == ["ip fe80::1", "ip 2001:db8::8a2e:370:7334"])
        #expect(found("::ffff:192.0.2.1 and fe80::1.") == ["ip ::ffff:192.0.2.1", "ip fe80::1"])
        #expect(found("at 12:30 std::io Vec::new and ::").isEmpty)
    }

    @Test func patternsAddTheirMatchesOrTheirGroup() {
        #expect(found("fixes ABC-123 and XY-9", patterns: [#"[A-Z]+-\d+"#]) == ["pattern ABC-123", "pattern XY-9"])
        #expect(found("image sha256:abcd here", patterns: ["sha256:([a-z]+)"]) == ["pattern abcd"])
        // A pattern never takes what a built-in kind took.
        #expect(found("/tmp/ABC-1", patterns: [#"[A-Z]+-\d+"#]) == ["file /tmp/ABC-1"])
        #expect(Hints.pattern("a*") == nil)
        #expect(Hints.pattern("(") == nil)
        #expect(Hints.pattern(String(repeating: "a", count: 1001)) == nil)
    }

    @Test func aMatchThatWrapsIsOneAndOneCutAtTheEdgeIsDropped() {
        let rows = [cells("see /tmp/long/pa"), cells("th/file.txt ok")]
        let hints = Hints.find(rows: rows, wraps: [true, false])
        #expect(hints.map(\.text) == ["/tmp/long/path/file.txt"])
        #expect(hints.first?.spans == [Link.Span(row: 0, columns: 4...15), Link.Span(row: 1, columns: 0...10)])
        // The last row read goes on: its match may be longer.
        #expect(Hints.find(rows: [cells("ok /tmp/a/b")], wraps: [true]).isEmpty)
    }

    @Test func labelsArePrefixFreeAndTheShortestFirst() {
        #expect(Hints.labels(count: 3, alphabet: "asd") == ["a", "s", "d"])
        #expect(Hints.labels(count: 4, alphabet: "asd") == ["s", "d", "aa", "as"])
        #expect(Hints.labels(count: 0) == [])
        for count in [1, 9, 10, 81, 82, 200] {
            let labels = Hints.labels(count: count)
            #expect(labels.count == count)
            #expect(Set(labels).count == count)
            for label in labels { #expect(!labels.contains { $0 != label && $0.hasPrefix(label) }) }
            #expect(labels.map(\.count) == labels.map(\.count).sorted())
        }
        #expect(Hints.validAlphabet("asdf"))
        #expect(!Hints.validAlphabet("a"))
        #expect(!Hints.validAlphabet("aa"))
        #expect(!Hints.validAlphabet("aS"))
        #expect(!Hints.validAlphabet("a1"))
    }

    @Test func theNearestToTheCursorGetTheShortestAndEqualOnesShareOne() {
        let rows = ["/tmp/a", "/tmp/b", "/tmp/a", "/tmp/c"].map(cells)
        let hints = Hints.labelled(Hints.find(rows: rows, wraps: [false, false, false, false]), cursorRow: 3, alphabet: "asd")
        #expect(hints.map(\.label) == ["s", "d", "s", "a"])
        let many = Hints.labelled(
            Hints.find(rows: (0..<4).map { cells("/tmp/\($0)x") }, wraps: [false, false, false, false]), cursorRow: 0,
            alphabet: "asd")
        #expect(many.map(\.label) == ["s", "d", "aa", "as"])
    }

    @Test func keysNarrowThenPickOrLeave() {
        let hints = Hints.labelled(
            Hints.find(rows: (0..<4).map { cells("/tmp/\($0)x") }, wraps: [false, false, false, false]), cursorRow: 0,
            alphabet: "asd")
        var session = Hints.Session(hints: hints)
        #expect(session.type("a", shift: false) == .more)
        #expect(session.shown.map(\.label) == ["aa", "as"])
        #expect(session.type("s", shift: true) == .pick(hints[3], open: true))
        session = Hints.Session(hints: hints)
        #expect(session.type("s", shift: false) == .pick(hints[0], open: false))
        session = Hints.Session(hints: hints)
        #expect(session.type("f", shift: false) == .leave)
        #expect(session.type(nil, shift: false) == .leave)
        #expect(Hints.letter(keyCode: 0) == "a")
        #expect(Hints.letter(keyCode: 53) == nil)
    }

    @Test func aPickCopiesOrWithShiftOpensOrPastes() throws {
        let editor = try EditorCommand("nvim +{line} {file}")
        let exists: (String) -> Bool = { $0 == "/w/src/a.rs" || $0 == "/etc/hosts" }
        func act(_ text: String, open: Bool = true, editor: EditorCommand? = editor, folder: String? = "/w") -> Hints.Action {
            let hint = Hints.find(rows: [cells(text)], wraps: [false])[0]
            return Hints.action(for: hint, open: open, editor: editor, folder: folder, home: "/h", exists: exists)
        }
        #expect(act("src/a.rs:3:2", open: false) == .copy("src/a.rs:3:2"))
        #expect(act("src/a.rs:3:2") == .edit(arguments: ["nvim", "+3", "/w/src/a.rs"], folder: "/w"))
        // No editor: the Finder; another host's folder or a file not here: a paste.
        #expect(act("src/a.rs:3:2", editor: nil) == .open(.reveal(URL(filePath: "/w/src/a.rs"))))
        #expect(act("src/a.rs:3:2", folder: nil) == .paste("src/a.rs:3:2"))
        #expect(act("src/b.rs:3") == .paste("src/b.rs:3"))
        #expect(act("/etc/hosts") == .open(.reveal(URL(filePath: "/etc/hosts"))))
        #expect(act("https://example.com/a") == .open(.open(URL(string: "https://example.com/a")!)))
        #expect(act("3f2a9c1") == .paste("3f2a9c1"))
        #expect(act("3f2a9c1", open: false) == .copy("3f2a9c1"))
        // A path with `..` resolves first, so a name never starts with `-`.
        #expect(FileLocation(path: "./-rf/../a").resolved(folder: "/w", home: "/h") == "/w/a")
        #expect(FileLocation(path: "~/x").resolved(folder: nil, home: "/h") == "/h/x")
    }

    @Test func theTerminalGivesTheViewportsHintsAndTheSocketListsThem() throws {
        let terminal = Terminal(columns: 30, rows: 3)
        terminal.write("src/a.rs:3:2 at 10.0.0.1\r\n\u{1b}[?1049h\u{1b}[2;1Hcommit 3f2a9c1")
        // The alternate screen shows: its hints, not the primary screen's.
        let hints = terminal.hints(Hints.Options())
        #expect(hints.map(\.text) == ["3f2a9c1"])
        #expect(hints.first?.label == "a")
        #expect(
            Control.hints(hints).line
                == #"{"hints":[{"kind":"hash","label":"a","spans":[{"columns":[7,13],"row":1}],"text":"3f2a9c1","value":"3f2a9c1"}]}"#
        )
        terminal.write("\u{1b}[?1049l")
        let file = terminal.hints(Hints.Options()).first
        #expect(file?.location == FileLocation(path: "src/a.rs", line: 3, column: 2))
        #expect(Control.hints([file!]).line.contains(#""column":2,"kind":"file","label":"#))
        #expect(try Control.parse(#"{"id":1,"method":"hints","params":{"tab":2}}"#).get().call == .hints(tab: 2))
        #expect(Control.methods.contains("hints"))
    }

    @Test func twoLinksWithOneTextHaveLabelsOfTheirOwn() {
        let span = [Link.Span(row: 0, columns: 0...3)]
        func label(_ urls: [String]) -> [String] {
            Hints.labelled(urls.map { Hint(kind: .url, text: "docs", url: $0, spans: span) }, cursorRow: 0).map(\.label)
        }
        #expect(Set(label(["https://one.example/", "https://two.example/"])).count == 2)
        #expect(Set(label(["https://one.example/", "https://one.example/"])).count == 1)
    }
}
