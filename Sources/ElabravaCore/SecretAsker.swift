import Darwin

/// The programs behind a request for a secret, as the kernel names them:
/// the one that asks and those that started it (`docs/specs/secrets.md`,
/// "Who asks"). Nothing here comes from the request's texts.
public struct SecretAsker: Sendable, Equatable {
    public struct Step: Sendable, Equatable {
        public var pid: pid_t
        public var name: String
        /// The path of its binary; nil when the kernel gives none.
        public var path: String?

        public init(pid: pid_t, name: String, path: String?) {
            self.pid = pid
            self.name = name
            self.path = path
        }
    }

    /// The program that asks last, the outermost first; never empty.
    public let steps: [Step]

    /// The most programs of `text`.
    static let shown = 4
    /// The longest name.
    static let longestName = 32
    /// The programs a tab starts with, which say nothing at the start of
    /// the line.
    private static let outer: Set<String> = ["tmux", "login", "sh", "bash", "zsh", "fish", "dash", "ksh", "nu"]

    /// nil without a step.
    public init?(steps: [Step]) {
        guard !steps.isEmpty else { return nil }
        self.steps = steps
    }

    /// The program `pid` and its parents, up to the app itself or launchd;
    /// nil when it has ended.
    init?(pid: pid_t, app: pid_t = getpid(), parent: (pid_t) -> (pid_t, Step)? = SecretAsker.process) {
        var steps: [Step] = []
        var next = pid
        while next > 1, next != app, steps.count < 32, let (above, step) = parent(next) {
            steps.append(step)
            next = above
        }
        self.init(steps: steps.reversed())
    }

    /// The asker of a request that process `peer` sent. The app's own
    /// binary is the pinentry or the askpass: it speaks for `claimed`, the
    /// program gpg-agent named, else for its parent (sudo, ssh). Any other
    /// process speaks for itself, whatever it claims.
    init?(peer: pid_t, claimed: pid_t?) {
        guard let binary = TmuxClient.executable(of: peer), binary == TmuxClient.executable(of: getpid()) else {
            self.init(pid: peer)
            return
        }
        if let claimed, let asker = SecretAsker(pid: claimed) {
            self = asker
        } else if let (parent, _) = Self.process(peer) {
            self.init(pid: parent)
        } else {
            return nil
        }
    }

    /// `claude › git › gpg`: without the tab's shell and tmux, and at most
    /// the last four.
    public var text: String {
        var names = steps.map(\.name)[...]
        while names.count > 1, let first = names.first, Self.outer.contains(first) { names.removeFirst() }
        let cut = names.count > Self.shown
        return (cut ? "… › " : "") + names.suffix(Self.shown).joined(separator: " › ")
    }

    /// Every program on a line of its own, with its process id and path.
    public var details: String {
        steps.map { "\($0.pid)  \($0.path.map(Self.printable) ?? $0.name)" }.joined(separator: "\n")
    }

    /// A process and its parent's id, also of another user (sudo runs as root).
    static func process(_ pid: pid_t) -> (pid_t, Step)? {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else { return nil }
        let command = withUnsafeBytes(of: info.pbsi_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let path = TmuxClient.executable(of: pid)
        return (pid_t(info.pbsi_ppid), Step(pid: pid, name: name(path: path, command: command), path: path))
    }

    /// The binary's name. One named as a version (`claude/versions/2.1.0`)
    /// has the name of the folder above it.
    static func name(path: String?, command: String) -> String {
        let parts = (path ?? "").split(separator: "/").map(String.init)
        let named = parts.last { part in
            part != "versions" && part != "bin" && !part.allSatisfy { $0.isNumber || $0 == "." }
        }
        let name = printable(named ?? command)
        return name.isEmpty ? "?" : String(name.prefix(longestName))
    }

    private static func printable(_ text: String) -> String {
        SecretRequest.cleaned(text).filter { !$0.isNewline }
    }
}
