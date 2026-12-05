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
    // Only the main queue touches this after `init`.
    private var closed = false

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

        reader = DispatchSource.makeReadSource(fileDescriptor: parent, queue: .main)
        reader.setEventHandler { [fd = parent, reader] in
            var buffer = [UInt8](repeating: 0, count: 64 * 1024)
            let count = read(fd, &buffer, buffer.count)
            if count > 0 {
                MainActor.assumeIsolated { onOutput(Data(buffer[0..<count])) }
            } else if count == 0 || (errno != EAGAIN && errno != EINTR) {
                // The program and every child holding the terminal are gone.
                reader.cancel()
                MainActor.assumeIsolated { onExit() }
            }
        }
        reader.setCancelHandler { [fd = parent] in close(fd) }
        reader.resume()
    }

    deinit { terminate() }

    public func write(_ data: Data) {
        guard !closed else { return }
        data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let count = Darwin.write(fd, raw.baseAddress! + offset, raw.count - offset)
                if count > 0 {
                    offset += count
                } else if errno != EAGAIN && errno != EINTR {
                    return
                }
            }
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

    /// Hangs up: the program gets SIGHUP, as when a terminal window closes.
    public func terminate() {
        guard !closed else { return }
        closed = true
        kill(pid, SIGHUP)
        reader.cancel()
        var status: Int32 = 0
        _ = waitpid(pid, &status, WNOHANG)
    }
}
