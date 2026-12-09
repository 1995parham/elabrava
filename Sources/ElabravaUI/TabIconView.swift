import AppKit
import ElabravaCore

/// A tab's icon in the tab bar (`NSWindowTab.accessoryView`), which AppKit
/// puts at the right end of the tab, also in full screen. The symbol is
/// drawn in its own colours (not a template), or AppKit tints it grey. A
/// tab behind the selected one shows its icon dimmed, as macOS dims the
/// titles of those tabs.
@MainActor
final class TabIconView: NSView {
    /// The side of the icon, near the height of the tab's title.
    static let size: CGFloat = 14
    /// The opacity of the icon of a tab behind.
    static let dimmedAlpha: CGFloat = 0.55
    /// The opacity of a symbol's other layers.
    static let secondaryAlpha: CGFloat = 0.35
    /// The ring's line.
    static let ringWidth: CGFloat = 2

    let image = NSImageView()
    /// The icon when it is text (an emoji), or a symbol macOS does not have.
    let text = NSTextField(labelWithString: "")
    /// What shows; nil before the first `show`.
    private(set) var icon: TabIcon?

    var dimmed = false {
        didSet { alphaValue = dimmed ? Self.dimmedAlpha : 1 }
    }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.size, height: Self.size))
        image.imageScaling = .scaleProportionallyDown
        text.alignment = .center
        text.font = .systemFont(ofSize: 11)
        for view in [image, text] {
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.size), heightAnchor.constraint(equalToConstant: Self.size),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Shows `icon`; nothing changes when it is the one that shows. A
    /// bounce plays once, when the icon comes.
    func show(_ icon: TabIcon) {
        guard icon != self.icon else { return }
        self.icon = icon
        image.removeAllSymbolEffects()
        image.image = nil
        text.stringValue = ""
        let color = NSColor(icon.tint)
        var symbol = false
        switch icon.picture {
        case .ring:
            break
        case .icon(.symbol(let name)):
            if let picture = Self.symbol(name, color: color) {
                image.image = picture
                symbol = true
            } else {
                text.attributedStringValue = Self.text("?", color: color)
            }
        case .icon(.image(let path)):
            image.image = PaletteCell.image(at: path)
            if image.image == nil { text.attributedStringValue = Self.text("?", color: color) }
        case .icon(.text(let word)):
            text.attributedStringValue = Self.text(word, color: color)
        }
        if symbol {
            switch icon.motion {
            case .pulse: image.addSymbolEffect(.pulse, options: .repeating)
            case .bounce: image.addSymbolEffect(.bounce)
            case .still: break
            }
        }
        needsDisplay = true
    }

    /// An SF Symbol at the weight of the tab's title, in two tones of
    /// `color`: the main layer (the ? of `questionmark.circle.fill`) in it,
    /// the others (the disk) fainter; nil for a name macOS does not have.
    /// Palette colours, not hierarchical ones: the tab bar draws a
    /// hierarchical symbol grey.
    static func symbol(_ name: String, color: NSColor) -> NSImage? {
        let faint = color.withAlphaComponent(secondaryAlpha)
        let configuration = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium, scale: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color, faint, faint]))
        guard
            let picture = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration)
        else { return nil }
        picture.isTemplate = false
        return picture
    }

    private static func text(_ word: String, color: NSColor) -> NSAttributedString {
        NSAttributedString(string: word, attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: color])
    }

    /// The ring: a faint track, and the arc of the fraction from the top,
    /// clockwise.
    override func draw(_ dirtyRect: NSRect) {
        guard let icon, case .ring(let fraction) = icon.picture else { return }
        let color = NSColor(icon.tint)
        let inset = Self.ringWidth / 2 + 1
        let circle = bounds.insetBy(dx: inset, dy: inset)
        let center = NSPoint(x: circle.midX, y: circle.midY)
        let track = NSBezierPath(ovalIn: circle)
        track.lineWidth = Self.ringWidth
        color.withAlphaComponent(0.3).setStroke()
        track.stroke()
        guard fraction > 0 else { return }
        let arc = NSBezierPath()
        arc.appendArc(
            withCenter: center, radius: circle.width / 2, startAngle: 90, endAngle: 90 - 360 * min(fraction, 1),
            clockwise: true)
        arc.lineWidth = Self.ringWidth
        arc.lineCapStyle = .round
        color.setStroke()
        arc.stroke()
    }
}
