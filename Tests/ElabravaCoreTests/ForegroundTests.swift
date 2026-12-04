import Darwin
import Testing

@testable import ElabravaCore

@Suite struct ForegroundTests {
    @Test func theProgramEndsWhenItsGroupHasOnlyTheShell() {
        var watch = ForegroundWatch(shell: 100)
        var ended = false
        // No report yet: nothing to end.
        ended = watch.update(members: [100])
        #expect(!ended)
        // A job of its own (200), with a child; then it ends once.
        watch.reported(foreground: 200)
        ended = watch.update(members: [200, 201])
        #expect(!ended)
        ended = watch.update(members: [201])
        #expect(!ended)
        ended = watch.update(members: [])
        #expect(ended)
        ended = watch.update(members: [])
        #expect(!ended)
        // No job control: the program is in the shell's group.
        watch.reported(foreground: 100)
        ended = watch.update(members: [100, 150])
        #expect(!ended)
        ended = watch.update(members: [100])
        #expect(ended)
        // A group that could not be read keeps the last reporter.
        watch.reported(foreground: 300)
        watch.reported(foreground: nil)
        #expect(watch.reporter == 300)
    }

    @Test func theKernelListsAGroupsProcesses() {
        #expect(ProcessGroup.members(getpgrp()).contains(getpid()))
        #expect(ProcessGroup.members(999_999).isEmpty)
    }
}
