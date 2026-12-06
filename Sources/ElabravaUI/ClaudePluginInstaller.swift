import AppKit
import ElabravaCore

/// Elabrava › Install Claude Code Plugin…: installs `elabrava-status` with
/// the person's own `claude` (`ClaudeCodePlugin`), off the main thread, and
/// says how it went. The item has a check mark while Claude Code has the
/// plugin enabled; opening the menu asks `claude` again when its last
/// answer is older than `fresh`, and the open item takes the answer.
@MainActor
final class ClaudePluginInstaller {
    typealias Run = @Sendable (String) -> (status: Int32, output: String, error: String)?

    /// How long an answer of `claude plugin list` is used.
    static let fresh: TimeInterval = 30

    private(set) var state = ClaudeCodePlugin.State.unknown
    private(set) var installing = false
    private var asked: Date?
    private var asking = false
    private weak var item: NSMenuItem?

    /// Runs a command through the login shell; a test gives a recorder.
    var run: Run
    /// Shows how the install went; a test gives a recorder.
    var show: @MainActor (ClaudeCodePlugin.Outcome) -> Void = { ClaudePluginInstaller.alert($0) }
    var now: () -> Date = Date.init

    init(environment: [String: String]) {
        run = { ClaudeCodePlugin.run($0, environment: environment, timeout: 120) }
    }

    /// The item's check mark and whether it can be chosen (not while an
    /// install runs); asks `claude` again when the answer is old.
    func validate(_ item: NSMenuItem) -> Bool {
        self.item = item
        item.state = state == .installed(enabled: true) ? .on : .off
        if asked.map({ now().timeIntervalSince($0) > Self.fresh }) ?? true { refresh() }
        return !installing
    }

    /// Asks `claude plugin list` for the state.
    func refresh() {
        guard !asking else { return }
        asking = true
        let run = run
        TmuxTabs.ask({ run(ClaudeCodePlugin.listCommand) }) { [weak self] answer in
            guard let self else { return }
            asking = false
            asked = now()
            state = answer.map { ClaudeCodePlugin.state(fromList: $0.output) } ?? .unknown
            item?.state = state == .installed(enabled: true) ? .on : .off
        }
    }

    /// Installs the plugin, then shows the outcome and asks for the state again.
    func install() {
        guard !installing else { return }
        installing = true
        let run = run
        TmuxTabs.ask({ run(ClaudeCodePlugin.installCommand) }) { [weak self] answer in
            guard let self else { return }
            installing = false
            let outcome =
                answer.map { ClaudeCodePlugin.outcome(status: $0.status, output: $0.output, error: $0.error) }
                ?? ClaudeCodePlugin.Outcome(ok: false, message: "claude did not answer in time.")
            show(outcome)
            asked = nil
            refresh()
        }
    }

    private static func alert(_ outcome: ClaudeCodePlugin.Outcome) {
        let alert = NSAlert()
        alert.alertStyle = outcome.ok ? .informational : .warning
        alert.messageText = outcome.ok ? "Claude Code plugin installed" : "The Claude Code plugin was not installed"
        alert.informativeText =
            outcome.ok
            ? outcome.message + "\n\nClaude Code sessions started from now on report their state to Elabrava."
            : outcome.message
        alert.runModal()
    }
}
