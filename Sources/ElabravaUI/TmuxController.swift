import AppKit
import ElabravaCore

/// What every tmux session in control mode shares: the app's tabs, its
/// settings, the views it makes, and the question before a tmux window is
/// killed. The app delegate owns it.
@MainActor
final class TmuxHost {
    let terminals: Terminals
    let settings: () -> Settings
    /// A terminal view as the app makes them, with no pty yet.
    let makeView: () -> TerminalView
    /// Asks the person whether to kill a tmux window: the tab's window,
    /// the window's name, the answer. A test answers it itself.
    var ask: @MainActor (NSWindow, String, @escaping (Bool) -> Void) -> Void = TmuxHost.alert
    /// Orders in a tmux tab that has no tab beside it; a test never shows one.
    var orderFront: @MainActor (NSWindow) -> Void = { $0.orderFront(nil) }
    /// How long a killed window's tab waits for tmux's `%window-close`
    /// before it closes anyway, so a tmux that stopped answering (a stalled
    /// ssh) cannot keep a tab open.
    var killWait: TimeInterval = 5
    private let controllers = NSHashTable<TmuxController>.weakObjects()

    init(terminals: Terminals, settings: @escaping () -> Settings, makeView: @escaping () -> TerminalView) {
        self.terminals = terminals
        self.settings = settings
        self.makeView = makeView
    }

    /// A tab started tmux in control mode.
    func start(_ gateway: TerminalView) -> TmuxController {
        let controller = TmuxController(gateway: gateway, host: self)
        controllers.add(controller)
        return controller
    }

    /// New settings for every tmux tab's panes.
    func apply(_ settings: Settings) {
        for controller in controllers.allObjects { controller.apply(settings) }
    }

    private static func alert(_ window: NSWindow, _ name: String, _ answer: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = "Kill the tmux window “\(name)”?"
        alert.informativeText =
            "Its panes and their programs end. To leave it running, detach instead: close the tab where tmux started."
        alert.addButton(withTitle: "Kill Window")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { answer($0 == .alertFirstButtonReturn) }
    }
}

/// One tmux session in control mode, attached from a tab (the gateway):
/// its windows are tabs beside the gateway, its panes are terminal views.
/// `TmuxSession` (core) decides; this carries out its effects on windows
/// and views, and writes its commands to the gateway's pty.
@MainActor
final class TmuxController {
    private struct Tab {
        let window: TmuxTabWindow
        let content: TmuxWindowView
        let observers: [NSObjectProtocol]
    }

    private(set) var session = TmuxSession()
    private weak var gateway: TerminalView?
    private let host: TmuxHost
    /// The tabs by tmux window id.
    private var tabs: [Int: Tab] = [:]
    /// The active pane of each window, as tmux last said.
    private var activePanes: [Int: Int] = [:]
    private var activeWindow: Int?
    /// Panes that were drawn from a capture: a new capture clears them first.
    private var drawn = Set<Int>()
    /// Session changes asked for while effects run (`run`).
    private var queued: [(inout TmuxSession) -> [TmuxSession.Effect]] = []
    private var running = false
    /// Where the commands go; a test reads them. The gateway's pty by default.
    var write: ((String) -> Void)?

    init(gateway: TerminalView, host: TmuxHost) {
        self.gateway = gateway
        self.host = host
        say("tmux control mode: the session's windows open as tabs.")
        run { $0.resize(columns: gateway.columns, rows: gateway.rows) }
    }

    /// The tmux windows' tabs, from left to right by their index.
    var windows: [NSWindow] { session.ordered.compactMap { tabs[$0.id]?.window } }

    /// The views of a tmux window's panes.
    func panes(of window: Int) -> [TerminalView] { tabs[window]?.content.ordered ?? [] }

    // MARK: From the gateway

    func receive(_ message: TmuxMessage) {
        run { $0.receive(message) }
    }

    /// Control mode is over: the tabs close, and the windows go on in tmux.
    /// The pty is the shell's again, so nothing is sent from now on.
    func ended(cleanly: Bool) {
        session.end()
        closeAll()
        if !session.attached {
            say("tmux did not attach.")
        } else {
            say(cleanly ? "tmux detached." : "tmux stopped with no word: its windows' tabs are closed.")
        }
    }

    /// Keys typed in the gateway while tmux runs there: Escape or q detaches.
    func gatewayInput(_ data: Data) {
        if data == Data([0x1b]) || data == Data("q".utf8) { detach() }
    }

    func detach() {
        run { $0.detach() }
    }

    /// The gateway's tab closes: tmux detaches (the pty's hang-up ends the
    /// client too), and the tmux tabs close.
    func gatewayClosed() {
        detach()
        closeAll()
    }

    // MARK: From the panes and tabs

    func input(_ data: Data, pane: Int) {
        run { $0.input(data, pane: pane) }
    }

    /// A pane got the keys: it becomes tmux's active pane.
    func focused(pane: Int) {
        guard let window = session.window(of: pane), activePanes[window] != pane else { return }
        activePanes[window] = pane
        run { $0.command(TmuxCommand.selectPane(pane)) }
        showActive(window)
    }

    /// ⌘W or the close button on a tmux tab.
    func askToKill(_ window: Int) {
        guard let tab = tabs[window] else { return }
        host.ask(tab.window, session.windows[window]?.name ?? "") { [weak self] kill in
            if kill { self?.kill(window) }
        }
    }

    /// tmux kills the window; its `%window-close` closes the tab, or the
    /// tab closes by itself when tmux does not answer in `killWait`.
    func kill(_ window: Int) {
        run { $0.command(TmuxCommand.killWindow(window)) }
        DispatchQueue.main.asyncAfter(deadline: .now() + host.killWait) { [weak self] in
            MainActor.assumeIsolated { self?.killTimedOut(window) }
        }
    }

    private func killTimedOut(_ window: Int) {
        guard let tab = tabs[window] else { return }
        say("tmux did not close the window “\(session.windows[window]?.name ?? "")” in time: its tab is closed.")
        tab.window.close()
    }

    func apply(_ settings: Settings) {
        for tab in tabs.values {
            tab.window.apply(settings)
            tab.content.apply(settings)
        }
    }

    // MARK: Effects

    /// Changes the session and carries out its effects. A change asked for
    /// while effects run (a new tab reports its size) waits until they are
    /// done: the session queues each command's reply as it makes the
    /// command, so the commands must reach tmux in the order it made them.
    private func run(_ change: @escaping (inout TmuxSession) -> [TmuxSession.Effect]) {
        queued.append(change)
        guard !running else { return }
        running = true
        defer { running = false }
        while !queued.isEmpty {
            let next = queued.removeFirst()
            perform(next(&session))
        }
    }

    private func perform(_ effects: [TmuxSession.Effect]) {
        for effect in effects {
            switch effect {
            case .send(let line): send(line)
            case .open(let window, let after): open(window, after: after)
            case .close(let window): close(window)
            case .rename(let window, let name): tabs[window]?.window.title = Tabs.title(name)
            case .layout(let window, let layout): relayout(window, layout)
            case .screen(let pane, let data): draw(pane, data)
            case .output(let pane, let data): view(of: pane)?.output(data)
            case .activePane(let window, let pane): activate(pane, in: window)
            case .activeWindow(let window): select(window)
            case .session(let name):
                say("Attached to the session “\(name)”. Press Escape or q here, or close this tab, to detach.")
                gateway?.window?.title = "tmux: \(name)"
            case .error(let text): say("tmux: \(text)")
            case .exit(let reason): if let reason { say("tmux: \(reason)") }
            }
        }
    }

    private func send(_ line: String) {
        if let write {
            write(line)
        } else {
            gateway?.pty?.write(Data((line + "\n").utf8))
        }
    }

    /// A line on the gateway's screen.
    private func say(_ text: String) {
        guard let gateway else { return }
        gateway.terminal.write("\r\n\u{1b}[2m\(text)\u{1b}[0m\r\n")
        gateway.needsDisplay = true
    }

    private func view(of pane: Int) -> TerminalView? {
        session.window(of: pane).flatMap { tabs[$0]?.content.panes[pane] }
    }

    private func open(_ window: TmuxWindow, after: Int?) {
        let settings = host.settings()
        let content = TmuxWindowView(settings: settings) { [host, weak self] pane in
            let view = host.makeView()
            view.tmux.pane = TmuxPaneLink(id: pane, controller: self, columns: 1, rows: 1)
            return view
        }
        content.onGrid = { [weak self] columns, rows in
            guard let self else { return }
            run { $0.resize(columns: columns, rows: rows) }
        }
        content.apply(window.layout)
        let gatewayWindow = gateway?.window as? TerminalWindow
        let tab = TmuxTabWindow(
            contentRect: gatewayWindow?.frame ?? NSRect(x: 0, y: 0, width: 900, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered,
            defer: false)
        tab.tmuxWindow = window.id
        tab.controller = self
        tab.tabbingIdentifier = TerminalWindow.tabbing
        tab.tabbingMode = .automatic
        tab.titlebarAppearsTransparent = true
        tab.title = Tabs.title(window.name)
        tab.apply(settings)
        tab.setTerminal(content, settings: settings)
        let id = window.id
        let observers = [
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: tab, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.tabClosed(id) }
            },
            NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: tab, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.tabShown(id) }
            },
        ]
        tabs[id] = Tab(window: tab, content: content, observers: observers)
        if let pane = window.activePane { activePanes[id] = pane }
        let shown = activePanes[id].flatMap { content.panes[$0] } ?? content.ordered.first
        let beside = after.flatMap { tabs[$0]?.window } ?? gatewayWindow
        guard let shown, host.terminals.open(beside: beside, make: { _, _, _ in (tab, shown) }) != nil else { return }
        if beside == nil { host.orderFront(tab) }
        tab.makeFirstResponder(shown)
    }

    private func close(_ window: Int) {
        tabs[window]?.window.close()
    }

    /// Every tab closes. A tab that is left changes its size as the tab
    /// bar goes, and must not send it.
    private func closeAll() {
        for tab in tabs.values { tab.content.onGrid = nil }
        for id in tabs.keys.sorted() { close(id) }
    }

    /// A tab closed: by tmux, by the end of control mode, or by the person
    /// another way (⇧⌘W), which leaves the window in tmux.
    private func tabClosed(_ window: Int) {
        guard let tab = tabs.removeValue(forKey: window) else { return }
        for observer in tab.observers { NotificationCenter.default.removeObserver(observer) }
        tab.window.controller = nil
        for pane in tab.content.panes.keys { drawn.remove(pane) }
    }

    /// The person picked a tmux tab: it becomes tmux's current window.
    private func tabShown(_ window: Int) {
        guard activeWindow != window else { return }
        activeWindow = window
        run { $0.command(TmuxCommand.selectWindow(window)) }
    }

    private func relayout(_ window: Int, _ layout: TmuxLayout) {
        guard let tab = tabs[window] else { return }
        tab.content.apply(layout)
        // tmux may name the active pane before the layout that holds it.
        if let pane = activePanes[window] { activate(pane, in: window) } else { showActive(window) }
    }

    /// A pane's terminal from its capture; one drawn before is cleared first.
    private func draw(_ pane: Int, _ screen: Data) {
        guard let view = view(of: pane) else { return }
        let clear = drawn.contains(pane) ? Data("\u{1b}[0m\u{1b}[H\u{1b}[2J\u{1b}[3J".utf8) : Data()
        drawn.insert(pane)
        view.output(clear + screen)
    }

    private func activate(_ pane: Int, in window: Int) {
        activePanes[window] = pane
        guard let tab = tabs[window], let view = tab.content.panes[pane] else { return }
        if tab.window.firstResponder !== view { tab.window.makeFirstResponder(view) }
        showActive(window)
    }

    /// The control socket reads the window's active pane.
    private func showActive(_ window: Int) {
        guard let tab = tabs[window] else { return }
        let view = activePanes[window].flatMap { tab.content.panes[$0] } ?? tab.content.ordered.first
        if let view { host.terminals.show(view, in: tab.window) }
    }

    /// tmux's current window shows, when the person is on the gateway or
    /// on another tab of this session: a tab of their own keeps its place.
    private func select(_ window: Int) {
        activeWindow = window
        guard let tab = tabs[window]?.window, let group = tab.tabGroup, let selected = group.selectedWindow,
            selected !== tab, selected === gateway?.window || tabs.values.contains(where: { $0.window === selected })
        else { return }
        group.selectedWindow = tab
    }
}
