import AppKit
import ElabravaCore

/// The menu bar's item of `[agent_status] menu_bar`; the tests give a
/// recorder, so no item comes into the person's menu bar.
@MainActor
protocol AgentsMenuBar: AnyObject {
    /// Shows the item with `title` and `menu`.
    func show(_ title: String, menu: NSMenu)
    /// Takes the item out of the menu bar.
    func remove()
}

/// The real item: an `NSStatusItem` as wide as its text.
@MainActor
final class StatusBarItem: AgentsMenuBar {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

    func show(_ title: String, menu: NSMenu) {
        item.button?.title = title
        item.button?.toolTip = "Elabrava: the programs that report their status"
        item.menu = menu
    }

    func remove() { NSStatusBar.system.removeStatusItem(item) }
}

/// One view of every program's status records across the tabs and their
/// tmux panes (`Agents`): Window › Agents… (the command palette's view),
/// the menu bar's item, the control socket's `agents` and a click on a
/// status notification. Picking a record shows its tab, then its pane with
/// tmux commands. The app delegate owns it.
@MainActor
final class AgentsController: NSObject, NSMenuDelegate {
    private let terminals: Terminals
    /// tmux's default server, to name the panes' windows and select them; a
    /// test gives a private server or none.
    var tmux: () -> (program: String, environment: [String: String], server: String?)? = {
        let environment = ProcessInfo.processInfo.environment
        return TmuxTabs.program(environment: environment).map { ($0, environment, nil) }
    }
    /// The `ControlPath` of the connections the hosts' tabs share, to run
    /// tmux on a host (`RemoteTmux`); a test gives none.
    var controlPath: () -> String? = {
        RemoteTmux.controlFolder(environment: ProcessInfo.processInfo.environment).map(RemoteTmux.controlPath)
    }
    /// ssh, to reach a host's tmux.
    var ssh = "/usr/bin/ssh"
    /// Brings a tab's window to the front with the keys; a test records it,
    /// so no window comes on the person's screen.
    var showWindow: (NSWindow) -> Void = { window in
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
    /// Makes the menu bar's item; a test gives a recorder.
    var makeMenuBar: () -> AgentsMenuBar = { StatusBarItem() }
    /// The clock of the records (`systemUptime`).
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    /// The capture of a pane for the view's preview, to run off the main
    /// thread; nil when the pane's tmux cannot be asked. A test gives a
    /// recorder.
    lazy var capture: (AgentPreview.Target) -> (@Sendable () -> [String]?)? = { [weak self] in
        self?.capturing($0)
    }

    /// The menu bar's item while it shows.
    private(set) var menuBar: AgentsMenuBar?
    /// `[agent_status] menu_bar`, and `enabled`.
    private var menuBarOn = false
    /// The menu of the menu bar's item, built when it opens.
    let menu = NSMenu()
    /// The agents of the menu's items, by their tags.
    private var menuAgents: [Agents.Agent] = []
    /// Each pane's window from tmux's last answers, by `Agents.windowKey`.
    private(set) var windows: [String: TmuxWindows.Window] = [:]
    /// The panes tmux was asked about (by `Agents.windowKey`), so the menu
    /// bar asks once a pane.
    private var asked: Set<String> = []
    /// Whose preview is captured and shown in the open view.
    private var previewTurn = AgentPreview.Turn<AgentPreview.Target>()
    /// The view the preview belongs to: each `show(over:)` starts a new one,
    /// and an answer for an earlier view is dropped.
    private var previewView = 0

    init(terminals: Terminals) {
        self.terminals = terminals
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
    }

    /// Every record of every tab, with the windows tmux named last.
    var agents: [Agents.Agent] {
        let all = terminals.tabs.flatMap { tab in
            Agents.agents(
                tab: tab.id, title: Tabs.title(tab.view.title), host: tab.view.tabColor.host, watch: tab.view.status.agent)
        }
        return Agents.named(all, windows: windows)
    }

    /// The agents once tmux named the windows of their panes, asked off the
    /// main thread: the default server here for a local tab's panes, and
    /// each host's server, over its shared connection, for a host's tab's.
    /// At once when no record has a pane or no tmux can be asked. A record
    /// of a pane that its tmux no longer lists goes.
    func named(then: @escaping ([Agents.Agent]) -> Void) {
        let paned = agents.filter { $0.pane != nil }
        let local = paned.contains { $0.host == nil } ? tmux() : nil
        let path = controlPath()
        let hosts = path == nil ? [] : Array(Set(paned.compactMap(\.host)))
        guard local != nil || !hosts.isEmpty else { return then(agents) }
        asked.formUnion(paned.map { Agents.windowKey(pane: $0.pane!, host: $0.host) })
        let ssh = ssh
        let environment = ProcessInfo.processInfo.environment
        TmuxTabs.ask({
            let here = local.flatMap { TmuxPaneSearch.panes(tmux: $0.program, environment: $0.environment, server: $0.server) }
            var there: [String: [(pane: String, window: TmuxWindows.Window)]] = [:]
            for host in hosts {
                there[host] = RemoteTmux.panes(host: host, controlPath: path!, ssh: ssh, environment: environment)
            }
            return (here, there)
        }) { [weak self] answer in
            guard let self else { return then([]) }
            let (here, there) = answer
            if let here { learn(here, host: nil) }
            for (host, panes) in there { learn(panes, host: host) }
            then(agents)
        }
    }

    /// One server's panes: their windows, and the records of its panes that
    /// it no longer lists go from the tabs that show it.
    private func learn(_ panes: [(pane: String, window: TmuxWindows.Window)], host: String?) {
        // The server's earlier answer goes; the other servers' stay.
        windows = windows.filter { key, _ in host.map { !key.hasPrefix("\($0) ") } ?? !key.hasPrefix("%") }
            .merging(panes.map { (Agents.windowKey(pane: $0.pane, host: host), $0.window) }) { first, _ in first }
        let listed = Set(panes.map(\.pane))
        for tab in terminals.tabs where tab.view.tabColor.host == host { tab.view.keepAgentPanes(listed) }
    }

    static let menuTitle = "Agents…"

    /// Window › Agents… (⌥⌘A): the command palette's view over `view` with
    /// a line for each record that is not idle, the most urgent first;
    /// Return shows the record's tab and pane.
    func show(over view: TerminalView) {
        named { [weak self, weak view] agents in
            guard let self, let view else { return }
            let list = Agents.active(agents)
            view.closePalette()
            let palette = view.showPalette(
                items: Agents.items(list, now: now()), recent: [], focus: true, placeholder: Agents.placeholder
            ) { [weak self] item in
                guard let agent = Agents.agent(item.id, in: list) else { return }
                self?.show(tab: agent.tab, pane: agent.pane)
            }
            previewView += 1
            previewTurn = AgentPreview.Turn()
            palette.onSelect = { [weak self, weak palette] item in
                guard let self, let palette else { return }
                preview(item.flatMap { Agents.agent($0.id, in: list) }, in: palette)
            }
            palette.onSelect?(palette.rows.indices.contains(palette.selected) ? palette.rows[palette.selected].item : nil)
        }
    }

    // MARK: The preview

    /// The selected line changed to `agent`'s (nil for none): its pane's
    /// last lines below the list, captured off the main thread, one capture
    /// at a time (`AgentPreview.Turn`). A line with no pane hides the
    /// preview and runs no tmux; another pane's lines stay until its own
    /// answer comes, so the view does not jump.
    private func preview(_ agent: Agents.Agent?, in palette: CommandPalette) {
        let target = agent.flatMap(AgentPreview.Target.init)
        if target == nil { palette.showPreview([]) }
        if let next = previewTurn.select(target) { startCapture(next, in: palette) }
    }

    private func startCapture(_ target: AgentPreview.Target, in palette: CommandPalette) {
        guard let work = capture(target) else { return captured(nil, in: palette) }
        let view = previewView
        TmuxTabs.ask(work) { [weak self, weak palette] lines in
            guard let self, let palette, view == previewView else { return }
            captured(lines, in: palette)
        }
    }

    /// A capture answered (nil: it failed or could not run): shown when it
    /// is the selected line's, and the selected line's capture starts when
    /// the selection moved meanwhile.
    private func captured(_ lines: [String]?, in palette: CommandPalette) {
        let (show, next) = previewTurn.finished()
        if show { palette.showPreview(lines ?? []) }
        if let next { startCapture(next, in: palette) }
    }

    /// The capture of `target`: on the default server here, or on its host
    /// over the shared connection; nil with no tmux or no shared connection.
    private func capturing(_ target: AgentPreview.Target) -> (@Sendable () -> [String]?)? {
        if let host = target.host {
            guard let path = controlPath() else { return nil }
            let ssh = ssh
            let environment = ProcessInfo.processInfo.environment
            return {
                AgentPreview.remote(pane: target.pane, host: host, controlPath: path, ssh: ssh, environment: environment)
            }
        }
        guard let tmux = tmux() else { return nil }
        return {
            AgentPreview.local(pane: target.pane, tmux: tmux.program, environment: tmux.environment, server: tmux.server)
        }
    }

    /// Shows tab `tab` and, for a record of a tmux pane, makes that pane's
    /// window current and the pane active: on the default server here, or
    /// on a host's tab's host over its shared connection.
    func show(tab: Int, pane: String?) {
        guard let shown = terminals.tabs.first(where: { $0.id == tab }) else { return }
        showWindow(shown.window)
        let host = shown.view.tabColor.host
        guard let pane,
            let arguments = Agents.arguments(
                showing: pane, window: windows[Agents.windowKey(pane: pane, host: host)])
        else { return }
        if let host {
            guard let path = controlPath() else { return }
            CommandPaletteController.run(
                ssh, RemoteTmux.arguments(host: host, controlPath: path, tmux: arguments),
                environment: ProcessInfo.processInfo.environment, server: nil)
        } else if let tmux = tmux() {
            CommandPaletteController.run(tmux.program, arguments, environment: tmux.environment, server: tmux.server)
        }
    }

    /// The control socket's `agents`.
    func handle(reply: @escaping (JSON) -> Void) {
        named { [weak self] agents in reply(Agents.json(agents, now: self?.now() ?? 0)) }
    }

    // MARK: The menu bar

    /// `[agent_status]` changed: the menu bar's item follows `menu_bar`.
    func apply(_ options: AgentStatusOptions) {
        menuBarOn = options.enabled && options.menuBar
        refresh()
    }

    /// A record changed or a tab closed: the item's counts, or no item when
    /// no record is active. A pane tmux has not named yet is asked once.
    func refresh() {
        let list = Agents.active(agents)
        guard menuBarOn, let title = Agents.summary(list) else {
            menuBar?.remove()
            menuBar = nil
            return
        }
        let bar = menuBar ?? makeMenuBar()
        menuBar = bar
        bar.show(title, menu: menu)
        if list.contains(where: { agent in
            agent.pane.map { !asked.contains(Agents.windowKey(pane: $0, host: agent.host)) } ?? false
        }) {
            named { [weak self] _ in self?.refresh() }
        }
    }

    /// The menu opens: a line for each active record, as the view has them.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menuAgents = Agents.active(agents)
        menu.removeAllItems()
        let items = Agents.items(menuAgents, now: now())
        for (number, line) in items.enumerated() {
            let item = NSMenuItem(title: Agents.menuTitle(line), action: #selector(pick(_:)), keyEquivalent: "")
            item.target = self
            item.tag = number
            item.isEnabled = !menuAgents.isEmpty
            menu.addItem(item)
        }
    }

    @objc func pick(_ sender: NSMenuItem) {
        guard menuAgents.indices.contains(sender.tag) else { return }
        let agent = menuAgents[sender.tag]
        show(tab: agent.tab, pane: agent.pane)
    }
}
