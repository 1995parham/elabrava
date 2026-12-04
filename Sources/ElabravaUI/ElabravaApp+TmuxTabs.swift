import AppKit
import ElabravaCore

/// `[tmux] tabs` (`TmuxTabs`): at launch a tab for each session of tmux's
/// default server, and ⌘T lists the sessions, tmuxp's layouts and ssh's
/// hosts to open one of them in a new tab (`TmuxPicker`).
extension ElabravaApp {
    static let noTmux = "[tmux] tabs is on, but tmux was not found in PATH, /opt/homebrew/bin, /usr/local/bin or /usr/bin."
    static let tmuxPickerPlaceholder = "Open a session, a tmuxp layout or an ssh host"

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

    /// ⌘T with `[tmux] tabs`: the command palette's view over the tab in
    /// front lists the running sessions, tmuxp's layouts (when tmuxp is
    /// there), ssh's hosts and a plain shell; the line picked opens in a new
    /// tab beside it. With no window, the session tabs open as at launch.
    /// False, with nothing done, when the tabs are off or there is no tmux.
    func pickTmuxTab(beside front: NSWindow?) -> Bool {
        guard let tmux = tmuxForTabs, let options = live?.settings.tmuxTabs else { return false }
        guard let front, let view = terminals.view(of: front) else {
            guard let window = openTmuxSessions() else { return false }
            window.makeKeyAndOrderFront(nil)
            return true
        }
        let environment = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let tmuxp = TmuxTabs.program("tmuxp", environment: environment)
        let layouts = tmuxp == nil ? [] : TmuxLayouts.find(environment: environment, home: home)
        let items = TmuxPicker.items(
            sessions: TmuxTabs.sessions(tmux: tmux, environment: environment), layouts: layouts,
            hosts: SSHHosts.read(home: home))
        front.makeKeyAndOrderFront(nil)
        view.closePalette()
        view.showPalette(
            items: items, recent: tmuxPicks.ids, focus: true, placeholder: Self.tmuxPickerPlaceholder,
            rank: TmuxPicker.rank
        ) { [weak self, weak front] item in
            guard let self, let target = TmuxPicker.target(item.id) else { return }
            tmuxPicks.use(item.id)
            let opener = TmuxOpener(tmux: tmux, tmuxp: tmuxp, layouts: layouts, session: options.session)
            guard let (command, title) = opener.tab(for: target) else { return openShellTab(beside: front) }
            guard let (_, window, _) = terminals.open(command: command, beside: front) else { return }
            window.title = title
            window.makeKeyAndOrderFront(nil)
        }
        return true
    }
}

/// The command and the first title of a tab for a line of ⌘T's tmux list.
struct TmuxOpener {
    let tmux: String
    let tmuxp: String?
    let layouts: [TmuxLayouts.Layout]
    /// `[tmux] session`: the session ssh attaches to on a host.
    let session: String

    /// Nil for the shell, which opens as ⌘T does without tmux, and for a
    /// layout that is gone or with no tmuxp.
    func tab(for target: TmuxPicker.Target) -> (command: String, title: String)? {
        switch target {
        case .shell:
            return nil
        case .session(let name):
            return (TmuxTabs.command(tmux: tmux, session: name), name)
        case .layout(let path):
            guard let tmuxp, let layout = layouts.first(where: { $0.path == path }) else { return nil }
            return (TmuxLayouts.command(tmux: tmux, tmuxp: tmuxp, layout: layout), layout.session ?? layout.name)
        case .host(let host):
            return (SSHHosts.command(host: host, session: session), host)
        }
    }
}
