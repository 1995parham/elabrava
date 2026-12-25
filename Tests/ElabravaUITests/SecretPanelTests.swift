import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// The secret panel, Fill Password and the control socket's `secret` in
/// windows that are never ordered in (`docs/specs/secrets.md`, tests 10
/// and 11). The tabs run `cat`, and the bytes they would get go to a
/// recorder; nothing reads the person's keychain.
@MainActor @Suite struct SecretPanelTests {
    init() {
        _ = NSApplication.shared
        TerminalFonts.register()
    }

    private final class Recorder {
        var typed: [Int: String] = [:]
    }

    private func terminals(_ recorder: Recorder) -> Terminals {
        let terminals = Terminals()
        terminals.orderIn = { _, _ in }
        terminals.makeWindow = { [broadcaster = terminals.broadcaster] id, command, _ in
            var settings = Settings.standard
            settings.shell = "/bin/sh"
            let view = TerminalView(settings: settings, environment: [:], command: command ?? "exec cat")
            let window = TerminalWindow(
                contentRect: NSRect(x: 40, y: 400, width: 600, height: 400), styleMask: [.titled, .closable, .resizable],
                backing: .buffered, defer: true)
            window.tabbingIdentifier = TerminalWindow.tabbing
            window.contentView = view
            window.broadcaster = broadcaster
            view.broadcaster = broadcaster
            view.typedOutput = { recorder.typed[id, default: ""] += String(decoding: $0, as: UTF8.self) }
            return (window, view)
        }
        return terminals
    }

    private func request(_ kind: SecretRequest.Kind = .pin) -> SecretRequest {
        var request = SecretRequest(kind: kind)
        request.description = "Please enter the passphrase"
        request.key = SecretKey(.gpg, "n/ABC")
        request.save = true
        return request
    }

    @Test func thePanelGivesTheSecretAndClearsItsField() throws {
        let recorder = Recorder()
        let terminals = terminals(recorder)
        let (_, window, view) = try #require(terminals.open())
        defer { window.close() }
        var results: [SecretBroker.PanelResult] = []
        view.askSecret(request(), offersSave: true) { results.append($0) }
        let panel = try #require(view.secretPanel)
        // The box is off each time the panel opens.
        #expect(panel.saveBox.state == .off)
        #expect(panel.saveBox.superview != nil)
        panel.field.stringValue = "hunter2"
        panel.saveBox.state = .on
        panel.ok(nil)
        #expect(results == [.secret("hunter2", save: true)])
        #expect(panel.field.stringValue.isEmpty)
        #expect(view.secretPanel == nil)
        // Nothing went to the program.
        #expect(recorder.typed.isEmpty)
    }

    /// The keys of what the person typed when the panel opened answer
    /// nothing and go into no field, until they pause.
    @Test func keysTypedWhenThePanelOpensAreDropped() throws {
        let recorder = Recorder()
        let terminals = terminals(recorder)
        let (_, window, view) = try #require(terminals.open())
        defer { window.close() }
        func key(_ code: UInt16, _ text: String) throws -> NSEvent {
            try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                    context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
        }
        var results: [SecretBroker.PanelResult] = []
        view.askSecret(request(.confirm), offersSave: false) { results.append($0) }
        var panel = try #require(view.secretPanel)
        #expect(!panel.ready && window.firstResponder === panel)
        panel.keyDown(with: try key(36, "\r"))
        #expect(panel.performKeyEquivalent(with: try key(36, "\r")))
        #expect(panel.performKeyEquivalent(with: try key(53, "\u{1b}")))
        #expect(results.isEmpty && view.secretPanel === panel)
        panel.takeKeys()
        panel.keyDown(with: try key(36, "\r"))
        #expect(results == [.confirmed(true)])

        view.askSecret(request(), offersSave: false) { results.append($0) }
        panel = try #require(view.secretPanel)
        panel.keyDown(with: try key(0, "a"))
        #expect(!panel.field.isEnabled && panel.field.stringValue.isEmpty)
        panel.takeKeys()
        #expect(panel.field.isEnabled && panel.field.currentEditor() != nil)
        #expect(recorder.typed.isEmpty)
        view.cancelSecrets()
    }

    @Test func thePanelSaysWhoAsks() throws {
        let terminals = terminals(Recorder())
        let (_, window, view) = try #require(terminals.open())
        defer { window.close() }
        view.askSecret(request(), offersSave: false) { _ in }
        // Not known: no line.
        #expect(try #require(view.secretPanel).asker.superview == nil)
        view.cancelSecrets()

        var asked = request()
        asked.asker = SecretAsker(steps: [
            .init(pid: 10, name: "zsh", path: "/bin/zsh"), .init(pid: 11, name: "git", path: "/usr/bin/git"),
            .init(pid: 12, name: "gpg", path: nil),
        ])
        view.askSecret(asked, offersSave: false) { _ in }
        let panel = try #require(view.secretPanel)
        #expect(panel.asker.superview != nil)
        #expect(panel.asker.stringValue == "Asked by git › gpg")
        #expect(panel.asker.toolTip == "10  /bin/zsh\n11  /usr/bin/git\n12  gpg")
        #expect(panel.frame.width == SecretPanel.width)
        view.cancelSecrets()
    }

    @Test func noBoxWhenSavingIsNotOffered() throws {
        let terminals = terminals(Recorder())
        let (_, window, view) = try #require(terminals.open())
        defer { window.close() }
        var results: [SecretBroker.PanelResult] = []
        view.askSecret(request(), offersSave: false) { results.append($0) }
        let panel = try #require(view.secretPanel)
        #expect(panel.saveBox.superview == nil)
        panel.field.stringValue = "x"
        panel.saveBox.state = .on
        panel.ok(nil)
        #expect(results == [.secret("x", save: false)])
    }

    @Test func aNewSecretMustBeTypedTwiceTheSame() throws {
        let terminals = terminals(Recorder())
        let (_, window, view) = try #require(terminals.open())
        defer { window.close() }
        var fresh = request()
        fresh.repeatPrompt = "Repeat:"
        var results: [SecretBroker.PanelResult] = []
        view.askSecret(fresh, offersSave: false) { results.append($0) }
        let panel = try #require(view.secretPanel)
        panel.field.stringValue = "one"
        panel.repeatField.stringValue = "two"
        panel.ok(nil)
        #expect(results.isEmpty)
        #expect(!panel.problem.isHidden)
        panel.repeatField.stringValue = "one"
        panel.ok(nil)
        #expect(results == [.secret("one", save: false)])
    }

    @Test func escapeCancelsAndTheThirdButtonSaysNo() throws {
        let terminals = terminals(Recorder())
        let (_, window, view) = try #require(terminals.open())
        defer { window.close() }
        var results: [SecretBroker.PanelResult] = []
        view.askSecret(request(), offersSave: false) { results.append($0) }
        let pin = try #require(view.secretPanel)
        #expect(pin.control(pin.field, textView: NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        var confirm = request(.confirm)
        confirm.notOK = "No"
        view.askSecret(confirm, offersSave: false) { results.append($0) }
        try #require(view.secretPanel).notOK(nil)
        view.askSecret(request(.message), offersSave: false) { results.append($0) }
        try #require(view.secretPanel).ok(nil)
        #expect(results == [.canceled, .confirmed(false), .done])
    }

    @Test func aSecondRequestWaitsForTheFirstAndAClosedTabCancelsBoth() throws {
        let terminals = terminals(Recorder())
        let (_, window, view) = try #require(terminals.open())
        defer { window.close() }
        var results: [String] = []
        view.askSecret(request(), offersSave: false) { results.append("first \($0)") }
        let first = try #require(view.secretPanel)
        view.askSecret(request(.message), offersSave: false) { results.append("second \($0)") }
        #expect(view.secretPanel === first)
        first.field.stringValue = "a"
        first.ok(nil)
        let second = try #require(view.secretPanel)
        #expect(second !== first)
        view.askSecret(request(), offersSave: false) { results.append("third \($0)") }
        view.cancelSecrets()
        #expect(results == ["first secret(\"a\", save: false)", "second canceled", "third canceled"])
        #expect(view.secretPanel == nil)
    }

    @Test func aRequestsTimeEndsThePanel() async throws {
        let terminals = terminals(Recorder())
        let (_, window, view) = try #require(terminals.open())
        defer { window.close() }
        var quick = request()
        quick.timeoutMilliseconds = SecretRequest.timeouts.lowerBound
        var results: [SecretBroker.PanelResult] = []
        view.askSecret(quick, offersSave: false) { results.append($0) }
        let deadline = Date.now.addingTimeInterval(30)
        while results.isEmpty, Date.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
        #expect(results == [.timeout])
        #expect(view.secretPanel == nil)
    }

    @Test func aTabIsFoundByItsPtysTTY() async throws {
        let terminals = terminals(Recorder())
        let (id, window, view) = try #require(terminals.open())
        defer { window.close() }
        let tty = try #require(view.pty?.terminalName)
        #expect(terminals.tab(ofTTY: tty) == id)
        #expect(terminals.tab(ofTTY: "/dev/no-such-tty") == nil)
    }

    @Test func theSocketsSecretGoesToTheAppAndBack() throws {
        let terminals = terminals(Recorder())
        var asked: [SecretRequest] = []
        terminals.onSecret = { request, reply in
            asked.append(request)
            reply(.success(.secret("pw", fromStore: false)))
        }
        terminals.onForget = { _, reply in reply(true) }
        var answers: [Control.Response] = []
        let secret = try Control.parse(#"{"id":1,"method":"secret","params":{"tab":99,"description":"d"}}"#).get()
        terminals.handle(secret) { answers.append($0) }
        let forget = try Control.parse(#"{"id":2,"method":"forget","params":{"key":"gpg:n/ABC"}}"#).get()
        terminals.handle(forget) { answers.append($0) }
        // A tab that does not exist is no refusal: the app asks in front.
        #expect(asked.map(\.description) == ["d"])
        #expect(try answers[0].outcome.get() == ["secret": "pw", "from_store": false])
        #expect(try answers[1].outcome.get() == ["forgotten": true])
    }

    @Test func aFilledPasswordGoesToItsOwnTabOnlyWithAReturn() throws {
        let recorder = Recorder()
        let terminals = terminals(recorder)
        let first = try #require(terminals.open())
        let second = try #require(terminals.open(beside: first.window))
        defer {
            first.window.close()
            second.window.close()
        }
        terminals.broadcaster.toggle(first.window)
        #expect(terminals.broadcaster.broadcasts(in: first.window))
        first.view.showFillPanel([SecretItem(account: .fill("web1"), name: "web1", modified: .now)]) { _ in }
        #expect(first.view.fillPanel != nil)
        first.view.typeSecret("s3cret", from: try #require(first.view.fillPanel))
        #expect(recorder.typed[first.id] == "s3cret\r")
        #expect(recorder.typed[second.id] == nil)
        #expect(first.view.fillPanel == nil)
    }

    @Test func theFillPanelSavesOnlyATwiceTypedPasswordWithAName() throws {
        let terminals = terminals(Recorder())
        let (_, window, view) = try #require(terminals.open())
        defer { window.close() }
        var actions: [FillPanel.Action] = []
        view.showFillPanel([]) { actions.append($0) }
        let panel = try #require(view.fillPanel)
        // With no item, the panel starts with the form for a new one.
        #expect(panel.adding)
        panel.nameField.stringValue = "web1 sudo"
        panel.field.stringValue = "pw"
        panel.repeatField.stringValue = "other"
        panel.save(nil)
        #expect(actions.isEmpty)
        panel.repeatField.stringValue = "pw"
        panel.save(nil)
        #expect(actions == [.save(name: "web1 sudo", secret: "pw")])
        #expect(panel.field.stringValue.isEmpty)
    }

    @Test func fillPasswordIsInTheEditMenuWithOptionCommandF() throws {
        let menu = ElabravaApp.menu()
        let items = menu.items.compactMap(\.submenu).flatMap(\.items)
        let fill = try #require(items.first { $0.action == #selector(TerminalView.fillPassword(_:)) })
        #expect(fill.keyEquivalent == "f")
        #expect(fill.keyEquivalentModifierMask == [.command, .option])
        // No other item has ⌥⌘F.
        #expect(items.filter { $0.keyEquivalent == "f" && $0.keyEquivalentModifierMask == [.command, .option] }.count == 1)
    }

    private let web1 = SecretItem(account: .fill("web1"), name: "web1", modified: .now)

    @Test func nothingIsTypedWhenThePromptOrThePanelIsGone() throws {
        let recorder = Recorder()
        let terminals = terminals(recorder)
        let (id, window, view) = try #require(terminals.open())
        defer { window.close() }
        // The panel opened at a prompt; `cat` shows none now.
        let panel = FillPanel(items: [web1], target: FillTarget(prompt: true, group: nil), settings: .standard)
        view.addSubview(panel)
        view.typeSecret("s3cret", from: panel)
        #expect(recorder.typed[id] == nil)
        #expect(view.fillPanel === panel)
        #expect(!panel.problem.isHidden)
        #expect(!panel.target.prompt)
        // Closed while the person proved who they are.
        view.closePanel(panel)
        view.typeSecret("s3cret", from: panel)
        #expect(recorder.typed[id] == nil)
    }

    @Test func aSavedPasswordIsReplacedOnlyWhenThePersonSaysSo() throws {
        var actions: [FillPanel.Action] = []
        let panel = FillPanel(items: [web1], target: FillTarget(prompt: true, group: nil), settings: .standard)
        panel.onAction = { actions.append($0) }
        panel.add(nil)
        panel.nameField.stringValue = "web1"
        panel.field.stringValue = "new"
        panel.repeatField.stringValue = "new"
        // Return, twice.
        panel.save(nil)
        panel.save(nil)
        #expect(actions.isEmpty)
        #expect(panel.saveButton.title == "Replace")
        #expect(panel.saveButton.keyEquivalent.isEmpty)
        // Another name saves.
        panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: panel.nameField))
        #expect(panel.saveButton.title == "Save")
        panel.save(nil)
        panel.saveButton.performClick(nil)
        #expect(actions == [.save(name: "web1", secret: "new")])
    }

    @Test func removeAsksFirst() {
        var actions: [FillPanel.Action] = []
        let panel = FillPanel(items: [web1], target: FillTarget(prompt: true, group: nil), settings: .standard)
        panel.onAction = { actions.append($0) }
        panel.remove(nil)
        #expect(panel.removing == "web1")
        panel.cancelOperation(nil)
        #expect(panel.removing == nil)
        #expect(actions.isEmpty)
        panel.remove(nil)
        panel.confirmRemove(nil)
        #expect(actions == [.remove("web1")])
    }
}
