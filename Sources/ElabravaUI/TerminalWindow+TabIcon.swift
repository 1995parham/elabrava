import AppKit
import ElabravaCore

/// The tab's icon (`[tab_colors] icons`) and what follows the tab bar: the
/// icon of a tab behind is dimmed, and while the tab bar shows, the title
/// leaves the marks the icon shows (`TerminalView.showTitle`).
extension TerminalWindow {
    /// Whether the tab bar shows this window's tab, so the icon is seen:
    /// always with another open tab in the group, else when the person
    /// showed it (View › Show Tab Bar). A closing tab does not count
    /// (`close`); `isTabBarVisible` can change later, with no signal.
    var showsTabBar: Bool {
        guard let group = tabGroup else { return false }
        let open = group.windows.filter { ($0 as? TerminalWindow)?.closing != true }
        return open.count > 1 || group.isTabBarVisible
    }

    /// When after a change of the group the tab looks again, for an
    /// `isTabBarVisible` that AppKit changed with no signal.
    static let tabBarSettles: [Duration] = [.milliseconds(300), .milliseconds(1500)]

    /// Shows `icon` in the tab with its tooltip, or takes them away with
    /// nil. The Window menu's item of the tab gets the icon's picture, and
    /// the icon takes clicks while an ask waits (`askFromIcon`).
    func showTabIcon(_ icon: TabIcon?, tooltip: String?) {
        if tab.toolTip != tooltip { tab.toolTip = tooltip }
        guard let icon else {
            if tab.accessoryView != nil { tab.accessoryView = nil }
            showInWindowsMenu(nil)
            return
        }
        let changed = icon != tabIcon.icon
        tabIcon.show(icon)
        tabIcon.clickable = terminal?.iconAsk != nil
        if tabIcon.onClick == nil { tabIcon.onClick = { [weak self] in self?.askFromIcon() } }
        if tab.accessoryView !== tabIcon { tab.accessoryView = tabIcon }
        dimTabIcon()
        if changed || windowsMenuItem?.image == nil { showInWindowsMenu(icon) }
    }

    /// The Window menu's item of this tab: AppKit's own, whose target is
    /// the window.
    var windowsMenuItem: NSMenuItem? {
        NSApp.windowsMenu?.items.first { $0.target === self }
    }

    /// Puts the icon's picture on the tab's item of the Window menu.
    private func showInWindowsMenu(_ icon: TabIcon?) {
        guard let item = windowsMenuItem else { return }
        item.image = icon.map(TabIconView.picture(of:))
    }

    /// A click on the icon while its agent asks for a permission: the
    /// popover with Allow, Always Allow and Deny (`presentAsk`).
    func askFromIcon() {
        guard let terminal, let ask = terminal.iconAsk else { return }
        let popover = TabAskPopover(report: ask.report, always: ask.always) { [weak terminal] decision in
            terminal?.decideFromIcon(ask.token, decision)
        }
        presentAsk(popover, tabIcon)
    }

    /// The icon of a tab behind the selected one is dimmed.
    func dimTabIcon() {
        tabIcon.dimmed = tabGroup.map { $0.selectedWindow !== self } ?? false
    }

    /// The tab group's selection, its tabs or the tab bar changed: every
    /// tab of the group follows it (`tabChanged`).
    func tabBarChanged() {
        for case let window as TerminalWindow in tabs { window.tabChanged() }
    }

    /// The tab dims its icon again and shows its title again, a turn of the
    /// main actor later and again at each of `tabBarSettles`, when AppKit has
    /// shown or hidden the tab bar. Each tab watches the group it is in
    /// now, so a change of the group's selection or tabs reaches every tab
    /// once.
    func tabChanged() {
        watchTabGroup()
        Task { @MainActor [weak self] in
            self?.followTabBar()
            var waited = Duration.zero
            for settle in Self.tabBarSettles {
                try? await Task.sleep(for: settle - waited)
                waited = settle
                self?.followTabBar()
            }
        }
    }

    /// The group's selection, its tabs and its tab bar, and the window's
    /// own layout, which changes when the tab bar comes or goes: AppKit can
    /// hide the tab bar after the turn that follows a tab's close, so the
    /// group's change alone may come too early.
    private func followTabBar() {
        // A selected tab's new output has been seen.
        if tabGroup?.selectedWindow === self { terminal?.newOutput = false }
        dimTabIcon()
        terminal?.showTitle()
    }

    private func watchTabGroup() {
        if layoutWatch == nil {
            layoutWatch = observe(\.contentLayoutRect) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.tabChanged() }
            }
        }
        guard let group = tabGroup else { return groupWatch = nil }
        guard groupWatch?.group != ObjectIdentifier(group) else { return }
        groupWatch = (
            ObjectIdentifier(group),
            [
                group.observe(\.selectedWindow) { [weak self] _, _ in MainActor.assumeIsolated { self?.tabChanged() } },
                group.observe(\.windows) { [weak self] _, _ in MainActor.assumeIsolated { self?.tabChanged() } },
                group.observe(\.isTabBarVisible) { [weak self] _, _ in MainActor.assumeIsolated { self?.tabChanged() } },
            ]
        )
    }
}
