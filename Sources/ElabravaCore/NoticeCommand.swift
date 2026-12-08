import Foundation

/// `[notifications] command`: a command of the person's own, run for every
/// notice the app would show, also when macOS refuses the notification,
/// so dotfiles can forward notices to a phone. The command's text comes
/// from the config only; the notice's text goes only into environment
/// variables, never into the command line.
public enum NoticeCommand {
    /// When the command runs.
    public enum When: String, Sendable, CaseIterable {
        /// Only while the screen is locked or there was no input for
        /// `away_after` seconds.
        case away
        /// For every notice.
        case always
    }

    public struct Options: Sendable, Equatable {
        /// Run through `/bin/sh -c`; empty is off.
        public var command: String
        public var when: When
        /// Seconds with no keyboard, mouse or trackpad input that count as away.
        public var awayAfter: Int

        public init(command: String = "", when: When = .away, awayAfter: Int = 300) {
            self.command = command
            self.when = when
            self.awayAfter = awayAfter
        }

        public var enabled: Bool { !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

        /// The values `away_after` may take.
        public static let awayAfterRange = 10...86_400
    }

    /// The longest a command may run; it is killed after.
    public static let timeout: TimeInterval = 10

    /// Whether a notice runs the command now: on, and `always`, or the
    /// person away (the screen locked, or `idle` seconds since the last input).
    public static func runs(_ options: Options, idle: TimeInterval, locked: Bool) -> Bool {
        guard options.enabled else { return false }
        switch options.when {
        case .always: return true
        case .away: return locked || idle >= TimeInterval(options.awayAfter)
        }
    }

    /// The environment names of a notice.
    public static let titleKey = "ELABRAVA_NOTICE_TITLE"
    public static let bodyKey = "ELABRAVA_NOTICE_BODY"
    public static let kindKey = "ELABRAVA_NOTICE_KIND"
    public static let tabKey = "ELABRAVA_NOTICE_TAB"
    public static let paneKey = "ELABRAVA_NOTICE_PANE"

    /// `base` with the notice in its variables, each line cleaned
    /// (`ProgramText.cleaned`). The tab and the pane are there only when
    /// known; a variable of that name in `base` goes.
    public static func environment(for notice: DesktopNotice, base: [String: String]) -> [String: String] {
        var environment = TmuxTabs.outside(base).filter { !$0.key.hasPrefix("ELABRAVA_NOTICE_") }
        environment[titleKey] = cleaned(notice.title)
        environment[bodyKey] = cleaned(notice.body)
        environment[kindKey] = notice.kind.rawValue
        if let tab = notice.tab { environment[tabKey] = String(tab) }
        if let pane = notice.pane.map(ProgramText.cleaned), !pane.isEmpty { environment[paneKey] = pane }
        return environment
    }

    /// Each line cleaned, so a body keeps its lines and no other control
    /// or format character.
    static func cleaned(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { ProgramText.cleaned(String($0)) }
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/// Runs `[notifications] command` off the main thread: at most one run for
/// each kind of notice at a time, and one waiting after it, the newest (a
/// newer notice of the kind drops the one that waits). A run that takes
/// longer than `timeout` gets SIGTERM, and SIGKILL a second later.
public final class NoticeRunner: @unchecked Sendable {
    /// How a run ended; the app logs it.
    public enum Outcome: Sendable, Equatable {
        case exited(Int32)
        /// Killed after `timeout`.
        case timedOut
        /// `/bin/sh` could not start.
        case failed(String)
        /// A newer notice of its kind took its place before it ran.
        case dropped
    }

    private struct Job {
        let command: String
        let environment: [String: String]
        let directory: URL?
    }

    /// Every field is used on `queue` only.
    private let queue = DispatchQueue(label: "me.parham1995.elabrava.notice-command")
    private var running: Set<DesktopNotice.Kind> = []
    private var waiting: [DesktopNotice.Kind: Job] = [:]
    private let timeout: TimeInterval
    private let outcome: @Sendable (DesktopNotice.Kind, Outcome) -> Void

    /// `outcome` gets each run's end, on the runner's queue.
    public init(
        timeout: TimeInterval = NoticeCommand.timeout,
        outcome: @escaping @Sendable (DesktopNotice.Kind, Outcome) -> Void = { _, _ in }
    ) {
        self.timeout = timeout
        self.outcome = outcome
    }

    /// Runs `command` through `/bin/sh -c` with `environment`, in `directory`.
    public func run(
        _ command: String, kind: DesktopNotice.Kind, environment: [String: String], directory: URL? = nil
    ) {
        let job = Job(command: command, environment: environment, directory: directory)
        queue.async { [self] in
            guard running.contains(kind) else { return start(job, kind: kind) }
            if waiting.updateValue(job, forKey: kind) != nil { outcome(kind, .dropped) }
        }
    }

    private func start(_ job: Job, kind: DesktopNotice.Kind) {
        let pid: pid_t
        switch Self.spawn(job) {
        case .success(let spawned): pid = spawned
        case .failure(let error):
            outcome(kind, .failed(error.message))
            if let next = waiting.removeValue(forKey: kind) { start(next, kind: kind) }
            return
        }
        running.insert(kind)
        let run = Run()
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: queue)
        source.setEventHandler { [self] in collect(pid, kind: kind, run: run) }
        run.source = source
        source.activate()
        // The command is the leader of its own process group, so a signal to
        // the group also reaches what it started (a pipeline, a child).
        queue.asyncAfter(deadline: .now() + timeout) { [self] in
            guard !run.ended else { return }
            run.timedOut = true
            kill(-pid, SIGTERM)
            queue.asyncAfter(deadline: .now() + 1) {
                if !run.ended { kill(-pid, SIGKILL) }
            }
        }
    }

    /// Reaps the command after its exit event. The event can come before
    /// `waitpid` can collect the process (`Pty.whenEnded`), so it looks
    /// again every 5 ms until it can.
    private func collect(_ pid: pid_t, kind: DesktopNotice.Kind, run: Run) {
        guard !run.ended else { return }
        var status: Int32 = 0
        guard waitpid(pid, &status, WNOHANG) == pid else {
            return queue.asyncAfter(deadline: .now() + 0.005) { [self] in collect(pid, kind: kind, run: run) }
        }
        run.ended = true
        run.source?.cancel()
        run.source = nil
        running.remove(kind)
        outcome(kind, run.timedOut ? .timedOut : .exited(Self.exitCode(status)))
        if let next = waiting.removeValue(forKey: kind) { start(next, kind: kind) }
    }

    /// One run's state; set and read on the runner's queue only.
    private final class Run: @unchecked Sendable {
        var ended = false
        var timedOut = false
        var source: DispatchSourceProcess?
    }

    private struct SpawnError: Error {
        let message: String
    }

    /// Starts `/bin/sh -c` in a process group of its own, with SIGTERM and
    /// SIGUSR1 back at their default (the app ignores both, and an ignored
    /// signal survives `execve`), no signal blocked (a GCD thread blocks
    /// most, and the mask survives `execve` too), /dev/null on 0, 1 and 2,
    /// and no other descriptor of the app.
    private static func spawn(_ job: Job) -> Result<pid_t, SpawnError> {
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(
            &attributes,
            Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_CLOEXEC_DEFAULT))
        posix_spawnattr_setpgroup(&attributes, 0)
        var defaults = sigset_t()
        sigemptyset(&defaults)
        sigaddset(&defaults, SIGTERM)
        sigaddset(&defaults, SIGUSR1)
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        var none = sigset_t()
        sigemptyset(&none)
        posix_spawnattr_setsigmask(&attributes, &none)

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 1, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)
        if let directory = job.directory {
            posix_spawn_file_actions_addchdir_np(&actions, directory.path(percentEncoded: false))
        }

        let arguments = ["/bin/sh", "-c", job.command].map { strdup($0) } + [nil]
        let environment = job.environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            arguments.forEach { free($0) }
            environment.forEach { free($0) }
        }
        var pid: pid_t = 0
        let failure = posix_spawn(&pid, "/bin/sh", &actions, &attributes, arguments, environment)
        guard failure == 0 else { return .failure(SpawnError(message: String(cString: strerror(failure)))) }
        return .success(pid)
    }

    /// The exit code of a `waitpid` status, or 128 plus the signal that
    /// ended the process, as a shell gives it.
    private static func exitCode(_ status: Int32) -> Int32 {
        let signal = status & 0x7f
        return signal == 0 ? (status >> 8) & 0xff : 128 + signal
    }
}
