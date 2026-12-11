import AppKit
import ElabravaCore
import os

/// What the person's own keys reach: the menus, tmux and the program. The
/// tests swap each side effect for a recorder.
@MainActor
struct KeyBindingState {
    /// The menu that `menu:` looks in; the app's own by default.
    var menu: () -> NSMenu? = { NSApp.mainMenu }
    /// Sends a menu item's action to its target; `NSApp.sendAction` by default.
    var send: (Selector, AnyObject, Any?) -> Void = { action, target, sender in
        NSApp.sendAction(action, to: target, from: sender)
    }
    /// tmux for `tmux:`; a test gives a fake one.
    var tmux: () -> (program: String, environment: [String: String], server: String?)? = {
        let environment = ProcessInfo.processInfo.environment
        return TmuxTabs.program(environment: environment).map { ($0, environment, nil) }
    }
    /// The ssh host and the tmux session of a host's tab (`[tmux] tabs`),
    /// whose `tmux:` runs on the host; the app sets it.
    var host: (name: String, session: String)?
    /// The folder of the hosts' shared connections (`RemoteTmux`).
    var controlPath: () -> String? = {
        RemoteTmux.controlFolder(environment: ProcessInfo.processInfo.environment).map(RemoteTmux.controlPath)
    }
    /// Where `text:` and `keys:` bytes go instead of the pty; a test reads them.
    var output: ((Data) -> Void)?
    /// How each `tmux:` ended, for the tests.
    var onTmux: ((KeyBindings.TmuxOutcome) -> Void)?
    /// What was logged already: each problem once.
    var logged = Set<String>()
}

/// `[keybindings]` (`docs/specs/keybindings.md`): a bound chord acts before
/// the menus' key equivalents and before the program. They apply while the
/// terminal view has the keys: in a tab and in the quick terminal, not in
/// the find bar or the command palette, and not to the control socket's
/// `keys`, which are the program's.
extension TerminalView {
    private static let bindingLog = Logger(subsystem: "me.parham1995.elabrava", category: "keybindings")

    /// AppKit asks the key window's views before the main menu; a bound
    /// chord goes to `keyDown`, which runs it, or types it for `none`.
    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, window?.firstResponder === self, boundAction(event) != nil else {
            return super.performKeyEquivalent(with: event)
        }
        keyDown(with: event)
        return true
    }

    /// What the key of `event` is bound to.
    func boundAction(_ event: NSEvent) -> KeyBindings.Action? {
        settings.keyBindings.action(keyCode: event.keyCode, mods: KeyMods(macFlags: event.modifierFlags.rawValue))
    }

    /// Runs the binding of `event`'s key; false when it has none or it is
    /// `none`, so the key goes on to the program.
    func bindingKey(_ event: NSEvent) -> Bool {
        guard let action = boundAction(event), action != .unbound else { return false }
        if event.isARepeat, !action.repeats { return true }
        run(action)
        return true
    }

    /// Does what a binding does, as its key would: from the key or from
    /// its line in Help › Keyboard Shortcuts. `none` does nothing.
    func run(_ action: KeyBindings.Action) {
        switch action {
        case .text(let text): sendBound(Data(text.utf8))
        case .keys(let chords): for chord in chords { sendBound(chord.bytes(in: terminal)) }
        case .menu(let item): runMenuItem(item)
        case .tmux(let command): runTmux(command)
        case .unbound: break
        }
    }

    /// Bytes of a binding for the program, as a typed key's: the view goes
    /// back to the bottom.
    private func sendBound(_ bytes: Data) {
        guard !bytes.isEmpty else { return }
        if let output = keyBindings.output { return output(bytes) }
        if !terminal.isAtBottom {
            terminal.scrollToBottom()
            needsDisplay = true
        }
        write(bytes)
    }

    // MARK: menu:

    /// Sends the item's action to the object that takes it from this view,
    /// as the command palette does, when that object enables it.
    private func runMenuItem(_ wanted: KeyBindings.MenuItem) {
        let item = keyBindings.menu().flatMap { Self.menuItem(wanted, in: $0) }
        let action: Selector
        switch wanted {
        case .path(let steps):
            guard let found = item?.action else { return logBinding("menu: no item \(steps.joined(separator: " > "))") }
            action = found
        case .selector(let name):
            action = NSSelectorFromString(name)
        }
        guard let target = item?.target ?? CommandPaletteController.target(for: action, from: self) else {
            return logBinding("menu: nothing takes \(NSStringFromSelector(action))")
        }
        if let item, !CommandPaletteController.isEnabled(item, target: target) { return }
        keyBindings.send(action, target, item ?? self)
    }

    /// The item a binding names in `menu`: by its titles, a submenu's
    /// title for each step and the item's for the last (the app's menu,
    /// whose title is empty, is "Elabrava"); or the first item with the
    /// selector.
    static func menuItem(_ wanted: KeyBindings.MenuItem, in menu: NSMenu) -> NSMenuItem? {
        switch wanted {
        case .path(let steps):
            var items = menu.items
            for (index, step) in steps.enumerated() {
                let last = index == steps.count - 1
                let found = items.first { item in
                    guard !item.isSeparatorItem, last == (item.submenu == nil) else { return false }
                    let app = index == 0 && item === menu.items.first
                    let names = [item.title, item.submenu?.title ?? ""] + (app ? ["Elabrava"] : [])
                    return names.contains { !$0.isEmpty && KeyBindings.title($0, matches: step) }
                }
                guard let found else { return nil }
                if last { return found }
                items = found.submenu?.items ?? []
            }
            return nil
        case .selector(let name):
            let action = NSSelectorFromString(name)
            func search(_ menu: NSMenu) -> NSMenuItem? {
                for item in menu.items {
                    if item.action == action { return item }
                    if let submenu = item.submenu, let found = search(submenu) { return found }
                }
                return nil
            }
            return search(menu)
        }
    }

    // MARK: tmux:

    /// Runs `command` off the main thread in the tab's tmux client (or on
    /// its host's session); a tab that is no tmux client does nothing.
    private func runTmux(_ command: String) {
        guard let tmux = keyBindings.tmux() else { return logBinding("tmux: tmux was not found") }
        let place: KeyBindings.TmuxPlace
        if let host = keyBindings.host {
            guard let path = keyBindings.controlPath() else { return logBinding("tmux: no shared ssh connection") }
            place = .host(host.name, session: host.session, controlPath: path)
        } else {
            guard let pid else { return logBinding("tmux: the tab runs no program") }
            place = .client(pid: pid)
        }
        TmuxTabs.ask({
            KeyBindings.runTmux(command, at: place, tmux: tmux.program, environment: tmux.environment, server: tmux.server)
        }) {
            [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case .ran: break
            case .noClient: logBinding("tmux: the tab's program is not a tmux client")
            case .failed(let error): logBinding("tmux: \(command): \(error)")
            }
            keyBindings.onTmux?(outcome)
        }
    }

    /// Logs a binding's problem once for this tab.
    private func logBinding(_ problem: String) {
        guard keyBindings.logged.insert(problem).inserted else { return }
        Self.bindingLog.info("\(problem, privacy: .public)")
    }
}
