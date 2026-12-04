import AppKit
import ElabravaCore

extension TerminalWindow {
    /// The window's colour under the content, and its look: the title bar
    /// and the tab bar follow the brightness (`RGB.isDark`) of
    /// `[window] titlebar` when it is set, else of the theme's background, so
    /// they stay dark on Costa Brava Night in the light macOS appearance too.
    func apply(_ settings: Settings) {
        // A translucent window keeps a clear background: the view paints it.
        backgroundColor = isOpaque ? NSColor(settings.background) : .clear
        // The title's text must read on the title bar: on its own colour
        // when the config gives one (`[window] titlebar`), else on the theme.
        let bar = isOpaque ? settings.titlebar ?? settings.background : settings.background
        appearance = NSAppearance(named: bar.isDark ? .darkAqua : .aqua)
        let hadTitleColors = tabBarColors.accent != nil || tabBarColors.selectedTitle != nil
        tabBarColors = (settings.titlebar, settings.tabAccent, settings.tabSelectedTitle)
        styleTabBarSoon()
        if hadTitleColors, settings.tabAccent == nil, settings.tabSelectedTitle == nil { resetTabTitles() }
    }

    /// A short line at the top of the window, below the title bar, that
    /// goes away by itself: a problem the person should see once, with no
    /// dialog to answer. It takes the place of a banner that still shows.
    func showBanner(_ text: String, for seconds: Double = 8) {
        guard let content = contentView else { return }
        for old in content.subviews where old is Banner { old.removeFromSuperview() }
        let banner = Banner(text: text)
        content.addSubview(banner)
        let top = frame.height - contentLayoutRect.height
        NSLayoutConstraint.activate([
            banner.topAnchor.constraint(equalTo: content.topAnchor, constant: top + 8),
            banner.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            banner.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor, constant: -24),
        ])
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak banner] in banner?.removeFromSuperview() }
    }
}

/// The view of `showBanner`: the text on a rounded panel of the system's
/// warning look. A click on it takes it away.
private final class Banner: NSVisualEffectView {
    init(text: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 8
        let label = NSTextField(wrappingLabelWithString: "⚠︎ " + text)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .labelColor
        label.isSelectable = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            label.widthAnchor.constraint(lessThanOrEqualToConstant: 560),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func mouseDown(with event: NSEvent) { removeFromSuperview() }
}
