import Foundation

/// The pinentry protocol, the part of Assuan that gpg-agent speaks to a
/// pinentry (`docs/specs/secrets.md`): one command per line in, `OK`, `D`,
/// `S` and `ERR` lines out. A pure state machine: `handle` takes a line
/// and says what to write or what to ask the app, and `answer` turns the
/// app's answer into lines. `PinentryCommand` runs it on stdio.
public struct Pinentry: Sendable {
    /// What a command line asks for.
    public enum Step: Sendable, Equatable {
        /// Lines to write, then the next command.
        case reply([String])
        /// A request for the app; its answer goes to `answer(_:for:)`.
        case ask(SecretRequest, Pending)
        /// Delete the store's item, then write `OK`.
        case forget(SecretKey)
        /// Lines to write, then the end.
        case end([String])
    }

    /// The command that waits for the app's answer.
    public enum Pending: Sendable, Equatable {
        case pin(repeated: Bool)
        case confirm
        case message
    }

    /// Why the app gave no answer.
    public enum Failure: Error, Sendable, Equatable {
        case timeout
        /// The app went away, refused the request, or the person closed it.
        case canceled
    }

    /// The pinentry errors, as pinentry-curses writes them.
    public enum Errors {
        public static let canceled = "ERR 83886179 Operation cancelled <Pinentry>"
        public static let notConfirmed = "ERR 83886194 Not confirmed <Pinentry>"
        public static let timeout = "ERR 83886142 Timeout <Pinentry>"
        public static let parameter = "ERR 83886360 IPC parameter error <Pinentry>"
        public static let unknownCommand = "ERR 536871187 Unknown IPC command <User defined source 1>"
    }

    /// The most bytes of a line, without its line feed.
    public static let lineLength = 1000

    /// The app's version, for `GETINFO version`.
    let version: String
    let pid: Int32
    let user: (uid: UInt32, gid: UInt32)

    // The options, which `RESET` keeps.
    private var ttyname: String?
    private var ttytype: String?
    private var defaultOK = ""
    private var defaultCancel = ""
    private var defaultPrompt = ""
    private var externalCache = false
    /// The program that asked gpg-agent (`owner=<pid>/<uid> <host>`).
    private var owner: Int?

    // What the SET commands gave, which `RESET` clears.
    private var settings = Settings()

    private struct Settings: Sendable {
        var title = ""
        var description = ""
        var prompt = ""
        var error = ""
        var ok = ""
        var cancel = ""
        var notOK: String?
        var repeatPrompt: String?
        var keyinfo: String?
        var timeout: Int?
    }

    public init(version: String, pid: Int32, user: (uid: UInt32, gid: UInt32)) {
        self.version = version
        self.pid = pid
        self.user = user
    }

    /// The first line, before any command.
    public var greeting: String { "OK Pleased to meet you, process \(pid)" }

    /// One command line, without its line feed.
    public mutating func handle(_ line: String) -> Step {
        let (command, argument) = Self.split(line)
        switch command {
        case "OPTION":
            option(argument)
            return .reply(["OK"])
        case "SETTITLE": settings.title = Self.unescaped(argument)
        case "SETDESC": settings.description = Self.unescaped(argument)
        case "SETPROMPT": settings.prompt = Self.unescaped(argument)
        case "SETERROR": settings.error = Self.unescaped(argument)
        case "SETOK": settings.ok = Self.unescaped(argument)
        case "SETCANCEL": settings.cancel = Self.unescaped(argument)
        case "SETNOTOK": settings.notOK = Self.unescaped(argument)
        case "SETREPEAT": settings.repeatPrompt = argument.isEmpty ? "" : Self.unescaped(argument)
        case "SETKEYINFO":
            let keyinfo = argument.trimmingCharacters(in: .whitespaces)
            settings.keyinfo = keyinfo.isEmpty || keyinfo == "--clear" ? nil : keyinfo
        case "SETTIMEOUT":
            settings.timeout = Int(argument.trimmingCharacters(in: .whitespaces))
        case "SETREPEATERROR", "SETREPEATOK", "SETQUALITYBAR", "SETQUALITYBAR_TT", "SETGENPIN", "SETGENPIN_TT", "NOP":
            break
        case "RESET":
            settings = Settings()
        case "BYE":
            return .end(["OK closing connection"])
        case "GETINFO":
            return .reply(info(argument.trimmingCharacters(in: .whitespaces)))
        case "CLEARPASSPHRASE":
            guard let key = SecretKey(.gpg, argument.trimmingCharacters(in: .whitespaces)).validated else {
                return .reply([Errors.parameter])
            }
            return .forget(key)
        case "GETPIN":
            let repeated = settings.repeatPrompt != nil
            return .ask(request(.pin), .pin(repeated: repeated))
        case "CONFIRM":
            let oneButton = argument.split(separator: " ").contains("--one-button")
            return oneButton ? .ask(request(.message), .message) : .ask(request(.confirm), .confirm)
        case "MESSAGE":
            return .ask(request(.message), .message)
        default:
            return .reply([Errors.unknownCommand])
        }
        return .reply(["OK"])
    }

    /// The lines for the app's answer to the command that waits.
    public mutating func answer(_ answer: Result<SecretRequest.Answer, Failure>, for pending: Pending) -> [String] {
        // A second try's reason is for one question only.
        settings.error = ""
        switch (answer, pending) {
        case (.failure(.timeout), _): return [Errors.timeout]
        case (.failure(.canceled), _), (.success(.canceled), _): return [Errors.canceled]
        case (.success(.secret(let secret, let fromStore)), .pin(let repeated)):
            var lines: [String] = []
            if fromStore { lines.append("S PASSWORD_FROM_CACHE") }
            if repeated { lines.append("S PIN_REPEATED") }
            return lines + Self.dataLines(Data(secret.utf8)) + ["OK"]
        case (.success(.confirmed(true)), .confirm), (.success(.done), .message), (.success(.confirmed), .message):
            return ["OK"]
        case (.success(.confirmed(false)), .confirm):
            return [Errors.notConfirmed]
        default:
            return [Errors.canceled]
        }
    }

    private mutating func option(_ argument: String) {
        var text = argument.trimmingCharacters(in: .whitespaces)
        while text.hasPrefix("-") { text.removeFirst() }
        let name: String
        let value: String
        if let separator = text.firstIndex(where: { $0 == "=" || $0 == " " }) {
            name = String(text[..<separator])
            value = String(text[text.index(after: separator)...]).trimmingCharacters(in: .whitespaces)
        } else {
            name = text
            value = ""
        }
        switch name.lowercased() {
        case "ttyname": ttyname = value.isEmpty ? nil : value
        case "ttytype": ttytype = value.isEmpty ? nil : value
        case "default-ok": defaultOK = Self.label(Self.unescaped(value))
        case "default-cancel": defaultCancel = Self.label(Self.unescaped(value))
        case "default-prompt": defaultPrompt = Self.label(Self.unescaped(value))
        case "allow-external-password-cache": externalCache = true
        case "owner": owner = Int32(value.prefix { $0 != "/" }).flatMap { $0 > 0 ? Int($0) : nil }
        default: break
        }
    }

    private func info(_ what: String) -> [String] {
        let data: String
        switch what {
        case "version": data = version
        case "pid": data = String(pid)
        case "flavor": data = "elabrava"
        case "ttyinfo": data = "\(ttyname ?? "-") \(ttytype ?? "-") - - \(user.uid)/\(user.gid) -"
        default: return [Errors.parameter]
        }
        return Self.dataLines(Data(data.utf8)) + ["OK"]
    }

    private func request(_ kind: SecretRequest.Kind) -> SecretRequest {
        var request = SecretRequest(kind: kind)
        request.tty = ttyname
        request.pid = owner
        request.title = Self.label(settings.title)
        request.description = settings.description
        request.prompt = settings.prompt.isEmpty ? defaultPrompt : settings.prompt
        request.error = settings.error
        request.ok = Self.label(settings.ok.isEmpty ? defaultOK : settings.ok)
        request.cancel = Self.label(settings.cancel.isEmpty ? defaultCancel : settings.cancel)
        if kind == .confirm { request.notOK = settings.notOK.map(Self.label) }
        if kind == .pin {
            request.repeatPrompt = settings.repeatPrompt.map(Self.label)
            request.key = settings.keyinfo.flatMap { SecretKey(.gpg, $0).validated }
            request.save = externalCache && request.key != nil && request.repeatPrompt == nil
        }
        if let seconds = settings.timeout, seconds > 0 {
            request.timeoutMilliseconds = min(
                max(seconds * 1000, SecretRequest.timeouts.lowerBound), SecretRequest.timeouts.upperBound)
        } else {
            request.timeoutMilliseconds = SecretRequest.timeouts.upperBound
        }
        return SecretRequest.clipped(request)
    }

    /// The command, upper case, and the rest of the line after one space.
    static func split(_ line: String) -> (String, String) {
        let line = line.hasSuffix("\r") ? String(line.dropLast()) : line
        guard let space = line.firstIndex(of: " ") else { return (line.uppercased(), "") }
        return (line[..<space].uppercased(), String(line[line.index(after: space)...]))
    }

    /// Assuan's escapes undone: `%XX` is a byte, any other byte is itself.
    /// A `+` stays a `+`, as in pinentry.
    static func unescaped(_ text: String) -> String {
        let utf8 = Array(text.utf8)
        var bytes: [UInt8] = []
        var index = 0
        while index < utf8.count {
            if utf8[index] == UInt8(ascii: "%"), index + 2 < utf8.count,
                let byte = UInt8(String(decoding: utf8[index + 1...index + 2], as: UTF8.self), radix: 16)
            {
                bytes.append(byte)
                index += 3
            } else {
                bytes.append(utf8[index])
                index += 1
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// A button's label without gpg's accelerator marks: `_OK` is `OK`,
    /// `__` is `_`.
    static func label(_ text: String) -> String {
        var label = ""
        var mark = false
        for character in text {
            if character == "_", !mark {
                mark = true
                continue
            }
            mark = false
            label.append(character)
        }
        return label
    }

    /// `D` lines for `data`: `%`, CR, LF and every byte below 0x20 as
    /// `%XX`, each line at most `lineLength` bytes. A line ends only
    /// between two letters, so each line is UTF-8 of its own.
    static func dataLines(_ data: Data) -> [String] {
        var lines: [[UInt8]] = []
        var line = Array("D ".utf8)
        for byte in data {
            let piece = byte < 0x20 || byte == UInt8(ascii: "%") ? Array(String(format: "%%%02X", byte).utf8) : [byte]
            let continuation = byte & 0xC0 == 0x80
            // A letter's first byte makes room for its longest form, 4 bytes.
            if !continuation, line.count + (byte >= 0xC0 ? 4 : piece.count) > lineLength {
                lines.append(line)
                line = Array("D ".utf8)
            }
            line += piece
        }
        if line.count > 2 || lines.isEmpty { lines.append(line) }
        return lines.map { String(decoding: $0, as: UTF8.self) }
    }
}

extension SecretKey {
    /// Itself when `init?(_:)` would take its text.
    var validated: SecretKey? { SecretKey(text) }
}

extension SecretRequest {
    /// The request with each text cut to `longestText` characters and
    /// cleaned as the socket would, so the app never refuses it.
    static func clipped(_ request: SecretRequest) -> SecretRequest {
        var request = request
        func clip(_ text: String) -> String { cleaned(String(text.prefix(longestText))) }
        request.title = clip(request.title)
        request.description = clip(request.description)
        request.prompt = clip(request.prompt)
        request.error = clip(request.error)
        request.ok = clip(request.ok)
        request.cancel = clip(request.cancel)
        request.notOK = request.notOK.map(clip)
        request.repeatPrompt = request.repeatPrompt.map(clip)
        return request
    }
}
