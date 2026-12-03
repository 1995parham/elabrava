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
}
