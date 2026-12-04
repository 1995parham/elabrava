import AppKit
import ElabravaCore

/// `[tmux] tabs` (`TmuxTabs`): at launch a tab for each session of tmux's
/// default server, and ⌘T asks which session to open.
extension ElabravaApp {
    static let noTmux = "[tmux] tabs is on, but tmux was not found in PATH, /opt/homebrew/bin, /usr/local/bin or /usr/bin."

    /// tmux, when `[tmux] tabs` is on and tmux is there.
    private var tmuxForTabs: String? {
        guard live?.settings.tmuxTabs.enabled == true else { return nil }
        return TmuxTabs.program(environment: ProcessInfo.processInfo.environment)
    }

    /// A window with a tab for each running session, or for `[tmux]
    /// session` when none runs; the tab of that session, else the first,
    /// is the one to show. Nil when the tabs are off or there is no tmux.
    func openTmuxSessions() -> NSWindow? {
        guard let tmux = tmuxForTabs, let options = live?.settings.tmuxTabs else { return nil }
        let running = TmuxTabs.sessions(tmux: tmux, environment: ProcessInfo.processInfo.environment)
        var opened: [NSWindow] = []
        for name in running.isEmpty ? [options.session] : running {
            let command = TmuxTabs.command(tmux: tmux, session: name)
            guard let (_, window, _) = terminals.open(command: command, beside: opened.last) else { continue }
            window.title = name
            if opened.isEmpty, let frame = session?.lastFrame() { window.setFrame(frame, display: false) }
            opened.append(window)
        }
        return opened.first { $0.title == options.session } ?? opened.first
    }

    /// ⌘T with `[tmux] tabs`: a sheet asks for a session's name, and the
    /// new tab attaches to it, or makes it when it does not run; an empty
    /// name lets tmux name a new one. "Shell Tab" opens the shell as ⌘T
    /// does without tmux. False, with nothing done, when the tabs are off.
    func askForTmuxSession(beside front: NSWindow?) -> Bool {
        guard let tmux = tmuxForTabs else { return false }
        let alert = Self.tmuxSessionAlert(
            running: TmuxTabs.sessions(tmux: tmux, environment: ProcessInfo.processInfo.environment))
        let field = alert.accessoryView as? NSTextField
        let answer = { [weak self] (response: NSApplication.ModalResponse) in
            guard let self else { return }
            switch response {
            case .alertFirstButtonReturn:
                let name = field?.stringValue.trimmingCharacters(in: .whitespaces) ?? ""
                let command = TmuxTabs.command(tmux: tmux, session: name)
                guard let (_, window, _) = terminals.open(command: command, beside: front) else { return }
                window.title = name.isEmpty ? "tmux" : name
                window.makeKeyAndOrderFront(nil)
            case .alertThirdButtonReturn:
                openShellTab(beside: front)
            default:
                break
            }
        }
        if let front {
            alert.beginSheetModal(for: front, completionHandler: answer)
        } else {
            answer(alert.runModal())
        }
        return true
    }

    /// The question of ⌘T: the running sessions in its text, a field for
    /// the name, then Open (Return), Cancel (Escape) and Shell Tab.
    static func tmuxSessionAlert(running: [String]) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Open a tmux Session"
        alert.informativeText =
            (running.isEmpty ? "No session runs." : "Running: \(running.joined(separator: ", ")).")
            + " A running session is attached; another name makes a new one, and an empty name lets tmux name it."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "Session name"
        alert.accessoryView = field
        alert.addButton(withTitle: "Open")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Shell Tab")
        alert.layout()
        alert.window.initialFirstResponder = field
        return alert
    }
}
