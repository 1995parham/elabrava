import Foundation
import Testing

@testable import ElabravaCore

/// The images of a tmux tab, kept for a new terminal.
@Suite struct KittyImageLogTests {
    private static func command(_ control: String, _ payload: String = "") -> Data {
        Data("\u{1B}_G\(control)\(payload.isEmpty ? "" : ";\(payload)")\u{1B}\\".utf8)
    }

    @Test func aPlaceholderImageIsKeptInAllItsChunks() {
        var log = KittyImageLog()
        let first = Self.command("a=T,U=1,f=32,s=1,v=1,i=7,m=1", "AAAA")
        let last = Self.command("m=0", "BBBB")
        log.feed(Data("text ".utf8) + first + Data("\r\n".utf8) + last + Data("\u{10EEEE}".utf8))
        #expect(!log.isEmpty)
        #expect(log.replay == first + last)
    }

    @Test func aCommandSplitAcrossReadsIsWhole() {
        var log = KittyImageLog()
        let command = Self.command("a=T,U=1,i=3", "QUJD")
        for byte in Data("x".utf8) + command + Data("y".utf8) { log.feed(Data([byte])) }
        #expect(log.replay == command)
    }

    @Test func anImagePlacedLaterIsKeptWithItsPlacement() {
        var log = KittyImageLog()
        let transmit = Self.command("a=t,i=5,f=100", "UE5H")
        log.feed(transmit)
        #expect(log.isEmpty)
        let place = Self.command("a=p,U=1,i=5,c=10,r=2")
        log.feed(place)
        #expect(log.replay == transmit + place)
    }

    @Test func anImageAtTheCursorOrWithNoIDIsNotKept() {
        var log = KittyImageLog()
        log.feed(Self.command("a=T,i=4,f=100", "UE5H"))
        log.feed(Self.command("a=T,U=1,f=100", "UE5H"))
        log.feed(Self.command("a=q,i=9,s=1,v=1,f=24", "AAAA"))
        #expect(log.isEmpty)
    }

    @Test func aDeletionOrANewTransmissionForgetsTheImage() {
        var log = KittyImageLog()
        log.feed(Self.command("a=T,U=1,i=1", "AA"))
        log.feed(Self.command("a=T,U=1,i=2", "BB"))
        log.feed(Self.command("a=d,d=i,i=1"))
        #expect(log.replay == Self.command("a=T,U=1,i=2", "BB"))
        log.feed(Self.command("a=T,U=1,i=2", "CC"))
        #expect(log.replay == Self.command("a=T,U=1,i=2", "CC"))
        log.feed(Self.command("a=d"))
        #expect(log.isEmpty)
    }

    @Test func pastTheLimitTheOldestImageGoes() {
        let one = Self.command("a=T,U=1,i=1", String(repeating: "A", count: 100))
        let two = Self.command("a=T,U=1,i=2", String(repeating: "B", count: 100))
        let place = Self.command("a=p,U=1,i=1")
        var log = KittyImageLog(limit: one.count + two.count + place.count)
        log.feed(one + two)
        #expect(log.replay == one + two)
        // Placing image 1 again makes it the newest, so image 2 goes first.
        log.feed(place)
        #expect(log.replay == two + one + place)
        let three = Self.command("a=T,U=1,i=3", String(repeating: "C", count: 50))
        log.feed(three)
        #expect(log.replay == one + place + three)
        #expect(log.size == one.count + place.count + three.count)
    }

    @Test func aLogFedItsReplayIsTheSame() {
        var log = KittyImageLog()
        log.feed(Self.command("a=T,U=1,i=1,m=1", "AA") + Self.command("m=1", "BB") + Self.command("m=0", "CC"))
        log.feed(Self.command("a=t,i=2", "DD") + Self.command("a=p,U=1,i=2"))
        var again = KittyImageLog()
        again.feed(log.replay)
        #expect(again.replay == log.replay)
    }

    /// chafa's own output, as a tmux pane gives it to the terminal.
    @Test(
        .enabled(
            if: ["/opt/homebrew/bin/chafa", "/usr/local/bin/chafa", "/usr/bin/chafa"].contains {
                FileManager.default.isExecutableFile(atPath: $0)
            })
    ) func chafasImageIsKept() throws {
        let chafa = try #require(
            ["/opt/homebrew/bin/chafa", "/usr/local/bin/chafa", "/usr/bin/chafa"].first {
                FileManager.default.isExecutableFile(atPath: $0)
            })
        // A 4 by 4 picture as a PPM.
        let picture = FileManager.default.temporaryDirectory.appending(path: "elabrava-\(UUID().uuidString).ppm")
        try (Data("P6\n4 4\n255\n".utf8) + Data(repeating: 0xC0, count: 48)).write(to: picture)
        defer { try? FileManager.default.removeItem(at: picture) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: chafa)
        // In tmux chafa puts the image in placeholder cells; with no
        // passthrough it writes the commands as tmux gives them on.
        process.arguments = ["--probe=off", "--format=kitty", "--passthrough=tmux", "--size=4x2", picture.path]
        process.environment = ["TMUX": "/tmp/x,1,0", "TERM": "tmux-256color"]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        // What tmux sends on: the passthrough's wrapper taken off.
        let unwrapped = Data(
            String(decoding: output, as: UTF8.self).replacingOccurrences(of: "\u{1B}Ptmux;", with: "")
                .replacingOccurrences(of: "\u{1B}\u{1B}", with: "\u{1B}").replacingOccurrences(
                    of: "\u{1B}\\\u{1B}\\", with: "\u{1B}\\"
                )
                .utf8)
        var log = KittyImageLog()
        log.feed(unwrapped)
        #expect(!log.isEmpty)
        #expect(String(decoding: log.replay, as: UTF8.self).contains("U=1"))
    }
}
