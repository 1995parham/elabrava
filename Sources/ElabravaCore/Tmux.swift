import Darwin
import Foundation

/// A tmux client that has a tab's terminal, and how to ask its server
/// whether the client's active pane set bracketed paste. tmux 3.8 turns
/// mode 2004 on in the terminal at attach and keeps it on whatever pane is
/// active, so the terminal's mode says nothing about the pane
/// (`PasteProtection.bracketed(terminal:tmuxPane:)`).
public struct TmuxClient: Sendable, Equatable {
    public let pid: pid_t
    /// The client's own binary, so the question goes to the same tmux.
    public let executable: String
    /// The server's socket, as the client found it.
    public let socket: String

    /// The tmux client among `members`, the processes of the terminal's
    /// foreground group (`ProcessGroup.members`); nil when none is tmux.
    /// The server is never in the group: it leaves the terminal at start.
    public static func find(among members: [pid_t]) -> TmuxClient? {
        for pid in members {
            guard let executable = executable(of: pid), (executable as NSString).lastPathComponent == "tmux",
                let (arguments, environment) = processArguments(pid),
                let socket = socket(arguments: Array(arguments.dropFirst()), environment: environment, uid: getuid())
            else { continue }
            return TmuxClient(pid: pid, executable: executable, socket: socket)
        }
        return nil
    }

    /// Whether the active pane of the client on the terminal `tty`
    /// (`/dev/ttys004`) set bracketed paste; nil when the server does not
    /// answer within `timeout` or names another client. Runs a tmux
    /// command, so call it away from the main thread.
    public func paneBracketed(client tty: String, timeout: TimeInterval = 1) -> Bool? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["-S", socket, "display-message", "-p", "-c", tty, Self.format]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let timer = DispatchWorkItem { [process] in if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timer.cancel()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else { return nil }
        return Self.parse(String(decoding: data, as: UTF8.self), tty: tty)
    }

    /// What `display-message` prints: the client's terminal, then the flag.
    /// tmux answers for another client when it does not know the one that
    /// `-c` names, so the terminal is checked.
    static let format = "#{client_tty}\t#{bracket_paste_flag}"

    static func parse(_ output: String, tty: String) -> Bool? {
        let fields = output.trimmingCharacters(in: .newlines).split(separator: "\t", omittingEmptySubsequences: false)
        guard fields.count == 2, fields[0] == tty else { return nil }
        switch fields[1] {
        case "1": return true
        case "0": return false
        default: return nil
        }
    }

    /// The socket a tmux client with `arguments` (after its name) and
    /// `environment` connects to, as tmux.c finds it: `-S` names it, `-L`
    /// names it in tmux's folder, else `$TMUX` (a client inside a pane) has
    /// it, else it is `default`. tmux's folder is `$TMUX_TMPDIR`, else
    /// `/tmp`, then `tmux-<uid>`. Nil for `-c`, which runs a command and
    /// is no client.
    static func socket(arguments: [String], environment: [String: String], uid: uid_t) -> String? {
        var label: String?
        var path: String?
        var rest = arguments[...]
        options: while let argument = rest.popFirst() {
            guard argument.hasPrefix("-"), argument != "-" else { break }
            if argument == "--" { break }
            var letters = argument.dropFirst()
            while let letter = letters.popFirst() {
                guard "cfLST".contains(letter) else { continue }
                let value = letters.isEmpty ? rest.popFirst() : String(letters)
                switch letter {
                case "c": return nil
                case "L": label = value
                case "S": path = value
                default: break
                }
                continue options
            }
        }
        if let path { return path }
        if label == nil, let inside = environment["TMUX"], let first = inside.split(separator: ",").first {
            return String(first)
        }
        let folder = environment["TMUX_TMPDIR"].flatMap { $0.isEmpty ? nil : $0 } ?? "/tmp"
        return "\(folder)/tmux-\(uid)/\(label ?? "default")"
    }

    /// The path of a process's binary.
    static func executable(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// A process's arguments and environment (`KERN_PROCARGS2`), which
    /// the kernel gives for the person's own processes.
    static func processArguments(_ pid: pid_t) -> ([String], [String: String])? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        return parseProcessArguments(Array(buffer.prefix(size)))
    }

    /// `KERN_PROCARGS2`'s layout: `argc` (32 bits), the binary's path and
    /// the NULs after it, then `argc` arguments and the environment, each
    /// ending with a NUL.
    static func parseProcessArguments(_ bytes: [UInt8]) -> ([String], [String: String])? {
        let size = MemoryLayout<Int32>.size
        guard bytes.count > size else { return nil }
        let argc = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        var index = size
        while index < bytes.count, bytes[index] != 0 { index += 1 }
        while index < bytes.count, bytes[index] == 0 { index += 1 }
        var strings: [String] = []
        while index < bytes.count {
            let end = bytes[index...].firstIndex(of: 0) ?? bytes.count
            if end == index, strings.count >= argc { break }
            strings.append(String(decoding: bytes[index..<end], as: UTF8.self))
            index = end + 1
        }
        guard strings.count >= argc else { return nil }
        var environment: [String: String] = [:]
        for variable in strings[argc...] {
            guard let equals = variable.firstIndex(of: "=") else { continue }
            environment[String(variable[..<equals])] = String(variable[variable.index(after: equals)...])
        }
        return (Array(strings.prefix(argc)), environment)
    }
}
