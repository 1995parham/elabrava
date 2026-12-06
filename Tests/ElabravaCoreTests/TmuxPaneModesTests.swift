import Darwin
import Foundation
import Testing

@testable import ElabravaCore

/// Secure input in a tmux tab: the modes of the pane the client shows.
@MainActor @Suite struct TmuxPaneModesTests {
    /// A pty whose program side has `-echo icanon`, as at sudo's prompt.
    private static func prompt() throws -> (master: Int32, slave: Int32, path: String) {
        var master: Int32 = -1
        var slave: Int32 = -1
        try #require(openpty(&master, &slave, nil, nil, nil) == 0)
        var modes = termios()
        tcgetattr(slave, &modes)
        modes.c_lflag = (modes.c_lflag | tcflag_t(ICANON)) & ~tcflag_t(ECHO)
        tcsetattr(slave, TCSANOW, &modes)
        return (master, slave, String(cString: ptsname(master)))
    }

    @Test func theModesOfTheClientsPaneTellAPrompt() throws {
        let pty = try Self.prompt()
        defer {
            close(pty.slave)
            close(pty.master)
        }
        let modes = TmuxPaneModes {
            $0([42: TmuxTabs.Client(name: "/dev/ttys900", session: "Main", paneTTY: pty.path)])
        }
        let read = try #require(modes.localModes(ofClient: 42))
        #expect(SecureInput.isPasswordPrompt(localModes: read))
        #expect(modes.localModes(ofClient: 7) == nil)
    }

    @Test func tmuxIsAskedAtMostOnceInTheInterval() {
        var asked = 0
        var time: TimeInterval = 100
        let modes = TmuxPaneModes(interval: 1, now: { time }) {
            asked += 1
            $0([:])
        }
        _ = modes.localModes(ofClient: 1)
        _ = modes.localModes(ofClient: 1)
        time += 0.5
        _ = modes.localModes(ofClient: 1)
        #expect(asked == 1)
        time += 0.5
        _ = modes.localModes(ofClient: 1)
        #expect(asked == 2)
    }

    /// A read never waits for tmux: it uses the last answer, one ask is out
    /// at a time, and a failed ask keeps the clients it had.
    @Test func aReadUsesTheLastAnswerWhileTmuxIsAsked() throws {
        let pty = try Self.prompt()
        defer {
            close(pty.slave)
            close(pty.master)
        }
        var answers: [@Sendable @MainActor ([Int32: TmuxTabs.Client]?) -> Void] = []
        var time: TimeInterval = 100
        let modes = TmuxPaneModes(interval: 1, now: { time }) { answers.append($0) }
        #expect(modes.localModes(ofClient: 42) == nil)
        time += 5
        #expect(modes.localModes(ofClient: 42) == nil)
        #expect(answers.count == 1)
        answers[0]([42: TmuxTabs.Client(name: "/dev/ttys900", session: "Main", paneTTY: pty.path)])
        #expect(modes.localModes(ofClient: 42) != nil)
        #expect(answers.count == 2)
        answers[1](nil)
        time += 5
        #expect(modes.localModes(ofClient: 42) != nil)
        #expect(answers.count == 3)
    }

    /// The app's asker runs tmux off the main actor and answers on it.
    @Test func theDefaultAskRunsTmuxInTheBackground() async throws {
        let pty = try Self.prompt()
        defer {
            close(pty.slave)
            close(pty.master)
        }
        let bin = try TmuxPickerTests.Folder()
        try bin.write("tmux", "#!/bin/sh\necho '42 /dev/ttys900 \(pty.path) Main'\n", executable: true)
        let modes = TmuxPaneModes(environment: ["PATH": bin.path])
        let start = Date()
        while modes.localModes(ofClient: 42) == nil, Date().timeIntervalSince(start) < 30 {
            try await Task.sleep(for: .milliseconds(50))
        }
        let read = try #require(modes.localModes(ofClient: 42))
        #expect(SecureInput.isPasswordPrompt(localModes: read))
    }

    @Test func aPaneWithoutATTYOrOneThatIsGoneHasNoModes() {
        let modes = TmuxPaneModes {
            $0([
                1: TmuxTabs.Client(name: "c", session: "s"),
                2: TmuxTabs.Client(name: "c", session: "s", paneTTY: "/dev/nothing-here"),
            ])
        }
        #expect(modes.localModes(ofClient: 1) == nil)
        #expect(modes.localModes(ofClient: 2) == nil)
        #expect(!TmuxPaneModes.isTmux(getpid()))
    }

    /// A real server: a client attached on a pty, and `read` with no echo in
    /// its pane, as sudo asks for a password.
    @Test(.enabled(if: TmuxTabsTests.tmux != nil)) func aRealPaneAtAPromptIsSeen() throws {
        let tmux = try #require(TmuxTabsTests.tmux)
        let server = "elabrava-test-\(getpid())-prompt"
        func run(_ arguments: String...) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tmux)
            process.arguments = ["-L", server, "-f", "/dev/null"] + arguments
            process.environment = TmuxTabs.outside(ProcessInfo.processInfo.environment)
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
            process.waitUntilExit()
        }
        run("new-session", "-d", "-s", "Main", "-x", "80", "-y", "24", "/bin/sh")
        defer {
            run("kill-server")
            let folder = ProcessInfo.processInfo.environment["TMUX_TMPDIR"].flatMap { $0.isEmpty ? nil : $0 } ?? "/tmp"
            try? FileManager.default.removeItem(atPath: "\(folder)/tmux-\(getuid())/\(server)")
        }
        // The client, on a pty of its own.
        var master: Int32 = -1
        var size = winsize(ws_row: 24, ws_col: 80, ws_xpixel: 0, ws_ypixel: 0)
        let client = forkpty(&master, nil, nil, &size)
        if client == 0 {
            // Spelt out: the Swift of the CI runner takes the words for C
            // pointers when `strdup` gets them straight.
            let words: [String] = [tmux, "-L", server, "-f", "/dev/null", "attach", "-t", "Main"]
            let arguments: [UnsafeMutablePointer<CChar>?] = words.map { word in word.withCString { strdup($0) } } + [nil]
            unsetenv("TMUX")
            // tmux attaches only to a terminal that can clear; CI has no TERM.
            setenv("TERM", "xterm-256color", 1)
            execv(tmux, arguments)
            _exit(127)
        }
        try #require(client > 0)
        defer {
            kill(client, SIGTERM)
            close(master)
            var status: Int32 = 0
            waitpid(client, &status, 0)
        }
        // Answered at once, so that the loops below see each new answer.
        let modes = TmuxPaneModes(interval: 0) {
            $0(TmuxTabs.clients(tmux: tmux, environment: ProcessInfo.processInfo.environment, server: server))
        }
        func prompt() -> Bool? { modes.localModes(ofClient: client).map(SecureInput.isPasswordPrompt) }
        // Wait for the client, then for the read.
        let start = Date()
        while prompt() == nil, Date().timeIntervalSince(start) < 10 { usleep(50_000) }
        #expect(prompt() == false)
        run("send-keys", "-t", "Main", "stty -echo; read x", "Enter")
        while prompt() != true, Date().timeIntervalSince(start) < 10 { usleep(50_000) }
        #expect(prompt() == true)
        run("send-keys", "-t", "Main", "secret", "Enter")
        while prompt() != false, Date().timeIntervalSince(start) < 10 { usleep(50_000) }
        #expect(prompt() == false)
    }
}
