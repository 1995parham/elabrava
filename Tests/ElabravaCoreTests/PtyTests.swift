import Foundation
import Testing

@testable import ElabravaCore

@MainActor
@Suite struct PtyTests {
    @Test func argumentsFollowTheProgramsName() async throws {
        var output = Data()
        var ended = false
        let pty = try Pty(
            command: "/bin/sh", arguments: ["-c", "printf '%s|%s' \"$0\" \"$ELABRAVA_TAB\""],
            environment: ["ELABRAVA_TAB": "7"], columns: 40, rows: 5,
            onOutput: { output.append($0) }, onExit: { ended = true })
        let deadline = Date.now + 5
        while !ended, Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(ended)
        #expect(String(decoding: output, as: UTF8.self) == "-sh|7")
        pty.terminate()
    }

    /// The app ignores SIGTERM and SIGUSR1 to take them through a dispatch
    /// source; the shell must not inherit that.
    @Test func theShellDoesNotIgnoreWhatTheAppIgnores() async throws {
        let before = (signal(SIGTERM, SIG_IGN), signal(SIGUSR1, SIG_IGN))
        defer {
            signal(SIGTERM, before.0)
            signal(SIGUSR1, before.1)
        }
        for name in ["TERM", "USR1"] {
            var output = Data()
            var ended = false
            let pty = try Pty(
                command: "/bin/sh", arguments: ["-c", "kill -\(name) $$; printf alive"], environment: [:], columns: 40,
                rows: 5, onOutput: { output.append($0) }, onExit: { ended = true })
            let deadline = Date.now + 5
            while !ended, Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            #expect(ended)
            #expect(!String(decoding: output, as: UTF8.self).contains("alive"), "SIG\(name)")
            pty.terminate()
        }
    }

    /// `stty -echo` in the program shows on the master side: the shell then
    /// reads as a password prompt does, and `stty echo` ends it.
    @Test func theProgramsEchoShows() async throws {
        var output = Data()
        let pty = try Pty(
            command: "/bin/sh", arguments: ["-c", "stty -echo; printf off; read line; stty echo; printf on; read line"],
            environment: [:], columns: 40, rows: 5, onOutput: { output.append($0) }, onExit: {})
        defer { pty.terminate() }
        func waitFor(_ text: String) async throws {
            let deadline = Date.now + 5
            while !String(decoding: output, as: UTF8.self).contains(text), Date.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        try await waitFor("off")
        let off = try #require(pty.localModes)
        #expect(SecureInput.isPasswordPrompt(localModes: off))
        pty.write(Data("\n".utf8))
        try await waitFor("on")
        let on = try #require(pty.localModes)
        #expect(!SecureInput.isPasswordPrompt(localModes: on))
        pty.terminate()
        #expect(pty.localModes == nil)
    }
}
