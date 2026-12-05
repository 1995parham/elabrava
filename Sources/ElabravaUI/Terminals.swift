import AppKit
import ElabravaCore

/// The open terminals by tab id, and the control socket's methods on them.
/// The app delegate owns it. Each tab is a `TerminalWindow` of its own,
/// which macOS shows as a tab of a window's tab group.
@MainActor
final class Terminals {
    private struct Entry {
        let window: NSWindow
        /// A tmux tab's is its active pane, which changes (`show`).
        var view: TerminalView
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
    /// `session`: the tab of a tmux session, layout or host (`ElabravaApp+TmuxTabs`).
    var onSession: ((Control.SessionTarget) -> Result<(tab: Int, opened: Bool), Control.Failure>)?
    /// The tab whose tmux client shows the session of a pane (`%3`); the
    /// app delegate asks tmux.
    var tabOfPane: ((String) -> Int?)?
    /// A tab is closing, while its window is still in its tab group; the
    /// app delegate keeps it for ⇧⌘T.
    var onClosing: ((NSWindow, TerminalView) -> Void)?
    /// The control socket's `palette` in a tab's window; the app delegate sets it.
    var onPalette: ((TerminalView, String, Bool?) -> JSON)?

    /// Shows a window of its own that the control socket opened, behind
    /// the window in front; a test swaps it for a recorder, so that no
    /// window comes on the person's screen.
    var orderIn: @MainActor (_ window: NSWindow, _ front: NSWindow?) -> Void = Terminals.orderIn

    private var entries: [Int: Entry] = [:]
    private var waiters: [Int: [Waiter]] = [:]
    private var lastID = 0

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
        return (id, window, view)
    }

    /// The control socket reads and types into `view` in `window`'s tab
    /// from now on: a tmux tab's active pane changed.
    func show(_ view: TerminalView, in window: NSWindow) {
        guard let id = entries.first(where: { $0.value.window === window })?.key else { return }
        entries[id]?.view = view
        view.onChange = { [weak self] in self?.check(id) }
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
            answer(["tabs": .array(entries.keys.sorted().map(info))])
        case .open(let command, let directory, let newWindow):
            let folder = directory.map { ($0 as NSString).expandingTildeInPath }
            var isFolder: ObjCBool = false
            if let folder,
                !folder.hasPrefix("/") || !FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder)
                    || !isFolder.boolValue
            {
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
            let window = entries[tab]!.window
            // A tmux tab closes when tmux has killed its window.
            if let tmux = window as? TmuxTabWindow { tmux.killWithoutAsking() } else { window.close() }
            answer([:])
        case .search(let tab, let text, let show):
            let view = entries[tab]!.view
            if show { view.showFind(text) }
            answer(Control.search(text, matches: view.terminal.search(text), history: view.terminal.historyRows))
        case .links(let tab):
            answer(Control.links(entries[tab]!.view.terminal.activeLinks()))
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
        case .status(let target, let report):
            let tab: Int
            switch target {
            case .tab(let id): tab = id
            case .pane(let pane):
                guard let id = tabOfPane?(pane), entries[id] != nil else {
                    return fail(.noSuchTab, "No tab shows the session of tmux pane \(pane).")
                }
                tab = id
            }
            // As the program would have written it: the library checks it,
            // and the title, the notification and the badge follow.
            entries[tab]!.view.output(Data("\u{1B}]7501;\(report)\u{1B}\\".utf8))
            answer(info(tab))
        case .session(let target):
            switch onSession?(target) {
            case .success(let shown): answer(["tab": info(shown.tab), "opened": .bool(shown.opened)])
            case .failure(let failure): reply(Control.Response(id: id, error: failure))
            case nil: fail(.badRequest, "[tmux] tabs is off, or tmux was not found.")
            }
        case .output(let tab, let index, let lines):
            switch entries[tab]!.view.commandOutput(index, tab: tab) {
            case .success(let output): answer(Control.output(output.last(lines), index: index))
            case .failure(let failure): reply(Control.Response(id: id, error: failure))
            }
        case .commands(let tab):
            answer(entries[tab]!.view.commandList)
        case .palette(let tab, let text, let show):
            guard let result = onPalette?(entries[tab]!.view, text, show) else {
                return fail(.badRequest, "Elabrava has no command palette now.")
            }
            answer(result)
        }
    }

    private func info(_ tab: Int) -> JSON {
        let view = entries[tab]!.view
        view.checkPasswordPrompt()
        view.checkForeground()
        let folder = view.shellFolder
        return Control.Tab(
            id: tab, title: view.title, columns: view.columns, rows: view.rows, pid: view.pid, folder: folder?.shown,
            host: folder?.host,
            progress: view.status.progress.report, bell: view.status.bell.marked, status: view.status.agent,
            secureInput: view.wantsSecureInput
        ).json
    }

    /// The folder the shell of `window`'s terminal reported, when it is
    /// still a folder: a new tab beside it starts there.
    func folder(of window: NSWindow?) -> String? {
        guard let window, let folder = entries.values.first(where: { $0.window === window })?.view.folder else { return nil }
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder) && isFolder.boolValue ? folder : nil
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
        entry.view.hangUp()
        NotificationCenter.default.removeObserver(entry.observer)
        entry.layout.invalidate()
        for waiter in waiters.removeValue(forKey: tab) ?? [] {
            waiter.timeout?.cancel()
            waiter.reply(Control.Response(id: waiter.id, error: Control.Failure(.noSuchTab, "Tab \(tab) closed.")))
        }
    }
}
