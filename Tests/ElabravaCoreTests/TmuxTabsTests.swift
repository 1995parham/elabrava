import Darwin
import Foundation
import Testing

@testable import ElabravaCore

/// `[tmux] tabs`: where tmux is, the sessions a real server has, and the
/// command a tab runs.
@Suite struct TmuxTabsTests {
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
        #expect(TmuxTabs.sessions(tmux: tmux, environment: [:], server: server).isEmpty)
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
}
