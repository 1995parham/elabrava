import Foundation

/// The Claude Code plugin of this repository, `elabrava-status`
/// (`integrations/claude-code`): the menu's Install Claude Code Plugin…
/// installs it with the person's own `claude`, and its check mark says
/// whether it is installed. Both run `claude` through the person's login
/// shell, as a terminal would find it: an app the Dock starts has no `PATH`
/// of the person's.
public enum ClaudeCodePlugin {
    /// The plugin as Claude Code names it: the plugin and its marketplace.
    public static let id = "elabrava-status@elabrava"

    /// Installs the plugin for the person (`--scope user`). `--marketplace`
    /// adds this repository's marketplace only when Claude Code does not
    /// have it, so the person's own settings of it (`autoUpdate`) stay;
    /// `plugin marketplace add` would write the entry again without them.
    /// It needs Claude Code 2.1.275 or later.
    public static let installCommand =
        "claude plugin install elabrava-status --marketplace 1995parham/elabrava --scope user --json"

    /// Lists the installed plugins.
    public static let listCommand = "claude plugin list --json"

    /// Whether Claude Code has the plugin.
    public enum State: Equatable, Sendable {
        case installed(enabled: Bool)
        case missing
        /// `claude` did not answer, or not in JSON: no `claude`, or one too old.
        case unknown
    }

    /// The state in `claude plugin list --json`: an array of plugins, each
    /// with its `id` and `enabled`. Another scope's copy (a project's) is
    /// the person's too; any enabled copy counts.
    public static func state(fromList output: String) -> State {
        guard let data = output.data(using: .utf8),
            let plugins = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return .unknown }
        let ours = plugins.filter { $0["id"] as? String == id }
        guard !ours.isEmpty else { return .missing }
        return .installed(enabled: ours.contains { $0["enabled"] as? Bool == true })
    }

    /// What the install said: its JSON line's `outcome` and `message`
    /// (the last line of the output), else the error it wrote.
    public struct Outcome: Equatable, Sendable {
        public var ok: Bool
        public var message: String

        public init(ok: Bool, message: String) {
            self.ok = ok
            self.message = message
        }
    }

    public static func outcome(status: Int32, output: String, error: String) -> Outcome {
        let last = output.split(separator: "\n").last.map(String.init) ?? ""
        if let data = last.data(using: .utf8), let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let message = answer["message"] as? String
        {
            return Outcome(ok: status == 0 && answer["outcome"] as? String == "ok", message: message)
        }
        let said = error.trimmingCharacters(in: .whitespacesAndNewlines)
        if status == 127 || said.contains("command not found") {
            return Outcome(ok: false, message: "Claude Code's `claude` is not on the login shell's PATH.")
        }
        return Outcome(ok: status == 0, message: said.isEmpty ? "claude ended with status \(status)." : said)
    }

    /// The login shell that runs `claude`: `SHELL`, else zsh.
    public static func shell(environment: [String: String]) -> String {
        environment["SHELL"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? "/bin/zsh"
    }

    /// Runs `command` in the login shell (`-lc`) and gives its status, what
    /// it wrote and its errors; nil when the shell does not start or does
    /// not end within `timeout`.
    public static func run(
        _ command: String, environment: [String: String], timeout: TimeInterval
    ) -> (status: Int32, output: String, error: String)? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell(environment: environment))
        process.arguments = ["-lc", command]
        process.environment = TmuxTabs.outside(environment)
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let timer = DispatchWorkItem { [process] in if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let error = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timer.cancel()
        guard process.terminationReason == .exit else { return nil }
        return (process.terminationStatus, String(decoding: data, as: UTF8.self), String(decoding: error, as: UTF8.self))
    }
}
