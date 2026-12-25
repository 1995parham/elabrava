import Foundation

/// `[secrets]`.
public struct SecretOptions: Sendable, Equatable {
    /// The panel offers "Save in Keychain", a saved secret is used, and
    /// Fill Password works.
    public var keychain: Bool
    /// Each tab gets `SUDO_ASKPASS` and, when it has none, `SSH_ASKPASS`.
    public var askpass: Bool

    public init(keychain: Bool, askpass: Bool) {
        self.keychain = keychain
        self.askpass = askpass
    }
}

/// What Fill Password's panel opened over: whether the tab was at a
/// password prompt as the app sees it, and the terminal's foreground
/// process group (nil when it cannot be read).
public struct FillTarget: Sendable, Equatable {
    public var prompt: Bool
    public var group: pid_t?

    public init(prompt: Bool, group: pid_t?) {
        self.prompt = prompt
        self.group = group
    }

    /// Whether a password picked for this target may be typed into `now`:
    /// the person's check takes seconds, and the program can end meanwhile.
    /// A prompt must still be there, of the same program. With none seen
    /// (over ssh), the same program must be in front, or a prompt show now.
    public func takesSecret(now: FillTarget) -> Bool {
        let same = group == nil || group == now.group
        return prompt ? now.prompt && same : now.prompt || same
    }
}

/// The rules between a request, the store and the panel
/// (`docs/specs/secrets.md`): a saved secret goes out only after the
/// person's check; a check that fails opens the panel; a secret is saved
/// only when the person ticked the box. The panel is the app's, given to
/// each call; the store's calls run off the main thread.
@MainActor
public final class SecretBroker {
    /// What the person did in the panel.
    public enum PanelResult: Sendable, Equatable {
        /// A secret; `save` when "Save in Keychain" was ticked.
        case secret(String, save: Bool)
        case confirmed(Bool)
        case done
        case canceled
        /// The request's time ran out.
        case timeout
    }

    /// Shows the panel for a request: whether it offers "Save in
    /// Keychain", and the call for the person's answer.
    public typealias Panel = (SecretRequest, _ offersSave: Bool, @escaping @MainActor (PanelResult) -> Void) -> Void

    public let store: any SecretStore
    public let check: any SecretCheck
    /// `[secrets] keychain`: off, the store is neither read nor written.
    public var keychain: Bool

    public init(store: any SecretStore, check: any SecretCheck, keychain: Bool) {
        self.store = store
        self.check = check
        self.keychain = keychain
    }

    /// The answer to `request`: from the store after the check, else from
    /// the panel.
    public func answer(_ request: SecretRequest, panel: Panel) async -> Result<SecretRequest.Answer, Control.Failure> {
        if keychain, request.readsStore, let key = request.key, let secret = await saved(.pin(key), asker: request.asker) {
            return .success(.secret(secret, fromStore: true))
        }
        let offersSave = keychain && request.offersSave
        let result = await withCheckedContinuation { (continuation: CheckedContinuation<PanelResult, Never>) in
            panel(request, offersSave) { continuation.resume(returning: $0) }
        }
        switch result {
        case .secret(let secret, let save):
            if save, offersSave, let key = request.key {
                let name = Self.name(of: request)
                let store = store
                _ = await Task.detached { store.save(secret, as: .pin(key), name: name) }.value
            }
            return .success(.secret(secret, fromStore: false))
        case .confirmed(let confirmed): return .success(.confirmed(confirmed))
        case .done: return .success(.done)
        case .canceled: return .success(.canceled)
        case .timeout: return .failure(Control.Failure(.timeout, "Nobody answered in time."))
        }
    }

    /// Deletes a request's item: gpg-agent found its passphrase wrong.
    public func forget(_ key: SecretKey) async -> Bool {
        let store = store
        return await Task.detached { store.delete(.pin(key)) }.value
    }

    /// The item's secret once the person passed the check; nil when there
    /// is no item, the check failed, or the keychain is off.
    public func saved(_ account: SecretAccount, asker: SecretAsker? = nil) async -> String? {
        guard keychain else { return nil }
        let store = store
        guard let item = await Task.detached(operation: { store.item(account) }).value else { return nil }
        let check = check
        let passed = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            check.check(reason: SecretReason.use(item, asker: asker)) { continuation.resume(returning: $0) }
        }
        guard passed else { return nil }
        return await Task.detached { store.secret(account) }.value
    }

    /// Every Fill Password item, the newest first; none with the keychain off.
    public func fillItems() async -> [SecretItem] {
        guard keychain else { return [] }
        let store = store
        return await Task.detached { store.fillItems() }.value
    }

    /// Saves a Fill Password item.
    public func saveFill(_ secret: String, name: String) async -> Bool {
        guard keychain else { return false }
        let store = store
        return await Task.detached { store.save(secret, as: .fill(name), name: name) }.value
    }

    /// Deletes a Fill Password item.
    public func deleteFill(_ name: String) async -> Bool {
        let store = store
        return await Task.detached { store.delete(.fill(name)) }.value
    }

    /// The name a saved request's item gets: gpg's key as its description
    /// names it (the line in quotes, `"Parham <…>"`), else the first line
    /// of the description, else the key's own name.
    static func name(of request: SecretRequest) -> String {
        let description = request.description
        if let open = description.firstIndex(of: "\""),
            let close = description[description.index(after: open)...].firstIndex(of: "\""),
            description.index(after: open) < close
        {
            return String(description[description.index(after: open)..<close])
        }
        if request.key?.source == .askpass, let key = request.key { return key.name }
        let line = description.split(separator: "\n").first.map(String.init) ?? ""
        return line.isEmpty ? request.key?.name ?? "" : String(line.prefix(120))
    }
}
