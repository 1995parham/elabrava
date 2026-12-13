import Foundation

/// The shell integration: zsh, bash and fish report each prompt and command
/// (OSC 133) and their folder (OSC 7) with no change to the person's own
/// files. The app carries the integration in
/// `Contents/Resources/shell-integration`. A zsh it starts gets the folder
/// `zsh` there as its ZDOTDIR; that folder's `.zshenv` puts the person's own
/// ZDOTDIR back, reads their `.zshenv`, and adds the hooks. A bash reads
/// `bash/elabrava.bash` instead of its startup files (`BashMode`), and that
/// file reads them. A fish finds `fish/vendor_conf.d` through XDG_DATA_DIRS.
/// libghostty-vt parses both sequences; `Terminal+Shell` gives its reports
/// to Swift.
public enum ShellIntegration {
    /// Where the integration's `.zshenv` finds the person's own ZDOTDIR.
    public static let zdotdirVariable = "ELABRAVA_ZSH_ZDOTDIR"
    /// Set to 1 when ssh installs the terminfo entry on a host
    /// (`[shell_integration] ssh_terminfo`); the integration reads it and
    /// takes it out of the environment.
    public static let sshTerminfoVariable = "ELABRAVA_SSH_TERMINFO"

    /// How the bash integration gets in (`posix` or `rcfile`, see
    /// `Launch`); `bash/elabrava.bash` reads it and takes it out.
    public static let bashVariable = "ELABRAVA_BASH_INJECT"
    /// The person's own ENV, which the bash integration puts back.
    public static let bashEnvVariable = "ELABRAVA_BASH_ENV"
    /// Set when the app exported HISTFILE for POSIX mode; the bash
    /// integration unexports it.
    public static let bashHistfileVariable = "ELABRAVA_BASH_HISTFILE"
    /// The person's own XDG_DATA_DIRS (empty when there was none), which the
    /// fish integration puts back.
    public static let fishDataDirsVariable = "ELABRAVA_FISH_DATA_DIRS"
    /// What XDG_DATA_DIRS means when it is not set (the XDG Base Directory
    /// specification).
    static let defaultDataDirs = "/usr/local/share:/usr/share"

    /// The environment of `shell` with the integration in `folder` (the
    /// app's `shell-integration`), for a tab that runs `command` (nil: the
    /// interactive shell), and `sshTerminfo` sets `ELABRAVA_SSH_TERMINFO`.
    /// `sshAgent` false (`[tmux] ssh_agent`) sets `ELABRAVA_SSH_AGENT=0`,
    /// which turns off the prompt hook that takes tmux's agent again.
    ///
    /// - zsh: ZDOTDIR is `folder/zsh` and the person's own ZDOTDIR, when
    ///   they have one, goes in `ELABRAVA_ZSH_ZDOTDIR`, also for a command.
    /// - bash: ENV names `folder/bash/elabrava.bash` (the person's own ENV
    ///   waits in `ELABRAVA_BASH_ENV`) and `ELABRAVA_BASH_INJECT` says how
    ///   `launch` starts bash; in POSIX mode an unset HISTFILE becomes
    ///   `~/.bash_history`, exported. Not for a command.
    /// - fish: `folder` goes first in XDG_DATA_DIRS, and the person's own
    ///   value (empty when unset) waits in `ELABRAVA_FISH_DATA_DIRS`. Not
    ///   for a command.
    ///
    /// Another shell, or a folder without the shell's files, keeps
    /// `environment` as it is.
    public static func environment(
        _ environment: [String: String], shell: String, folder: URL?, sshTerminfo: Bool = false, sshAgent: Bool = true,
        command: String? = nil
    ) -> [String: String] {
        guard let folder else { return environment }
        var changed = environment
        switch (shell as NSString).lastPathComponent {
        case "zsh":
            let zsh = folder.appending(path: "zsh")
            guard FileManager.default.isReadableFile(atPath: zsh.appending(path: ".zshenv").path) else { return environment }
            changed[zdotdirVariable] = environment["ZDOTDIR"]
            changed["ZDOTDIR"] = zsh.path
        case "bash" where command == nil:
            let script = folder.appending(path: "bash/elabrava.bash").path
            guard FileManager.default.isReadableFile(atPath: script) else { return environment }
            let mode = bashMode(shell: shell, script: script)
            changed[bashEnvVariable] = environment["ENV"]
            changed["ENV"] = script
            changed[bashVariable] = mode.rawValue
            if mode == .posix, environment["HISTFILE"] == nil, let home = environment["HOME"] {
                changed["HISTFILE"] = (home as NSString).appendingPathComponent(".bash_history")
                changed[bashHistfileVariable] = "1"
            }
        case "fish" where command == nil:
            let script = folder.appending(path: "fish/vendor_conf.d/elabrava.fish").path
            guard FileManager.default.isReadableFile(atPath: script) else { return environment }
            let own = environment["XDG_DATA_DIRS"] ?? ""
            changed[fishDataDirsVariable] = own
            changed["XDG_DATA_DIRS"] = folder.path + ":" + (own.isEmpty ? defaultDataDirs : own)
        default:
            return environment
        }
        if sshTerminfo { changed[sshTerminfoVariable] = "1" }
        if !sshAgent { changed[SSHAgent.variable] = "0" }
        return changed
    }

    /// The two ways into bash.
    public enum BashMode: String, Sendable {
        /// `-bash --posix`: a POSIX-mode bash reads only `$ENV`; the script
        /// turns POSIX mode off and reads the login files. A login shell.
        case posix
        /// `bash --rcfile <script>`: Apple's /bin/bash 3.2 ignores ENV in
        /// POSIX mode, and --rcfile works only in a shell that is not a
        /// login shell; the script reads the login files itself.
        case rcfile
    }

    /// `rcfile` for Apple's /bin/bash, and for a script whose path bash
    /// would change when it expands ENV (`$`, a backtick or a backslash in
    /// it); `posix` for every other bash.
    static func bashMode(shell: String, script: String) -> BashMode {
        shell == "/bin/bash" || script.contains(where: { "$`\\".contains($0) }) ? .rcfile : .posix
    }

    /// The arguments after the shell's name, and whether it is a login
    /// shell (`-bash` as its `argv[0]`).
    public struct Launch: Equatable, Sendable {
        public var arguments: [String]
        public var login: Bool

        public init(arguments: [String], login: Bool = true) {
            self.arguments = arguments
            self.login = login
        }
    }

    /// How the shell starts in a tab that runs `command` (nil: the
    /// interactive shell) with `environment` (from `environment(…)`): `-c`
    /// and the command, else what the bash integration asks for, else no
    /// arguments; a login shell but in bash's `rcfile` way.
    public static func launch(command: String?, environment: [String: String]) -> Launch {
        if let command { return Launch(arguments: ["-c", command]) }
        switch environment[bashVariable].flatMap(BashMode.init(rawValue:)) {
        case .posix?: return Launch(arguments: ["--posix"])
        case .rcfile?: return Launch(arguments: ["--rcfile", environment["ENV"] ?? ""], login: false)
        case nil: return Launch(arguments: [])
        }
    }

    /// The folder on this Mac in a report of the working directory
    /// (`shellFolder(fromReport:)`). Nil for an empty report, anything that
    /// is not a path, and a host that is not this Mac (`isLocal`): a shell on
    /// another machine over ssh reports a folder there, which is no folder
    /// here.
    public static func folder(fromReport report: String, hostName: String? = localHostName) -> String? {
        shellFolder(fromReport: report, hostName: hostName)?.local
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
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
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

        /// The command line on one line and cleaned (`ProgramText.cleaned`), its first `shownLength`
        /// characters, then the exit status and how long it ran:
        /// "make test\nExit status 2 after 1 min 5 s".
        public var body: String {
            let line = ProgramText.cleaned(command.split(whereSeparator: \.isNewline).joined(separator: " "))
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

    /// The command line of the command that runs; nil at a prompt.
    public var command: String? { running?.command }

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
