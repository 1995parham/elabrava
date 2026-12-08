import AppKit
import ElabravaCore

/// The windows that broadcast input (Window › Broadcast Input), and the
/// tabs that get a copy of what is typed (`Broadcast`, core). A window is
/// its tab group: a tab that joins the group joins the broadcast, a tab
/// that moves to another window gets a group of its own and leaves it, and
/// the broadcast ends when the window's last tab closes. `Terminals` owns it.
@MainActor
final class Broadcaster {
    /// The tab groups that broadcast.
    private let groups = NSHashTable<NSWindowTabGroup>.weakObjects()
    /// A broadcasting group's windows come and go: the titles' marks follow.
    private var watches: [ObjectIdentifier: NSKeyValueObservation] = [:]
    /// Every open tab; `Terminals` sets it.
    var tabs: () -> [(id: Int, window: NSWindow, view: TerminalView)] = { [] }

    /// Whether `window`'s tab group broadcasts.
    func broadcasts(in window: NSWindow) -> Bool {
        guard window is TerminalWindow, let group = window.tabGroup else { return false }
        return isOn(group)
    }

    /// Whether `group` broadcasts.
    func isOn(_ group: NSWindowTabGroup) -> Bool { groups.contains(group) }

    /// Window › Broadcast Input: turns the broadcast of `window`'s tab group
    /// on or off.
    func toggle(_ window: NSWindow) {
        guard window is TerminalWindow, let group = window.tabGroup else { return }
        if groups.contains(group) { return end(group) }
        groups.add(group)
        watches[ObjectIdentifier(group)] = group.observe(\.windows) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    /// Ends the broadcast of each group with no open tab left: its window
    /// closed.
    func prune() {
        let open = tabs().compactMap { $0.window.tabGroup.map(ObjectIdentifier.init) }
        for group in groups.allObjects where !open.contains(ObjectIdentifier(group)) { end(group) }
    }

    /// The broadcast of `group` ends: its window closed, or the person
    /// turned it off.
    func end(_ group: NSWindowTabGroup) {
        guard groups.contains(group) else { return }
        groups.remove(group)
        watches.removeValue(forKey: ObjectIdentifier(group))?.invalidate()
        refresh()
    }

    /// Whether `view`'s tab is in a broadcast.
    func includes(_ view: TerminalView) -> Bool {
        Broadcast.includes(tab(0, view.window), broadcasting: broadcasting)
    }

    /// The other tabs of `view`'s broadcast.
    func members(of view: TerminalView) -> [TerminalView] {
        let (key, tabs) = rule(for: view, prompts: false)
        return views(Broadcast.members(of: key, among: tabs, broadcasting: broadcasting))
    }

    /// The tabs that get a copy of what is typed in `view`. Each tab's
    /// terminal settings are read again first, so a password prompt that
    /// started a moment ago keeps the keys.
    func receivers(of view: TerminalView) -> [TerminalView] {
        guard includes(view) else { return [] }
        let (key, tabs) = rule(for: view, prompts: true)
        return views(Broadcast.receivers(of: key, among: tabs, broadcasting: broadcasting))
    }

    /// Shows or takes away the mark in each title that changed.
    func refresh() {
        for tab in tabs() where tab.view.broadcastShown != tab.view.inBroadcast { tab.view.showTitle() }
    }

    private var broadcasting: Set<ObjectIdentifier> { Set(groups.allObjects.map(ObjectIdentifier.init)) }

    private func tab(_ id: Int, _ window: NSWindow?, passwordPrompt: Bool = false) -> Broadcast.Tab<ObjectIdentifier> {
        Broadcast.Tab(
            id: id, group: window?.tabGroup.map(ObjectIdentifier.init), quick: !(window is TerminalWindow),
            passwordPrompt: passwordPrompt)
    }

    /// `view` as the key tab (id 0) and the open tabs, with their password
    /// prompts read again when `prompts`.
    private func rule(for view: TerminalView, prompts: Bool) -> (
        Broadcast.Tab<ObjectIdentifier>, [Broadcast.Tab<ObjectIdentifier>]
    ) {
        func prompt(_ view: TerminalView) -> Bool {
            guard prompts else { return false }
            view.checkPasswordPrompt()
            return view.passwordPrompt
        }
        let group = view.window?.tabGroup
        let others = tabs().filter { $0.view !== view && $0.window.tabGroup === group }
        return (
            tab(0, view.window, passwordPrompt: prompt(view)),
            others.map { tab($0.id, $0.window, passwordPrompt: prompt($0.view)) }
        )
    }

    private func views(_ ids: [Int]) -> [TerminalView] {
        let byID = Dictionary(uniqueKeysWithValues: tabs().map { ($0.id, $0.view) })
        return ids.compactMap { byID[$0] }
    }
}
