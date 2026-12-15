import AppKit
import ElabravaCore

/// Makes a tab's terminal view with the app's callbacks, and the window
/// it is a tab of. The app delegate makes one at launch; `Terminals`
/// (⌘T, ⌘N, the session, the control socket's `open`) and the quick
/// terminal use it.
@MainActor
struct TerminalFactory {
    weak var app: ElabravaApp?
    let live: LiveConfig
    /// The app's environment, which each tab's environment starts from.
    let environment: [String: String]
    let notices: Notices
    let folderGuard: FolderGuard
    let secure: SecureKeyboard
    /// The password prompt of a tmux pane, for a tab whose program in front
    /// is a tmux client.
    let paneModes: TmuxPaneModes
    /// Which tmux panes the clients show, for a pane's status notice.
    let paneSights: TmuxPaneSights

    /// The terminal of tab `tab`: `command` (nil: the shell) in `directory`,
    /// with `extra` added to its environment.
    func view(tab: Int, command: String?, directory: String?, extra: [String: String] = [:]) -> TerminalView {
        // The settings now: a change of the file reaches new tabs too.
        let settings = live.settings
        var environment = TmuxTabs.outside(environment).merging(extra) { $1 }
        if let control = app?.control {
            environment["ELABRAVA_SOCKET"] = control.path
            environment["ELABRAVA_TAB"] = String(tab)
        }
        environment = AskpassCommand.environment(
            environment, program: ElabravaApp.helper("elabrava-askpass"), enabled: settings.secrets.askpass)
        if settings.shellIntegration {
            environment = ShellIntegration.environment(
                environment, shell: settings.shell, folder: ElabravaApp.shellIntegration, sshTerminfo: settings.sshTerminfo,
                sshAgent: settings.tmuxTabs.sshAgent, command: command)
        }
        let view = TerminalView(settings: settings, environment: environment, command: command, directory: directory)
        view.onNotification = { [notices] title, body in
            notices.post(DesktopNotice(kind: .program, title: title, body: body, tab: tab))
        }
        // A click on a program status notice shows the tab and its pane;
        // a permission request's notice has Allow and Deny, and Always Allow
        // when the ask offers it.
        view.onAgentNotification = { [notices] title, body, pane, ask, offersAlways, state in
            notices.post(
                DesktopNotice(kind: DesktopNotice.Kind(state), title: title, body: body, tab: tab, pane: pane), ask: ask,
                offersAlways: offersAlways)
        }
        view.onAskEnded = { [notices] ask in notices.notifier.remove(ask: ask) }
        view.onDenial = { [weak view, folderGuard] in folderGuard.check(from: view?.window) }
        view.status.onChange = { [weak app] in
            app?.dock.refresh()
            if let app {
                ElabravaApp.showBlocked(in: app.terminals)
                app.agents.refresh()
            }
        }
        view.onFillPassword = { [weak app] view in app?.fillPassword(in: view) }
        view.secureManual = { [weak secure] in secure?.manual ?? false }
        view.hasKeys = { [weak secure, weak view] in view != nil && secure?.keyed === view }
        view.onPasswordPrompt = { [weak secure] in secure?.refresh() }
        view.tmuxPaneModes = { [paneModes] in paneModes.localModes(ofClient: $0) }
        view.paneSights = paneSights
        view.broadcaster = app?.terminals.broadcaster
        view.blocks.openAgent = { [weak app, weak view] launch in app?.openAgentTab(launch, beside: view?.window) }
        return view
    }

    /// A window with the terminal of tab `tab`, as a native tab.
    func window(tab: Int, command: String?, directory: String?, extra: [String: String] = [:]) -> (NSWindow, TerminalView) {
        let settings = live.settings
        let view = view(tab: tab, command: command, directory: directory, extra: extra)
        let window = TerminalWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.tabbingIdentifier = TerminalWindow.tabbing
        window.tabbingMode = .automatic
        window.titlebarAppearsTransparent = true
        window.title = "Elabrava"
        window.addNewWindowButton()
        window.broadcaster = app?.terminals.broadcaster
        window.apply(settings)
        window.setTerminal(view, settings: settings)
        window.center()
        if tab == 1 { window.setFrameAutosaveName("Elabrava") }
        view.onTitle = { [weak window] in window?.title = $0 }
        view.onTabIcon = { [weak window] in window?.showTabIcon($0, tooltip: $1) }
        window.terminal = view
        // The settings at the command's end: a change of the file reaches old tabs too.
        view.onCommandFinished = { [weak window, live, notices] finished in
            ElabravaApp.commandFinished(finished, tab: tab, in: window, settings: live.settings, notices: notices)
        }
        // The last tab of the last window to close quits the app.
        view.onExit = { [weak window] in window?.close() }
        window.makeFirstResponder(view)
        return (window, view)
    }
}
