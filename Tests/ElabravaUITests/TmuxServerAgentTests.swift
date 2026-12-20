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
        var binary: String? = "aaaa"
        var registeredBinary: String?
    }

    private func agent(_ recorder: Recorder, at path: String = "/Applications/Elabrava.app") -> TmuxServerAgent {
        let agent = TmuxServerAgent()
        agent.bundlePath = path
        agent.register = {
            recorder.calls.append("register")
            recorder.status = .enabled
        }
        agent.unregister = { done in
            recorder.calls.append("unregister")
            recorder.status = .notRegistered
            done()
        }
        agent.status = { recorder.status }
        agent.binary = { recorder.binary }
        agent.registeredBinary = { recorder.registeredBinary }
        agent.noteRegistered = { recorder.registeredBinary = $0 }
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

    @Test func aNewBinaryRegistersTheAgentAgain() {
        let recorder = Recorder()
        let agent = agent(recorder)
        agent.apply(on: true)
        #expect(recorder.registeredBinary == "aaaa")
        // An upgrade: launchd would kill the new binary at launch.
        recorder.binary = "bbbb"
        agent.apply(on: true)
        #expect(recorder.calls == ["register", "unregister", "register"])
        #expect(recorder.registeredBinary == "bbbb")
        #expect(agent.enabled)
    }

    @Test func anAgentWithNoNotedBinaryIsRegisteredAgain() {
        // Registered by a version that noted no binary.
        let recorder = Recorder()
        recorder.status = .enabled
        let agent = agent(recorder)
        agent.apply(on: true)
        #expect(recorder.calls == ["unregister", "register"])
        #expect(recorder.registeredBinary == "aaaa")
    }

    @Test func aSecondApplyWaitsForTheUnregister() {
        let recorder = Recorder()
        recorder.status = .enabled
        let agent = agent(recorder)
        var pending: (@MainActor () -> Void)?
        agent.unregister = { done in
            recorder.calls.append("unregister")
            recorder.status = .notRegistered
            pending = done
        }
        agent.apply(on: true)
        agent.apply(on: true)
        #expect(recorder.calls == ["unregister"])
        pending?()
        #expect(recorder.calls == ["unregister", "register"])
    }

    @Test func anAgentTurnedOffInLoginItemsIsNotRenewed() {
        let recorder = Recorder()
        recorder.status = .requiresApproval
        recorder.registeredBinary = "old"
        let agent = agent(recorder)
        agent.apply(on: true)
        #expect(recorder.calls.isEmpty)
    }

    @Test func theCodeHashIsTheRunningBinarysCDHash() throws {
        // Every arm64 binary is signed, ad hoc at least.
        let hash = try #require(TmuxServerAgent.codeHash())
        #expect(hash.count == 40)
        #expect(hash.allSatisfy { $0.isHexDigit })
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

    @Test func anAgentTurnedOffInLoginItemsIsNotRegisteredAgainAndSaysSo() {
        let recorder = Recorder()
        recorder.status = .requiresApproval
        let agent = agent(recorder)
        agent.apply(on: true)
        #expect(recorder.calls.isEmpty)
        #expect(!agent.enabled)
        #expect(agent.waitsForApproval)
        // Turned on in Login Items while the app runs.
        recorder.status = .enabled
        #expect(agent.enabled)
        #expect(!agent.waitsForApproval)
    }

    @Test func theAgentIsWantedOnlyWhileElabravaUsesTmux() {
        let config = { (text: String) in Settings(config: ConfigFile(text: text)) }
        #expect(!ElabravaApp.wantsTmuxAgent(config("")))
        #expect(ElabravaApp.wantsTmuxAgent(config("[tmux]\ntabs = true\n")))
        #expect(ElabravaApp.wantsTmuxAgent(config("[quick_terminal]\ntmux_session = \"scratch\"\n")))
        #expect(!ElabravaApp.wantsTmuxAgent(config("[tmux]\ntabs = true\nlaunch_agent = false\n")))
    }
}
