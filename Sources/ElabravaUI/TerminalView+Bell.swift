import AppKit
import ElabravaCore

/// The bell (BEL), as `[bell]` says: a flash of the view, the alert sound,
/// and for a tab behind one bounce of the Dock icon and a mark in its title
/// until the tab is shown. `BellWatch` drops a ring that comes too soon.
extension TerminalView {
    /// From the terminal's `onBell`.
    func rang() {
        let inFront =
            window.map {
                BellWatch.inFront(
                    appActive: NSApp.isActive, windowKey: $0.isKeyWindow, miniaturized: $0.isMiniaturized,
                    takesKeysWithoutActivating: $0.styleMask.contains(.nonactivatingPanel))
            } ?? false
        let effects = status.bell.ring(at: ProcessInfo.processInfo.systemUptime, inFront: inFront, options: settings.bell)
        if effects.contains(.sound) { NSSound.beep() }
        if effects.contains(.flash) { flash() }
        if effects.contains(.bounce) { NSApp.requestUserAttention(.informationalRequest) }
        if effects.contains(.mark) {
            showTitle()
            waitToBeShown()
            status.onChange?()
        }
    }

    /// The tab is in front again: the mark goes.
    func tabShown() {
        if let observer = status.shownObserver { NotificationCenter.default.removeObserver(observer) }
        status.shownObserver = nil
        guard status.bell.shown() else { return }
        showTitle()
        status.onChange?()
    }

    private func waitToBeShown() {
        guard let window, status.shownObserver == nil else { return }
        status.shownObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.tabShown() } }
    }

    /// A wash of the text's colour that fades in a quarter of a second; with
    /// Reduce Motion a frame that shows for a moment and does not fade.
    private func flash() {
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let overlay = BellFlash(frame: bounds, color: NSColor(settings.foreground), framed: still)
        overlay.autoresizingMask = [.width, .height]
        addSubview(overlay)
        if still {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { overlay.removeFromSuperview() }
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            overlay.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated { overlay.removeFromSuperview() }
        }
    }
}

/// The bell's flash over a terminal: a wash, or a frame under Reduce Motion.
/// It takes no clicks.
final class BellFlash: NSView {
    private let color: NSColor
    let framed: Bool

    init(frame: NSRect, color: NSColor, framed: Bool) {
        self.color = color
        self.framed = framed
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        if framed {
            color.withAlphaComponent(0.6).setStroke()
            let border = NSBezierPath(rect: bounds.insetBy(dx: 1.5, dy: 1.5))
            border.lineWidth = 3
            border.stroke()
        } else {
            color.withAlphaComponent(0.15).setFill()
            bounds.fill()
        }
    }
}
