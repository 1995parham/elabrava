import Foundation
import Testing

@testable import ElabravaCore

/// The pinentry protocol (`docs/specs/secrets.md`, tests 1 to 6), as a
/// state machine: no app, no socket, no gpg-agent.
@Suite struct PinentryTests {
    private func pinentry() -> Pinentry { Pinentry(version: "1.2.3", pid: 42, user: (501, 20)) }

    private func ask(_ pinentry: inout Pinentry, _ lines: [String]) -> (SecretRequest, Pinentry.Pending)? {
        var last: Pinentry.Step?
        for line in lines { last = pinentry.handle(line) }
        guard case .ask(let request, let pending)? = last else { return nil }
        return (request, pending)
    }

    @Test func theGreetingNamesTheProcess() {
        #expect(pinentry().greeting == "OK Pleased to meet you, process 42")
    }

    @Test func aDescriptionIsUnescapedAndASecretIsEscaped() throws {
        var pinentry = pinentry()
        #expect(pinentry.handle("SETDESC Please%0Aenter%25+") == .reply(["OK"]))
        let (request, pending) = try #require(ask(&pinentry, ["GETPIN"]))
        #expect(request.kind == .pin)
        #expect(request.description == "Please\nenter%+")
        #expect(pinentry.answer(.success(.secret("a%b\nc", fromStore: false)), for: pending) == ["D a%25b%0Ac", "OK"])
    }

    @Test func aCancelAndATimeoutAreGpgErrors() throws {
        var pinentry = pinentry()
        let (_, pending) = try #require(ask(&pinentry, ["GETPIN"]))
        #expect(pinentry.answer(.success(.canceled), for: pending) == ["ERR 83886179 Operation cancelled <Pinentry>"])
        #expect(pinentry.answer(.failure(.canceled), for: pending) == ["ERR 83886179 Operation cancelled <Pinentry>"])
        #expect(pinentry.answer(.failure(.timeout), for: pending) == ["ERR 83886142 Timeout <Pinentry>"])
    }

    @Test func theKeyIsOfferedForSavingOnlyWhenTheAgentAllowsACache() throws {
        var allowed = pinentry()
        let (request, _) = try #require(
            ask(&allowed, ["OPTION allow-external-password-cache", "SETKEYINFO n/ABC", "OPTION ttyname=/dev/ttys004", "GETPIN"]))
        #expect(request.key == SecretKey(.gpg, "n/ABC"))
        #expect(request.save)
        #expect(request.tty == "/dev/ttys004")
        #expect(request.readsStore)

        var withoutCache = pinentry()
        let (plain, _) = try #require(ask(&withoutCache, ["SETKEYINFO n/ABC", "GETPIN"]))
        #expect(plain.key == SecretKey(.gpg, "n/ABC"))
        #expect(!plain.save)

        var newPassphrase = pinentry()
        let (fresh, pending) = try #require(
            ask(&newPassphrase, ["OPTION allow-external-password-cache", "SETKEYINFO n/ABC", "SETREPEAT Repeat:", "GETPIN"]))
        #expect(!fresh.save)
        #expect(!fresh.readsStore)
        #expect(fresh.repeatPrompt == "Repeat:")
        #expect(pending == .pin(repeated: true))

        var cleared = pinentry()
        let (none, _) = try #require(ask(&cleared, ["SETKEYINFO n/ABC", "SETKEYINFO --clear", "GETPIN"]))
        #expect(none.key == nil)
    }

    @Test func theOwnerIsTheProgramThatAsks() throws {
        var pinentry = pinentry()
        let (request, _) = try #require(ask(&pinentry, ["OPTION owner=4711/501 host.example", "GETPIN"]))
        #expect(request.pid == 4711)
        for bad in ["OPTION owner=0/501 host", "OPTION owner=x", "OPTION owner="] {
            let (request, _) = try #require(ask(&pinentry, [bad, "GETPIN"]))
            #expect(request.pid == nil)
        }
    }

    @Test func aSecondTryHasItsErrorAndDoesNotReadTheStore() throws {
        var pinentry = pinentry()
        let (request, pending) = try #require(
            ask(&pinentry, ["OPTION allow-external-password-cache", "SETKEYINFO n/ABC", "SETERROR Bad%20Passphrase", "GETPIN"]))
        #expect(request.error == "Bad Passphrase")
        #expect(!request.readsStore)
        _ = pinentry.answer(.success(.canceled), for: pending)
        // The error was for that question only.
        let (next, _) = try #require(ask(&pinentry, ["GETPIN"]))
        #expect(next.error.isEmpty)
    }

    @Test func theStatusLinesComeBeforeTheData() throws {
        var pinentry = pinentry()
        #expect(
            pinentry.answer(.success(.secret("x", fromStore: true)), for: .pin(repeated: false))
                == ["S PASSWORD_FROM_CACHE", "D x", "OK"])
        #expect(
            pinentry.answer(.success(.secret("x", fromStore: false)), for: .pin(repeated: true))
                == ["S PIN_REPEATED", "D x", "OK"])
    }

    @Test func confirmMessageAndTheThirdButton() throws {
        var pinentry = pinentry()
        let (confirm, pending) = try #require(ask(&pinentry, ["SETNOTOK _No", "CONFIRM"]))
        #expect(confirm.kind == .confirm)
        #expect(confirm.notOK == "No")
        #expect(pinentry.answer(.success(.confirmed(true)), for: pending) == ["OK"])
        #expect(pinentry.answer(.success(.confirmed(false)), for: pending) == ["ERR 83886194 Not confirmed <Pinentry>"])
        #expect(pinentry.answer(.success(.canceled), for: pending) == ["ERR 83886179 Operation cancelled <Pinentry>"])

        let (one, onePending) = try #require(ask(&pinentry, ["CONFIRM --one-button"]))
        #expect(one.kind == .message)
        #expect(pinentry.answer(.success(.done), for: onePending) == ["OK"])
        let (message, _) = try #require(ask(&pinentry, ["MESSAGE"]))
        #expect(message.kind == .message)
    }

    @Test func clearPassphraseInfoUnknownCommandsAndBye() {
        var pinentry = pinentry()
        #expect(pinentry.handle("CLEARPASSPHRASE n/ABC") == .forget(SecretKey(.gpg, "n/ABC")))
        #expect(pinentry.handle("CLEARPASSPHRASE") == .reply(["ERR 83886360 IPC parameter error <Pinentry>"]))
        #expect(pinentry.handle("GETINFO flavor") == .reply(["D elabrava", "OK"]))
        #expect(pinentry.handle("GETINFO version") == .reply(["D 1.2.3", "OK"]))
        #expect(pinentry.handle("GETINFO pid") == .reply(["D 42", "OK"]))
        #expect(pinentry.handle("GETINFO ttyinfo") == .reply(["D - - - - 501/20 -", "OK"]))
        #expect(pinentry.handle("GETINFO nope") == .reply(["ERR 83886360 IPC parameter error <Pinentry>"]))
        #expect(pinentry.handle("FOO") == .reply(["ERR 536871187 Unknown IPC command <User defined source 1>"]))
        #expect(pinentry.handle("OPTION no-such-option=1") == .reply(["OK"]))
        #expect(pinentry.handle("bye") == .end(["OK closing connection"]))
    }

    @Test func labelsLoseTheirAcceleratorsAndDefaultsFillIn() throws {
        var pinentry = pinentry()
        let (request, _) = try #require(
            ask(
                &pinentry,
                ["OPTION default-ok=_Aceptar", "OPTION default-cancel=_Cancelar", "OPTION default-prompt=PIN:", "GETPIN"]))
        #expect(request.ok == "Aceptar")
        #expect(request.cancel == "Cancelar")
        #expect(request.prompt == "PIN:")
        #expect(Pinentry.label("a__b_c") == "a_bc")
    }

    @Test func resetClearsTheTextsButKeepsTheOptions() throws {
        var pinentry = pinentry()
        let (request, _) = try #require(ask(&pinentry, ["OPTION ttyname=/dev/ttys009", "SETDESC Old", "RESET", "GETPIN"]))
        #expect(request.description.isEmpty)
        #expect(request.tty == "/dev/ttys009")
    }

    @Test func aLongSecretGoesInLinesOfAtMostAThousandBytes() {
        let lines = Pinentry.dataLines(Data(String(repeating: "a", count: 1500).utf8))
        #expect(lines.count == 2)
        #expect(lines.allSatisfy { $0.utf8.count <= Pinentry.lineLength && $0.hasPrefix("D ") })
        #expect(lines.map { $0.dropFirst(2) }.joined() == String(repeating: "a", count: 1500))
        // A letter of several bytes is never cut between two lines.
        let persian = String(repeating: "ب", count: 700)
        let split = Pinentry.dataLines(Data(persian.utf8))
        #expect(split.allSatisfy { $0.utf8.count <= Pinentry.lineLength })
        #expect(split.map { $0.dropFirst(2) }.joined() == persian)
    }

    @Test func aTimeoutOfTheAgentBecomesTheRequestsTime() throws {
        var pinentry = pinentry()
        let (request, _) = try #require(ask(&pinentry, ["SETTIMEOUT 30", "GETPIN"]))
        #expect(request.timeoutMilliseconds == 30_000)
        var forever = self.pinentry()
        let (none, _) = try #require(ask(&forever, ["GETPIN"]))
        #expect(none.timeoutMilliseconds == SecretRequest.timeouts.upperBound)
    }
}
