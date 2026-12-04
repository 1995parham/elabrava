import Foundation

/// `[tmux] tabs`: each tab is a plain tmux client of one session of tmux's
/// default server, so tmux looks and acts as in any terminal (its prefix,
/// status bar, copy mode and popups), and a tab stands for a session.
/// Closing a tab hangs up on its client, which detaches; the session goes on.
public enum TmuxTabs {
    public struct Options: Sendable, Equatable {
        /// A tab for each session at launch, and ⌘T lists the sessions,
        /// tmuxp's layouts and ssh's hosts (`TmuxPicker`).
        public var enabled: Bool
        /// The session to make at launch when the server has none, and the
        /// one an ssh tab attaches to on its host.
        public var session: String

        public init(enabled: Bool, session: String) {
            self.enabled = enabled
            self.session = session
        }
    }

    /// A program, tmux by default (or tmuxp): the first in `PATH`, then
    /// Homebrew's folders and `/usr/bin`, because an app that the Finder or
    /// the Dock starts gets launchd's short `PATH`. Nil when there is none.
    public static func program(
        _ name: String = "tmux", environment: [String: String],
        executable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)
    ) -> String? {
        let path = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        let folders = path + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]
        return folders.lazy.map { ($0 as NSString).appendingPathComponent(name) }.first(where: executable)
    }

    /// The names of the server's sessions, in tmux's order; empty when no
    /// server runs or it does not answer within `timeout`. `server` is a
    /// `-L` name; nil is the default server, which a tab's client also
    /// finds, also when `environment` is in a tmux pane. Runs tmux, which answers in a few milliseconds.
    public static func sessions(
        tmux: String, environment: [String: String], server: String? = nil, timeout: TimeInterval = 2
    ) -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tmux)
        process.environment = outside(environment)
        process.arguments = (server.map { ["-L", $0] } ?? []) + ["list-sessions", "-F", "#{session_name}"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return [] }
        let timer = DispatchWorkItem { [process] in if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timer.cancel()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else { return [] }
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    /// `environment` with no tmux pane in it. An app started from a tmux
    /// pane (`open -n` there) has the pane's `TMUX`, and with it a tab's
    /// tmux would go to that server, not the default one, and refuse to
    /// attach inside itself; a tab is never in the pane that started the app.
    public static func outside(_ environment: [String: String]) -> [String: String] {
        environment.filter { $0.key != "TMUX" && $0.key != "TMUX_PANE" }
    }

    /// The command a tab's shell runs: attach to `session`, or make it when
    /// it is not there (`new-session -A`). An empty name makes a session
    /// that tmux names. `exec`, so the tab ends when tmux ends: a detach
    /// (prefix d) or the session's end closes the tab.
    public static func command(tmux: String, session: String) -> String {
        let name = session.trimmingCharacters(in: .whitespaces)
        return "exec \(quoted(tmux)) new-session" + (name.isEmpty ? "" : " -A -s \(quoted(name))")
    }

    /// `text` in single quotes for the shell, so no character in it acts.
    static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
