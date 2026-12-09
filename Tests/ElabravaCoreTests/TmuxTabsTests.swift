import Darwin
import Foundation
import Testing

@testable import ElabravaCore

/// `[tmux] tabs`: where tmux is, the sessions a real server has, and the
/// command a tab runs.
@Suite struct TmuxTabsTests {
    @Test func theQuickTerminalsSessionGetsNoTabOfItsOwn() {
        let running = ["Main", "scratch", "Work"]
        #expect(TmuxTabs.tabSessions(running, quick: "scratch", main: "Main") == ["Main", "Work"])
        #expect(TmuxTabs.tabSessions(running, quick: "", main: "Main") == running)
        // A panel that shares `[tmux] session` leaves it its tab.
        #expect(TmuxTabs.tabSessions(running, quick: "Main", main: "Main") == running)
        // Only the session alone runs: no tab for it, so the launch makes `[tmux] session`.
        #expect(TmuxTabs.tabSessions(["scratch"], quick: "scratch", main: "Main").isEmpty)
    }

    @Test func aTabThatStillStartsShowsItsSession() {
        let clients = [Int32(10): TmuxTabs.Client(name: "/dev/ttys001", session: "Main")]
        let tabs = [
            TmuxTabs.OpenedTab(id: 1, pid: 10, session: "Main"),
            // Opened for "Work" by `ctl session`; its shell has not attached yet.
            TmuxTabs.OpenedTab(id: 2, pid: 20, session: "Work"),
            TmuxTabs.OpenedTab(id: 3, pid: nil, session: "Docs"),
        ]
        #expect(TmuxTabs.tab(showing: "Main", in: tabs, clients: clients) == 1)
        #expect(TmuxTabs.tab(showing: "Work", in: tabs, clients: clients) == 2)
        #expect(TmuxTabs.tab(showing: "Docs", in: tabs, clients: clients) == 3)
        #expect(TmuxTabs.tab(showing: "Other", in: tabs, clients: clients) == nil)
        // A tab whose client went to another session no longer shows the one it was opened for.
        let moved = [Int32(10): TmuxTabs.Client(name: "/dev/ttys001", session: "Work")]
        #expect(TmuxTabs.tab(showing: "Main", in: [tabs[0]], clients: moved) == nil)
        // A client wins over a tab that still starts.
        #expect(TmuxTabs.tab(showing: "Work", in: tabs, clients: moved) == 1)
    }

    @Test func tmuxIsFoundInPathThenInHomebrewsFolders() {
        let there: Set = ["/opt/homebrew/bin/tmux", "/home/me/bin/tmux"]
        let executable = { there.contains($0) }
        #expect(TmuxTabs.program(environment: ["PATH": "/home/me/bin:/usr/bin"], executable: executable) == "/home/me/bin/tmux")
        // launchd's PATH, as an app from the Dock has it.
        #expect(TmuxTabs.program(environment: ["PATH": "/usr/bin:/bin"], executable: executable) == "/opt/homebrew/bin/tmux")
        #expect(TmuxTabs.program(environment: [:], executable: executable) == "/opt/homebrew/bin/tmux")
        #expect(TmuxTabs.program(environment: [:], executable: { _ in false }) == nil)
    }

    @Test func aTabAttachesToItsSessionOrMakesIt() {
        #expect(
            TmuxTabs.command(tmux: "/opt/homebrew/bin/tmux", session: "Main")
                == "exec '/opt/homebrew/bin/tmux' new-session -A -s 'Main'")
        #expect(TmuxTabs.command(tmux: "/usr/bin/tmux", session: "  ") == "exec '/usr/bin/tmux' new-session")
        // No character of a name acts in the shell.
        #expect(
            TmuxTabs.command(tmux: "/usr/bin/tmux", session: "it's $HOME; rm")
                == "exec '/usr/bin/tmux' new-session -A -s 'it'\\''s $HOME; rm'")
    }

    nonisolated static let tmux = ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux"].first {
        FileManager.default.isExecutableFile(atPath: $0)
    }

    @Test(.enabled(if: tmux != nil)) func aRealServerNamesItsSessions() throws {
        let tmux = try #require(Self.tmux)
        // A name of this run, so no other run or hand-made server is killed.
        let server = "elabrava-test-\(getpid())-tabs"
        // No server is an answer: no session.
        #expect(TmuxTabs.sessions(tmux: tmux, environment: [:], server: server) == [])
        func run(_ arguments: String...) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tmux)
            process.arguments = ["-L", server, "-f", "/dev/null"] + arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
        }
        try run("new-session", "-d", "-s", "Main", "exec cat")
        defer {
            try? run("kill-server")
            let folder = ProcessInfo.processInfo.environment["TMUX_TMPDIR"].flatMap { $0.isEmpty ? nil : $0 } ?? "/tmp"
            try? FileManager.default.removeItem(atPath: "\(folder)/tmux-\(getuid())/\(server)")
        }
        try run("new-session", "-d", "-s", "work two", "exec cat")
        #expect(TmuxTabs.sessions(tmux: tmux, environment: [:], server: server) == ["Main", "work two"])
        // From a pane of another server, the list is still this server's.
        let pane = ["TMUX": "/nowhere/tmux-0/other,1,0", "TMUX_PANE": "%1"]
        #expect(TmuxTabs.sessions(tmux: tmux, environment: pane, server: server) == ["Main", "work two"])
        #expect(TmuxTabs.outside(pane.merging(["HOME": "/h"]) { $1 }) == ["HOME": "/h"])
    }

    /// A fake tmux in `/bin/sh` that answers `list-sessions` as `script` says.
    private static func sessions(_ script: String, timeout: TimeInterval = 30) throws -> [String]? {
        let bin = try TmuxPickerTests.Folder()
        try bin.write("tmux", "#!/bin/sh\n\(script)\n", executable: true)
        return TmuxTabs.sessions(
            tmux: (bin.path as NSString).appendingPathComponent("tmux"), environment: [:], timeout: timeout)
    }

    @Test func noServerIsNoSessionButAFailureIsNoAnswer() throws {
        #expect(try Self.sessions("printf 'Main\\nwork two\\n'") == ["Main", "work two"])
        // tmux 3.8's words when the socket is not there, or no server listens.
        #expect(
            try Self.sessions("echo 'error connecting to /tmp/tmux-501/default (No such file or directory)' >&2; exit 1") == [])
        #expect(try Self.sessions("echo 'no server running on /tmp/tmux-501/default' >&2; exit 1") == [])
        // Any other failure, and a server that does not answer in time.
        #expect(try Self.sessions("echo 'error connecting to /tmp/tmux-501/default (Permission denied)' >&2; exit 1") == nil)
        #expect(try Self.sessions("echo 'unknown command: list-sessions' >&2; exit 1") == nil)
        #expect(try Self.sessions("exec sleep 30", timeout: 0.2) == nil)
    }
}
