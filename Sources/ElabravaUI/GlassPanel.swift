import AppKit
import ElabravaCore

/// A small panel over the terminal (the find bar, the command palette) on
/// interactive Liquid Glass, with corners concentric with its container.
/// The controls go into `content`, which is the glass's content view and
/// as large as the panel. The glass is tinted with the theme's background,
/// so the theme's text keeps its contrast on both Costa Brava themes.
///
/// Every mouse button stays on the panel: a click on the glass outside a
/// control goes up the responder chain to the panel, which drops it, so it
/// never reaches the terminal view or the program under it.
@MainActor
class GlassPanel: NSView {
    let glass = NSGlassEffectView()
    let content = PanelContent()
    /// The radius of a corner that no container corner is near, and of
    /// every corner before macOS 27.
    let radius: CGFloat

    init(frame: NSRect, radius: CGFloat, settings: Settings) {
        self.radius = radius
        super.init(frame: frame)
        appearance = NSAppearance(named: settings.background.isDark ? .darkAqua : .aqua)
        glass.frame = bounds
        glass.autoresizingMask = [.width, .height]
        glass.cornerRadius = radius
        glass.tintColor = NSColor(settings.background).withAlphaComponent(0.6)
        if #available(macOS 27, *) { glass.effectIsInteractive = true }
        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        glass.contentView = content
        addSubview(glass)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    /// Each corner follows the container's corner it is near, and is never
    /// sharper than `radius`.
    @available(macOS 27, *)
    override var cornerConfiguration: NSViewCornerConfiguration? {
        .corners(radius: .containerConcentric(radius))
    }

    /// The glass has one radius for its four corners: the largest of the
    /// effective ones, so a corner near the window's corner follows it.
    @available(macOS 27, *)
    override func viewDidChangeEffectiveCornerRadii() {
        super.viewDidChangeEffectiveCornerRadii()
        guard let radii = effectiveCornerRadii else { return }
        glass.cornerRadius = max(radii.topLeft, radii.topRight, radii.bottomLeft, radii.bottomRight)
    }

    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func rightMouseDragged(with event: NSEvent) {}
    override func rightMouseUp(with event: NSEvent) {}
    override func otherMouseDown(with event: NSEvent) {}
    override func otherMouseDragged(with event: NSEvent) {}
    override func otherMouseUp(with event: NSEvent) {}
}

/// The glass's content view: flipped, so the panels lay out from the top.
@MainActor
final class PanelContent: NSView {
    override var isFlipped: Bool { true }
}
