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
/// tmux commands; Tab on a pane's line in the view replies to its agent,
/// and ⌘⌫ dismisses its record. The app delegate owns it.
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
    /// The send of a reply's text to a pane, to run off the main thread;
    /// nil when the pane's tmux cannot be asked. A test gives a recorder.
    lazy var send: (AgentPreview.Target, String) -> (@Sendable () -> Bool)? = { [weak self] in
        self?.sending($0, $1)
    }
    /// The unset of a pane's agent options, to run off the main thread:
    /// with a command, only while the pane still runs it (options an ended
    /// agent left behind), with none at once (a dismissed record); nil when
    /// the pane's tmux cannot be asked. A test gives a recorder.
    lazy var unset: (AgentPreview.Target, String?) -> (@Sendable () -> Bool)? = { [weak self] in
        self?.unsetting($0, whileRunning: $1)
    }
    /// The wall clock, in Unix seconds, to put the panes' options on `now`.
    var unixNow: () -> TimeInterval = { Date().timeIntervalSince1970 }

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
    /// The replies sent from the view, by the record they answered
    /// (`AgentReply.key`): true when tmux took one.
    private(set) var replies: [String: Bool] = [:]
    /// `[agent_status] enabled`: the panes' options are read only then.
    private var statusOn = false
    /// The panes' options are read at the next look (`lookAtPaneOptions`):
    /// at launch, and when a tab opens for a session or a host.
    private var optionsWanted = true
    /// A look at the options runs.
    private var optionsLooking = false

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

    /// The agents once tmux named the windows of their panes and gave the
    /// agents' pane options, asked off the main thread: the default server
    /// here (with its clients, for the tab of each pane's session), and the
    /// server of each host that has a tab, over its shared connection. At
    /// once when no tmux can be asked. A record of a pane that its tmux no
    /// longer lists goes.
    func named(then: @escaping ([Agents.Agent]) -> Void) {
        let local = tmux()
        let path = controlPath()
        let hosts = path == nil ? [] : Array(Set(terminals.tabs.compactMap(\.view.tabColor.host)))
        guard local != nil || !hosts.isEmpty else { return then(agents) }
        asked.formUnion(agents.compactMap { agent in agent.pane.map { Agents.windowKey(pane: $0, host: agent.host) } })
        let ssh = ssh
        let environment = ProcessInfo.processInfo.environment
        TmuxTabs.ask({
            let here = local.flatMap { tmux -> (panes: [TmuxPaneSearch.Pane], clients: [Int32: TmuxTabs.Client]?)? in
                guard let panes = TmuxPaneSearch.panes(tmux: tmux.program, environment: tmux.environment, server: tmux.server)
                else { return nil }
                let clients =
                    panes.contains { $0.agent != nil }
                    ? TmuxTabs.clients(tmux: tmux.program, environment: tmux.environment, server: tmux.server) : [:]
                return (panes, clients)
            }
            var there: [String: [TmuxPaneSearch.Pane]] = [:]
            for host in hosts {
                there[host] = RemoteTmux.panes(host: host, controlPath: path!, ssh: ssh, environment: environment)
            }
            return (here, there)
        }) { [weak self] answer in
            guard let self else { return then([]) }
            let (here, there) = answer
            if let here { learn(here.panes, host: nil, clients: here.clients) }
            for (host, panes) in there { learn(panes, host: host) }
            if statusOn {
                for pane in here?.panes ?? [] where pane.leftBehind { unsetOptions(pane.pane, host: nil, pane.command) }
                for (host, panes) in there {
                    for pane in panes where pane.leftBehind { unsetOptions(pane.pane, host: host, pane.command) }
                }
            }
            then(agents)
        }
    }

    /// One server's panes: their windows; the records of its panes that it
    /// no longer lists go from the tabs that show it; and each pane's
    /// agent options become a record of the tab that shows the pane's
    /// session (`clients`, here) or of the host's first tab. Here, with no
    /// answer for the clients, the options change nothing.
    private func learn(_ panes: [TmuxPaneSearch.Pane], host: String?, clients: [Int32: TmuxTabs.Client]? = nil) {
        // The server's earlier answer goes; the other servers' stay.
        windows = windows.filter { key, _ in host.map { !key.hasPrefix("\($0) ") } ?? !key.hasPrefix("%") }
            .merging(panes.map { (Agents.windowKey(pane: $0.pane, host: host), $0.window) }) { first, _ in first }
        asked.formUnion(panes.map { Agents.windowKey(pane: $0.pane, host: host) })
        let listed = Set(panes.map(\.pane))
        let tabs = terminals.tabs.filter { $0.view.tabColor.host == host }
        let (unixNow, uptime) = (unixNow(), now())
        var options: [Int: [String: (record: TmuxAgentOptions.Record, since: TimeInterval)]] = [:]
        for pane in panes {
            guard let record = pane.agent,
                let tab = host == nil
                    ? tabs.first(where: { $0.view.pid.flatMap { clients?[$0]?.session } == pane.window.session }) : tabs.first
            else { continue }
            options[tab.id, default: [:]][pane.pane] = (
                record, TmuxAgentOptions.uptime(since: record.since, unixNow: unixNow, uptime: uptime)
            )
        }
        for tab in tabs {
            tab.view.keepAgentPanes(listed)
            if host != nil || clients != nil { tab.view.adoptAgentPanes(options[tab.id] ?? [:]) }
        }
    }

    /// From the two-second tmux look: the panes' options are read when
    /// they are wanted (`wantPaneOptions`), off the main thread, one read
    /// at a time, while `[agent_status] enabled`.
    func lookAtPaneOptions() {
        guard optionsWanted, statusOn, !optionsLooking else { return }
        optionsWanted = false
        optionsLooking = true
        named { [weak self] _ in
            self?.optionsLooking = false
            self?.refresh()
        }
    }

    /// A tab opened for a session or a host: its agents' marks come at the
    /// next look.
    func wantPaneOptions() { optionsWanted = true }

    static let menuTitle = "Agents…"

    /// Window › Agents… (⌥⌘A): the command palette's view over `view` with
    /// a line for each record, the most urgent first and idle ones last,
    /// dimmed; Return shows the record's tab and pane, Tab replies to it.
    func show(over view: TerminalView) {
        named { [weak self, weak view] agents in
            guard let self, let view else { return }
            let list = Agents.active(agents)
            // A reply to a record that took a new state or went is forgotten.
            let keys = Set(list.compactMap(AgentReply.key))
            replies = replies.filter { keys.contains($0.key) }
            view.closePalette()
            let palette = view.showPalette(
                items: items(list), recent: [], focus: true, placeholder: Agents.placeholder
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
            palette.onTab = { [weak self, weak palette] item in
                guard let self, let palette else { return }
                reply(to: Agents.agent(item.id, in: list), list: list, in: palette)
            }
            palette.onDelete = { [weak self, weak palette] item in
                guard let self, let palette, let agent = Agents.agent(item.id, in: list) else { return false }
                dismiss(agent)
                palette.remove(item.id)
                if palette.items.isEmpty { palette.add(Agents.items([], now: now())) }
                return true
            }
            palette.onSelect?(palette.rows.indices.contains(palette.selected) ? palette.rows[palette.selected].item : nil)
        }
    }

    /// The view's lines, a replied record's marked.
    private func items(_ list: [Agents.Agent]) -> [PaletteItem] {
        AgentReply.marked(Agents.items(list, now: now()), agents: list, replies: replies)
    }

    // MARK: The reply

    /// Tab on `agent`'s line: the field asks for the reply to its pane; a
    /// tab's own record has no pane, and the view says so below the list.
    private func reply(to agent: Agents.Agent?, list: [Agents.Agent], in palette: CommandPalette) {
        guard let agent else { return }
        guard let target = AgentPreview.Target(agent), let key = AgentReply.key(agent) else {
            return palette.showPreview([AgentReply.noPane])
        }
        palette.ask(AgentReply.placeholder(agent)) { [weak self, weak palette] text in
            guard let self, let text = AgentReply.cleaned(text) else { return false }
            // The field keeps the text, so the person can copy it.
            guard AgentReply.isCurrent(agent, in: agents) else {
                palette?.showPreview([AgentReply.changed])
                return false
            }
            let done: @MainActor (Bool) -> Void = { [weak self, weak palette] sent in
                guard let self else { return }
                replied(agent, key: key, sent: sent)
                palette?.update(items(list))
            }
            guard let work = send(target, text) else {
                done(false)
                return true
            }
            TmuxTabs.ask(work) { sent in done(sent) }
            return true
        }
    }

    /// The send of `text` to `target`: on the default server here, or on
    /// its host over the shared connection; nil with no tmux or no shared
    /// connection.
    private func sending(_ target: AgentPreview.Target, _ text: String) -> (@Sendable () -> Bool)? {
        if let host = target.host {
            guard let path = controlPath() else { return nil }
            let ssh = ssh
            let environment = ProcessInfo.processInfo.environment
            return {
                AgentReply.remote(
                    pane: target.pane, text: text, host: host, controlPath: path, ssh: ssh, environment: environment)
            }
        }
        guard let tmux = tmux() else { return nil }
        return {
            AgentReply.local(
                pane: target.pane, text: text, tmux: tmux.program, environment: tmux.environment, server: tmux.server)
        }
    }

    // MARK: Options and dismissed records

    /// ⌘⌫ on `agent`'s line: its record goes from its tab, and a pane's
    /// main record (no id) also takes the pane's options with it, so the
    /// next look does not bring it back.
    private func dismiss(_ agent: Agents.Agent) {
        terminals.tabs.first { $0.id == agent.tab }?.view.dismissAgent(pane: agent.pane, id: agent.report.id)
        if let pane = agent.pane, agent.report.id.isEmpty { unsetOptions(pane, host: agent.host, nil) }
    }

    /// Unsets the agent options of `pane` (on `host`, nil here) off the main
    /// thread; with `command`, only while the pane still runs it. Its answer
    /// is not awaited: a failure leaves the options for the next look.
    private func unsetOptions(_ pane: String, host: String?, _ command: String?) {
        guard let work = unset(AgentPreview.Target(pane: pane, host: host), command) else { return }
        TmuxTabs.ask(work) { _ in }
    }

    /// The unset of `target`'s options: on the default server here, or on
    /// its host over the shared connection; nil with no tmux or no shared
    /// connection.
    private func unsetting(_ target: AgentPreview.Target, whileRunning command: String?) -> (@Sendable () -> Bool)? {
        if let host = target.host {
            guard let path = controlPath() else { return nil }
            let ssh = ssh
            let environment = ProcessInfo.processInfo.environment
            return {
                TmuxAgentOptions.unsetRemote(
                    pane: target.pane, whileRunning: command, host: host, controlPath: path, ssh: ssh,
                    environment: environment)
            }
        }
        guard let tmux = tmux() else { return nil }
        return {
            TmuxAgentOptions.unsetLocal(
                pane: target.pane, whileRunning: command, tmux: tmux.program, environment: tmux.environment,
                server: tmux.server)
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

    /// `ctl reply`: once tmux has given the records, `text` (cleaned by
    /// `Control.parse`) goes
    /// to the agent of `pane` on `host` (nil here) as the view sends it,
    /// and its line says "answered" or "not sent" as for a reply from the
    /// view. Only a pane that has a record is answered.
    func reply(
        pane: String, host: String?, text: String, then: @escaping (Result<JSON, Control.Failure>) -> Void
    ) {
        named { [weak self] list in
            guard let self else { return then(.failure(Control.Failure(.notSent, "Elabrava is closing."))) }
            let place = host.map { "tmux pane \(pane) on \($0)" } ?? "tmux pane \(pane)"
            guard let agent = list.first(where: { $0.pane == pane && $0.host == host }),
                let target = AgentPreview.Target(agent), let key = AgentReply.key(agent)
            else { return then(.failure(Control.Failure(.noSuchAgent, "No agent reports a status from \(place)."))) }
            let done: @MainActor (Bool) -> Void = { [weak self] sent in
                self?.replied(agent, key: key, sent: sent)
                then(
                    sent
                        ? .success(["agent": Agents.json([agent], now: self?.now() ?? 0)["agents"]?.array?.first ?? .null])
                        : .failure(Control.Failure(.notSent, "tmux did not take the reply to \(place).")))
            }
            guard let work = send(target, text) else { return done(false) }
            TmuxTabs.ask(work) { sent in done(sent) }
        }
    }

    /// A reply to `agent` went (`sent`: tmux took it) or failed: its line
    /// says so, and a record that tmux took a reply for gets no reminder.
    private func replied(_ agent: Agents.Agent, key: String, sent: Bool) {
        replies[key] = sent
        // A question that came while the reply went keeps its reminder.
        guard sent, AgentReply.isCurrent(agent, in: agents) else { return }
        terminals.tabs.first { $0.id == agent.tab }?.view.agentReplied(pane: agent.pane, id: agent.report.id)
    }

    // MARK: The menu bar

    /// `[agent_status]` changed: the menu bar's item follows `menu_bar`.
    func apply(_ options: AgentStatusOptions) {
        statusOn = options.enabled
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

    /// The menu opens: a line for each record, as the view has them.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menuAgents = Agents.active(agents)
        menu.removeAllItems()
        let items = Agents.items(menuAgents, now: now())
        for (number, line) in items.enumerated() {
            let item = NSMenuItem(title: Agents.menuTitle(line), action: #selector(pick(_:)), keyEquivalent: "")
            if line.dimmed {
                item.attributedTitle = NSAttributedString(
                    string: item.title,
                    attributes: [.font: NSFont.menuFont(ofSize: 0), .foregroundColor: NSColor.secondaryLabelColor])
            }
            item.image = menuAgents.indices.contains(number) ? icon(of: menuAgents[number]) : nil
            item.target = self
            item.tag = number
            item.isEnabled = !menuAgents.isEmpty
            menu.addItem(item)
        }
    }

    /// A menu item's icon: the agent's state over its tab's look, as the
    /// tab bar shows it (`[tab_colors] icons`); nil when the icons are off.
    func icon(of agent: Agents.Agent) -> NSImage? {
        guard let view = terminals.tabs.first(where: { $0.id == agent.tab })?.view, view.settings.tabColors.icons
        else { return nil }
        let icon = TabIcon.icon(view.tabLook, agent: agent.report, progress: nil, theme: view.settings.theme)
        return TabIconView.picture(of: icon)
    }

    @objc func pick(_ sender: NSMenuItem) {
        guard menuAgents.indices.contains(sender.tag) else { return }
        let agent = menuAgents[sender.tag]
        show(tab: agent.tab, pane: agent.pane)
    }
}
