import AppKit
import ElabravaCore
import Security
import ServiceManagement
import os

/// `[tmux] launch_agent` (`TmuxServer`): registers the app's launch agent
/// with `SMAppService`, which runs tmux's default server, and gives the
/// tabs' commands their starter while launchd may start it.
@MainActor
final class TmuxServerAgent {
    nonisolated private static let log = Logger(subsystem: "me.parham1995.elabrava", category: "tmux-server")

    static let waitsForApproval =
        "Elabrava's tmux server is off in System Settings › General › Login Items, so programs in tmux can lose access to Documents after an upgrade. Turn Elabrava on there."
    static let serverWithoutAgent =
        "tmux's server runs without Elabrava's launch agent (it started before the agent, or the agent stopped), so its programs can lose access to Documents after an upgrade. Run tmux kill-server when you can; the next tab starts it under the agent."

    /// The agent's service; tests give a recorder.
    var register: () throws -> Void = { try SMAppService.agent(plistName: TmuxServer.plistName).register() }
    /// Calls `done` on the main queue when the agent is unregistered.
    var unregister: (_ done: @escaping @MainActor () -> Void) -> Void = { done in
        SMAppService.agent(plistName: TmuxServer.plistName).unregister { error in
            if let error { TmuxServerAgent.log.error("unregister: \(error.localizedDescription, privacy: .public)") }
            DispatchQueue.main.async { done() }
        }
    }
    var status: () -> SMAppService.Status = { SMAppService.agent(plistName: TmuxServer.plistName).status }
    /// The running binary's code directory hash. launchd lets the agent run
    /// only the binary whose hash it noted at the registration, since the
    /// signature has no team: a new build is killed at launch ("Launch
    /// Constraint Violation") until the app registers the agent again.
    var binary: () -> String? = TmuxServerAgent.codeHash
    /// The hash of the binary that registered the agent last, in the app's
    /// defaults; tests give a recorder.
    var registeredBinary: () -> String? = { UserDefaults.standard.string(forKey: registeredBinaryKey) }
    var noteRegistered: (String?) -> Void = { UserDefaults.standard.set($0, forKey: registeredBinaryKey) }
    nonisolated private static let registeredBinaryKey = "TmuxAgentRegisteredBinary"
    /// Only the copy in /Applications registers: a test copy in a build
    /// folder must not move the agent to its own binary.
    var bundlePath = Bundle.main.bundlePath

    /// The setting, as the last `apply` gave it.
    private(set) var wanted = false
    /// An unregister for a new binary is on its way.
    private var renewing = false

    private var registers: Bool { bundlePath.hasPrefix("/Applications/") }

    /// Whether launchd may start the server now. Read each time: the person
    /// can turn the agent on or off in Login Items while the app runs.
    var enabled: Bool { wanted && registers && status() == .enabled }

    /// Whether the agent is wanted but Login Items keeps it off.
    var waitsForApproval: Bool { wanted && registers && status() == .requiresApproval }

    /// Registers or unregisters the agent as `on` says. Unregistering
    /// leaves a running server: the plist abandons its process group. An
    /// agent the person turned off in Login Items is not registered again.
    /// An agent that another binary registered (an upgrade) is unregistered
    /// and registered again, so launchd lets the new binary run.
    func apply(on: Bool) {
        wanted = on
        guard registers, !renewing else { return }
        let now = status()
        guard on else {
            if now != .notRegistered && now != .notFound { unregister {} }
            return
        }
        switch now {
        case .notRegistered, .notFound:
            registerNow()
        case .enabled where registeredBinary() != binary():
            renewing = true
            unregister { [weak self] in
                guard let self else { return }
                renewing = false
                guard wanted, status() == .notRegistered || status() == .notFound else { return }
                registerNow()
            }
        default:
            return
        }
    }

    private func registerNow() {
        do {
            try register()
            noteRegistered(binary())
        } catch {
            Self.log.error("register: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The running binary's cdhash in hex, nil when it has no signature.
    nonisolated static func codeHash() -> String? {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
            SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
            SecCodeCopySigningInformation(staticCode, [], &info) == errSecSuccess,
            let hash = (info as? [String: Any])?[kSecCodeInfoUnique as String] as? Data
        else { return nil }
        return hash.map { String(format: "%02x", $0) }.joined()
    }
}

extension ElabravaApp {
    /// What a local tmux tab's command starts with: `TmuxServer.starter`
    /// while the launch agent may run the server, else nothing.
    static func tmuxStarter(tmux: String) -> String {
        (NSApp.delegate as? ElabravaApp)?.tmuxServer.enabled == true ? TmuxServer.starter(tmux: tmux) : ""
    }

    /// `[tmux] launch_agent` applies while Elabrava uses tmux: with the tabs
    /// or a scratch pad's session.
    static func wantsTmuxAgent(_ settings: Settings) -> Bool {
        settings.tmuxTabs.launchAgent && (settings.tmuxTabs.enabled || !settings.quickTerminal.tmuxSession.isEmpty)
    }

    /// Once a launch, on `window`: a banner when Login Items keeps the
    /// agent off, or when the server runs without it (started before it).
    func checkTmuxServer(on window: NSWindow?, tmux: String, environment: [String: String]) {
        guard let window = window as? TerminalWindow else { return }
        if tmuxServer.waitsForApproval {
            window.showBanner(TmuxServerAgent.waitsForApproval, for: 16)
            return
        }
        guard tmuxServer.enabled else { return }
        TmuxTabs.ask({ TmuxServer.runsWithoutAgent(tmux: tmux, environment: environment) }) { [weak window] without in
            if without == true { window?.showBanner(TmuxServerAgent.serverWithoutAgent, for: 16) }
        }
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
