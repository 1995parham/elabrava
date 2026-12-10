import ElabravaCore
import Foundation
import ServiceManagement
import Testing

@testable import ElabravaUI

/// The launch agent's registration with recorders in place of
/// `SMAppService`, so a test never registers an agent for the person's Mac.
@MainActor @Suite struct TmuxServerAgentTests {
    private final class Recorder {
        var calls: [String] = []
        var status: SMAppService.Status = .notRegistered
    }

    private func agent(_ recorder: Recorder, at path: String = "/Applications/Elabrava.app") -> TmuxServerAgent {
        let agent = TmuxServerAgent()
        agent.bundlePath = path
        agent.register = {
            recorder.calls.append("register")
            recorder.status = .enabled
        }
        agent.unregister = {
            recorder.calls.append("unregister")
            recorder.status = .notRegistered
        }
        agent.status = { recorder.status }
        return agent
    }

    @Test func theAppInApplicationsRegistersOnce() {
        let recorder = Recorder()
        let agent = agent(recorder)
        agent.apply(on: true)
        #expect(agent.enabled)
        agent.apply(on: true)
        #expect(recorder.calls == ["register"])
    }

    @Test func aCopyInABuildFolderNeverRegisters() {
        let recorder = Recorder()
        let agent = agent(recorder, at: "/Users/x/elabrava/build/Elabrava.app")
        agent.apply(on: true)
        agent.apply(on: false)
        #expect(recorder.calls.isEmpty)
        #expect(!agent.enabled)
    }

    @Test func turningItOffUnregisters() {
        let recorder = Recorder()
        let agent = agent(recorder)
        agent.apply(on: true)
        agent.apply(on: false)
        #expect(recorder.calls == ["register", "unregister"])
        #expect(!agent.enabled)
        agent.apply(on: false)
        #expect(recorder.calls == ["register", "unregister"])
    }

    @Test func anAgentThatWaitsForApprovalGivesNoStarter() {
        let recorder = Recorder()
        let agent = agent(recorder)
        agent.register = {
            recorder.calls.append("register")
            recorder.status = .requiresApproval
        }
        agent.apply(on: true)
        #expect(!agent.enabled)
    }
}
