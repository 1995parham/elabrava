import Foundation

/// A request for a secret, a confirmation or a message, as the control
/// socket's `secret` takes it (`docs/specs/secrets.md`): from the pinentry,
/// the askpass, or any program of the person. The answer waits for the
/// person, in the secret panel over the tab that asks.
public struct SecretRequest: Sendable, Equatable {
    public enum Kind: String, Sendable, CaseIterable {
        /// A secret: a passphrase, a password, a PIN.
        case pin
        /// OK and Cancel, and with `notOK` a third button.
        case confirm
        /// OK only.
        case message
    }

    public var kind: Kind = .pin
    /// The terminal of the program that asks (`/dev/ttys004`), to find its tab.
    public var tty: String?
    /// A tab id, when `tty` names none.
    public var tab: Int?
    /// The program that asks, as gpg-agent named it to the pinentry; the
    /// app believes it only from its own pinentry (`SecretAsker`).
    public var pid: Int?
    /// The programs behind the request: the control socket sets it from
    /// the kernel, never the params.
    public var asker: SecretAsker?
    public var title = ""
    public var description = ""
    public var prompt = ""
    /// The reason for a second try (gpg's `SETERROR`); a request with one
    /// never reads the store.
    public var error = ""
    /// The label of a second field for a new secret; nil: one field.
    public var repeatPrompt: String?
    public var ok = ""
    public var cancel = ""
    /// The label of a third button of a `confirm`; nil: two buttons.
    public var notOK: String?
    /// The store's item without its `pin:` (`gpg:n/ABC`, `askpass:[sudo] …`).
    public var key: SecretKey?
    /// The panel may offer "Save in Keychain".
    public var save = false
    public var timeoutMilliseconds = SecretRequest.defaultTimeout

    public init(kind: Kind = .pin) {
        self.kind = kind
    }

    /// The wait when a request names none: five minutes.
    public static let defaultTimeout = 300_000
    /// The shortest and the longest wait a request may name.
    public static let timeouts = 1000...600_000
    /// The most characters of each text.
    public static let longestText = 2048

    /// The answer, as the socket gives it.
    public enum Answer: Sendable, Equatable {
        /// A `pin`'s secret; `fromStore` when the store gave it.
        case secret(String, fromStore: Bool)
        /// A `confirm`'s OK (true) or its third button (false).
        case confirmed(Bool)
        /// A `message`'s OK.
        case done
        case canceled

        public var json: JSON {
            switch self {
            case .secret(let secret, let fromStore): ["secret": .string(secret), "from_store": .bool(fromStore)]
            case .confirmed(let confirmed): ["confirmed": .bool(confirmed)]
            case .done: [:]
            case .canceled: ["canceled": true]
            }
        }

        /// An answer read back from the socket's result; nil for another object.
        public init?(_ result: JSON) {
            if result["canceled"] == .bool(true) {
                self = .canceled
            } else if let secret = result["secret"]?.string {
                self = .secret(secret, fromStore: result["from_store"] == .bool(true))
            } else if case .bool(let confirmed)? = result["confirmed"] {
                self = .confirmed(confirmed)
            } else if result.object?.isEmpty == true {
                self = .done
            } else {
                return nil
            }
        }
    }

    /// The request's params for the socket.
    public var params: JSON {
        var params: [String: JSON] = [
            "kind": .string(kind.rawValue), "title": .string(title), "description": .string(description),
            "prompt": .string(prompt), "error": .string(error), "ok": .string(ok), "cancel": .string(cancel),
            "save": .bool(save), "timeout_ms": .int(timeoutMilliseconds),
        ]
        if let tty { params["tty"] = .string(tty) }
        if let tab { params["tab"] = .int(tab) }
        if let pid { params["pid"] = .int(pid) }
        if let repeatPrompt { params["repeat"] = .string(repeatPrompt) }
        if let notOK { params["not_ok"] = .string(notOK) }
        if let key { params["key"] = .string(key.text) }
        return .object(params)
    }

    /// The request of the socket's params; a bad one is a bad request.
    static func parse(_ params: JSON) throws(Control.Failure) -> SecretRequest {
        func string(_ key: String) throws(Control.Failure) -> String? {
            guard let value = params[key], value != .null else { return nil }
            guard let text = value.string else { throw Control.Failure(.badRequest, "`\(key)` is a string.") }
            return text
        }
        func text(_ key: String) throws(Control.Failure) -> String? {
            guard let text = try string(key) else { return nil }
            guard text.count <= longestText else {
                throw Control.Failure(.badRequest, "`\(key)` is at most \(longestText) characters.")
            }
            return cleaned(text)
        }
        let kindName = try string("kind") ?? Kind.pin.rawValue
        guard let kind = Kind(rawValue: kindName) else {
            throw Control.Failure(.badRequest, "`kind` is one of pin, confirm and message.")
        }
        var request = SecretRequest(kind: kind)
        request.tty = try string("tty").flatMap { $0.isEmpty ? nil : $0 }
        if let value = params["tab"], value != .null {
            guard let tab = value.int else { throw Control.Failure(.badRequest, "`tab` is an integer.") }
            request.tab = tab
        }
        if let value = params["pid"], value != .null {
            guard let pid = value.int, pid > 0, pid <= Int(Int32.max) else {
                throw Control.Failure(.badRequest, "`pid` is a process id.")
            }
            request.pid = pid
        }
        request.title = try text("title") ?? ""
        request.description = try text("description") ?? ""
        request.prompt = try text("prompt") ?? ""
        request.error = try text("error") ?? ""
        request.repeatPrompt = try text("repeat")
        request.ok = try text("ok") ?? ""
        request.cancel = try text("cancel") ?? ""
        request.notOK = try text("not_ok")
        if let key = try string("key") {
            guard let parsed = SecretKey(key) else {
                throw Control.Failure(
                    .badRequest, "`key` is gpg:<keyinfo> or askpass:<prompt>, printable, at most \(SecretKey.longest) characters."
                )
            }
            request.key = parsed
        }
        switch params["save"] {
        case nil, .null?: break
        case .bool(let save)?: request.save = save
        default: throw Control.Failure(.badRequest, "`save` is true or false.")
        }
        if let value = params["timeout_ms"], value != .null {
            guard let timeout = value.int, timeouts.contains(timeout) else {
                throw Control.Failure(
                    .badRequest, "`timeout_ms` is an integer from \(timeouts.lowerBound) to \(timeouts.upperBound).")
            }
            request.timeoutMilliseconds = timeout
        }
        return request
    }

    /// A text without its control characters but the line feed, and
    /// without the Unicode format characters but the ZWNJ, which keep a
    /// program from hiding or turning text in the panel.
    static func cleaned(_ text: String) -> String {
        String(
            String.UnicodeScalarView(
                text.unicodeScalars.filter { scalar in
                    if scalar == "\n" { return true }
                    if scalar == "\u{200C}" { return true }
                    switch scalar.properties.generalCategory {
                    case .control, .format: return false
                    default: return true
                    }
                }))
    }

    /// Whether the store may be read for this request: a `pin` with a key,
    /// no error (a second try) and no second field (a new secret).
    public var readsStore: Bool { kind == .pin && key != nil && error.isEmpty && repeatPrompt == nil }
    /// Whether the panel offers "Save in Keychain".
    public var offersSave: Bool { kind == .pin && key != nil && save && repeatPrompt == nil }
}

/// The name of a secret in the store that a request may reach: gpg's
/// keyinfo or an askpass's prompt. Fill Password's items have their own
/// name space (`SecretStore.Account.fill`), which no request reaches.
public struct SecretKey: Sendable, Hashable {
    public enum Source: String, Sendable {
        case gpg
        case askpass
    }

    public var source: Source
    public var name: String

    public static let longest = 512

    public init(_ source: Source, _ name: String) {
        self.source = source
        self.name = name
    }

    /// `gpg:<keyinfo>` or `askpass:<prompt>`; nil for another form, an
    /// empty name, a control character or more than `longest` characters.
    public init?(_ text: String) {
        guard text.count <= Self.longest, let colon = text.firstIndex(of: ":"),
            let source = Source(rawValue: String(text[..<colon]))
        else { return nil }
        let name = String(text[text.index(after: colon)...])
        guard !name.isEmpty,
            name.unicodeScalars.allSatisfy({
                ![.control, .format, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory)
            })
        else { return nil }
        self.init(source, name)
    }

    public var text: String { "\(source.rawValue):\(name)" }
}
