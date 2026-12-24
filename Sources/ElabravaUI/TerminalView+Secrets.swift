import AppKit
import ElabravaCore

/// The secret panel and Fill Password over a terminal
/// (`docs/specs/secrets.md`). One panel shows at a time; a second request
/// for the tab waits for the first.
struct SecretPanelState {
    /// The requests that wait for the panel, in order.
    var waiting: [(request: SecretRequest, offersSave: Bool, done: (SecretBroker.PanelResult) -> Void)] = []
}

extension TerminalView {
    /// The open secret panel; nil when there is none.
    var secretPanel: SecretPanel? { subviews.lazy.compactMap { $0 as? SecretPanel }.first }
    /// The open Fill Password panel; nil when there is none.
    var fillPanel: FillPanel? { subviews.lazy.compactMap { $0 as? FillPanel }.first }

    /// Asks the person, in the panel over this tab; `done` gets the answer.
    /// A request while a panel shows waits for it.
    func askSecret(_ request: SecretRequest, offersSave: Bool, done: @escaping (SecretBroker.PanelResult) -> Void) {
        guard secretPanel == nil else {
            secrets.waiting.append((request, offersSave, done))
            return
        }
        fillPanel?.removeFromSuperview()
        let panel = SecretPanel(request: request, offersSave: offersSave, settings: settings)
        panel.onDone = { [weak self, weak panel] result in
            done(result)
            guard let self, let panel else { return }
            closePanel(panel)
            guard !secrets.waiting.isEmpty else { return }
            let next = secrets.waiting.removeFirst()
            askSecret(next.request, offersSave: next.offersSave, done: next.done)
        }
        addSubview(panel)
        placeSecretPanels()
        window?.makeFirstResponder(panel.firstField)
    }

    /// Ends every panel and every waiting request as canceled: the tab closes.
    func cancelSecrets() {
        let waiting = secrets.waiting
        secrets.waiting = []
        secretPanel?.finish(.canceled)
        for request in waiting { request.done(.canceled) }
        fillPanel.map(closePanel)
    }

    /// Edit › Fill Password over this tab: the app reads the items and
    /// does what the panel asks (`ElabravaApp+Secrets`).
    @objc func fillPassword(_ sender: Any?) { onFillPassword?(self) }

    /// Opens the Fill Password panel with `items`; `action` does each pick.
    func showFillPanel(_ items: [SecretItem], action: @escaping (FillPanel.Action) -> Void) {
        guard secretPanel == nil else { return }
        fillPanel.map(closePanel)
        let panel = FillPanel(items: items, target: fillTarget(), settings: settings)
        panel.onAction = { [weak self, weak panel] picked in
            guard let self, let panel else { return }
            if case .close = picked { closePanel(panel) }
            action(picked)
        }
        panel.onResize = { [weak self] in self?.placeSecretPanels() }
        addSubview(panel)
        placeSecretPanels()
        window?.makeFirstResponder(panel.firstField)
    }

    /// Types a filled password and Return into this tab only: never to
    /// the other tabs of a broadcast, never as a paste. Only while `panel`,
    /// where it was picked, is open, and only into the program it was
    /// picked for (`FillTarget`); else nothing is typed and the panel says so.
    func typeSecret(_ secret: String, from panel: FillPanel) {
        guard fillPanel === panel else { return }
        let now = fillTarget()
        guard panel.target.takesSecret(now: now) else { return panel.targetChanged(to: now) }
        closePanel(panel)
        send(Data((secret + "\r").utf8))
    }

    /// What a filled password would reach now.
    private func fillTarget() -> FillTarget {
        checkPasswordPrompt()
        return FillTarget(prompt: passwordPrompt, group: pty?.foregroundGroup)
    }

    func closePanel(_ panel: GlassPanel) {
        let focused = window?.firstResponder.map { ($0 as? NSView)?.isDescendant(of: panel) == true } ?? false
        panel.removeFromSuperview()
        if focused || window?.firstResponder === window { window?.makeFirstResponder(self) }
        needsDisplay = true
    }

    /// The panels' place: the top middle, below the title bar and the tab bar.
    func placeSecretPanels() {
        let margin: CGFloat = 8
        for panel in subviews.compactMap({ $0 is SecretPanel || $0 is FillPanel ? $0 as? GlassPanel : nil }) {
            let width = min(panel.frame.width, max(bounds.width - 2 * margin, 0))
            panel.frame = NSRect(
                x: (bounds.width - width) / 2, y: titlebarHeight + margin, width: width, height: panel.frame.height)
        }
    }
}
