import Darwin
import Testing

@testable import ElabravaCore

@Suite struct ForegroundTests {
    @Test func theShellTakingTheTerminalBackEndsTheProgram() {
        var watch = ForegroundWatch(shell: 100)
        // The shell at its prompt, read twice; a program and its children
        // in one group; a group that cannot be read; the shell again, read
        // twice (it ends once); a program that starts another job.
        let groups: [pid_t?] = [100, 100, 200, 200, nil, 100, 100, 300, 301, 100]
        let ended = groups.map { watch.update($0) }
        #expect(ended == [false, false, false, false, false, true, false, false, false, true])
    }
}
