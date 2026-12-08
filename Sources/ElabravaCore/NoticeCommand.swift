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
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", job.command]
        process.environment = job.environment
        if let directory = job.directory { process.currentDirectoryURL = directory }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let timedOut = Flag()
        process.terminationHandler = { [self] process in
            let status = process.terminationStatus
            queue.async { [self] in
                running.remove(kind)
                outcome(kind, timedOut.value ? .timedOut : .exited(status))
                if let next = waiting.removeValue(forKey: kind) { start(next, kind: kind) }
            }
        }
        do {
            try process.run()
        } catch {
            outcome(kind, .failed(error.localizedDescription))
            if let next = waiting.removeValue(forKey: kind) { start(next, kind: kind) }
            return
        }
        running.insert(kind)
        let pid = process.processIdentifier
        queue.asyncAfter(deadline: .now() + timeout) {
            guard process.isRunning else { return }
            timedOut.value = true
            process.terminate()
            self.queue.asyncAfter(deadline: .now() + 1) {
                if process.isRunning { kill(pid, SIGKILL) }
            }
        }
    }

    /// Set and read on the runner's queue only.
    private final class Flag: @unchecked Sendable {
        var value = false
    }
}
