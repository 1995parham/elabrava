import AppKit
import ElabravaCore

/// A window with one terminal, shown as a native tab: every terminal window
/// has the same tabbing identifier, so macOS can join them into one window
/// with a tab bar. The tab keys of the Window menu come here through the
/// responder chain; the places they go to come from the core's `Tabs`.
@MainActor
final class TerminalWindow: NSWindow {
    /// The tabbing identifier that every terminal window shares.
    static let tabbing = "me.parham1995.elabrava.terminal"

    /// The room between the title bar's new window button and the window's
    /// right edge.
    static let newWindowInset: CGFloat = 12

    /// The windows of this window's tab group, from left to right.
    var tabs: [NSWindow] { tabGroup?.windows ?? [self] }

    /// The windows that broadcast input; `TerminalFactory` sets it.
    weak var broadcaster: Broadcaster?

    /// The tab's terminal; `TerminalFactory` sets it.
    weak var terminal: TerminalView?
    /// The icon in the tab (`TerminalWindow+TabIcon`).
    let tabIcon = TabIconView()
    /// Shows the icon's popover for an ask; tests record it.
    var presentAsk: (TabAskPopover, NSView) -> Void = { popover, icon in popover.show(below: icon) }
    /// The tab group whose selection and tabs the icons and titles follow.
    var groupWatch: (group: ObjectIdentifier, watches: [NSKeyValueObservation])?
    /// The window's layout, which the tab bar changes.
    var layoutWatch: NSKeyValueObservation?
    /// Set while the window closes: a tab bar does not count it, also
    /// while AppKit still keeps it in the group.
    private(set) var closing = false

    /// The other tabs follow the tab bar themselves: with no display AppKit
    /// may change the group and the tab bar with no signal.
    override func close() {
        let others = tabs.filter { $0 !== self }
        closing = true
        super.close()
        for case let window as TerminalWindow in others { window.tabChanged() }
    }

    override func becomeKey() {
        super.becomeKey()
        tabBarChanged()
    }

    /// View › Show Tab Bar and Hide Tab Bar.
    override func toggleTabBar(_ sender: Any?) {
        super.toggleTabBar(sender)
        tabBarChanged()
    }

    override func selectNextTab(_ sender: Any?) {
        select(tabs.firstIndex(of: self).flatMap { Tabs.next(after: $0, count: tabs.count) })
    }

    override func selectPreviousTab(_ sender: Any?) {
        select(tabs.firstIndex(of: self).flatMap { Tabs.previous(before: $0, count: tabs.count) })
    }

    /// ⌘1 to ⌘9: the menu item's tag is the number.
    @objc func selectTabByNumber(_ sender: NSMenuItem) {
        select(Tabs.numbered(sender.tag, count: tabs.count))
    }

    /// ⇧⌘W: closes every tab of this window.
    @objc func closeWindow(_ sender: Any?) {
        for window in tabs { window.close() }
    }

    /// ⌥⌘I: what is typed in this window's tab with the keys goes to every
    /// tab of the window, or no longer does.
    @objc func toggleBroadcast(_ sender: Any?) {
        broadcaster?.toggle(self)
    }

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        // A check mark while this window broadcasts.
        if item.action == #selector(toggleBroadcast(_:)) {
            item.state = broadcaster?.broadcasts(in: self) == true ? .on : .off
        }
        return switch item.action {
        case #selector(selectNextTab(_:)), #selector(selectPreviousTab(_:)): tabs.count > 1
        case #selector(selectTabByNumber(_:)): Tabs.numbered(item.tag, count: tabs.count) != nil
        case #selector(closeWindow(_:)): true
        case #selector(toggleBroadcast(_:)): broadcaster != nil
        default: super.validateMenuItem(item)
        }
    }

    /// The title bar's button that opens a new window, as ⌘N does. It sends
    /// `newWindow(_:)` up the responder chain, so the app opens the window.
    /// It sits at the trailing end of the title bar, `newWindowInset` from
    /// the window's edge, and takes no room from the terminal
    /// (`contentLayoutRect` stays the same).
    func addNewWindowButton() {
        let image = NSImage(systemSymbolName: "macwindow.badge.plus", accessibilityDescription: "New Window")
        let button = NSButton(image: image ?? NSImage(), target: nil, action: #selector(ElabravaApp.newWindow(_:)))
        button.isBordered = false
        button.toolTip = "New Window (⌘N)"
        button.frame = NSRect(x: 0, y: 0, width: 34, height: 28)
        // The holder is wider than the button, so the room on its right
        // keeps the button off the window's edge.
        let holder = NSView(frame: NSRect(x: 0, y: 0, width: button.frame.width + Self.newWindowInset, height: 28))
        holder.addSubview(button)
        let accessory = NSTitlebarAccessoryViewController()
        accessory.view = holder
        accessory.layoutAttribute = .trailing
        addTitlebarAccessoryViewController(accessory)
    }

    private func select(_ index: Int?) {
        guard let index else { return }
        tabs[index].makeKeyAndOrderFront(nil)
    }

    /// The whole window as it is drawn now, the title bar and the tab bar
    /// with it, as a PNG file. With a glass panel (the palette, the find
    /// bar) `cacheDisplay` draws only the panel and leaves the rest blank,
    /// so the window is drawn twice, without the panels and with them, and
    /// each panel's place is taken from the second.
    func snapshot(to url: URL) {
        guard let frame = contentView?.superview, let picture = frame.bitmapImageRepForCachingDisplay(in: frame.bounds)
        else { return }
        let panels = Self.panels(in: frame)
        if !panels.isEmpty, let shown = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) {
            frame.cacheDisplay(in: frame.bounds, to: shown)
            for panel in panels { panel.isHidden = true }
            frame.cacheDisplay(in: frame.bounds, to: picture)
            for panel in panels { panel.isHidden = false }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: picture)
            for panel in panels {
                let place = panel.convert(panel.bounds, to: frame)
                NSGraphicsContext.saveGraphicsState()
                let radius = max(panel.glass.cornerRadius, panel.radius)
                NSBezierPath(roundedRect: place, xRadius: radius, yRadius: radius).addClip()
                shown.draw(
                    in: place, from: place, operation: .copy, fraction: 1, respectFlipped: false, hints: nil)
                NSGraphicsContext.restoreGraphicsState()
            }
            NSGraphicsContext.restoreGraphicsState()
        } else {
            frame.cacheDisplay(in: frame.bounds, to: picture)
        }
        try? picture.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// The glass panels that show in `view`'s tree.
    private static func panels(in view: NSView) -> [GlassPanel] {
        view.subviews.flatMap { subview -> [GlassPanel] in
            guard !subview.isHidden else { return [] }
            if let panel = subview as? GlassPanel { return [panel] }
            return panels(in: subview)
        }
    }
}
