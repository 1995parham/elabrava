import Foundation
import Testing

@testable import ElabravaCore

/// Copy with Colours, Save History As… and `history` (`Export`,
/// `Terminal+Export`): the rules of docs/specs/export.md.
@Suite struct ExportTests {
    private func terminal(_ text: String, columns: Int = 20, rows: Int = 3, scrollback: Int? = nil) -> Terminal {
        var settings = Settings.standard
        if let scrollback { settings.scrollback = scrollback }
        let terminal = Terminal(columns: columns, rows: rows, settings: settings)
        terminal.resize(columns: columns, rows: rows, cellWidth: 8, cellHeight: 16)
        terminal.write(text)
        return terminal
    }

    private func string(_ data: Data?) -> String { data.map { String(decoding: $0, as: UTF8.self) } ?? "" }

    private func look(_ terminal: Terminal) -> Export.Look { terminal.exportLook(fontFamily: "JetBrains Mono") }

    // MARK: The history

    @Test func theHistoryHoldsTheRowsAboveTheScreenAndTheScreen() {
        let lines = (0..<10).map { "line \($0)" }
        let terminal = terminal(lines.joined(separator: "\r\n"))
        let plain = string(terminal.history(.plain, look: look(terminal), title: "t"))
        #expect(plain == lines.joined(separator: "\n") + "\n")
    }

    @Test func aLineThatOnlyWrappedIsOneLineWithNoSpacesAtItsEnd() {
        // 25 letters on 20 columns wrap onto a second row.
        let terminal = terminal("abcdefghijklmnopqrstuvwxy\r\nend   ")
        #expect(string(terminal.history(.plain, look: look(terminal), title: "t")) == "abcdefghijklmnopqrstuvwxy\nend\n")
    }

    @Test func vtKeepsTheStylesAsSGRAndLeavesThePaletteOut() {
        let terminal = terminal("\u{1b}]4;1;rgb:12/34/56\u{1b}\\\u{1b}[1;31mred\u{1b}[0m x")
        let vt = string(terminal.history(.vt, look: look(terminal), title: "t"))
        #expect(vt.contains("\u{1b}[1m\u{1b}[38;5;1mred\u{1b}[0m x"))
        #expect(!vt.contains("\u{1b}]4;"))
        #expect(vt.hasSuffix("\r\n"))
    }

    @Test func anEmptyTerminalGivesAnEmptyFile() {
        let terminal = terminal("")
        #expect(terminal.history(.plain, look: look(terminal), title: "t") == Data())
    }

    // MARK: HTML

    @Test func htmlIsAPageWithTheColoursThatShowAndTheFontFirst() {
        // OSC 4 changes palette colour 1, OSC 10 and 11 the default colours.
        let terminal = terminal(
            "\u{1b}]4;1;rgb:12/34/56\u{1b}\\\u{1b}]10;rgb:aa/bb/cc\u{1b}\\\u{1b}]11;rgb:01/02/03\u{1b}\\"
                + "\u{1b}[1;3;4;31mred\u{1b}[0m \u{1b}[38;2;1;2;3mrgb\u{1b}[0m")
        let html = string(terminal.history(.html, look: look(terminal), title: "Mi <tab>"))
        #expect(html.hasPrefix("<!DOCTYPE html>\n<html>\n<head>\n<meta charset=\"utf-8\">\n<title>Mi &lt;tab&gt;</title>"))
        #expect(html.contains("background-color: #010203; color: #aabbcc;"))
        #expect(html.contains("font-family: 'JetBrains Mono', ui-monospace"))
        #expect(html.contains("color: #123456;"))
        #expect(html.contains("font-weight: bold;"))
        #expect(html.contains("font-style: italic;"))
        #expect(html.contains("text-decoration-line: underline;"))
        #expect(html.contains("color: rgb(1, 2, 3);"))
        // No palette variable and no `<style>` is left: Mail and Notes drop one.
        #expect(!html.contains("var(--vt-palette"))
        #expect(!html.contains("<style"))
        #expect(!html.contains("font-family: monospace;"))
    }

    @Test func programTextStaysText() {
        let terminal = terminal("<script>alert(\"x\")</script> & <b>", columns: 60)
        let html = string(terminal.history(.html, look: look(terminal), title: "</title><script>"))
        #expect(html.contains("&lt;script&gt;alert(&quot;x&quot;)&lt;/script&gt; &amp; &lt;b&gt;"))
        #expect(!html.contains("<script>"))
        #expect(!html.contains("<b>"))
        #expect(html.contains("<title>&lt;/title&gt;&lt;script&gt;</title>"))
    }

    @Test func persianStaysInLogicalOrderAndEachLineTakesItsOwnDirection() {
        let terminal = terminal("سلام دنیا\r\nhola", columns: 30)
        let html = string(terminal.history(.html, look: look(terminal), title: "t"))
        // The library writes every letter past ASCII as a numeric entity, in
        // the order the program wrote it: س (1587) first.
        #expect(html.contains("&#1587;&#1604;&#1575;&#1605; &#1583;&#1606;&#1740;&#1575;\nhola"))
        #expect(html.contains("<div dir=\"auto\""))
        #expect(html.contains("unicode-bidi: plaintext;"))
        #expect(string(terminal.history(.plain, look: look(terminal), title: "t")) == "سلام دنیا\nhola\n")
    }

    @Test func aLongHistoryIsManyPagesAndEachIsResolved() {
        // The library writes a `<div>` for each of its pages of rows.
        let text = (0..<3000).map { "\u{1b}[3\($0 % 8)mrow \($0)\u{1b}[0m" }.joined(separator: "\r\n")
        let terminal = terminal(text, columns: 80, rows: 24, scrollback: 10_000)
        let html = string(terminal.history(.html, look: look(terminal), title: "t"))
        #expect(html.components(separatedBy: "<div style=\"white-space: pre; unicode-bidi: plaintext;\">").count > 2)
        #expect(!html.contains("var(--vt-palette"))
        #expect(!html.contains("font-family: monospace;"))
        #expect(html.contains(">row 2999</div>"))
    }

    // MARK: Copy with Colours

    @Test func copyWithColoursGivesTheSelectionAsAFragmentAndAsText() {
        let terminal = terminal("\u{1b}[32mgreen\u{1b}[0m and more")
        terminal.select(SelectionRange(start: GridPoint(column: 0, row: 0), end: GridPoint(column: 8, row: 0)))
        let copy = terminal.coloredText(look: look(terminal))
        #expect(copy?.plain == "green and")
        let html = string(copy?.html)
        #expect(html.hasPrefix("<div dir=\"auto\" style=\"font-family: 'JetBrains Mono'"))
        #expect(html.hasSuffix("</div>"))
        #expect(html.contains(">green</div> and</div></div>"))
        #expect(!html.contains("more"))
        #expect(!html.contains("<!DOCTYPE"))
    }

    @Test func copyWithColoursOfARangeAndOfNothing() {
        let terminal = terminal("one\r\ntwo")
        #expect(terminal.coloredText(look: look(terminal)) == nil)
        let copy = terminal.coloredText(
            SelectionRange(start: GridPoint(column: 0, row: 1), end: GridPoint(column: 2, row: 1)), look: look(terminal))
        #expect(copy?.plain == "two")
    }

    // MARK: The parts

    @Test func aFontFamilyCannotLeaveItsQuotes() {
        #expect(Export.cssFamily("JetBrains Mono") == "JetBrains Mono")
        #expect(Export.cssFamily("x'; color: red; \"<b>") == "x color red b")
        #expect(Export.cssFamily("  ") == "")
        let look = Export.Look(
            foreground: RGB(red: 0, green: 0, blue: 0), background: RGB(red: 255, green: 255, blue: 255), palette: [],
            fontFamily: "")
        #expect(Export.opening(look).contains("font-family: ui-monospace,"))
    }

    @Test func aPaletteVariableOutsideThePaletteStays() {
        let html = Data("a: var(--vt-palette-1); b: var(--vt-palette-300); c: var(--vt-palette-x);".utf8)
        let palette = [RGB(red: 0, green: 0, blue: 0), RGB(red: 0xab, green: 0xcd, blue: 0xef)]
        #expect(
            string(Export.resolved(html, palette: palette)) == "a: #abcdef; b: var(--vt-palette-300); c: var(--vt-palette-x);")
    }

    @Test func theSuggestedNameIsTheTitleAsAFileName() {
        #expect(Export.fileName(title: "~/src: zsh", format: .plain) == "~-src- zsh.txt")
        #expect(Export.fileName(title: "", format: .html) == "History.html")
        #expect(Export.fileName(title: "..hidden", format: .plain) == "hidden.txt")
        #expect(Export.fileName(title: "\u{1b}[31m", format: .vt) == "[31m.ans")
    }

    @Test func aFileIsWrittenWholeAndOnlyForThePerson() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "elabrava-export-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "history.txt")
        try Data("old".utf8).write(to: file)
        #expect(Export.write(Data("hola سلام\n".utf8), to: file) == nil)
        #expect(try String(contentsOf: file, encoding: .utf8) == "hola سلام\n")
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        // No temporary file is left beside it.
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["history.txt"])
        // A folder that is not there: an error, and nothing written.
        let missing = folder.appending(path: "none/history.txt")
        #expect(Export.write(Data("x".utf8), to: missing)?.hasPrefix("Cannot write in ") == true)
    }

    // MARK: The control socket's `history`

    @Test func historyIsParsedAndAPathMustBeAbsolute() throws {
        let plain = try Control.parse(#"{"id":1,"method":"history","params":{"tab":2}}"#).get()
        #expect(plain.call == .history(tab: 2, format: .plain, path: nil))
        #expect(plain.call.tab == 2)
        let file = try Control.parse(#"{"id":1,"method":"history","params":{"tab":2,"format":"html","path":"/tmp/h.html"}}"#)
            .get()
        #expect(file.call == .history(tab: 2, format: .html, path: "/tmp/h.html"))
        func error(_ params: String) -> String? {
            guard case .failure(let response) = Control.parse(#"{"id":1,"method":"history","params":\#(params)}"#) else {
                return nil
            }
            return response.line
        }
        #expect(error(#"{"tab":2,"format":"pdf"}"#)?.contains("`format` is one of plain, html, vt.") == true)
        #expect(error(#"{"tab":2,"path":"h.txt"}"#)?.contains("`path` is the absolute path of a file") == true)
        #expect(error(#"{"tab":2,"path":"~/h.txt"}"#)?.contains("`path` is the absolute path of a file") == true)
        #expect(error(#"{"tab":2,"path":"/tmp/"}"#)?.contains("`path` is the absolute path of a file") == true)
        #expect(error(#"{"format":"vt"}"#)?.contains("`tab` is an integer.") == true)
        #expect(Control.methods.contains("history"))
    }

    @MainActor @Test func historyAnswersWithTheTextOrRefusesAnAnswerTooLarge() async {
        let answer = await withCheckedContinuation { done in
            Control.history(Data("hola\n".utf8), format: .plain, path: nil) { done.resume(returning: $0) }
        }
        #expect(answer == .success(["format": "plain", "bytes": 5, "text": "hola\n"]))
        let large = Data(count: Export.maxAnswerBytes + 1)
        let refused = await withCheckedContinuation { done in
            Control.history(large, format: .vt, path: nil) { done.resume(returning: $0) }
        }
        #expect((try? refused.get()) == nil)
        if case .failure(let failure) = refused { #expect(failure.code == .tooLarge) }
    }

    @MainActor @Test func historyWritesItsFileOffTheMainThread() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "elabrava-history-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appending(path: "h.txt").path
        let answer = await withCheckedContinuation { done in
            Control.history(Data("x\n".utf8), format: .plain, path: path) { done.resume(returning: $0) }
        }
        #expect(answer == .success(["format": "plain", "bytes": 2, "path": .string(path)]))
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "x\n")
        let missing = await withCheckedContinuation { done in
            Control.history(Data("x".utf8), format: .plain, path: folder.path + "/none/h.txt") { done.resume(returning: $0) }
        }
        if case .failure(let failure) = missing { #expect(failure.code == .notWritten) } else { Issue.record("written") }
    }

    // MARK: Speed

    /// `ELABRAVA_SPEED=1` prints how long a history of 100,000 coloured
    /// rows takes to format and to write.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ELABRAVA_SPEED"] != nil))
    func theSpeedOfALongHistory() throws {
        var text = ""
        for row in 0..<100_000 {
            text += "\u{1b}[3\(row % 8)m\(row)\u{1b}[0m the quick brown fox \u{1b}[1mjumps\u{1b}[0m over سلام دنیا 0123456789\r\n"
        }
        let terminal = terminal(text, columns: 120, rows: 40, scrollback: 200_000)
        let look = look(terminal)
        func milliseconds(_ body: () -> Void) -> Double {
            let start = ContinuousClock.now
            body()
            let elapsed = ContinuousClock.now - start
            return Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
        }
        let file = FileManager.default.temporaryDirectory.appending(path: "elabrava-speed-\(UUID().uuidString).html")
        defer { try? FileManager.default.removeItem(at: file) }
        for format in Export.Format.allCases {
            var data: Data?
            let format_ = milliseconds { data = terminal.history(format, look: look, title: "t") }
            let write = milliseconds { _ = Export.write(data ?? Data(), to: file) }
            print("history \(format.rawValue): \(data?.count ?? 0) bytes, format \(format_) ms, write \(write) ms")
        }
        let raw = milliseconds { _ = terminal.formatted(.html, selection: nil) }
        print("the library's HTML alone: \(raw) ms")
    }
}
