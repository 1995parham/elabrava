import AppKit
import ElabravaCore

/// The session across launches (`[session] restore`) and the tabs closed
/// last, for ⇧⌘T. The core holds the model and the file; this reads the
/// windows into it and opens them again through `Terminals`. Only
/// `TerminalWindow`s count: the quick terminal is never saved or reopened.
@MainActor
final class SessionKeeper {
    /// Where a closed tab was: the tab to its left and the other tabs of its
    /// window, held weakly, and the window's frame.
    struct Place {
        final class Weak {
            weak var window: NSWindow?
            init(_ window: NSWindow) { self.window = window }
        }

        let left: Weak?
        let others: [Weak]
        let frame: CGRect
    }

    /// The session's file; nil when this copy keeps none (`Session.url`).
    let url: URL?
    private let terminals: Terminals
    private(set) var closed = ClosedTabs<Place>()
    private var terminateSignal: DispatchSourceSignal?

    init(url: URL?, terminals: Terminals) {
        self.url = url
        self.terminals = terminals
    }

    // MARK: Across launches

    /// The windows now, from the back to the front, each with its tabs from
    /// left to right.
    func capture() -> Session {
        let views = Dictionary(
            // A tmux tab is tmux's to keep: it comes back with the next attach.
            terminals.all.filter { $0.window is TerminalWindow && !($0.window is TmuxTabWindow) }.map {
                (ObjectIdentifier($0.window), $0.view)
            },
            uniquingKeysWith: { first, _ in first })
        var seen = Set<ObjectIdentifier>()
        var groups: [[NSWindow]] = []
        for (window, _) in terminals.all {
            guard let window = window as? TerminalWindow else { continue }
            let tabs = window.tabs.filter { views[ObjectIdentifier($0)] != nil }
            guard let first = tabs.first, seen.insert(ObjectIdentifier(first)).inserted else { continue }
            groups.append(tabs)
        }
        // NSApp.orderedWindows is front to back; a window not in it (one
        // that is minimized) goes to the back.
        let order = NSApp.orderedWindows
        func depth(_ group: [NSWindow]) -> Int { group.compactMap { order.firstIndex(of: $0) }.min() ?? Int.max }
        let backToFront = groups.sorted { depth($0) > depth($1) }
        return Session(
            windows: backToFront.map { tabs in
                let selected = tabs.first?.tabGroup?.selectedWindow.flatMap { tabs.firstIndex(of: $0) } ?? 0
                return Session.Window(
                    frame: Session.Frame(tabs[selected].frame),
                    tabs: tabs.map {
                        let view = views[ObjectIdentifier($0)]
                        return Session.Tab(folder: view?.folder, title: Self.title(of: $0, view: view))
                    },
                    selected: selected)
            })
    }

    /// Writes the windows now to the file; with `restore` off, removes the
    /// file, so an old session does not come back when it is on again.
    func save(restore: Bool) {
        guard let url else { return }
        guard restore else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        do {
            try capture().save(to: url)
        } catch {
            NSLog("Elabrava: could not save the session to %@: %@", url.path, String(describing: error))
        }
    }

    /// Opens the saved windows again, each tab with a new shell in its
    /// folder; the window in front, or nil when there was none to open.
    /// Where the first saved window was, on a screen that is there now;
    /// `[tmux] tabs` opens its window there.
    func lastFrame() -> NSRect? {
        guard let url, let first = Session.load(from: url)?.windows.first else { return nil }
        return Session.place(first.frame.rect, on: NSScreen.screens.map(\.visibleFrame))
    }

    func restore() -> NSWindow? {
        guard let url, let session = Session.load(from: url) else { return nil }
        let screens = NSScreen.screens.map(\.visibleFrame)
        var front: NSWindow?
        for saved in session.windows {
            var opened: [NSWindow] = []
            for tab in saved.tabs {
                guard let (_, window, _) = terminals.open(directory: Self.folder(tab.folder), beside: opened.last)
                else { continue }
                window.title = SecureInput.withoutLock(tab.title)
                if opened.isEmpty {
                    if let frame = Session.place(saved.frame.rect, on: screens) { window.setFrame(frame, display: false) }
                    // A window of its own, even when macOS prefers tabs.
                    window.tabbingMode = .disallowed
                    window.orderFront(nil)
                    window.tabbingMode = .automatic
                }
                opened.append(window)
            }
            guard !opened.isEmpty else { continue }
            let selected = opened[min(saved.selected, opened.count - 1)]
            selected.orderFront(nil)
            front = selected
        }
        return front
    }

    /// Saves the session also when the app is told to stop with SIGTERM
    /// (`kill`, `killall`): the app then quits as with ⌘Q.
    func quitOnTerminate() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        source.resume()
        terminateSignal = source
    }

    // MARK: Closed tabs

    /// Keeps a tab that is closing, with where it was.
    func closing(_ window: NSWindow, view: TerminalView) {
        guard let window = window as? TerminalWindow, !(window is TmuxTabWindow) else { return }
        let tabs = window.tabs
        let index = tabs.firstIndex(of: window)
        let left = index.flatMap { $0 > 0 ? tabs[$0 - 1] : nil }
        let place = Place(
            left: left.map(Place.Weak.init), others: tabs.filter { $0 !== window }.map(Place.Weak.init), frame: window.frame)
        closed.push(.init(folder: view.folder, title: Self.title(of: window, view: view), place: place))
    }

    /// The title a tab is kept with: none while its shell is on a server,
    /// since it opens again as a local shell, and the title can name what
    /// runs there.
    static func title(of window: NSWindow, view: TerminalView?) -> String {
        view?.shellFolder?.host == nil ? SecureInput.withoutLock(window.title) : ""
    }

    /// ⇧⌘T: the tab closed last, with a new shell in its folder, in its
    /// window when that is still open (to the right of the tab that was on
    /// its left), else in a new window where its window was.
    func reopen() {
        guard let entry = closed.pop() else { return }
        let place = entry.place
        let beside = ([place.left].compactMap(\.self) + place.others).compactMap(\.window).first {
            terminals.view(of: $0) != nil
        }
        guard let (_, window, _) = terminals.open(directory: Self.folder(entry.folder), beside: beside) else { return }
        window.title = entry.title
        if beside == nil, let frame = Session.place(place.frame, on: NSScreen.screens.map(\.visibleFrame)) {
            window.setFrame(frame, display: false)
        }
        window.makeKeyAndOrderFront(nil)
    }

    private static func folder(_ folder: String?) -> String? {
        Session.folder(folder) { path in
            var isFolder: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && isFolder.boolValue
        }
    }
}
