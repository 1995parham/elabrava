import AppKit
import ElabravaCore
import ServiceManagement
import os

/// `[tmux] launch_agent` (`TmuxServer`): registers the app's launch agent
/// with `SMAppService`, which runs tmux's default server, and gives the
/// tabs' commands their starter while launchd may start it.
@MainActor
final class TmuxServerAgent {
    nonisolated private static let log = Logger(subsystem: "me.parham1995.elabrava", category: "tmux-server")

    /// The agent's service; tests give a recorder.
    var register: () throws -> Void = { try SMAppService.agent(plistName: TmuxServer.plistName).register() }
    var unregister: () -> Void = {
        SMAppService.agent(plistName: TmuxServer.plistName).unregister { error in
            if let error { TmuxServerAgent.log.error("unregister: \(error.localizedDescription, privacy: .public)") }
        }
    }
    var status: () -> SMAppService.Status = { SMAppService.agent(plistName: TmuxServer.plistName).status }
    /// Only the copy in /Applications registers: a test copy in a build
    /// folder must not move the agent to its own binary.
    var bundlePath = Bundle.main.bundlePath

    /// Whether launchd may start the server now.
    private(set) var enabled = false

    /// Registers or unregisters the agent as `on` says. Unregistering
    /// leaves a running server: the plist abandons its process group.
    func apply(on: Bool) {
        guard bundlePath.hasPrefix("/Applications/") else {
            enabled = false
            return
        }
        guard on else {
            if status() != .notRegistered { unregister() }
            enabled = false
            return
        }
        if status() != .enabled {
            do {
                try register()
            } catch {
                Self.log.error("register: \(error.localizedDescription, privacy: .public)")
            }
        }
        let now = status()
        enabled = now == .enabled
        if now == .requiresApproval {
            Self.log.info("the tmux server's agent waits for approval in Login Items")
        }
    }
}

extension ElabravaApp {
    /// What a local tmux tab's command starts with: `TmuxServer.starter`
    /// while the launch agent may run the server, else nothing.
    static func tmuxStarter(tmux: String) -> String {
        (NSApp.delegate as? ElabravaApp)?.tmuxServer.enabled == true ? TmuxServer.starter(tmux: tmux) : ""
    }

    /// `Elabrava tmux-server`, the launch agent's mode: tmux's server as
    /// its child, until the server ends.
    static func runTmuxServer() -> Int32 {
        let log = Logger(subsystem: "me.parham1995.elabrava", category: "tmux-server")
        let outcome = TmuxServer.run(environment: ProcessInfo.processInfo.environment)
        switch outcome {
        case .noTmux: log.error("tmux was not found")
        case .alreadyRunning: log.info("a tmux server runs already; the agent leaves it")
        case .spawnFailed(let text): log.error("cannot start tmux: \(text, privacy: .public)")
        case .ended(let code): log.info("the tmux server ended with \(code)")
        }
        return outcome.exitCode
    }
}
