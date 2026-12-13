import Foundation
import Testing

@testable import ElabravaCore

@Suite struct FolderAccessTests {
    @Test func theFoldersAreTheGuardedThree() {
        let folders = FolderAccess.folders(home: "/Users/elaheh")
        #expect(folders.map(\.name) == ["Desktop", "Documents", "Downloads"])
        #expect(folders[1].path == "/Users/elaheh/Documents")
        #expect(
            FolderAccess.reset(folders[1], bundle: "me.parham1995.elabrava") == [
                "reset", "SystemPolicyDocumentsFolder", "me.parham1995.elabrava",
            ])
    }

    @Test func tmuxReadsTheFolderInItsOwnProcess() {
        let folder = FolderAccess.Folder(name: "Documents", path: "/Users/it's #1/Documents", service: "s")
        #expect(
            FolderAccess.probe(folder) == [
                "run-shell",
                #"if ls '/Users/it'\''s ##1/Documents' >/dev/null 2>&1 || [ ! -e '/Users/it'\''s ##1/Documents' ]; then echo readable; else echo refused; fi"#,
            ])
        #expect(FolderAccess.refused(byTmux: ["refused"]))
        #expect(!FolderAccess.refused(byTmux: ["readable"]))
        #expect(!FolderAccess.refused(byTmux: []))
        #expect(!FolderAccess.refused(byTmux: nil))
    }

    static let tmux = TmuxTabs.program(environment: ProcessInfo.processInfo.environment)

    /// A real tmux server reads the folders: a folder it cannot list (mode
    /// 000 stands for macOS's "no") is refused, one that is not there is not.
    @Test(.enabled(if: tmux != nil)) func aRealServerFindsAFolderItCannotRead() throws {
        let tmux = try #require(Self.tmux)
        let server = "elabrava-test-\(getpid())-folders"
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("elabrava-folders-\(getpid())")
        let open = base.appendingPathComponent("it's #open").path
        let shut = base.appendingPathComponent("shut").path
        try FileManager.default.createDirectory(atPath: open, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: shut, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: shut)
        func run(_ arguments: String...) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tmux)
            process.arguments = ["-L", server, "-f", "/dev/null"] + arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
            process.waitUntilExit()
        }
        func refused(_ path: String) -> Bool {
            FolderAccess.refusedInTmux(
                FolderAccess.Folder(name: "x", path: path, service: "s"), tmux: tmux, environment: [:], server: server,
                timeout: 30)
        }
        // No server: nothing is refused.
        #expect(!refused(shut))
        run("new-session", "-d", "-s", "Main", "exec cat")
        defer {
            run("kill-server")
            let folder = ProcessInfo.processInfo.environment["TMUX_TMPDIR"].flatMap { $0.isEmpty ? nil : $0 } ?? "/tmp"
            try? FileManager.default.removeItem(atPath: "\(folder)/tmux-\(getuid())/\(server)")
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: shut)
            try? FileManager.default.removeItem(at: base)
        }
        #expect(refused(shut))
        #expect(!refused(open))
        #expect(!refused(base.appendingPathComponent("gone").path))
    }

    @Test func aRefusedFolderIsAskedAgainEveryTimeUntilThePersonSaysNo() {
        #expect(FolderAccess.step(appReads: true, serverReads: true, declined: false) == .readable)
        #expect(FolderAccess.step(appReads: true, serverReads: true, declined: true) == .readable)
        // Lost again after an earlier grant: asked again, as the menu does.
        #expect(FolderAccess.step(appReads: false, serverReads: true, declined: false) == .askAgain)
        #expect(FolderAccess.step(appReads: true, serverReads: false, declined: false) == .askAgain)
        // A "no" in this launch: told, never a second dialog by itself.
        #expect(FolderAccess.step(appReads: false, serverReads: false, declined: true) == .tell)
        #expect(FolderAccess.step(appReads: true, serverReads: false, declined: true) == .tell)
    }

    @Test func aDenialIsFound() {
        var watch = DenialWatch()
        #expect(!feed(&watch, Data("total 0\r\n".utf8), at: 0))
        #expect(feed(&watch, Data("ls: .: Operation not permitted\r\n".utf8), at: 1))
    }

    @Test func aDenialSplitOverTwoReadsIsFound() {
        var watch = DenialWatch()
        #expect(!feed(&watch, Data("ls: Documents: Operation not ".utf8), at: 0))
        #expect(feed(&watch, Data("permitted\r\n".utf8), at: 0))
    }

    @Test func manyDenialsAskOnce() {
        var watch = DenialWatch(interval: 10)
        #expect(feed(&watch, Data("find: a: Operation not permitted\r\n".utf8), at: 0))
        #expect(!feed(&watch, Data("find: b: Operation not permitted\r\n".utf8), at: 5))
        #expect(feed(&watch, Data("ls: .: Operation not permitted\r\n".utf8), at: 11))
    }

    @Test func aFileModeDenialIsNotOne() {
        var watch = DenialWatch()
        // EACCES: chmod, not macOS, refused it; asking again cannot help.
        #expect(!feed(&watch, Data("zsh: permission denied: ./run\r\n".utf8), at: 0))
    }

    /// `#expect` cannot take a mutating call.
    private func feed(_ watch: inout DenialWatch, _ output: Data, at time: Double) -> Bool {
        watch.feed(output, at: time)
    }
}
