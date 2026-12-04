import Foundation

/// The shell integration: zsh reports each prompt and command (OSC 133) and
/// its folder (OSC 7) with no change to the person's own files. The app
/// carries the integration in `Contents/Resources/shell-integration`, and a
/// zsh it starts gets the folder `zsh` there as its ZDOTDIR; that folder's
/// `.zshenv` puts the person's own ZDOTDIR back, reads their `.zshenv`, and
/// adds the hooks. libghostty-vt parses both sequences; `Terminal+Shell`
/// gives its reports to Swift.
public enum ShellIntegration {
    /// Where the integration's `.zshenv` finds the person's own ZDOTDIR.
    public static let zdotdirVariable = "ELABRAVA_ZSH_ZDOTDIR"
    /// Set to 1 when ssh installs the terminfo entry on a host
    /// (`[shell_integration] ssh_terminfo`); the integration reads it and
    /// takes it out of the environment.
    public static let sshTerminfoVariable = "ELABRAVA_SSH_TERMINFO"

    /// The environment of `shell` with the integration in `folder` (the
    /// app's `shell-integration`): for zsh, ZDOTDIR is `folder/zsh` and the
    /// person's own ZDOTDIR, when they have one, goes in
    /// `ELABRAVA_ZSH_ZDOTDIR`, and `sshTerminfo` sets
    /// `ELABRAVA_SSH_TERMINFO`. Another shell, or a folder without the zsh
    /// files, keeps `environment` as it is.
    public static func environment(
        _ environment: [String: String], shell: String, folder: URL?, sshTerminfo: Bool = false
    ) -> [String: String] {
        guard (shell as NSString).lastPathComponent == "zsh", let folder else { return environment }
        let zsh = folder.appending(path: "zsh")
        guard FileManager.default.isReadableFile(atPath: zsh.appending(path: ".zshenv").path) else { return environment }
        var changed = environment
        changed[zdotdirVariable] = environment["ZDOTDIR"]
        changed["ZDOTDIR"] = zsh.path
        if sshTerminfo { changed[sshTerminfoVariable] = "1" }
        return changed
    }

    /// The folder in a report of the working directory, as libghostty-vt
    /// keeps it: OSC 7's `file://host/path` (or Kitty's
    /// `kitty-shell-cwd://host/path`) with the path percent-decoded, or a
    /// bare path (OSC 9;9, OSC 1337 CurrentDir). Nil for an empty report,
    /// anything that is not a path, and a host that is not this Mac
    /// (`isLocal`): a shell on another machine over ssh reports a folder
    /// there, which is no folder here.
    public static func folder(fromReport report: String, hostName: String? = localHostName) -> String? {
        if report.hasPrefix("/") { return report }
        for scheme in ["file://", "kitty-shell-cwd://"] where report.hasPrefix(scheme) {
            // The host runs to the first slash; the path is the rest.
            let rest = report.dropFirst(scheme.count)
            guard let slash = rest.firstIndex(of: "/") else { return nil }
            let host = String(rest[..<slash])
            guard isLocal(host.removingPercentEncoding ?? host, hostName: hostName) else { return nil }
            let path = rest[slash...]
            return scheme == "file://" ? path.removingPercentEncoding : String(path)
        }
        return nil
    }

    /// Whether `host` in a report is this Mac: empty (`file:///path`),
    /// `localhost`, or `hostName` (what `gethostname` gives, which is
    /// zsh's `$HOST`), as Ghostty checks it.
    static func isLocal(_ host: String, hostName: String?) -> Bool {
        host.isEmpty || host.caseInsensitiveCompare("localhost") == .orderedSame || host == hostName
    }

    /// This Mac's host name from `gethostname`; nil when it fails.
    public static var localHostName: String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXHOSTNAMELEN) + 1)
        guard gethostname(&buffer, buffer.count - 1) == 0 else { return nil }
        return String(cString: buffer)
    }
}

/// The commands a shell reports: when one starts (OSC 133 C, with its
/// command line) and when it ends (OSC 133 D, with its exit status), so
/// that one that ends can say what it was and how long it ran.
public struct CommandWatch: Sendable {
    /// A command that ended.
    public struct Finished: Sendable, Equatable {
        /// The command line as typed; empty when the shell did not send it.
        public var command: String
        /// Nil when the shell did not send it.
        public var exitCode: Int32?
        public var seconds: Double

        public init(command: String, exitCode: Int32?, seconds: Double) {
            self.command = command
            self.exitCode = exitCode
            self.seconds = seconds
        }

        /// The longest command line a notification shows.
        public static let shownLength = 80

        /// Whether the command gets a notification: it ran longer than
        /// `threshold` seconds (`[shell_integration] notify_after`; 0 turns
        /// it off) and the person was not looking at its tab.
        public func notifies(after threshold: Double, inFront: Bool) -> Bool {
            threshold > 0 && seconds > threshold && !inFront
        }

        /// "Command finished", or "Command failed" for an exit status that
        /// is not 0.
        public var title: String {
            (exitCode ?? 0) == 0 ? "Command finished" : "Command failed"
        }

        /// The command line on one line, its first `shownLength`
        /// characters, then the exit status and how long it ran:
        /// "make test\nExit status 2 after 1 min 5 s".
        public var body: String {
            let line = command.split(whereSeparator: \.isNewline).joined(separator: " ")
            let shown = line.count > Self.shownLength ? String(line.prefix(Self.shownLength - 1)) + "…" : line
            let status = exitCode.map { "Exit status \($0)" } ?? "Ended"
            return (shown.isEmpty ? "" : shown + "\n") + "\(status) after \(Self.duration(seconds))"
        }

        /// "45 s", "1 min 5 s", "2 h 3 min".
        public static func duration(_ seconds: Double) -> String {
            let whole = max(Int(seconds.rounded()), 0)
            let (hours, minutes, rest) = (whole / 3600, whole / 60 % 60, whole % 60)
            if hours > 0 { return "\(hours) h \(minutes) min" }
            if minutes > 0 { return "\(minutes) min \(rest) s" }
            return "\(rest) s"
        }
    }

    private var running: (command: String, start: Double)?

    public init() {}

    /// A command started at `time`, in seconds on any clock that only goes
    /// forward (`systemUptime`).
    public mutating func started(_ command: String, at time: Double) {
        running = (command, time)
    }

    /// The command that ran ended; nil when none was running (a shell that
    /// sends D for an empty line, or a second D).
    public mutating func ended(exitCode: Int32?, at time: Double) -> Finished? {
        guard let running else { return nil }
        self.running = nil
        return Finished(command: running.command, exitCode: exitCode, seconds: max(time - running.start, 0))
    }
}
