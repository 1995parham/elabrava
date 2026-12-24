import Foundation
import Testing

@testable import ElabravaCore

/// The control socket's `secret` and `forget`, the askpass, the broker's
/// rules with a store in memory, and `[secrets]` (`docs/specs/secrets.md`,
/// tests 7 to 9 and 12). Nothing here reads the person's keychain.
@MainActor @Suite struct SecretsTests {
    /// A store in memory.
    final class MemoryStore: SecretStore, @unchecked Sendable {
        private let lock = NSLock()
        private var items: [SecretAccount: (secret: String, name: String)] = [:]
        private(set) var reads = 0

        func secret(_ account: SecretAccount) -> String? {
            lock.withLock {
                reads += 1
                return items[account]?.secret
            }
        }

        func item(_ account: SecretAccount) -> SecretItem? {
            lock.withLock { items[account].map { SecretItem(account: account, name: $0.name, modified: .now) } }
        }

        func save(_ secret: String, as account: SecretAccount, name: String) -> Bool {
            lock.withLock { items[account] = (secret, name) }
            return true
        }

        func delete(_ account: SecretAccount) -> Bool { lock.withLock { items.removeValue(forKey: account) != nil } }

        func fillItems() -> [SecretItem] {
            lock.withLock {
                items.compactMap { account, item in
                    guard case .fill = account else { return nil }
                    return SecretItem(account: account, name: item.name, modified: .now)
                }
            }
        }
    }

    /// A check that passes or fails as told, and counts its reasons.
    final class FakeCheck: SecretCheck, @unchecked Sendable {
        let passes: Bool
        private let lock = NSLock()
        private var given: [String] = []
        var reasons: [String] { lock.withLock { given } }

        init(passes: Bool) { self.passes = passes }

        func check(reason: String, done: @escaping @Sendable (Bool) -> Void) {
            lock.withLock { given.append(reason) }
            done(passes)
        }
    }

    private func call(_ line: String) -> Result<Control.Call, Control.Response> {
        Control.parse(line).map(\.call)
    }

    // MARK: The socket

    @Test func aSecretRequestIsParsedAndItsTextsCleaned() throws {
        let line = #"""
            {"id":1,"method":"secret","params":{"kind":"pin","tty":"/dev/ttys004","title":"gpg","description":"a\u001b[31m\nb‮","key":"gpg:n/ABC","save":true,"timeout_ms":5000}}
            """#
        guard case .success(.secret(let request)) = call(line) else { Issue.record("not a secret request"); return }
        #expect(request.kind == .pin)
        #expect(request.tty == "/dev/ttys004")
        #expect(request.description == "a[31m\nb")
        #expect(request.key == SecretKey(.gpg, "n/ABC"))
        #expect(request.save)
        #expect(request.timeoutMilliseconds == 5000)
        // A secret's tab is a hint, never a reason to refuse.
        #expect(Control.Call.secret(request).tab == nil)
    }

    @Test func badSecretRequestsAreRefused() {
        let long = String(repeating: "x", count: SecretRequest.longestText + 1)
        for params in [
            #"{"kind":"ask"}"#, #"{"key":"fill:web1"}"#, #"{"key":"gpg:"}"#, #"{"key":"gpg:a\nb"}"#,
            #"{"timeout_ms":999}"#, #"{"timeout_ms":600001}"#, #"{"description":"\#(long)"}"#, #"{"save":"yes"}"#,
        ] {
            guard case .failure(let response) = call(#"{"id":1,"method":"secret","params":\#(params)}"#) else {
                Issue.record("took \(params)")
                continue
            }
            #expect((try? response.outcome.get()) == nil)
        }
        guard case .failure = call(#"{"id":1,"method":"forget","params":{"key":"fill:web1"}}"#) else {
            Issue.record("forget took a fill item")
            return
        }
    }

    @Test func forgetTakesARequestsKey() {
        guard case .success(.forget(let key)) = call(#"{"id":1,"method":"forget","params":{"key":"gpg:n/ABC"}}"#) else {
            Issue.record("not a forget request")
            return
        }
        #expect(key == SecretKey(.gpg, "n/ABC"))
    }

    @Test func theAnswersRoundTrip() {
        for answer: SecretRequest.Answer in [.secret("p", fromStore: true), .confirmed(false), .done, .canceled] {
            #expect(SecretRequest.Answer(answer.json) == answer)
            let response = Control.Response(id: 1, result: answer.json).line
            #expect(SecretClient.answer(response) == .success(answer))
        }
        let timeout = Control.Response(id: 1, error: Control.Failure(.timeout, "late")).line
        #expect(SecretClient.answer(timeout) == .failure(.timeout))
        #expect(SecretClient.answer("nonsense") == .failure(.canceled))
    }

    @Test func theRequestsParamsAreReadBackTheSame() throws {
        var request = SecretRequest(kind: .confirm)
        request.tty = "/dev/ttys001"
        request.tab = 3
        request.title = "t"
        request.notOK = "No"
        request.timeoutMilliseconds = 2000
        let line = JSON.object(["id": 1, "method": "secret", "params": request.params]).line
        guard case .success(.secret(let back)) = call(line) else { Issue.record("not read back"); return }
        #expect(back == request)
    }

    // MARK: The askpass

    @Test func askpassAsksForThePromptsSecret() {
        let request = AskpassCommand.request(
            arguments: ["[sudo] password for p: "], environment: ["ELABRAVA_TAB": "7"], tty: "/dev/ttys002")
        #expect(request.kind == .pin)
        #expect(request.key == SecretKey(.askpass, "[sudo] password for p:"))
        #expect(request.save)
        #expect(request.tab == 7)
        #expect(request.tty == "/dev/ttys002")
        #expect(request.description == "[sudo] password for p: ")
    }

    @Test func askpassConfirmsAndShowsAsSshAsks() {
        let confirm = AskpassCommand.request(
            arguments: ["Allow use of key?"], environment: ["SSH_ASKPASS_PROMPT": "confirm"], tty: nil)
        #expect(confirm.kind == .confirm)
        #expect(confirm.key == nil)
        let none = AskpassCommand.request(arguments: ["Touch your key"], environment: ["SSH_ASKPASS_PROMPT": "none"], tty: nil)
        #expect(none.kind == .message)
    }

    @Test func askpassWritesTheSecretOrFails() {
        #expect(AskpassCommand.output(.success(.secret("pw", fromStore: false))) == ("pw\n", 0))
        #expect(AskpassCommand.output(.success(.confirmed(true))) == (nil, 0))
        #expect(AskpassCommand.output(.success(.confirmed(false))) == (nil, 1))
        #expect(AskpassCommand.output(.success(.canceled)) == (nil, 1))
        #expect(AskpassCommand.output(.failure(.timeout)) == (nil, 1))
    }

    @Test func theAskpassVariablesKeepThePersonsOwn() {
        let set = AskpassCommand.environment(["PATH": "/bin"], program: "/A/elabrava-askpass", enabled: true)
        #expect(set["SUDO_ASKPASS"] == "/A/elabrava-askpass")
        #expect(set["SSH_ASKPASS"] == "/A/elabrava-askpass")
        let own = AskpassCommand.environment(["SSH_ASKPASS": "/mine"], program: "/A/elabrava-askpass", enabled: true)
        #expect(own["SSH_ASKPASS"] == "/mine")
        #expect(own["SUDO_ASKPASS"] == "/A/elabrava-askpass")
        #expect(AskpassCommand.environment([:], program: "/A/elabrava-askpass", enabled: false).isEmpty)
        #expect(AskpassCommand.environment([:], program: nil, enabled: true).isEmpty)
    }

    @Test func thePinentryFallsBackToTheFirstThatRuns() {
        #expect(
            PinentryCommand.fallback(environment: [:], runs: { $0 == "/opt/homebrew/bin/pinentry-curses" })
                == "/opt/homebrew/bin/pinentry-curses")
        #expect(
            PinentryCommand.fallback(environment: ["ELABRAVA_PINENTRY_FALLBACK": "/x/pinentry"], runs: { _ in true })
                == "/x/pinentry")
        #expect(PinentryCommand.fallback(environment: [:], runs: { _ in false }) == nil)
    }

    /// gpg-agent closed the pipe while the panel waited: the answer fails,
    /// and the pinentry does not end with an exception (a crash on 2026-12-16).
    @Test func aWriteToAClosedPipeFailsAndDoesNotCrash() throws {
        var fds: [Int32] = [0, 0]
        try #require(pipe(&fds) == 0)
        defer { close(fds[1]) }
        _ = fcntl(fds[1], F_SETNOSIGPIPE, 1)
        #expect(StandardStream.write("OK\n", to: fds[1]))
        close(fds[0])
        #expect(!StandardStream.write("D secret\nOK\n", to: fds[1]))
    }

    // MARK: The broker

    private func gpgRequest() -> SecretRequest {
        var request = SecretRequest()
        request.key = SecretKey(.gpg, "n/ABC")
        request.save = true
        request.description = "Please enter the passphrase for\n\"Ana <ana@example.com>\"\n255-bit key"
        return request
    }

    @Test func aSavedSecretGoesOutOnlyAfterTheCheck() async {
        let store = MemoryStore()
        store.save("hunter2", as: .pin(SecretKey(.gpg, "n/ABC")), name: "Ana <ana@example.com>")
        let passing = FakeCheck(passes: true)
        let broker = SecretBroker(store: store, check: passing, keychain: true)
        var panels = 0
        let answer = await broker.answer(gpgRequest()) { _, _, done in
            panels += 1
            done(.canceled)
        }
        #expect(answer == .success(.secret("hunter2", fromStore: true)))
        #expect(panels == 0)
        #expect(passing.reasons == ["use the saved passphrase for “Ana <ana@example.com>”"])

        let failing = FakeCheck(passes: false)
        let refused = SecretBroker(store: store, check: failing, keychain: true)
        let typed = await refused.answer(gpgRequest()) { _, _, done in
            panels += 1
            done(.secret("typed", save: false))
        }
        #expect(typed == .success(.secret("typed", fromStore: false)))
        #expect(panels == 1)
    }

    @Test func theBoxSavesAndOnlyWhenOffered() async {
        let store = MemoryStore()
        let broker = SecretBroker(store: store, check: FakeCheck(passes: true), keychain: true)
        var offered: [Bool] = []
        _ = await broker.answer(gpgRequest()) { _, offersSave, done in
            offered.append(offersSave)
            done(.secret("new", save: true))
        }
        #expect(store.item(.pin(SecretKey(.gpg, "n/ABC")))?.name == "Ana <ana@example.com>")

        var unsaved = gpgRequest()
        unsaved.key = SecretKey(.gpg, "n/DEF")
        unsaved.save = false
        _ = await broker.answer(unsaved) { _, offersSave, done in
            offered.append(offersSave)
            done(.secret("x", save: true))
        }
        #expect(store.item(.pin(SecretKey(.gpg, "n/DEF"))) == nil)
        #expect(offered == [true, false])
    }

    @Test func withTheKeychainOffNothingIsReadOrSaved() async {
        let store = MemoryStore()
        store.save("old", as: .pin(SecretKey(.gpg, "n/ABC")), name: "x")
        let broker = SecretBroker(store: store, check: FakeCheck(passes: true), keychain: false)
        let answer = await broker.answer(gpgRequest()) { _, offersSave, done in
            #expect(!offersSave)
            done(.secret("typed", save: true))
        }
        #expect(answer == .success(.secret("typed", fromStore: false)))
        #expect(store.reads == 0)
        #expect(await broker.fillItems().isEmpty)
    }

    @Test func aSecondTryNeverReadsTheStore() async {
        let store = MemoryStore()
        store.save("wrong", as: .pin(SecretKey(.gpg, "n/ABC")), name: "x")
        let broker = SecretBroker(store: store, check: FakeCheck(passes: true), keychain: true)
        var request = gpgRequest()
        request.error = "Bad passphrase"
        let answer = await broker.answer(request) { _, _, done in done(.secret("right", save: false)) }
        #expect(answer == .success(.secret("right", fromStore: false)))
        #expect(store.reads == 0)
    }

    @Test func forgetDeletesAndATimeoutIsAnError() async {
        let store = MemoryStore()
        store.save("wrong", as: .pin(SecretKey(.gpg, "n/ABC")), name: "x")
        let broker = SecretBroker(store: store, check: FakeCheck(passes: true), keychain: true)
        #expect(await broker.forget(SecretKey(.gpg, "n/ABC")))
        #expect(await !broker.forget(SecretKey(.gpg, "n/ABC")))
        let late = await broker.answer(SecretRequest()) { _, _, done in done(.timeout) }
        #expect(late == .failure(Control.Failure(.timeout, "Nobody answered in time.")))
    }

    @Test func fillItemsAreTheirOwnAndNeedTheCheck() async {
        let store = MemoryStore()
        let check = FakeCheck(passes: true)
        let broker = SecretBroker(store: store, check: check, keychain: true)
        #expect(await broker.saveFill("pw", name: "web1 sudo"))
        #expect(await broker.fillItems().map(\.name) == ["web1 sudo"])
        #expect(await broker.saved(.fill("web1 sudo")) == "pw")
        #expect(check.reasons == ["use the saved password “web1 sudo”"])
        // A request's key never names a fill item.
        #expect(SecretKey("fill:web1 sudo") == nil)
        #expect(await broker.deleteFill("web1 sudo"))
        #expect(await broker.fillItems().isEmpty)
    }

    @Test func aSavedItemsNameComesFromTheRequest() {
        #expect(SecretBroker.name(of: gpgRequest()) == "Ana <ana@example.com>")
        var askpass = SecretRequest()
        askpass.key = SecretKey(.askpass, "[sudo] password for p:")
        askpass.description = "[sudo] password for p: "
        #expect(SecretBroker.name(of: askpass) == "[sudo] password for p:")
    }

    @Test func fillNamesAreOneLine() {
        #expect(SecretAccount.fillName("  web1 sudo ") == "web1 sudo")
        #expect(SecretAccount.fillName("") == nil)
        #expect(SecretAccount.fillName("a\u{1b}b") == nil)
        #expect(SecretAccount.fillName(String(repeating: "a", count: SecretAccount.longestName + 1)) == nil)
    }

    // MARK: The tab and the settings

    @Test func aTmuxPaneIsFoundByItsTTY() {
        let lines = ["/dev/ttys010 %1", "/dev/ttys011 %2"]
        #expect(TmuxTabs.pane(ofTTY: "/dev/ttys011", in: lines) == "%2")
        #expect(TmuxTabs.pane(ofTTY: "/dev/ttys012", in: lines) == nil)
    }

    @Test func theSecretsSettings() {
        #expect(Settings.defaults.secrets == SecretOptions(keychain: true, askpass: true))
        let off = Settings(config: ConfigFile(text: "[secrets]\nkeychain = false\naskpass = false\n"))
        #expect(off.secrets == SecretOptions(keychain: false, askpass: false))
        let bad = Settings(config: ConfigFile(text: "[secrets]\nkeychain = \"yes\"\n"))
        #expect(bad.secrets.keychain)
        #expect(bad.refused.contains("secrets.keychain"))
    }

    @Test func aFilledPasswordStaysWithItsProgram() {
        let prompt = FillTarget(prompt: true, group: 7)
        #expect(prompt.takesSecret(now: prompt))
        #expect(!prompt.takesSecret(now: FillTarget(prompt: false, group: 7)))
        #expect(!prompt.takesSecret(now: FillTarget(prompt: true, group: 8)))
        // Over ssh the app sees no prompt: ssh must still be in front.
        let ssh = FillTarget(prompt: false, group: 7)
        #expect(ssh.takesSecret(now: ssh))
        #expect(!ssh.takesSecret(now: FillTarget(prompt: false, group: 8)))
        #expect(!ssh.takesSecret(now: FillTarget(prompt: false, group: nil)))
        #expect(ssh.takesSecret(now: FillTarget(prompt: true, group: 8)))
    }
}
