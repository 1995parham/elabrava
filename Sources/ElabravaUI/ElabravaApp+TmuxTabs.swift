import AppKit
import ElabravaCore

/// `[tmux] tabs` (`TmuxTabs`): at launch a tab for each session of tmux's
/// default server, and ⌘T lists the sessions, tmuxp's layouts and ssh's
/// hosts to open one of them in a new tab (`TmuxPicker`). A session or a
/// host that has a tab already is shown in that tab, for ⌘T and for the
/// control socket's `session` alike.
extension ElabravaApp {
    static let noTmux = "[tmux] tabs is on, but tmux was not found in PATH, /opt/homebrew/bin, /usr/local/bin or /usr/bin."
    static let tmuxPickerPlaceholder = "Open a session, a tmuxp layout or an ssh host"

    /// What the tmux tabs need, read again each time: nil when `[tmux]
    /// tabs` is off or there is no tmux.
    private var tmuxTabs: TmuxTabsContext? {
        guard let options = live?.settings.tmuxTabs, options.enabled else { return nil }
        let environment = ProcessInfo.processInfo.environment
        guard let tmux = TmuxTabs.program(environment: environment) else { return nil }
        let tmuxp = TmuxTabs.program("tmuxp", environment: environment)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return TmuxTabsContext(
            tmux: tmux, tmuxp: tmuxp, options: options, environment: environment, home: home,
            layouts: tmuxp == nil
                ? []
                : TmuxLayouts.find(
                    environment: environment, home: home, host: options.hostLayout ? TmuxLayouts.hostName() : nil),
            starter: Self.tmuxStarter(tmux: tmux))
    }

    /// A window with a tab for each running session. When none runs, one
    /// tab for `[tmux] session`, which `[tmux] layout` makes when it is
    /// set (a banner says so when the layout or tmuxp is not there). The
    /// tab of that session, else the first, is the one to show. Nil when
    /// the tabs are off or there is no tmux.
    func openTmuxSessions() -> NSWindow? {
        guard let context = tmuxTabs else { return nil }
        let answer = TmuxTabs.sessions(tmux: context.tmux, environment: context.environment)
        let quick = live?.settings.quickTerminal
        let running = TmuxTabs.tabSessions(
            answer ?? [], quick: quick?.tmuxSession ?? "", main: context.options.session, perProject: quick?.perProject ?? false
        )
        var tabs = running.map {
            (command: TmuxTabs.command(tmux: context.tmux, session: $0, starter: context.starter), title: $0)
        }
        var problem: String?
        if running.isEmpty {
            let start = context.startTab()
            tabs = [start.tab]
            problem = start.problem
        }
        // The images of sessions that ended have nothing to come back to;
        // a tmux that did not answer says nothing of which ended.
        if let answer { tmuxImages.keep(only: Set(answer)) }
        var opened: [NSWindow] = []
        var shown: NSWindow?
        for tab in tabs {
            guard let (_, window, view) = terminals.open(command: tab.command, beside: opened.last) else { continue }
            keepImages(of: view, session: tab.title)
            view.showsSession(tab.title)
            view.give(title: tab.title)
            if opened.isEmpty, let frame = session?.lastFrame() { window.setFrame(frame, display: false) }
            opened.append(window)
            // The title may carry the colour's square: the name decides.
            if tab.title == context.options.session { shown = shown ?? window }
        }
        shown = shown ?? opened.first
        agents.wantPaneOptions()
        keepSSHAgent()
        if let problem { (shown as? TerminalWindow)?.showBanner(problem) }
        return shown
    }

    /// ⌘T with `[tmux] tabs`: the command palette's view over the tab in
    /// front lists the running sessions, tmuxp's layouts (when tmuxp is
    /// there), ssh's hosts and a plain shell; the line picked shows in its
    /// tab, or a new tab beside the tab in front. The list shows when tmux
    /// has named its sessions, asked off the main thread; the selected
    /// line's preview shows below it (`TmuxPickerPreview`). With no window,
    /// the session tabs open as at launch. False, with nothing done, when
    /// the tabs are off or there is no tmux.
    func pickTmuxTab(beside front: NSWindow?) -> Bool {
        guard let context = tmuxTabs else { return false }
        guard let front, terminals.view(of: front) != nil else {
            guard let window = openTmuxSessions() else { return false }
            window.makeKeyAndOrderFront(nil)
            return true
        }
        let (tmux, environment) = (context.tmux, context.environment)
        TmuxTabs.ask({ TmuxTabs.sessions(tmux: tmux, environment: environment) ?? [] }) {
            [weak self, weak front] sessions in
            guard let self, let front, let view = terminals.view(of: front) else { return }
            let style = TmuxPicker.Style(
                rules: context.options.picker, tabColors: live?.settings.tabColors.rules ?? [])
            let items = TmuxPicker.items(
                sessions: sessions, layouts: context.layouts, hosts: SSHHosts.read(home: context.home), style: style)
            front.makeKeyAndOrderFront(nil)
            view.closePalette()
            let palette = view.showPalette(
                items: items, recent: tmuxPicks.ids, focus: true, placeholder: Self.tmuxPickerPlaceholder,
                rank: TmuxPicker.rank
            ) { [weak self, weak front] item in
                guard let self, let target = TmuxPicker.target(item.id) else { return }
                tmuxPicks.use(item.id)
                showTmuxTab(target, context: context, beside: front) { [weak self, weak front] shown in
                    if shown == nil { self?.openShellTab(beside: front) }
                }
            }
            _ = TmuxPickerPreview(
                palette: palette,
                work: TmuxPickerPreview.work(
                    tmux: tmux, environment: environment, home: context.home, sessions: Set(sessions)))
        }
        return true
    }

    /// The control socket's `session`: the tab of a session, a layout's
    /// session or a host, shown, or opened beside the tab in front; `then`
    /// gets it when tmux has answered.
    func showTmuxSession(
        _ target: Control.SessionTarget, then: @escaping @MainActor (Result<(tab: Int, opened: Bool), Control.Failure>) -> Void
    ) {
        guard let context = tmuxTabs else {
            return then(.failure(Control.Failure(.badRequest, "[tmux] tabs is off, or tmux was not found.")))
        }
        let line: TmuxPicker.Target
        switch target {
        case .name(let name):
            line = .session(name.trimmingCharacters(in: .whitespaces))
        case .host(let host):
            line = .host(host)
        case .layout(let name):
            guard context.tmuxp != nil else { return then(.failure(Control.Failure(.badRequest, "tmuxp was not found."))) }
            guard let layout = context.layouts.first(where: { $0.name == name }) else {
                return then(.failure(Control.Failure(.badRequest, "There is no tmuxp layout \(name).")))
            }
            line = .layout(path: layout.path)
        }
        showTmuxTab(line, context: context, beside: terminals.frontWindow) { shown in
            guard let shown else { return then(.failure(Control.Failure(.badRequest, "Elabrava cannot open that tab."))) }
            then(.success(shown))
        }
    }

    /// The tab whose tmux client shows the session of `pane` on the
    /// default server: `status` from an agent's hook in that pane. tmux is
    /// asked off the main thread; `then` gets the tab, nil for none.
    func tab(ofPane pane: String, then: @escaping @MainActor (Int?) -> Void) {
        let environment = ProcessInfo.processInfo.environment
        guard let tmux = TmuxTabs.program(environment: environment) else { return then(nil) }
        TmuxTabs.ask({ () -> (session: String, clients: [Int32: TmuxTabs.Client])? in
            guard let session = TmuxTabs.session(ofPane: pane, tmux: tmux, environment: environment) else { return nil }
            return (session, TmuxTabs.clients(tmux: tmux, environment: environment) ?? [:])
        }) { [weak self] answer in
            guard let self, let (session, clients) = answer else { return then(nil) }
            then(terminals.tabs.first { $0.view.pid.flatMap { clients[$0]?.session } == session }?.id)
        }
    }

    /// What the palette's window lines do while `[tmux] tabs` is on: show
    /// the session's tab (opening one when none shows it), then make the
    /// window its session's current one. Nil while the tabs are off.
    func tmuxWindowShower() -> ((TmuxWindows.Window) -> Void)? {
        guard live?.settings.tmuxTabs.enabled == true,
            let tmux = TmuxTabs.program(environment: ProcessInfo.processInfo.environment)
        else { return nil }
        return { [weak self] window in
            self?.showTmuxSession(.name(window.session)) { shown in
                guard case .success = shown else { return }
                CommandPaletteController.run(
                    tmux, ["select-window", "-t", window.target], environment: ProcessInfo.processInfo.environment,
                    server: nil)
            }
        }
    }

    /// A new tab of `session` gets the session's images back before tmux
    /// draws, and its own images are kept from then on, saved two seconds
    /// after a change and when the app quits. A tab of a host is not kept:
    /// its session is on the host.
    private func keepImages(of view: TerminalView, session: String) {
        let replay = tmuxImages.replay(session: session)
        if !replay.isEmpty { view.replayImages(replay) }
        view.onOutputData = { [weak self] data in
            guard let self, tmuxImages.record(data, session: session), !tmuxImagesSaving else { return }
            tmuxImagesSaving = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                MainActor.assumeIsolated {
                    self?.tmuxImagesSaving = false
                    self?.tmuxImages.save()
                }
            }
        }
    }

    /// Shows the tab of `target`: the tab whose tmux client shows its
    /// session, or the ssh tab of its host; else opens a new tab beside
    /// `front`. `then` gets nil for the shell and for a layout that is
    /// gone. The clients are asked off the main thread.
    private func showTmuxTab(
        _ target: TmuxPicker.Target, context: TmuxTabsContext, beside front: NSWindow?,
        then: @escaping @MainActor ((tab: Int, opened: Bool)?) -> Void
    ) {
        switch target {
        case .host(let host):
            let tabs = terminals.tabs
            tmuxHostTabs = tmuxHostTabs.filter { id, _ in tabs.contains { $0.id == id } }
            then(showTmuxTab(tmuxHostTabs.first { $0.value == host }?.key, target, context: context, beside: front))
        default:
            guard let session = context.session(of: target) else {
                return then(showTmuxTab(nil, target, context: context, beside: front))
            }
            let (tmux, environment) = (context.tmux, context.environment)
            TmuxTabs.ask({ TmuxTabs.clients(tmux: tmux, environment: environment) ?? [:] }) {
                [weak self, weak front] clients in
                guard let self else { return then(nil) }
                let open = TmuxTabs.tab(showing: session, in: openedTabs, clients: clients)
                then(showTmuxTab(open, target, context: context, beside: front))
            }
        }
    }

    /// Shows the tab `open`, else opens a new tab of `target` beside `front`.
    private func showTmuxTab(_ open: Int?, _ target: TmuxPicker.Target, context: TmuxTabsContext, beside front: NSWindow?)
        -> (tab: Int, opened: Bool)?
    {
        let tabs = terminals.tabs
        if let open, let window = tabs.first(where: { $0.id == open })?.window {
            window.makeKeyAndOrderFront(nil)
            return (open, false)
        }
        guard let (command, title) = context.opener.tab(for: target),
            let (id, window, view) = terminals.open(command: command, beside: front)
        else { return nil }
        if let session = context.session(of: target) {
            keepImages(of: view, session: session)
            view.showsSession(session)
        }
        agents.wantPaneOptions()
        switch target {
        case .host: break
        default: keepSSHAgent()
        }
        if case .host(let host) = target {
            tmuxHostTabs[id] = host
            view.tabColor.host = host
            view.keyBindings.host = (host, context.options.session)
        }
        view.give(title: title)
        window.makeKeyAndOrderFront(nil)
        if case .host(let host) = target {
            view.watchConnection(host: host, mode: context.options.reconnect)
            if connectionWatch == nil {
                connectionWatch = ConnectionWatch { [weak self] in
                    self?.terminals.all.forEach { $0.view.connectionReturned() }
                }
            }
        }
        return (id, true)
    }
}

/// `[tmux] tabs` at one moment: tmux and tmuxp, the settings, and where to
/// find the layouts.
struct TmuxTabsContext {
    let tmux: String
    let tmuxp: String?
    let options: TmuxTabs.Options
    let environment: [String: String]
    let home: String
    /// tmuxp's layouts; none without tmuxp.
    let layouts: [TmuxLayouts.Layout]
    /// `TmuxServer.starter` while the launch agent runs the server, else
    /// empty (`ElabravaApp.tmuxStarter`).
    var starter = ""

    var opener: TmuxOpener {
        TmuxOpener(
            tmux: tmux, tmuxp: tmuxp, layouts: layouts, session: options.session,
            controlPath: RemoteTmux.preparedControlPath(environment: environment), starter: starter,
            sshAgent: options.sshAgent)
    }

    /// The tmux session a line shows; nil for a host, the shell, and a
    /// layout whose name tmuxp expands.
    func session(of target: TmuxPicker.Target) -> String? {
        switch target {
        case .session(let name): name
        case .layout(let path): layouts.first { $0.path == path }?.session
        case .host, .shell: nil
        }
    }

    /// The tab at launch when no session runs: `[tmux] layout` when it is
    /// set and there, else a plain `[tmux] session`, with what was wrong.
    func startTab() -> (tab: (command: String, title: String), problem: String?) {
        let plain = (
            command: TmuxTabs.command(tmux: tmux, session: options.session, starter: starter), title: options.session
        )
        // This Mac's layout wins; `layouts` has one only with `host_layout`.
        if tmuxp != nil, let layout = layouts.first(where: \.forHost), let tab = opener.tab(for: .layout(path: layout.path)) {
            return (tab, nil)
        }
        guard !options.layout.isEmpty else { return (plain, nil) }
        guard tmuxp != nil else { return (plain, "[tmux] layout is \(options.layout), but tmuxp was not found.") }
        guard let layout = layouts.first(where: { $0.name == options.layout }),
            let tab = opener.tab(for: .layout(path: layout.path))
        else { return (plain, "[tmux] layout is \(options.layout), but tmuxp has no such layout.") }
        return (tab, nil)
    }
}

/// The command and the first title of a tab for a line of ⌘T's tmux list.
struct TmuxOpener {
    let tmux: String
    let tmuxp: String?
    let layouts: [TmuxLayouts.Layout]
    /// `[tmux] session`: the session ssh attaches to on a host.
    let session: String
    /// The `ControlPath` a host's ssh shares its connection on, so the
    /// agents view can run tmux on the host (`RemoteTmux`); nil for none.
    var controlPath: String?
    /// What a local tab's command starts with (`TmuxServer.starter`).
    var starter = ""
    /// `[tmux] ssh_agent`: a host's session keeps a forwarded agent
    /// (`SSHAgent.remote`).
    var sshAgent = false

    /// Nil for the shell, which opens as ⌘T does without tmux, and for a
    /// layout that is gone or with no tmuxp.
    func tab(for target: TmuxPicker.Target) -> (command: String, title: String)? {
        switch target {
        case .shell:
            return nil
        case .session(let name):
            return (TmuxTabs.command(tmux: tmux, session: name, starter: starter), name)
        case .layout(let path):
            guard let tmuxp, let layout = layouts.first(where: { $0.path == path }) else { return nil }
            return (
                TmuxLayouts.command(tmux: tmux, tmuxp: tmuxp, layout: layout, starter: starter), layout.session ?? layout.name
            )
        case .host(let host):
            return (SSHHosts.command(host: host, session: session, controlPath: controlPath, agent: sshAgent), host)
        }
    }
}

/// `[tmux] follow` and `[tmux] notify` (`TmuxWatch`), and the quick
/// terminal's tmux session.
extension ElabravaApp {
    /// The command of the quick terminal's shell: a tmux client of
    /// `[quick_terminal] tmux_session`, or of the project's `session` with
    /// `per_project`; nil for a plain shell, also when tmux is not there.
    static func quickCommand(_ settings: Settings, session project: String? = nil) -> String? {
        let base = settings.quickTerminal.tmuxSession
        guard !base.isEmpty, let tmux = TmuxTabs.program(environment: ProcessInfo.processInfo.environment)
        else { return nil }
        let session = settings.quickTerminal.perProject ? project ?? base : base
        return TmuxTabs.command(tmux: tmux, session: session, starter: tmuxStarter(tmux: tmux))
    }

    /// `[quick_terminal] per_project`, before the panel shows: readies the
    /// session of the project of the tab in front and moves the panel's
    /// client (`panel`, its program's pid) there, off the main thread
    /// (`ScratchPad.prepare`), then calls `show`. Shows at once when the
    /// setting is off, `tmux_session` is empty or there is no tmux.
    func followProject(panel: Int32?, then show: @escaping @MainActor () -> Void) {
        let environment = ProcessInfo.processInfo.environment
        guard let options = live?.settings.quickTerminal, options.perProject, !options.tmuxSession.isEmpty,
            let tmux = TmuxTabs.program(environment: environment)
        else {
            scratchSession = nil
            return show()
        }
        let front = terminals.frontWindow
        let pid = front.flatMap { terminals.view(of: $0)?.pid }
        let folder = terminals.folder(of: front)
        let base = options.tmuxSession
        // `prepare` may make the first session: the agent's server first.
        let agent = tmuxServer.enabled
        TmuxTabs.ask({
            if agent { TmuxServer.start(tmux: tmux, environment: environment) }
            return ScratchPad.prepare(base: base, front: pid, folder: folder, panel: panel, tmux: tmux, environment: environment)
        }) { [weak self] session in
            self?.scratchSession = session
            show()
        }
    }

    /// A look at tmux every two seconds, while `[tmux] tabs` and one of
    /// `follow` and `notify` are on.
    func startTmuxWatch() {
        tmuxWatchTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.lookAtTmux()
                self?.lookAtTabSessions()
                self?.agents.lookAtPaneOptions()
            }
        }
    }

    /// The session each tab's tmux client shows, for the rules of
    /// `[tab_colors]` that name one: a client can switch sessions, and a
    /// session can be renamed. Only while such a rule is there; a tmux that
    /// does not answer, and a tab tmux does not name yet, change nothing.
    private func lookAtTabSessions() {
        guard let settings = live?.settings, settings.tabColors.rules.contains(where: { $0.kind == .session }) else { return }
        let environment = ProcessInfo.processInfo.environment
        guard !tabSessionsLooking, let tmux = TmuxTabs.program(environment: environment) else { return }
        tabSessionsLooking = true
        TmuxTabs.ask({ TmuxTabs.clients(tmux: tmux, environment: environment, timeout: 1) }) { [weak self] clients in
            guard let self else { return }
            tabSessionsLooking = false
            guard let clients else { return }
            for (_, _, view) in terminals.tabs {
                if let session = view.pid.flatMap({ clients[$0]?.session }) { view.showsSession(session) }
            }
        }
    }

    /// tmux answers in a few milliseconds, but off the main thread all the
    /// same: a server that hangs does not stop the keys.
    private func lookAtTmux() {
        guard let options = live?.settings.tmuxTabs, options.enabled, options.follow || options.notify else {
            // Turned on again later, the first look only learns.
            tmuxWatch = TmuxWatch.State()
            return
        }
        let environment = ProcessInfo.processInfo.environment
        guard !tmuxLooking, let tmux = TmuxTabs.program(environment: environment) else { return }
        tmuxLooking = true
        Task.detached { [weak self] in
            let windows = TmuxWatch.read(tmux: tmux, environment: environment)
            await MainActor.run {
                self?.tmuxLooking = false
                // No answer, or no server: nothing is learnt, so a server
                // that answers again brings back no old session as new.
                guard !windows.isEmpty else { return }
                self?.tmuxLooked(windows, tmux: tmux, environment: environment)
            }
        }
    }

    private func tmuxLooked(_ windows: [TmuxWatch.Window], tmux: String, environment: [String: String]) {
        let changes = tmuxWatch.look(windows)
        guard !changes.sessions.isEmpty || !changes.alerts.isEmpty else { return }
        TmuxTabs.ask({ TmuxTabs.clients(tmux: tmux, environment: environment, timeout: 1) ?? [:] }) { [weak self] clients in
            guard let self, let options = live?.settings.tmuxTabs else { return }
            if options.follow { follow(changes.sessions, clients: clients, tmux: tmux, options: options) }
            if options.notify, !changes.alerts.isEmpty { notify(changes.alerts, clients: clients) }
        }
    }

    /// A tab for each new session that has none, not even one that still
    /// starts: `ctl session` may have opened it before its shell attached.
    private func follow(_ sessions: [String], clients: [Int32: TmuxTabs.Client], tmux: String, options: TmuxTabs.Options) {
        guard !sessions.isEmpty, let front = terminals.frontWindow else { return }
        let quick = live?.settings.quickTerminal
        let sessions = TmuxTabs.tabSessions(
            sessions, quick: quick?.tmuxSession ?? "", main: options.session, perProject: quick?.perProject ?? false)
        for session in sessions where TmuxTabs.tab(showing: session, in: openedTabs, clients: clients) == nil {
            // Behind the tab in front: the person goes on where they were.
            let command = TmuxTabs.command(tmux: tmux, session: session, starter: Self.tmuxStarter(tmux: tmux))
            guard let (_, _, view) = terminals.open(command: command, beside: front) else { continue }
            keepImages(of: view, session: session)
            view.showsSession(session)
            view.give(title: session)
            agents.wantPaneOptions()
            keepSSHAgent()
        }
    }

    /// Every tab with its shell's pid and the session it was opened for.
    private var openedTabs: [TmuxTabs.OpenedTab] {
        terminals.tabs.map { TmuxTabs.OpenedTab(id: $0.id, pid: $0.view.pid, session: $0.view.tabColor.session) }
    }

    /// A notification for each alert whose session's tab is not in front.
    private func notify(_ alerts: [(window: TmuxWatch.Window, alert: TmuxWatch.Alert)], clients: [Int32: TmuxTabs.Client]) {
        for (window, alert) in alerts {
            let tab = terminals.tabs.first { $0.view.pid.flatMap { clients[$0]?.session } == window.session }
            let inFront =
                tab.map {
                    BellWatch.inFront(
                        appActive: NSApp.isActive, windowKey: $0.window.isKeyWindow, miniaturized: $0.window.isMiniaturized,
                        takesKeysWithoutActivating: $0.window.styleMask.contains(.nonactivatingPanel))
                } ?? false
            // The tab in front shows the alert in tmux's status line.
            if !inFront {
                notices.post(DesktopNotice(kind: DesktopNotice.Kind(alert), title: window.title, body: alert.text, tab: tab?.id))
            }
        }
    }
}

/// `[tmux] ssh_agent` on this Mac (`SSHAgent.keepLocal`).
extension ElabravaApp {
    /// After a local tmux tab opens: the default server keeps the app's
    /// ssh agent, once a server (by its pid), off the main thread. Nothing
    /// with the setting off, or when the app's `SSH_AUTH_SOCK` is not a
    /// socket (the person's own agent decides then).
    func keepSSHAgent() {
        let environment = ProcessInfo.processInfo.environment
        guard live?.settings.tmuxTabs.sshAgent == true, !sshAgentKeeping,
            let socket = SSHAgent.localSocket(environment: environment),
            let tmux = TmuxTabs.program(environment: environment)
        else { return }
        sshAgentKeeping = true
        let kept = sshAgentServer
        TmuxTabs.ask({ SSHAgent.keepLocal(tmux: tmux, environment: environment, socket: socket, kept: kept) }) {
            [weak self] server in
            guard let self else { return }
            sshAgentKeeping = false
            if let server { sshAgentServer = server }
        }
    }
}
