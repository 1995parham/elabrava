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
                    guard let self, let view = showSecretTab(tab) else { return done(.canceled) }
                    view.askSecret(request, offersSave: offersSave, done: done)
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
    /// it is nil or closed; its view.
    private func showSecretTab(_ tab: Int?) -> TerminalView? {
        let window: NSWindow
        let view: TerminalView
        if let tab, let found = terminals.window(ofTab: tab), let tabView = terminals.view(ofTab: tab) {
            window = found
            view = tabView
        } else {
            guard let (_, opened, openedView) = terminals.open() else { return nil }
            window = opened
            view = openedView
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        return view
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
        Task {
            switch action {
            case .fill(let name):
                guard let secret = await secretBroker.saved(.fill(name)) else { return }
                view.typeSecret(secret)
            case .save(let name, let secret):
                _ = await secretBroker.saveFill(secret, name: name)
                fillPassword(in: view)
            case .remove(let name):
                _ = await secretBroker.deleteFill(name)
                fillPassword(in: view)
            case .close:
                break
            }
        }
    }
}
