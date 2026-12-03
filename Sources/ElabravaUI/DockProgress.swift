import AppKit
import ElabravaCore

/// The progress on the Dock icon: the front tab's report, else the one a
/// tab reported last (`ProgressWatch.dock`). The app delegate gives it the
/// tabs; it looks again when a tab reports, when another window becomes key
/// and when a window closes.
@MainActor
final class DockProgress {
    /// The tabs' progress by window, and the window in front.
    var source: (() -> (tabs: [(tab: ObjectIdentifier, watch: ProgressWatch)], front: ObjectIdentifier?))?
    private let tile = DockProgressView()
    private var shown: ProgressReport?
    private var observers: [NSObjectProtocol] = []

    init() {
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.willCloseNotification] {
            observers.append(
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    // After the close, so the window's tab is gone.
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.refresh() } }
                })
        }
    }

    /// Shows what the tabs report now.
    func refresh() {
        guard let (tabs, front) = source?() else { return }
        show(ProgressWatch.dock(tabs, front: front))
    }

    private func show(_ report: ProgressReport?) {
        guard report != shown else { return }
        shown = report
        let dock = NSApp.dockTile
        tile.report = report
        dock.contentView = report == nil ? nil : tile
        dock.display()
    }
}

/// The app's icon with a progress bar across its lower part.
final class DockProgressView: NSView {
    var report: ProgressReport?

    override func draw(_ dirtyRect: NSRect) {
        NSApp.applicationIconImage?.draw(in: bounds)
        guard let report else { return }
        let bar = NSRect(
            x: bounds.width * 0.1, y: bounds.height * 0.08, width: bounds.width * 0.8, height: bounds.height * 0.1)
        let radius = bar.height / 2
        NSColor.black.withAlphaComponent(0.6).setFill()
        NSBezierPath(roundedRect: bar, xRadius: radius, yRadius: radius).fill()
        let color = report.color
        // A bar with no end has no animation on the Dock: it fills, paler.
        let fraction = report.fraction ?? 1
        (report.fraction == nil ? color.withAlphaComponent(0.5) : color).setFill()
        let inner = bar.insetBy(dx: 2, dy: 2)
        let fill = NSRect(x: inner.minX, y: inner.minY, width: inner.width * fraction, height: inner.height)
        NSBezierPath(roundedRect: fill, xRadius: inner.height / 2, yRadius: inner.height / 2).fill()
    }
}
