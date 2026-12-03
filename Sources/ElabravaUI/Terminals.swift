import AppKit
import ElabravaCore

/// The open terminals by tab id, and the control socket's methods on them.
/// The app delegate owns it. A tab is a window for now; when tabs come, the
/// ids stay and only `open` and `close` change.
@MainActor
final class Terminals {
    private struct Entry {
        let window: NSWindow
        let view: TerminalView
        let observer: NSObjectProtocol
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

    private var entries: [Int: Entry] = [:]
    private var waiters: [Int: [Waiter]] = [:]
    private var lastID = 0

    /// A new terminal in a new window; its tab id.
    @discardableResult
    func open(command: String? = nil, directory: String? = nil) -> (id: Int, window: NSWindow, view: TerminalView)? {
        guard let makeWindow else { return nil }
        lastID += 1
        let id = lastID
        let (window, view) = makeWindow(id, command, directory)
        window.isReleasedWhenClosed = false
        let observer = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.closed(id) } }
        entries[id] = Entry(window: window, view: view, observer: observer)
        view.onChange = { [weak self] in self?.check(id) }
        return (id, window, view)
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
        case .open(let command, let directory):
            let folder = directory.map { ($0 as NSString).expandingTildeInPath }
            var isFolder: ObjCBool = false
            if let folder,
                !folder.hasPrefix("/") || !FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder)
                    || !isFolder.boolValue
            {
                return fail(.badRequest, "`directory` is not a folder: \(folder).")
            }
            guard let opened = open(command: command, directory: folder) else {
                return fail(.badRequest, "Elabrava cannot open a window now.")
            }
            opened.window.orderFront(nil)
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
            if pattern.matches(entries[tab]!.view.screen.lines) { return answer(screen(tab)) }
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
        }
    }

    private func info(_ tab: Int) -> JSON {
        let view = entries[tab]!.view
        return Control.Tab(id: tab, title: view.title, columns: view.columns, rows: view.rows, pid: view.pid).json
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
            if waiter.pattern.matches(lines) { split.0.append(waiter) } else { split.1.append(waiter) }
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
        guard let entry = entries.removeValue(forKey: tab) else { return }
        entry.view.hangUp()
        NotificationCenter.default.removeObserver(entry.observer)
        for waiter in waiters.removeValue(forKey: tab) ?? [] {
            waiter.timeout?.cancel()
            waiter.reply(Control.Response(id: waiter.id, error: Control.Failure(.noSuchTab, "Tab \(tab) closed.")))
        }
    }
}
