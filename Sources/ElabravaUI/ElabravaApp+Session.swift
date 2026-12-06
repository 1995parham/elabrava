import AppKit
import ElabravaCore

/// The session across launches and ⇧⌘T, through `SessionKeeper`.
extension ElabravaApp: NSMenuItemValidation {
    /// From `applicationDidFinishLaunching`: the keeper of the session in
    /// the state folder, which `-ApplePersistenceIgnoreState YES` on the
    /// command line (not in the global defaults) without `ELABRAVA_STATE`
    /// leaves without a file; closed tabs go to it.
    func startSession(environment: [String: String], terminals: Terminals) -> SessionKeeper {
        let ignores = Session.ignoresPersistence(arguments: ProcessInfo.processInfo.arguments)
        let keeper = SessionKeeper(url: Session.url(environment: environment, ignoresPersistence: ignores), terminals: terminals)
        terminals.onClosing = { [weak keeper] window, view in keeper?.closing(window, view: view) }
        keeper.quitOnTerminate()
        return keeper
    }

    /// ⇧⌘T: reopens the tab closed last.
    @objc func reopenClosedTab(_ sender: Any?) {
        session?.reopen()
    }

    public func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(reopenClosedTab(_:)): session?.closed.isEmpty == false
        case #selector(toggleSecureKeyboardEntry(_:)): validateSecureKeyboardEntry(item)
        case #selector(installClaudeCodePlugin(_:)): claudePlugin.validate(item)
        default: true
        }
    }
}
