import AppKit
import ElabravaCore
import UniformTypeIdentifiers

/// Opens and shows files for the palette's own actions; the tests swap it
/// for a recorder, so no editor and no Finder window opens.
@MainActor
protocol PaletteOpening {
    /// Opens a file in the app macOS picks for it.
    func open(_ url: URL)
    /// Shows a file or a folder in the Finder.
    func reveal(_ url: URL)
}

/// The real opener: `NSWorkspace`. A file whose kind no app claims (a
/// `.toml` on a fresh Mac) opens in the app for plain text.
struct WorkspaceOpener: PaletteOpening {
    func open(_ url: URL) {
        let workspace = NSWorkspace.shared
        let app = workspace.urlForApplication(toOpen: url) ?? workspace.urlForApplication(toOpen: .plainText)
        guard let app else { return }
        workspace.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

/// The command palette's items and what each one does: the enabled items
/// of the main menu (for the terminal the palette opens over), every open
/// tab, and the palette's own actions. It keeps the recently used items
/// while the app runs. The app delegate owns it.
@MainActor
final class CommandPaletteController {
    private let terminals: Terminals
    private let configURL: URL
    var opener: PaletteOpening = WorkspaceOpener()
    /// The main menu it lists; the app's own by default.
    var menu: () -> NSMenu? = { NSApp.mainMenu }
    /// tmux, for the bindings of a tab whose program is a tmux client; a
    /// test gives one with a private server.
    var tmux: () -> (program: String, environment: [String: String], server: String?)? = {
        let environment = ProcessInfo.processInfo.environment
        return TmuxTabs.program(environment: environment).map { ($0, environment, nil) }
    }
    /// Shows a tmux window: its session's tab, then the window. Nil while
    /// `[tmux] tabs` is off, and then the palette lists no windows.
    var showTmuxWindow: () -> ((TmuxWindows.Window) -> Void)? = { nil }
    private(set) var history = PaletteHistory()

    init(terminals: Terminals, configURL: URL) {
        self.terminals = terminals
        self.configURL = configURL
    }

    /// ⇧⌘P: opens the palette over `view`, with the keys, or closes it.
    func toggle(in view: TerminalView) {
        if view.commandPalette != nil {
            view.closePalette()
        } else {
            show(in: view, focus: true)
        }
    }

    /// Opens the palette over `view` with `query`, or gives an open one the
    /// text.
    @discardableResult
    func show(in view: TerminalView, query: String = "", focus: Bool) -> CommandPalette {
        if let open = view.commandPalette {
            return view.showPalette(items: open.items, recent: history.ids, query: query, focus: focus) { _ in }
        }
        // Each palette keeps its own actions: their targets come from its
        // view, and another window's palette may be open at the same time.
        let entries = self.entries(for: view)
        let actions = Dictionary(entries.map { ($0.item.id, $0.run) }, uniquingKeysWith: { first, _ in first })
        return view.showPalette(items: entries.map(\.item), recent: history.ids, query: query, focus: focus) {
            [weak self] item in
            guard let action = actions[item.id] else { return }
            self?.history.use(item.id)
            action()
        }
    }

    /// The control socket's `palette`: opens (`show` true) or closes (false)
    /// the palette over `view`, and gives the items `text` finds.
    func handle(_ view: TerminalView, text: String, show: Bool?) -> JSON {
        switch show {
        case true?: self.show(in: view, query: text, focus: false)
        case false?: view.closePalette()
        case nil: break
        }
        if let open = view.commandPalette, open.field.stringValue == text {
            return Control.palette(open.rows, open: true)
        }
        let rows = Palette.rank(entries(for: view).map(\.item), query: text, recent: history.ids)
        return Control.palette(rows, open: view.commandPalette != nil)
    }

    // MARK: The items

    typealias Entry = (item: PaletteItem, run: () -> Void)

    /// Every item for a palette over `view`: the menu's actions, the tabs,
    /// then the palette's own.
    func entries(for view: TerminalView) -> [Entry] {
        var entries: [Entry] = []
        if let menu = menu() { entries += menuEntries(menu, title: "", from: view) }
        entries += tabEntries()
        entries += tmuxEntries(for: view)
        entries += tmuxWindowEntries()
        entries += tmuxSearchEntries(for: view)
        entries += ownEntries()
        var seen = Set<String>()
        return entries.filter { seen.insert($0.item.id).inserted }
    }

    /// The items of `menu` and its submenus that are enabled for a terminal
    /// view: each one's action goes to the object the responder chain from
    /// `responder` gives, and that object's validation decides. Hidden
    /// items (⌘1 to ⌘9, the second Bigger), the window list and the palette
    /// itself are left out.
    func menuEntries(_ menu: NSMenu, title: String, from responder: NSResponder) -> [Entry] {
        var entries: [Entry] = []
        for item in menu.items where !item.isSeparatorItem && !item.isHidden {
            if let submenu = item.submenu {
                let name = submenu.title.isEmpty ? (title.isEmpty ? "Elabrava" : title) : submenu.title
                entries += menuEntries(submenu, title: name, from: responder)
                continue
            }
            guard let action = item.action, !item.title.isEmpty, action != #selector(ElabravaApp.showCommandPalette(_:)),
                action != #selector(NSWindow.makeKeyAndOrderFront(_:)), !(item.representedObject is NSWindow),
                let target = item.target ?? Self.target(for: action, from: responder),
                Self.isEnabled(item, target: target)
            else { continue }
            let mask = item.keyEquivalentModifierMask
            let shortcut = Shortcut(
                key: item.keyEquivalent, control: mask.contains(.control), option: mask.contains(.option),
                shift: mask.contains(.shift), command: mask.contains(.command))
            let name = title.isEmpty ? "Elabrava" : title
            let palette = PaletteItem(
                id: "menu:\(name)/\(item.title)", title: item.title, detail: name, shortcut: shortcut.text,
                keywords: Palette.keywords(forMenuTitle: item.title))
            entries.append((palette, { [weak item] in if let item { NSApp.sendAction(action, to: target, from: item) } }))
        }
        return entries
    }

    /// The object that takes `action` from `responder`, as `NSApp.sendAction`
    /// finds it with a nil target, from that responder instead of the key
    /// window's: the responder chain, the window's delegate, the app, the
    /// app's delegate.
    static func target(for action: Selector, from responder: NSResponder) -> AnyObject? {
        var next: NSResponder? = responder
        while let current = next {
            if current.responds(to: action) { return current }
            next = current.nextResponder
        }
        let window = (responder as? NSView)?.window ?? responder as? NSWindow
        let others: [AnyObject?] = [window?.delegate, NSApp, NSApp.delegate]
        return others.compactMap(\.self).first { $0.responds(to: action) }
    }

    /// Whether `target` enables `item`, as the menu's own validation asks.
    static func isEnabled(_ item: NSMenuItem, target: AnyObject) -> Bool {
        if let menu = item.menu, !menu.autoenablesItems { return item.isEnabled }
        if let validator = target as? NSMenuItemValidation { return validator.validateMenuItem(item) }
        if let validator = target as? NSUserInterfaceValidations { return validator.validateUserInterfaceItem(item) }
        return true
    }

    /// "Go to Tab: …" for every terminal window, with its folder.
    private func tabEntries() -> [Entry] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return terminals.tabs.filter { $0.window is TerminalWindow }.map { tab in
            let item = PaletteItem(
                id: "tab:\(tab.id)", title: "Go to Tab: \(Tabs.title(tab.view.title))",
                detail: tab.view.shellFolder.map { $0.host == nil ? Palette.abbreviate($0.path, home: home) : $0.shown } ?? "",
                keywords: ["Switch Tab", "Select Tab"])
            return (item, { [weak window = tab.window] in window?.makeKeyAndOrderFront(nil) })
        }
    }

    /// The bindings of tmux's prefix table when `view`'s program is a tmux
    /// client (a tab of `[tmux] tabs`, or any shell that `exec`ed tmux);
    /// each runs in that client as the prefix and its key would.
    func tmuxEntries(for view: TerminalView) -> [Entry] {
        guard let pid = view.pid, let tmux = tmux() else { return [] }
        let clients = TmuxTabs.clients(tmux: tmux.program, environment: tmux.environment, server: tmux.server) ?? [:]
        guard let client = clients[pid],
            let (prefix, bindings) = TmuxBindings.read(
                tmux: tmux.program, environment: tmux.environment, server: tmux.server)
        else { return [] }
        return TmuxBindings.items(prefix: prefix, bindings: bindings).compactMap { item in
            guard let key = TmuxBindings.key(item.id) else { return nil }
            let arguments = TmuxBindings.arguments(client: client.name, prefix: prefix, key: key)
            return (item, { Self.run(tmux.program, arguments, environment: tmux.environment, server: tmux.server) })
        }
    }

    /// "Main: 2 nvim" for every window of every session of the default
    /// server, while `[tmux] tabs` is on.
    func tmuxWindowEntries() -> [Entry] {
        guard let show = showTmuxWindow(), let tmux = tmux() else { return [] }
        let windows = TmuxWindows.read(tmux: tmux.program, environment: tmux.environment, server: tmux.server)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return zip(TmuxWindows.items(windows, home: home), windows).map { item, window in (item, { show(window) }) }
    }

    static let tmuxSearchPlaceholder = "Find a line in every tmux pane"

    /// "Search All tmux Panes", while `[tmux] tabs` is on: a palette of the
    /// lines of every pane (`TmuxPaneSearch`) over `view`.
    func tmuxSearchEntries(for view: TerminalView) -> [Entry] {
        guard showTmuxWindow() != nil, tmux() != nil else { return [] }
        let item = PaletteItem(
            id: "palette:tmux-search", title: "Search All tmux Panes", detail: "tmux",
            keywords: ["Find in Sessions", "Grep Panes"])
        return [(item, { [weak self, weak view] in if let view { self?.searchTmux(over: view) } })]
    }

    /// Reads the panes off the main thread, then shows their lines over
    /// `view`; the line picked shows in its pane, found in copy mode.
    func searchTmux(over view: TerminalView) {
        guard let tmux = tmux() else { return }
        Task.detached { [weak self, weak view] in
            let lines = TmuxPaneSearch.read(tmux: tmux.program, environment: tmux.environment, server: tmux.server)
            await MainActor.run {
                guard let show = self?.showTmuxWindow(), let view else { return }
                view.closePalette()
                view.showPalette(
                    items: TmuxPaneSearch.items(lines), recent: [], focus: true, placeholder: Self.tmuxSearchPlaceholder,
                    rank: TmuxPaneSearch.rank
                ) { item in
                    guard let line = TmuxPaneSearch.line(item.id, in: lines) else { return }
                    show(line.window)
                    Self.run(
                        tmux.program, TmuxPaneSearch.arguments(showing: line), environment: tmux.environment,
                        server: tmux.server)
                }
            }
        }
    }

    /// Runs tmux and does not wait for it.
    static func run(_ program: String, _ arguments: [String], environment: [String: String], server: String?) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = (server.map { ["-L", $0] } ?? []) + arguments
        process.environment = TmuxTabs.outside(environment)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }

    /// The palette's own actions: the config file in the editor and in the
    /// Finder.
    private func ownEntries() -> [Entry] {
        [
            (
                PaletteItem(
                    id: "palette:open-config", title: "Open Config File", detail: "Elabrava",
                    keywords: ["Edit Settings", "Preferences", "config.toml"]),
                { [weak self] in self?.openConfig() }
            ),
            (
                PaletteItem(
                    id: "palette:show-config", title: "Show Config Folder", detail: "Elabrava",
                    keywords: ["Reveal in Finder", "Settings Folder"]),
                { [weak self] in self?.revealConfig() }
            ),
        ]
    }

    /// Opens the config file in the editor; a file that is not there yet is
    /// written first with every setting at its default, as `--print-config`
    /// gives it.
    func openConfig() {
        let manager = FileManager.default
        if !manager.fileExists(atPath: configURL.path) {
            do {
                try manager.createDirectory(at: configURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try ConfigFile.template.write(to: configURL, atomically: true, encoding: .utf8)
            } catch {
                NSLog("Elabrava: cannot write %@: %@", configURL.path, String(describing: error))
                return
            }
        }
        opener.open(configURL)
    }

    /// Shows the config file in the Finder, or its folder while the file is
    /// not there.
    func revealConfig() {
        let manager = FileManager.default
        let folder = configURL.deletingLastPathComponent()
        if manager.fileExists(atPath: configURL.path) { return opener.reveal(configURL) }
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        opener.reveal(folder)
    }
}
