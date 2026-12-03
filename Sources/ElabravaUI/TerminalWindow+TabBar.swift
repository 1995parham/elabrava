import AppKit

/// The title bar in black, the selected tab in orange with a black title,
/// and the other tabs' titles in orange. macOS has no API for the colours of
/// a window's native tab bar, so this does what Ghostty does on macOS 26 and
/// 27: it finds AppKit's own views by their class names (`NSTitlebarView`,
/// `NSTitlebarBackgroundView`, and an `NSTabButton` for each tab), paints the
/// title bar's layer, hides the view that paints over it, tints the selected
/// tab's glass (`NSGlassEffectView.tintColor`, public) and colours the title
/// labels. The tab bar's glass track keeps its own dark grey: it paints it
/// again whatever its alpha or tint. When a macOS version names the views
/// differently, nothing is found and the window keeps the system's look.
enum TabBarLook {
    static let background = NSColor.black
    /// naz's orange, as the palette's bright yellow has it.
    static let accent = NSColor(srgbRed: 0xfd / 255, green: 0x97 / 255, blue: 0x20 / 255, alpha: 1)
}

extension TerminalWindow {
    override func becomeKey() {
        super.becomeKey()
        styleTabBarSoon()
    }

    override func resignKey() {
        super.resignKey()
        styleTabBarSoon()
    }

    override func becomeMain() {
        super.becomeMain()
        styleTabBarSoon()
    }

    /// A new title makes AppKit draw the tab's title again in its own colour.
    override var title: String {
        didSet { styleTabBarSoon() }
    }

    override func addTabbedWindow(_ window: NSWindow, ordered: NSWindow.OrderingMode) {
        super.addTabbedWindow(window, ordered: ordered)
        styleTabBarSoon()
    }

    /// Styles the tab bar now and again after AppKit has drawn it: AppKit
    /// makes the tab buttons again when a tab comes, goes or changes its
    /// title, and sets its own colours back when the window or the app
    /// becomes active or inactive, at the end of its animation. Ghostty
    /// waits 50 ms; the colours of an active window came back later than
    /// that on macOS 27 (2026-12-03), hence the second pass.
    func styleTabBarSoon() {
        styleTabBar()
        for delay in [50, 400] {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay)) { [weak self] in self?.styleTabBar() }
        }
    }

    /// Paints the title bar and the tab bar of this window.
    func styleTabBar() {
        guard isOpaque, let frame = contentView?.superview else { return }
        let named = { (name: String) in frame.descendants { $0.className == name } }
        for view in named("NSTitlebarView") {
            view.wantsLayer = true
            view.layer?.backgroundColor = TabBarLook.background.cgColor
        }
        for view in named("NSTitlebarBackgroundView") { view.isHidden = true }
        // The buttons from left to right are the tabs in order; when the
        // counts differ (a tab is moving), the tabs keep their colours.
        let tabs = tabs
        let buttons = named("NSTabButton").sorted { $0.frame.minX < $1.frame.minX }
        guard buttons.count == tabs.count else { return }
        let selected = tabGroup?.selectedWindow.flatMap { tabs.firstIndex(of: $0) }
        for (index, button) in buttons.enumerated() {
            let isSelected = index == selected
            for glass in button.descendants(of: NSGlassEffectView.self) {
                glass.tintColor = isSelected ? TabBarLook.accent : nil
            }
            let color = isSelected ? TabBarLook.background : TabBarLook.accent
            for label in button.descendants(of: NSTextField.self) where label.textColor != color {
                let text = NSMutableAttributedString(attributedString: label.attributedStringValue)
                text.addAttribute(.foregroundColor, value: color, range: NSRange(location: 0, length: text.length))
                label.attributedStringValue = text
                label.textColor = color
            }
        }
    }
}

extension NSView {
    /// Every view under this one, depth first, that `matches`.
    func descendants(where matches: (NSView) -> Bool) -> [NSView] {
        subviews.flatMap { (matches($0) ? [$0] : []) + $0.descendants(where: matches) }
    }

    /// Every view under this one, depth first, of the class `type`.
    func descendants<View: NSView>(of type: View.Type) -> [View] {
        descendants { $0 is View }.compactMap { $0 as? View }
    }
}
