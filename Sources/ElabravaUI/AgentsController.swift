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

    /// The menu bar's item while it shows.
    private(set) var menuBar: AgentsMenuBar?
    /// `[agent_status] menu_bar`, and `enabled`.
    private var menuBarOn = false
    /// The menu of the menu bar's item, built when it opens.
    let menu = NSMenu()
    /// The agents of the menu's items, by their tags.
    private var menuAgents: [Agents.Agent] = []
    /// Each pane's window from tmux's last answer.
    private(set) var windows: [String: TmuxWindows.Window] = [:]
    /// The panes tmux was asked about, so the menu bar asks once a pane.
    private var asked: Set<String> = []

    init(terminals: Terminals) {
        self.terminals = terminals
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
    }

    /// Every record of every tab, with the windows tmux named last.
    var agents: [Agents.Agent] {
        let all = terminals.tabs.flatMap { tab in
            Agents.agents(tab: tab.id, title: Tabs.title(tab.view.title), watch: tab.view.status.agent)
        }
        return Agents.named(all, windows: windows)
    }

    /// The agents once tmux named the windows of their panes, asked off the
    /// main thread; at once when no record has a pane or there is no tmux.
    /// A record of a pane that tmux no longer lists goes.
    func named(then: @escaping ([Agents.Agent]) -> Void) {
        let panes = Set(agents.compactMap(\.pane))
        guard !panes.isEmpty, let tmux = tmux() else { return then(agents) }
        asked.formUnion(panes)
        TmuxTabs.ask({ TmuxPaneSearch.panes(tmux: tmux.program, environment: tmux.environment, server: tmux.server) }) {
            [weak self] answer in
            guard let self else { return then([]) }
            if let answer {
                windows = Dictionary(answer.map { ($0.pane, $0.window) }, uniquingKeysWith: { first, _ in first })
                for tab in terminals.tabs { tab.view.keepAgentPanes(Set(windows.keys)) }
            }
            then(agents)
        }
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
            view.showPalette(
                items: Agents.items(list, now: now()), recent: [], focus: true, placeholder: Agents.placeholder
            ) { [weak self] item in
                guard let agent = Agents.agent(item.id, in: list) else { return }
                self?.show(tab: agent.tab, pane: agent.pane)
            }
        }
    }

    /// Shows tab `tab` and, for a record of a tmux pane, makes that pane's
    /// window current and the pane active.
    func show(tab: Int, pane: String?) {
        guard let window = terminals.tabs.first(where: { $0.id == tab })?.window else { return }
        showWindow(window)
        guard let tmux = tmux(), let arguments = Agents.arguments(showing: pane, window: pane.flatMap { windows[$0] })
        else { return }
        CommandPaletteController.run(tmux.program, arguments, environment: tmux.environment, server: tmux.server)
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
        if list.contains(where: { $0.pane.map { !asked.contains($0) } ?? false }) {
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
