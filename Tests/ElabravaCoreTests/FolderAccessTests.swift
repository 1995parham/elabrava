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
