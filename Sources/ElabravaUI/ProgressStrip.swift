import AppKit
import ElabravaCore

/// A program's progress as a thin bar along the top of its terminal, as in
/// Ghostty: the accent colour, orange while paused, red for an error. With
/// no percent (indeterminate) a short piece goes back and forth; under
/// Reduce Motion it stays in the middle. It takes no clicks.
@MainActor
final class ProgressStrip: NSView {
    static let height: CGFloat = 3

    var report: ProgressReport? {
        didSet {
            guard report != oldValue else { return }
            isHidden = report == nil
            animate()
            needsDisplay = true
        }
    }

    /// Where the moving piece is in its trip back and forth, 0 to 1; a
    /// quarter is the middle.
    private var phase = 0.25
    private var timer: Timer?
    /// One trip there and back, in seconds.
    private static let period = 2.4

    init() {
        super.init(frame: .zero)
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var color: NSColor { report?.color ?? .controlAccentColor }

    /// Whether the piece moves now: an indeterminate report in a window,
    /// without Reduce Motion.
    var moves: Bool { timer != nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        animate()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let report else { return }
        color.withAlphaComponent(0.25).setFill()
        bounds.fill()
        color.setFill()
        if let fraction = report.fraction {
            NSRect(x: 0, y: 0, width: bounds.width * fraction, height: bounds.height).fill()
        } else {
            let width = bounds.width / 4
            let trip = phase < 0.5 ? phase * 2 : 2 - phase * 2
            let place = (1 - cos(.pi * trip)) / 2
            NSRect(x: (bounds.width - width) * place, y: 0, width: width, height: bounds.height).fill()
        }
    }

    /// Moves the piece on by `seconds` of its trip.
    func advance(by seconds: Double) {
        phase = (phase + seconds / Self.period).truncatingRemainder(dividingBy: 1)
        needsDisplay = true
    }

    private func animate() {
        let moving =
            report != nil && report?.fraction == nil && window != nil
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard moving != moves else { return }
        timer?.invalidate()
        timer = nil
        phase = 0.25
        guard moving else { return }
        let step = 1.0 / 30
        timer = Timer.scheduledTimer(withTimeInterval: step, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.advance(by: step) }
        }
    }
}

extension ProgressReport {
    /// The bar's colour: red for an error, orange while paused, else the accent.
    var color: NSColor {
        switch state {
        case .error: .systemRed
        case .pause: .systemOrange
        default: .controlAccentColor
        }
    }
}
