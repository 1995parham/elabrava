import Foundation
import Testing

@testable import ElabravaCore

/// Who asks for a secret (`docs/specs/secrets.md`, test 13), with process
/// trees made up here, and with this process's own.
@MainActor @Suite struct SecretAskerTests {
    private func asker(_ names: [String]) -> SecretAsker? {
        SecretAsker(steps: names.enumerated().map { .init(pid: pid_t($0 + 10), name: $1, path: "/bin/\($1)") })
    }

    @Test func theTextLeavesOutTheTabsShellAndKeepsTheLastFour() {
        #expect(asker(["tmux", "zsh", "git", "gpg"])?.text == "git › gpg")
        #expect(asker(["zsh", "claude", "zsh", "git", "gpg"])?.text == "claude › zsh › git › gpg")
        #expect(asker(["zsh", "a", "b", "c", "d", "e"])?.text == "… › b › c › d › e")
        #expect(asker(["tmux", "zsh"])?.text == "zsh")
        #expect(asker([]) == nil)
        #expect(asker(["zsh", "sudo"])?.details == "10  /bin/zsh\n11  /bin/sudo")
    }

    @Test func theChainStopsAtTheAppAndAtLaunchd() {
        let parents: [pid_t: pid_t] = [30: 20, 20: 10, 10: 5, 5: 1, 40: 40]
        let read = { (pid: pid_t) in
            parents[pid].map { ($0, SecretAsker.Step(pid: pid, name: "p\(pid)", path: nil)) }
        }
        #expect(SecretAsker(pid: 30, app: 10, parent: read)?.steps.map(\.pid) == [20, 30])
        #expect(SecretAsker(pid: 30, app: 99, parent: read)?.steps.map(\.pid) == [5, 10, 20, 30])
        #expect(SecretAsker(pid: 77, app: 10, parent: read) == nil)
        // A loop ends.
        #expect(SecretAsker(pid: 40, app: 10, parent: read)?.steps.count == 32)
    }

    @Test func aNameIsTheBinarysAndNeverAVersionOrAHiddenCharacter() {
        #expect(SecretAsker.name(path: "/opt/homebrew/bin/gpg", command: "gpg") == "gpg")
        #expect(SecretAsker.name(path: "/x/claude/versions/2.1.355", command: "2.1.355") == "claude")
        #expect(SecretAsker.name(path: nil, command: "sudo") == "sudo")
        #expect(SecretAsker.name(path: "/x/a\u{202E}b\nc", command: "") == "abc")
        #expect(SecretAsker.name(path: "/x/" + String(repeating: "y", count: 90), command: "").count == 32)
        #expect(SecretAsker.name(path: nil, command: "") == "?")
    }

    /// A program that is not the app's own binary speaks for itself, also
    /// when it names another process.
    @Test func aStrangerCannotNameAnotherProgram() throws {
        let stranger = Process()
        stranger.executableURL = URL(filePath: "/bin/cat")
        stranger.standardInput = Pipe()
        stranger.standardOutput = Pipe()
        try stranger.run()
        defer { stranger.terminate() }
        let pid = stranger.processIdentifier
        #expect(SecretAsker(peer: pid, claimed: getppid())?.steps.last?.name == "cat")
        // The app's own binary speaks for the program it names, else for its parent.
        #expect(SecretAsker(peer: getpid(), claimed: pid)?.steps.last?.pid == pid)
        #expect(SecretAsker(peer: getpid(), claimed: nil)?.steps.last?.pid == getppid())
    }

    @Test func theCheckNamesTheProgramsThatAsk() {
        let item = SecretItem(account: .pin(SecretKey(.gpg, "n/ABC")), name: "Test <t@example.com>", modified: .now)
        #expect(SecretReason.use(item) == "use the saved passphrase for “Test <t@example.com>”")
        #expect(
            SecretReason.use(item, asker: asker(["zsh", "git", "gpg"]))
                == "use the saved passphrase for “Test <t@example.com>”, asked by git › gpg")
    }

    @Test func thePidIsReadAndABadOneIsRefused() throws {
        var request = SecretRequest()
        request.pid = 4711
        #expect(try SecretRequest.parse(request.params) == request)
        for bad: JSON in [0, -1, "7", .int(Int(Int32.max) + 1)] {
            #expect(throws: Control.Failure.self) { try SecretRequest.parse(["pid": bad]) }
        }
    }
}
