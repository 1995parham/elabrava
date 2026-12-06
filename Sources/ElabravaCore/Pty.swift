import CPty
import Foundation

/// A program on a pseudo terminal: what it writes comes to `onOutput` on the
/// main queue, and `write` sends it input.
public final class Pty: @unchecked Sendable {
    public enum Failure: Error, Equatable, CustomStringConvertible {
        case spawn(errno: Int32)
        /// The program is not a file this user may run (`access` with
        /// `X_OK`); execve does not search `PATH`, so a bare name such as
        /// `fish` is not found.
        case notExecutable(path: String, errno: Int32)

        public var description: String {
            switch self {
            case .spawn(let errno): String(cString: strerror(errno))
            case .notExecutable(let path, let errno):
                "\(path): \(String(cString: strerror(errno)))"
                    + (path.hasPrefix("/") ? "" : " (give the program's full path)")
            }
        }
    }

    public let pid: pid_t
    private let fd: Int32
    private let reader: DispatchSourceRead
    /// Drains `pending` while the terminal's input queue is full; resumed
    /// only while `pending` holds bytes (`writing`).
    private let writer: DispatchSourceWrite
    // Only the main queue touches these after `init`.
    private var pending = Data()
    private var writing = false
    /// The descriptor is closed (or its close is under way): after the
    /// program's end of file or `terminate`.
    private var closed = false
    private var terminated = false

    /// Starts `command` with `arguments` after it (`-c "make test"`),
    /// `environment` and the variables a terminal sets, on a terminal of
    /// `columns` by `rows` and `width` by `height` pixels (0 when not
    /// known), so the program reads the pixels with `TIOCGWINSZ` from its
    /// start. With `login`, the program is a login shell (`-zsh` as its
    /// `argv[0]`); without it, its `argv[0]` is its plain name. `TERM` and
    /// `TERMINFO` name the compiled entry in `terminfo` (`Terminfo`).
    public init(
        command: String, arguments: [String] = [], environment: [String: String], directory: String? = nil, columns: Int,
        rows: Int, width: Int = 0, height: Int = 0, login: Bool = true, terminfo: URL? = Terminfo.bundled,
        onOutput: @escaping @MainActor (Data) -> Void, onExit: @escaping @MainActor () -> Void
    ) throws(Failure) {
        let name = (login ? "-" : "") + (command as NSString).lastPathComponent
        var variables = Terminfo.environment(environment, folder: terminfo)
        variables["COLORTERM"] = "truecolor"
        variables["TERM_PROGRAM"] = "Elabrava"
        if variables["LANG"] == nil { variables["LANG"] = "en_US.UTF-8" }
        let path = command.hasPrefix("/") || directory == nil ? command : "\(directory!)/\(command)"
        guard access(path, X_OK) == 0 else { throw .notExecutable(path: command, errno: errno) }
        let argv = ([name] + arguments).map { strdup($0) } + [nil]
        let envp = variables.sorted { $0.key < $1.key }.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            argv.forEach { free($0) }
            envp.forEach { free($0) }
        }
        var parent: Int32 = -1
        let pid = elabrava_spawn(
            command, argv, envp, directory, UInt16(clamping: columns), UInt16(clamping: rows), UInt16(clamping: width),
            UInt16(clamping: height), &parent)
        guard pid > 0 else { throw .spawn(errno: errno) }
        self.pid = pid
        self.fd = parent

        // Both sources watch the descriptor; it is closed after both are
        // cancelled, as Dispatch asks.
        let sources = DispatchGroup()
        sources.enter()
        sources.enter()
        sources.notify(queue: .main) { [fd = parent] in close(fd) }
        reader = DispatchSource.makeReadSource(fileDescriptor: parent, queue: .main)
        writer = DispatchSource.makeWriteSource(fileDescriptor: parent, queue: .main)
        // One buffer for every read; the handler runs on the main queue only.
        let buffer = ReadBuffer()
        reader.setEventHandler { [weak self, fd = parent] in
            let count = buffer.bytes.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if count > 0 {
                MainActor.assumeIsolated { onOutput(Data(buffer.bytes[0..<count])) }
            } else if count == 0 || (errno != EAGAIN && errno != EINTR) {
                // The program and every child holding the terminal are gone.
                self?.stopSources()
                MainActor.assumeIsolated { onExit() }
            }
        }
        reader.setCancelHandler { sources.leave() }
        writer.setEventHandler { [weak self] in self?.drain() }
        writer.setCancelHandler { sources.leave() }
        reader.resume()
    }

    deinit { terminate() }

    /// Sends `data` to the program. What the terminal's input queue does not
    /// take now waits in `pending`, in order, and goes as the program reads,
    /// so a large paste never holds the main thread.
    public func write(_ data: Data) {
        guard !closed, !data.isEmpty else { return }
        pending.append(data)
        drain()
    }

    /// Writes what the terminal takes of `pending`, and watches the
    /// descriptor for room while some is left.
    private func drain() {
        while !pending.isEmpty, !closed {
            let count = pending.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            if count > 0 {
                pending.removeFirst(count)
            } else if count < 0 && errno == EINTR {
                continue
            } else if count < 0 && errno == EAGAIN {
                break
            } else {
                pending = Data()
            }
        }
        if pending.isEmpty, writing {
            writer.suspend()
            writing = false
        } else if !pending.isEmpty, !writing {
            writer.resume()
            writing = true
        }
    }

    public func resize(columns: Int, rows: Int, width: Int, height: Int) {
        guard !closed else { return }
        var size = winsize(
            ws_row: UInt16(clamping: rows), ws_col: UInt16(clamping: columns), ws_xpixel: UInt16(clamping: width),
            ws_ypixel: UInt16(clamping: height))
        _ = ioctl(fd, TIOCSWINSZ, &size)
    }

    /// The terminal's size as the program reads it with `TIOCGWINSZ`.
    func size() -> winsize {
        var size = winsize()
        _ = ioctl(fd, TIOCGWINSZ, &size)
        return size
    }

    /// The terminal's local modes (`c_lflag` of its termios), which the
    /// program on it sets: `ECHO` off while it reads a password. The master
    /// side shares the termios with the program's side, so one `tcgetattr`
    /// tells; nil after the program is gone.
    public var localModes: tcflag_t? {
        guard !closed else { return nil }
        var modes = termios()
        guard tcgetattr(fd, &modes) == 0 else { return nil }
        return modes.c_lflag
    }

    /// The terminal's foreground process group (`tcgetpgrp` on the master
    /// side): the shell's own while it waits at its prompt, a job's while
    /// it runs; nil after the program is gone.
    public var foregroundGroup: pid_t? {
        guard !closed else { return nil }
        let group = tcgetpgrp(fd)
        return group > 0 ? group : nil
    }

    /// The path of the program's side (`/dev/ttys004`), which tmux names
    /// its client by; nil after the program is gone.
    public var terminalName: String? {
        guard !closed, let name = ptsname(fd) else { return nil }
        return String(cString: name)
    }

    /// Hangs up: the program gets SIGHUP, as when a terminal window closes,
    /// and is reaped when it ends, without waiting on the main thread.
    public func terminate() {
        guard !terminated else { return }
        terminated = true
        stopSources()
        kill(pid, SIGHUP)
        Self.reap(pid)
    }

    /// Gives `then` the program's exit status when it has ended: the code
    /// it passed to `exit`, or nil when a signal ended it. For after
    /// `onExit`: the end of file comes when every holder of the terminal
    /// closed it, and the program may take a moment more to end. Reaps
    /// the program, so `terminate` sends no signal after.
    public func exitStatus(_ then: @escaping @MainActor (Int32?) -> Void) {
        guard !terminated else { return }
        terminated = true
        stopSources()
        let pid = pid
        Self.whenEnded(pid) {
            var status: Int32 = 0
            let reaped = waitpid(pid, &status, WNOHANG)
            guard reaped != 0 else { return false }
            // `WIFEXITED` and `WEXITSTATUS`, which are macros.
            let code: Int32? = reaped == pid && status & 0x7F == 0 ? (status >> 8) & 0xFF : nil
            MainActor.assumeIsolated { then(code) }
            return true
        }
    }

    /// Stops both sources, which closes the descriptor, and drops the
    /// input that did not go.
    private func stopSources() {
        guard !closed else { return }
        closed = true
        pending = Data()
        reader.cancel()
        writer.cancel()
        // A suspended source never runs its cancel handler, and one that
        // was never resumed may not be released.
        if !writing { writer.resume() }
        writing = true
    }

    /// Waits for `pid` to end and collects its status, so no zombie stays.
    private static func reap(_ pid: pid_t) {
        whenEnded(pid) {
            var status: Int32 = 0
            return waitpid(pid, &status, WNOHANG) != 0
        }
    }

    /// Runs `collect` (a `waitpid` with `WNOHANG`, true once it reaped
    /// `pid`) on the main queue until `pid` is reaped, with a process
    /// source that holds itself until then. The kernel posts the exit
    /// event once, while the process still ends, so `waitpid` may not
    /// collect it yet: after the event `collect` runs again every 5 ms.
    private static func whenEnded(_ pid: pid_t, _ collect: @escaping @Sendable () -> Bool) {
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        source.setEventHandler {
            guard !source.isCancelled else { return }
            source.cancel()
            retry(collect)
        }
        source.resume()
        // The program may have ended before the source watched it.
        if collect() { source.cancel() }
    }

    private static func retry(_ collect: @escaping @Sendable () -> Bool) {
        guard !collect() else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(5)) { retry(collect) }
    }
}

/// The read handler's buffer, made once for a `Pty`.
private final class ReadBuffer: @unchecked Sendable {
    var bytes = [UInt8](repeating: 0, count: 64 * 1024)
}
