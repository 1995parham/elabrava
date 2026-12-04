import Darwin
import Foundation
import Testing

@testable import ElabravaCore

/// The tmux client behind a tab: its socket from its arguments, the
/// kernel's arguments of a process, the server's answer, and a real tmux
/// on a server of the test's own when tmux is installed.
@MainActor
@Suite struct TmuxClientTests {
    @Test func theSocketIsFoundAsTmuxFindsIt() {
        let uid: uid_t = 501
        #expect(TmuxClient.socket(arguments: [], environment: [:], uid: uid) == "/tmp/tmux-501/default")
        #expect(TmuxClient.socket(arguments: ["new", "-A", "-s", "Main"], environment: [:], uid: uid) == "/tmp/tmux-501/default")
        #expect(TmuxClient.socket(arguments: ["-L", "work", "attach"], environment: [:], uid: uid) == "/tmp/tmux-501/work")
        #expect(TmuxClient.socket(arguments: ["-uLwork"], environment: [:], uid: uid) == "/tmp/tmux-501/work")
        #expect(TmuxClient.socket(arguments: ["-2", "-S", "/run/t.sock"], environment: [:], uid: uid) == "/run/t.sock")
        #expect(
            TmuxClient.socket(arguments: ["-f", "/dev/null", "-L", "x"], environment: ["TMUX_TMPDIR": "/var/t"], uid: uid)
                == "/var/t/tmux-501/x")
        #expect(TmuxClient.socket(arguments: [], environment: ["TMUX_TMPDIR": ""], uid: uid) == "/tmp/tmux-501/default")
        // A client inside a pane goes to the server of `$TMUX`, unless it names one.
        let inside = ["TMUX": "/private/tmp/tmux-501/default,4242,0"]
        #expect(TmuxClient.socket(arguments: ["attach"], environment: inside, uid: uid) == "/private/tmp/tmux-501/default")
        #expect(TmuxClient.socket(arguments: ["-L", "x"], environment: inside, uid: uid) == "/tmp/tmux-501/x")
        // An option after the command belongs to the command.
        #expect(TmuxClient.socket(arguments: ["attach", "-L", "x"], environment: [:], uid: uid) == "/tmp/tmux-501/default")
        #expect(TmuxClient.socket(arguments: ["-c", "ls"], environment: [:], uid: uid) == nil)
    }

    @Test func theAnswerMustNameTheClient() {
        #expect(TmuxClient.parse("/dev/ttys004\t1\n", tty: "/dev/ttys004") == true)
        #expect(TmuxClient.parse("/dev/ttys004\t0\n", tty: "/dev/ttys004") == false)
        #expect(TmuxClient.parse("/dev/ttys009\t1\n", tty: "/dev/ttys004") == nil)
        #expect(TmuxClient.parse("", tty: "/dev/ttys004") == nil)
        #expect(TmuxClient.parse("/dev/ttys004\t\n", tty: "/dev/ttys004") == nil)
    }

    @Test func theKernelsArgumentsAreRead() {
        var bytes: [UInt8] = []
        withUnsafeBytes(of: Int32(3)) { bytes += $0 }
        bytes += Array("/opt/homebrew/bin/tmux".utf8) + [0, 0, 0, 0]
        for string in ["tmux", "-L", "x", "HOME=/Users/p", "TMUX_TMPDIR=/var/t", "A=b=c"] {
            bytes += Array(string.utf8) + [0]
        }
        bytes += [0, 0]
        let parsed = TmuxClient.parseProcessArguments(bytes)
        #expect(parsed?.0 == ["tmux", "-L", "x"])
        #expect(parsed?.1 == ["HOME": "/Users/p", "TMUX_TMPDIR": "/var/t", "A": "b=c"])
        #expect(TmuxClient.parseProcessArguments([1, 0]) == nil)

        let own = TmuxClient.processArguments(getpid())
        #expect(own?.0 == CommandLine.arguments)
        #expect(own?.1["HOME"] == ProcessInfo.processInfo.environment["HOME"])
        #expect(TmuxClient.find(among: [getpid()]) == nil)
    }

    nonisolated static let tmux = ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux"].first {
        FileManager.default.isExecutableFile(atPath: $0)
    }

    /// A server of the test's own (never the person's): tmux turns mode
    /// 2004 on in the terminal at attach, while the active pane runs `cat`,
    /// which never asked; the server says which pane asked.
    @Test(.enabled(if: tmux != nil)) func aRealTmuxSaysWhichPaneSetBracketedPaste() async throws {
        let tmux = try #require(Self.tmux)
        // A name of this run, so no other run or hand-made server is killed.
        let server = "elabrava-test-\(getpid())"
        @discardableResult func run(_ arguments: String...) throws -> Int32 {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tmux)
            process.arguments = ["-L", server] + arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        }
        try run("-f", "/dev/null", "new-session", "-d", "-s", "t", "-x", "80", "-y", "20", "exec cat")
        let socket = try #require(
            TmuxClient.socket(arguments: ["-L", server], environment: ProcessInfo.processInfo.environment, uid: getuid()))
        defer {
            _ = try? run("kill-server")
            // tmux leaves its socket behind.
            try? FileManager.default.removeItem(atPath: socket)
        }
        try run("split-window", "-t", "t", "printf '\\033[?2004h'; exec cat")
        try run("select-pane", "-t", "t.0")

        let terminal = Terminal(columns: 80, rows: 20)
        let pty = try Pty(
            command: tmux, arguments: ["-L", server, "attach", "-t", "t"], environment: ["HOME": NSHomeDirectory()],
            columns: 80, rows: 20, login: false, onOutput: { terminal.write($0) }, onExit: {})
        defer { pty.terminate() }
        let tty = try #require(pty.terminalName)
        var client: TmuxClient?
        let deadline = Date.now + 30
        while Date.now < deadline {
            client = pty.foregroundGroup.flatMap { TmuxClient.find(among: ProcessGroup.members($0)) }
            if let client, client.paneBracketed(client: tty) != nil, terminal.bracketedPaste { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let found = try #require(client)
        #expect(found.socket.hasSuffix("/tmux-\(getuid())/\(server)"))
        #expect(terminal.bracketedPaste, "tmux turns 2004 on in the terminal for a pane that did not ask")
        #expect(found.paneBracketed(client: tty) == false)
        try run("select-pane", "-t", "t.1")
        #expect(found.paneBracketed(client: tty) == true)
        #expect(terminal.bracketedPaste)
        #expect(found.paneBracketed(client: "/dev/ttys999") == nil)
    }
}
