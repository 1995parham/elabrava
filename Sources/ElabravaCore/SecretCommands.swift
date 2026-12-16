import Foundation

/// A `secret` or `forget` request over the control socket, for the
/// pinentry and the askpass (`docs/specs/secrets.md`).
public enum SecretClient {
    /// The socket's answer to `request`; a failure when the app does not
    /// run, refuses it, or nobody answered in its time.
    public static func ask(_ request: SecretRequest, path: String) -> Result<SecretRequest.Answer, Pinentry.Failure> {
        let line = JSON.object(["id": 1, "method": "secret", "params": request.params]).line
        // The app ends the wait itself; the socket waits a little longer.
        let timeout = TimeInterval(request.timeoutMilliseconds) / 1000 + 15
        guard let response = try? ControlClient.call(path: path, line: line, timeout: timeout) else {
            return .failure(.canceled)
        }
        return answer(response)
    }

    /// The answer of a response line.
    static func answer(_ response: String) -> Result<SecretRequest.Answer, Pinentry.Failure> {
        guard let message = JSON(line: response) else { return .failure(.canceled) }
        if let result = message["result"], let answer = SecretRequest.Answer(result) { return .success(answer) }
        if message["error"]?["code"]?.string == Control.Code.timeout.rawValue { return .failure(.timeout) }
        return .failure(.canceled)
    }

    /// Asks the app to delete a request's saved secret; whether it answered.
    @discardableResult
    public static func forget(_ key: SecretKey, path: String) -> Bool {
        let line = JSON.object(["id": 1, "method": "forget", "params": ["key": .string(key.text)]]).line
        return (try? ControlClient.call(path: path, line: line, timeout: 30)) != nil
    }

    /// Whether an app listens on the socket.
    static func running(path: String) -> Bool {
        guard let fd = try? ControlClient.connect(path) else { return false }
        close(fd)
        return true
    }

    /// The terminal that controls this process (`/dev/ttys004`); nil
    /// without one.
    static func controllingTerminal() -> String? {
        let fd = open("/dev/tty", O_RDONLY | O_NOCTTY)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        return ttyname(fd).map { String(cString: $0) }
    }
}

/// `Elabrava pinentry`: gpg-agent's pinentry (`pinentry-elabrava`), the
/// protocol on stdin and stdout, each question asked of the running app.
/// Without a running app it runs another pinentry in its place.
public enum PinentryCommand {
    /// The pinentries tried when no app runs, in order.
    static let fallbacks = [
        "/opt/homebrew/bin/pinentry-mac", "/usr/local/bin/pinentry-mac", "/opt/homebrew/bin/pinentry-curses",
        "/usr/local/bin/pinentry-curses", "/opt/homebrew/bin/pinentry-tty", "/usr/local/bin/pinentry-tty",
        "/opt/homebrew/bin/pinentry", "/usr/local/bin/pinentry", "/usr/bin/pinentry",
    ]

    /// The pinentry to run in place of this one: `$ELABRAVA_PINENTRY_FALLBACK`,
    /// else the first of `fallbacks` that runs; never this one.
    static func fallback(environment: [String: String], runs: (String) -> Bool = FileManager.default.isExecutableFile)
        -> String?
    {
        if let own = environment["ELABRAVA_PINENTRY_FALLBACK"], !own.isEmpty, runs(own) { return own }
        return fallbacks.first(where: runs)
    }

    /// Runs until `BYE` or the end of stdin; the exit code.
    public static func run(arguments: [String], environment: [String: String], version: String) -> Int32 {
        let path = Control.socketPath(environment: environment)
        guard SecretClient.running(path: path) else {
            guard let fallback = fallback(environment: environment) else {
                StandardStream.write(
                    "pinentry-elabrava: Elabrava is not running, and no other pinentry was found.\n", to: STDERR_FILENO)
                return 1
            }
            let argv = ([fallback] + arguments).map { strdup($0) } + [nil]
            execv(fallback, argv)
            StandardStream.write("pinentry-elabrava: \(fallback): \(String(cString: strerror(errno)))\n", to: STDERR_FILENO)
            return 1
        }
        // gpg-agent can close the pipe while the panel waits (its client
        // was stopped): the answer then has nobody to read it, and the
        // pinentry ends with an error, never with SIGPIPE or an exception.
        signal(SIGPIPE, SIG_IGN)
        var pinentry = Pinentry(version: version, pid: getpid(), user: (getuid(), getgid()))
        guard write([pinentry.greeting]) else { return 1 }
        while let line = readLine(strippingNewline: true) {
            let written: Bool
            switch pinentry.handle(line) {
            case .reply(let lines):
                written = write(lines)
            case .end(let lines):
                return write(lines) ? 0 : 1
            case .forget(let key):
                SecretClient.forget(key, path: path)
                written = write(["OK"])
            case .ask(let request, let pending):
                written = write(pinentry.answer(SecretClient.ask(request, path: path), for: pending))
            }
            guard written else { return 1 }
        }
        return 0
    }

    private static func write(_ lines: [String]) -> Bool {
        StandardStream.write(lines.map { $0 + "\n" }.joined(), to: STDOUT_FILENO)
    }
}

/// Writes to stdout and stderr with `write(2)`. `FileHandle.write(_:)`
/// raises an Objective-C exception when the reader closed the pipe, and
/// that ends the process with SIGABRT.
enum StandardStream {
    /// Whether all of `text` was written to `fd`.
    @discardableResult
    static func write(_ text: String, to fd: Int32) -> Bool {
        let data = Data(text.utf8)
        return data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = Darwin.write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                offset += written
            }
            return true
        }
    }
}

/// `Elabrava askpass PROMPT`: sudo's and ssh's askpass (`elabrava-askpass`).
public enum AskpassCommand {
    /// A tab's environment with `[secrets] askpass`: `SUDO_ASKPASS`, and
    /// `SSH_ASKPASS` when the person set none, both naming `program`.
    public static func environment(_ environment: [String: String], program: String?, enabled: Bool) -> [String: String] {
        guard enabled, let program else { return environment }
        var changed = environment
        if environment["SUDO_ASKPASS"]?.isEmpty ?? true { changed["SUDO_ASKPASS"] = program }
        if environment["SSH_ASKPASS"]?.isEmpty ?? true { changed["SSH_ASKPASS"] = program }
        return changed
    }

    /// The request for the arguments and the environment.
    static func request(arguments: [String], environment: [String: String], tty: String?) -> SecretRequest {
        let prompt = arguments.first ?? ""
        let kind: SecretRequest.Kind =
            switch environment["SSH_ASKPASS_PROMPT"] {
            case "confirm": .confirm
            case "none": .message
            default: .pin
            }
        var request = SecretRequest(kind: kind)
        request.tty = tty
        request.tab = environment["ELABRAVA_TAB"].flatMap(Int.init)
        request.description = prompt
        if kind == .pin {
            let name = String(prompt.reversed().drop(while: \.isWhitespace).reversed())
            request.key = SecretKey(.askpass, String(name.prefix(SecretKey.longest - "askpass:".count))).validated
            request.save = request.key != nil
        }
        return SecretRequest.clipped(request)
    }

    /// What to write on stdout and the exit code, for the app's answer.
    static func output(_ answer: Result<SecretRequest.Answer, Pinentry.Failure>) -> (String?, Int32) {
        switch answer {
        case .success(.secret(let secret, _)): (secret + "\n", 0)
        case .success(.confirmed(true)), .success(.done): (nil, 0)
        default: (nil, 1)
        }
    }

    public static func run(arguments: [String], environment: [String: String]) -> Int32 {
        let path = Control.socketPath(environment: environment)
        guard SecretClient.running(path: path) else {
            StandardStream.write(
                "elabrava-askpass: Elabrava is not running (no control socket at \(path)).\n", to: STDERR_FILENO)
            return 1
        }
        let request = request(arguments: arguments, environment: environment, tty: SecretClient.controllingTerminal())
        let (text, code) = output(SecretClient.ask(request, path: path))
        signal(SIGPIPE, SIG_IGN)
        if let text, !StandardStream.write(text, to: STDOUT_FILENO) { return 1 }
        return code
    }
}
