import AppKit
import ElabravaCore

/// The open terminals by tab id, and the control socket's methods on them.
/// The app delegate owns it. Each tab is a `TerminalWindow` of its own,
/// which macOS shows as a tab of a window's tab group.
@MainActor
final class Terminals {
    private struct Entry {
        let window: NSWindow
        let view: TerminalView
        let observer: NSObjectProtocol
        /// The tab bar comes and goes, and the text starts below it.
        let layout: NSKeyValueObservation
    }

    /// A `wait` that has not matched yet.
    private final class Waiter {
        let pattern: Control.Pattern
        let reply: (Control.Response) -> Void
        let id: JSON
        var timeout: DispatchWorkItem?

        init(id: JSON, pattern: Control.Pattern, reply: @escaping (Control.Response) -> Void) {
            self.id = id
            self.pattern = pattern
            self.reply = reply
        }
    }

    /// Makes a window with a terminal for `command` (nil: the shell) in
    /// `directory`, with the tab id it is given; the app delegate sets it.
    var makeWindow: ((Int, String?, String?) -> (NSWindow, TerminalView))?
    /// Reads the config file again, for the control socket's `reload`; the app delegate sets it.
    var reload: (() -> ConfigState.Change)?
    /// The control socket's `quick`; the app delegate sets it.
    var onQuick: ((QuickTerminal.Action) -> Result<JSON, Control.Failure>)?
    /// `session`: the tab of a tmux session, layout or host (`ElabravaApp+TmuxTabs`),
    /// given back when tmux has answered.
    var onSession:
        ((Control.SessionTarget, @escaping @MainActor (Result<(tab: Int, opened: Bool), Control.Failure>) -> Void) -> Void)?
    /// The tab whose tmux client shows the session of a pane (`%3`), given
    /// back when tmux has answered; the app delegate asks tmux.
    var tabOfPane: ((String, @escaping @MainActor (Int?) -> Void) -> Void)?
    /// A tab is closing, while its window is still in its tab group; the
    /// app delegate keeps it for ⇧⌘T.
    var onClosing: ((NSWindow, TerminalView) -> Void)?
    /// The control socket's `palette` in a tab's window, answered when tmux
    /// has given its lines; the app delegate sets it.
    var onPalette: ((TerminalView, String, Bool?, @escaping (JSON) -> Void) -> Void)?
    /// The control socket's `help`: Help › Keyboard Shortcuts over a tab;
    /// the app delegate sets it.
    var onHelp: ((TerminalView) -> Void)?
    /// The control socket's `agents`, answered when tmux has named the
    /// panes' windows; the app delegate sets it (`AgentsController`).
    var onAgents: ((@escaping (JSON) -> Void) -> Void)?
    /// The control socket's `reply`, answered when tmux has taken the text
    /// or failed; the app delegate sets it (`AgentsController`).
    var onReply: ((String, String?, String, @escaping (Result<JSON, Control.Failure>) -> Void) -> Void)?
    /// The control socket's `secret`, answered when the person has; the
    /// app delegate sets it (`ElabravaApp+Secrets`).
    var onSecret: ((SecretRequest, @escaping (Result<SecretRequest.Answer, Control.Failure>) -> Void) -> Void)?
    /// The control socket's `forget`; the app delegate sets it.
    var onForget: ((SecretKey, @escaping (Bool) -> Void) -> Void)?
    /// What macOS lets the notifications do, for `list` (`NotificationPermission.report`);
    /// the app delegate sets it.
    var notifications: (() -> String)?

    /// Shows a window of its own that the control socket opened, behind
    /// the window in front; a test swaps it for a recorder, so that no
    /// window comes on the person's screen.
    var orderIn: @MainActor (_ window: NSWindow, _ front: NSWindow?) -> Void = Terminals.orderIn

    private var entries: [Int: Entry] = [:]
    private var waiters: [Int: [Waiter]] = [:]
    private var lastID = 0

    /// The windows that broadcast input (Window › Broadcast Input).
    let broadcaster = Broadcaster()

    init() {
        broadcaster.tabs = { [weak self] in self?.tabs ?? [] }
    }

    /// A new terminal, as a new tab beside `front` or, when nil, in a new
    /// window; its tab id. The caller shows it. `make` makes a window other
    /// than `makeWindow`'s, such as the quick terminal's panel.
    @discardableResult
    func open(
        command: String? = nil, directory: String? = nil, beside front: NSWindow? = nil,
        make: ((Int, String?, String?) -> (NSWindow, TerminalView))? = nil
    ) -> (id: Int, window: NSWindow, view: TerminalView)? {
        guard let makeWindow = make ?? makeWindow else { return nil }
        lastID += 1
        let id = lastID
        let (window, view) = makeWindow(id, command, directory)
        window.isReleasedWhenClosed = false
        let observer = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.closed(id) } }
        let layout = window.observe(\.contentLayoutRect) { [weak view] _, _ in
            MainActor.assumeIsolated {
                guard let view else { return }
                view.setFrameSize(view.frame.size)
            }
        }
        entries[id] = Entry(window: window, view: view, observer: observer, layout: layout)
        view.onChange = { [weak self] in self?.check(id) }
        // After the observers: the tab bar may come inside this call.
        if let front { front.addTabbedWindow(window, ordered: .above) }
        (window as? TerminalWindow)?.tabBarChanged()
        return (id, window, view)
    }

    /// Every open terminal and its window.
    var all: [(window: NSWindow, view: TerminalView)] { entries.values.map { ($0.window, $0.view) } }

    /// The terminal of `window`, while it is open.
    func view(of window: NSWindow) -> TerminalView? { entries.values.first { $0.window === window }?.view }
    /// Every open terminal by its tab id, in the order they opened.
    var tabs: [(id: Int, window: NSWindow, view: TerminalView)] {
        entries.keys.sorted().map { ($0, entries[$0]!.window, entries[$0]!.view) }
    }

    /// Puts `window` just behind `front` when `front` is on the screen,
    /// else in front: all windows are minimized, or there is none.
    static func orderIn(_ window: NSWindow, behind front: NSWindow?) {
        if let front, front.isVisible {
            window.order(.below, relativeTo: front.windowNumber)
        } else {
            window.orderFront(nil)
        }
    }

    /// Gives a new `window` the size of `front`, its top left a step below
    /// and to the right of `front`'s, as macOS cascades a new document.
    static func cascade(_ window: NSWindow, from front: NSWindow) {
        window.setFrame(front.frame, display: false)
        window.setFrameTopLeftPoint(window.cascadeTopLeft(from: NSPoint(x: front.frame.minX, y: front.frame.maxY)))
    }

    /// The terminal window in front: the key window, else the main window,
    /// else the frontmost one on the screen. Never the quick terminal's
    /// panel, which takes no tabs.
    var frontWindow: NSWindow? {
        let ours = Set(entries.values.filter { $0.window is TerminalWindow }.map { ObjectIdentifier($0.window) })
        let candidates = [NSApp.keyWindow, NSApp.mainWindow].compactMap(\.self) + NSApp.orderedWindows
        return candidates.first { ours.contains(ObjectIdentifier($0)) && $0.isVisible }
            ?? candidates.first { ours.contains(ObjectIdentifier($0)) }
    }

    /// One control request; `reply` gets its answer, at once or, for a
    /// `wait`, when the screen matches or the time is up.
    func handle(_ request: Control.Request, reply: @escaping (Control.Response) -> Void) {
        let id = request.id
        func fail(_ code: Control.Code, _ message: String) {
            reply(Control.Response(id: id, error: Control.Failure(code, message)))
        }
        func answer(_ result: JSON) { reply(Control.Response(id: id, result: result)) }

        if let tab = request.call.tab, entries[tab] == nil { return fail(.noSuchTab, "There is no tab \(tab).") }
        switch request.call {
        case .list:
            var list: [String: JSON] = ["tabs": .array(entries.keys.sorted().map(info))]
            if let notifications { list["notifications"] = .string(notifications()) }
            answer(.object(list))
        case .open(let command, let directory, let newWindow):
            let folder = directory.map { ($0 as NSString).expandingTildeInPath }
            if let folder, !folder.hasPrefix("/") || !FileManager.default.isFolder(atPath: folder) {
                return fail(.badRequest, "`directory` is not a folder: \(folder).")
            }
            let front = frontWindow
            guard let opened = open(command: command, directory: folder, beside: newWindow ? nil : front) else {
                return fail(.badRequest, "Elabrava cannot open a tab now.")
            }
            // The new tab stays behind the person's tab, which keeps the
            // keys: a new window goes behind the window in front, a step
            // below it.
            if newWindow, let front { Self.cascade(opened.window, from: front) }
            if newWindow || front == nil { orderIn(opened.window, front) }
            answer(["tab": info(opened.id)])
        case .send(let tab, let text):
            entries[tab]!.view.send(text)
            answer([:])
        case .keys(let tab, let chords):
            entries[tab]!.view.press(chords)
            answer([:])
        case .screen(let tab):
            answer(screen(tab))
        case .wait(let tab, let pattern, let milliseconds):
            let view = entries[tab]!.view
            if pattern.matches(view.screen.lines, status: view.status.agent.current) { return answer(screen(tab)) }
            let waiter = Waiter(id: id, pattern: pattern, reply: reply)
            let timeout = DispatchWorkItem { [weak self, weak waiter] in
                guard let self, let waiter else { return }
                MainActor.assumeIsolated {
                    self.waiters[tab]?.removeAll { $0 === waiter }
                    waiter.reply(
                        Control.Response(
                            id: waiter.id, error: Control.Failure(.timeout, "The screen did not show it in \(milliseconds) ms.")))
                }
            }
            waiter.timeout = timeout
            waiters[tab, default: []].append(waiter)
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(milliseconds), execute: timeout)
        case .close(let tab):
            entries[tab]!.window.close()
            answer([:])
        case .search(let tab, let text, let show, let regex):
            let view = entries[tab]!.view
            if show { view.showFind(text, regex: regex) }
            let found = view.terminal.find(SearchQuery(text, regex: regex))
            answer(
                Control.search(
                    text, matches: found.matches, history: view.terminal.historyRows, regex: regex,
                    complete: found.complete))
        case .links(let tab):
            answer(Control.links(entries[tab]!.view.terminal.activeLinks()))
        case .hints(let tab):
            let view = entries[tab]!.view
            answer(Control.hints(view.terminal.hints(view.settings.hints)))
        case .reload:
            switch reload?() {
            case .applied: answer(["changed": true])
            case .unchanged: answer(["changed": false])
            case .refused(let problem, _): fail(.badConfig, problem)
            case nil: fail(.badRequest, "Elabrava cannot read its config now.")
            }
        case .zoom(let tab, let step):
            let view = entries[tab]!.view
            view.zoom(step)
            answer(["tab": info(tab), "font_size": .double(view.fontSize)])
        case .quick(let action):
            switch onQuick?(action) {
            case .success(let result): answer(result)
            case .failure(let failure): reply(Control.Response(id: id, error: failure))
            case nil: fail(.badRequest, "Elabrava has no quick terminal now.")
            }
        case .status(.tab(let tab), let report):
            answer(status(tab, report, pane: nil))
        case .status(.pane(let pane), let report):
            guard let tabOfPane else { return fail(.noSuchTab, "No tab shows the session of tmux pane \(pane).") }
            tabOfPane(pane) { [weak self] tab in
                guard let self, let tab, entries[tab] != nil else {
                    return fail(.noSuchTab, "No tab shows the session of tmux pane \(pane).")
                }
                answer(status(tab, report, pane: pane))
            }
        case .ask(.tab(let tab), let report, let askID, let always, let milliseconds):
            ask(tab, report, pane: nil, id: askID, always: always, milliseconds: milliseconds, reply: answer)
        case .ask(.pane(let pane), let report, let askID, let always, let milliseconds):
            guard let tabOfPane else { return fail(.noSuchTab, "No tab shows the session of tmux pane \(pane).") }
            tabOfPane(pane) { [weak self] tab in
                guard let self, let tab, entries[tab] != nil else {
                    return fail(.noSuchTab, "No tab shows the session of tmux pane \(pane).")
                }
                ask(tab, report, pane: pane, id: askID, always: always, milliseconds: milliseconds, reply: answer)
            }
        case .agents:
            guard let onAgents else { return fail(.badRequest, "Elabrava cannot list the agents now.") }
            onAgents(answer)
        case .reply(let pane, let host, let text):
            guard let onReply else { return fail(.badRequest, "Elabrava cannot reply to an agent now.") }
            onReply(pane, host, text) { result in
                switch result {
                case .success(let result): answer(result)
                case .failure(let failure): reply(Control.Response(id: id, error: failure))
                }
            }
        case .session(let target):
            guard let onSession else { return fail(.badRequest, "[tmux] tabs is off, or tmux was not found.") }
            onSession(target) { [weak self] shown in
                switch shown {
                case .success(let shown):
                    guard let self, entries[shown.tab] != nil else { return fail(.noSuchTab, "The tab closed.") }
                    answer(["tab": info(shown.tab), "opened": .bool(shown.opened)])
                case .failure(let failure): reply(Control.Response(id: id, error: failure))
                }
            }
        case .output(let tab, let index, let lines):
            switch entries[tab]!.view.commandOutput(index, tab: tab) {
            case .success(let output): answer(Control.output(output.last(lines), index: index))
            case .failure(let failure): reply(Control.Response(id: id, error: failure))
            }
        case .commands(let tab):
            answer(entries[tab]!.view.commandList)
        case .history(let tab, let format, let path):
            let view = entries[tab]!.view
            Control.history(view.terminal.history(format, look: view.exportLook, title: view.title), format: format, path: path) {
                switch $0 {
                case .success(let result): answer(result)
                case .failure(let failure): reply(Control.Response(id: id, error: failure))
                }
            }
        case .palette(let tab, let text, let show):
            guard let onPalette else { return fail(.badRequest, "Elabrava has no command palette now.") }
            onPalette(entries[tab]!.view, text, show) { reply(Control.Response(id: id, result: $0)) }
        case .help(let target):
            guard let onHelp else { return fail(.badRequest, "Elabrava has no command palette now.") }
            let tab: Int
            switch target {
            case .tab(let id): tab = id
            case .client(let pid):
                guard let found = entries.first(where: { $0.value.view.pid == pid })?.key else {
                    return fail(.noSuchTab, "No tab runs the program \(pid).")
                }
                tab = found
            }
            onHelp(entries[tab]!.view)
            answer(["tab": info(tab)])
        case .color(let tab, let color):
            entries[tab]!.view.choose(color)
            answer(info(tab))
        case .secret(let request):
            guard let onSecret else { return fail(.badRequest, "Elabrava cannot ask for a secret now.") }
            onSecret(request) { result in
                switch result {
                case .success(let secret): answer(secret.json)
                case .failure(let failure): reply(Control.Response(id: id, error: failure))
                }
            }
        case .forget(let key):
            guard let onForget else { return fail(.badRequest, "Elabrava cannot forget a secret now.") }
            onForget(key) { answer(["forgotten": .bool($0)]) }
        }
    }

    /// `status`: a report given to `tab` as the program would have written
    /// it, so the library checks it, and the title, the notification and
    /// the badge follow; the record keeps the tmux `pane` it names.
    private func status(_ tab: Int, _ report: String, pane: String?) -> JSON {
        entries[tab]!.view.receiveStatus(report, pane: pane)
        return info(tab)
    }

    /// `ask`: the report goes to `tab` as `status` gives it, and the answer
    /// waits for the person's click on its notice (`TerminalView.ask`).
    private func ask(
        _ tab: Int, _ report: String, pane: String?, id: String, always: String?, milliseconds: Int,
        reply: @escaping (JSON) -> Void
    ) {
        entries[tab]!.view.ask(report, pane: pane, id: id, always: always, timeout: milliseconds) { [weak self] decision in
            let info = self?.entries[tab] != nil ? self?.info(tab) : nil
            reply(["decision": .string(decision.rawValue), "tab": info ?? .null])
        }
    }

    /// The view of tab `tab`; nil when it closed.
    func view(ofTab tab: Int) -> TerminalView? { entries[tab]?.view }

    /// The tab whose pty is `tty` (`/dev/ttys004`); nil when none is.
    func tab(ofTTY tty: String) -> Int? {
        entries.first { $0.value.view.pty?.terminalName == tty }?.key
    }

    /// The window of tab `tab`; nil when it closed.
    func window(ofTab tab: Int) -> NSWindow? { entries[tab]?.window }

    private func info(_ tab: Int) -> JSON {
        let view = entries[tab]!.view
        view.checkPasswordPrompt()
        view.checkForeground()
        let folder = view.shellFolder
        return Control.Tab(
            id: tab, title: view.title, columns: view.columns, rows: view.rows, pid: view.pid, folder: folder?.shown,
            host: folder?.host,
            progress: view.status.progress.report, bell: view.status.bell.marked, status: view.status.agent,
            secureInput: view.wantsSecureInput, connection: view.connection,
            color: view.tabColor.shown, broadcast: view.inBroadcast
        ).json
    }

    /// The folder the shell of `window`'s terminal reported, when it is
    /// still a folder: a new tab beside it starts there.
    func folder(of window: NSWindow?) -> String? {
        guard let window, let folder = entries.values.first(where: { $0.window === window })?.view.folder else { return nil }
        return FileManager.default.isFolder(atPath: folder) ? folder : nil
    }

    private func screen(_ tab: Int) -> JSON {
        let view = entries[tab]!.view
        return Control.screen(view.screen, title: view.title, columns: view.columns, rows: view.rows)
    }

    /// Answers the waits on a tab whose screen now shows what they wait for.
    private func check(_ tab: Int) {
        guard let pending = waiters[tab], !pending.isEmpty, let view = entries[tab]?.view else { return }
        let lines = view.screen.lines
        let (matched, waiting) = pending.reduce(into: ([Waiter](), [Waiter]())) { split, waiter in
            if waiter.pattern.matches(lines, status: view.status.agent.current) {
                split.0.append(waiter)
            } else {
                split.1.append(waiter)
            }
        }
        guard !matched.isEmpty else { return }
        waiters[tab] = waiting
        let result = screen(tab)
        for waiter in matched {
            waiter.timeout?.cancel()
            waiter.reply(Control.Response(id: waiter.id, result: result))
        }
    }

    private func closed(_ tab: Int) {
        if let entry = entries[tab] { onClosing?(entry.window, entry.view) }
        guard let entry = entries.removeValue(forKey: tab) else { return }
        // The window's last tab closed: its broadcast ends.
        broadcaster.prune()
        entry.view.hangUp()
        NotificationCenter.default.removeObserver(entry.observer)
        entry.layout.invalidate()
        for waiter in waiters.removeValue(forKey: tab) ?? [] {
            waiter.timeout?.cancel()
            waiter.reply(Control.Response(id: waiter.id, error: Control.Failure(.noSuchTab, "Tab \(tab) closed.")))
        }
    }
}
