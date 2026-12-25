import AppKit
import ElabravaCore

/// The control socket's `secret` and `forget`, and Edit › Fill Password
/// (`docs/specs/secrets.md`): the tab that asks, the panel over it, and the
/// broker between them and the login keychain.
extension ElabravaApp {
    /// A helper program of the bundle (`Contents/Resources/bin/<name>`);
    /// nil outside a bundle, as in `swift run`.
    static func helper(_ name: String) -> String? {
        guard let path = Bundle.main.resourceURL?.appending(path: "bin/\(name)").path,
            FileManager.default.isExecutableFile(atPath: path)
        else { return nil }
        return path
    }

    func startSecrets() {
        terminals.onSecret = { [weak self] request, reply in
            guard let self else { return reply(.success(.canceled)) }
            answerSecret(request, reply: reply)
        }
        terminals.onForget = { [weak self] key, reply in
            guard let self else { return reply(false) }
            Task { reply(await self.secretBroker.forget(key)) }
        }
    }

    private func answerSecret(
        _ request: SecretRequest, reply: @escaping (Result<SecretRequest.Answer, Control.Failure>) -> Void
    ) {
        secretBroker.keychain = live?.settings.secrets.keychain ?? false
        secretTab(of: request) { [weak self] tab in
            guard let self else { return reply(.success(.canceled)) }
            Task {
                let answer = await self.secretBroker.answer(request) { [weak self] request, offersSave, done in
                    guard let self, let (shown, view) = showSecretTab(tab) else { return done(.canceled) }
                    let called = callPerson(request, tab: shown)
                    view.askSecret(request, offersSave: offersSave) { result in
                        called.end()
                        done(result)
                    }
                }
                reply(answer)
            }
        }
    }

    /// The tab of a request (`docs/specs/secrets.md`, "The control
    /// socket's `secret`"): the pty of its tty, a tmux pane's tty, its
    /// `tab`, the tab in front; nil: a new window.
    private func secretTab(of request: SecretRequest, then: @escaping @MainActor (Int?) -> Void) {
        let fallback = { [weak self] () -> Int? in
            guard let self else { return nil }
            if let tab = request.tab, terminals.view(ofTab: tab) != nil { return tab }
            guard let front = terminals.frontWindow else { return nil }
            return terminals.tabs.first { $0.window === front }?.id
        }
        guard let tty = request.tty else { return then(fallback()) }
        if let tab = terminals.tab(ofTTY: tty) { return then(tab) }
        let environment = ProcessInfo.processInfo.environment
        guard let tmux = TmuxTabs.program(environment: environment) else { return then(fallback()) }
        TmuxTabs.ask({ TmuxTabs.pane(ofTTY: tty, tmux: tmux, environment: environment) }) { [weak self] pane in
            guard let self, let pane else { return then(fallback()) }
            tab(ofPane: pane) { then($0 ?? fallback()) }
        }
    }

    /// Shows tab `tab` in front, with the app active, or a new window when
    /// it is nil or closed; the tab shown and its view.
    private func showSecretTab(_ tab: Int?) -> (Int, TerminalView)? {
        let shown: Int
        let window: NSWindow
        let view: TerminalView
        if let tab, let found = terminals.window(ofTab: tab), let tabView = terminals.view(ofTab: tab) {
            (shown, window, view) = (tab, found, tabView)
        } else {
            guard let opened = terminals.open() else { return nil }
            (shown, window, view) = opened
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        return (shown, view)
    }

    /// A request for a password while the app stays behind: macOS may keep
    /// the app in front where it is (cooperative activation), so the panel
    /// waits unseen. When the app is still not active a moment after the
    /// request, the Dock icon bounces until the app comes forward, and a
    /// notification (with `[notifications] desktop`) shows the tab on a
    /// click. Both go when the panel ends.
    private func callPerson(_ request: SecretRequest, tab: Int) -> SecretCall {
        let call = SecretCall(notifier: notifier)
        let desktop = live?.settings.desktopNotifications ?? false
        Task { @MainActor [weak call] in
            try? await Task.sleep(for: .milliseconds(500))
            guard let call, !call.ended, !NSApp.isActive else { return }
            call.bounce = NSApp.requestUserAttention(.criticalRequest)
            guard desktop else { return }
            let lines = [request.description, request.prompt].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            call.notice = "secret-\(UUID().uuidString)"
            notifier.show(
                title: request.title.isEmpty ? "A password is asked for" : request.title,
                body: [
                    lines.first { !$0.isEmpty } ?? "Elabrava asks for a password.",
                    request.asker.map { "Asked by \($0.text)" },
                ].compactMap(\.self).joined(separator: "\n"),
                place: Agents.Place(tab: tab), identifier: call.notice)
        }
        return call
    }

    /// Edit › Fill Password over `view`.
    func fillPassword(in view: TerminalView) {
        secretBroker.keychain = live?.settings.secrets.keychain ?? false
        Task { [weak self, weak view] in
            guard let self, let view else { return }
            let items = await secretBroker.fillItems()
            view.showFillPanel(items) { [weak self, weak view] action in
                guard let self, let view else { return }
                fill(action, in: view)
            }
        }
    }

    private func fill(_ action: FillPanel.Action, in view: TerminalView) {
        let panel = view.fillPanel
        Task {
            switch action {
            case .fill(let name):
                guard let panel, let secret = await secretBroker.saved(.fill(name)) else { return }
                view.typeSecret(secret, from: panel)
            case .save(let name, let secret):
                guard await secretBroker.saveFill(secret, name: name) else {
                    panel?.say("The keychain did not save the password.")
                    return
                }
                fillPassword(in: view)
            case .remove(let name):
                guard await secretBroker.deleteFill(name) else {
                    panel?.say("The keychain did not remove the password.")
                    return
                }
                fillPassword(in: view)
            case .close:
                break
            }
        }
    }
}

/// The Dock bounce and the notification of one password request that came
/// while the app was behind (`ElabravaApp.callPerson`).
@MainActor
final class SecretCall {
    private let notifier: Notifier
    var bounce: Int?
    var notice: String?
    private(set) var ended = false

    init(notifier: Notifier) { self.notifier = notifier }

    /// The panel ended: the bounce stops and the notification goes.
    func end() {
        ended = true
        if let bounce { NSApp.cancelUserAttentionRequest(bounce) }
        if let notice { notifier.remove(notice) }
    }
}
