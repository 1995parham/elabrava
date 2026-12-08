import AppKit
import ElabravaCore

/// "Notifications are off for Elabrava", once a launch at the bottom of
/// the front tab (`NotificationAdvice`): a button that opens System
/// Settings at Elabrava's notification settings, and a close button. It
/// is a `GlassPanel`, as the find bar is, never a modal: the terminal
/// keeps the keys.
@MainActor
final class NotificationsBanner: GlassPanel {
    static let text = "Notifications are off for Elabrava"
    static let size = NSSize(width: 430, height: 36)
    static let radius: CGFloat = 8

    let label = NSTextField(labelWithString: NotificationsBanner.text)
    let open = NSButton(title: "Open Settings", target: nil, action: nil)
    let close = NSButton()
    /// The Open Settings button; the banner closes after it.
    var onOpen: (() -> Void)?

    init(settings: Settings) {
        super.init(frame: NSRect(origin: .zero, size: Self.size), radius: Self.radius, settings: settings)
        label.font = .systemFont(ofSize: NSFont.systemFontSize)
        label.textColor = NSColor(settings.foreground)
        label.lineBreakMode = .byTruncatingTail
        open.bezelStyle = .push
        open.controlSize = .small
        open.target = self
        open.action = #selector(openSettings(_:))
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")
        close.isBordered = false
        close.toolTip = "Close"
        close.target = self
        close.action = #selector(dismiss(_:))

        // Laid out by hand from the right: the banner has one size.
        let height = Self.size.height
        close.frame = NSRect(x: Self.size.width - 30, y: (height - 22) / 2, width: 24, height: 22)
        open.sizeToFit()
        open.frame.origin = NSPoint(x: close.frame.minX - 6 - open.frame.width, y: (height - open.frame.height) / 2)
        label.frame = NSRect(x: 12, y: (height - 18) / 2, width: open.frame.minX - 20, height: 18)
        for item in [label, open, close] { content.addSubview(item) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc func openSettings(_ sender: Any?) {
        onOpen?()
        removeFromSuperview()
    }

    @objc func dismiss(_ sender: Any?) { removeFromSuperview() }
}

extension TerminalView {
    /// The banner that says notifications are off; nil when it is closed.
    var notificationsBanner: NotificationsBanner? { subviews.lazy.compactMap { $0 as? NotificationsBanner }.first }

    /// Shows the banner; `open` opens System Settings.
    func showNotificationsBanner(open: @escaping () -> Void) {
        notificationsBanner?.removeFromSuperview()
        let banner = NotificationsBanner(settings: settings)
        banner.onOpen = open
        addSubview(banner)
        placeNotificationsBanner()
    }

    /// The banner's place: the bottom middle, clear of the find bar and
    /// the command palette at the top.
    func placeNotificationsBanner() {
        guard let banner = notificationsBanner else { return }
        let margin: CGFloat = 10
        let width = min(NotificationsBanner.size.width, max(bounds.width - 2 * margin, 0))
        banner.frame = NSRect(
            x: (bounds.width - width) / 2, y: max(bounds.height - NotificationsBanner.size.height - margin, 0),
            width: width, height: NotificationsBanner.size.height)
    }
}
