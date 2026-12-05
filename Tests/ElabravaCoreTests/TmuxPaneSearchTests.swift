import Darwin
import Foundation
import Testing

@testable import ElabravaCore

/// "Search All tmux Panes": every pane's lines in the palette.
@Suite struct TmuxPaneSearchTests {
    private static let window = TmuxWindows.Window(session: "Main", index: 2, name: "nvim", folder: "")

    @Test func aPanesLinesComeLatestFirstOnceEachAndNotBlank() {
        let lines = TmuxPaneSearch.lines(["make", "  ", "error: x", "make", "done  "], pane: "%3", window: Self.window)
        #expect(lines.map(\.text) == ["done", "make", "error: x"])
        #expect(lines.allSatisfy { $0.pane == "%3" && $0.window == Self.window })
    }

    @Test func eachLineIsAPaletteItemThatNamesItsWindow() {
        let lines = TmuxPaneSearch.lines(["one", "two"], pane: "%1", window: Self.window)
        let items = TmuxPaneSearch.items(lines)
        #expect(items.map(\.title) == ["two", "one"])
        #expect(items.map(\.detail) == ["Main: 2 nvim", "Main: 2 nvim"])
        #expect(TmuxPaneSearch.line(items[1].id, in: lines)?.text == "one")
        #expect(TmuxPaneSearch.line("tmux-line:9", in: lines) == nil)
        #expect(TmuxPaneSearch.line("tab:1", in: lines) == nil)
    }

    @Test func theQueryIsAPieceOfTheLineInAnyCase() {
        let items = ["Error: disk full", "e r r o r", "no ERRORs here", "ok"].enumerated().map {
            PaletteItem(id: "tmux-line:\($0)", title: $1)
        }
        let rows = TmuxPaneSearch.rank(items, query: " error ", recent: [])
        #expect(rows.map(\.item.title) == ["Error: disk full", "no ERRORs here"])
        #expect(rows.map(\.titleMatches) == [[0, 1, 2, 3, 4], [3, 4, 5, 6, 7]])
        #expect(TmuxPaneSearch.rank(items, query: "", recent: []).count == 4)
        let many = (0..<2000).map { PaletteItem(id: "tmux-line:\($0)", title: "line \($0)") }
        #expect(TmuxPaneSearch.rank(many, query: "line", recent: []).count == TmuxPaneSearch.shown)
    }

    @Test func tmuxShowsTheLineWithItsOwnCommands() {
        let line = TmuxPaneSearch.Line(pane: "%3", window: Self.window, text: "let x = 1;")
        #expect(
            TmuxPaneSearch.arguments(showing: line) == [
                "select-window", "-t", "=Main:2", ";", "select-pane", "-t", "%3", ";", "copy-mode", "-t", "%3", ";",
                "send-keys", "-t", "%3", "-X", "search-backward-text", #"let x = 1\;"#,
            ])
    }

    @Test(.enabled(if: TmuxTabsTests.tmux != nil)) func aRealServerFindsALineAndShowsIt() throws {
        let tmux = try #require(TmuxTabsTests.tmux)
        let server = "elabrava-test-\(getpid())-search"
        func run(_ arguments: [String]) -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tmux)
            process.arguments = ["-L", server, "-f", "/dev/null"] + arguments
            process.environment = TmuxTabs.outside(ProcessInfo.processInfo.environment)
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            try? process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        _ = run(["new-session", "-d", "-s", "Main", "-x", "80", "-y", "10", "printf 'first\\n'; exec cat"])
        defer {
            _ = run(["kill-server"])
            let folder = ProcessInfo.processInfo.environment["TMUX_TMPDIR"].flatMap { $0.isEmpty ? nil : $0 } ?? "/tmp"
            try? FileManager.default.removeItem(atPath: "\(folder)/tmux-\(getuid())/\(server)")
        }
        _ = run(["new-window", "-d", "-t", "Main", "-n", "build", "printf 'a; b;\\nerror: disk full;\\nok\\n'; exec cat"])
        let start = Date()
        var lines: [TmuxPaneSearch.Line] = []
        repeat {
            usleep(50_000)
            lines = TmuxPaneSearch.read(tmux: tmux, environment: [:], server: server)
        } while !lines.contains(where: { $0.text == "ok" }) && Date().timeIntervalSince(start) < 10
        #expect(lines.map(\.text) == ["first", "ok", "error: disk full;", "a; b;"])
        let found = try #require(lines.first { $0.text.hasPrefix("error") })
        #expect(found.window.title == "Main: 1 build")
        _ = run(TmuxPaneSearch.arguments(showing: found))
        #expect(run(["display-message", "-p", "-t", "=Main:", "#{window_index}"]) == "1")
        #expect(
            run(["display-message", "-p", "-t", found.pane, "#{pane_in_mode} #{pane_search_string}"]) == "1 error: disk full;")
    }
}
