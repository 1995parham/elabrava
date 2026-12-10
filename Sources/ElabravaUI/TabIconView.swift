import AppKit
import ElabravaCore

/// A tab's icon in the tab bar (`NSWindowTab.accessoryView`), which AppKit
/// puts at the right end of the tab, also in full screen. The symbol is
/// drawn in its own colours (not a template), or AppKit tints it grey. A
/// tab behind the selected one shows its icon dimmed, as macOS dims the
/// titles of those tabs. A badge at the top right counts the agents that
/// wait, or is a dot for a failed command or new output. While the icon
/// asks for a permission, a click on it goes to `onClick`; else the click
/// goes to the tab.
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
    /// The badge, over the picture.
    let badge = TabIconBadge()
    /// What shows; nil before the first `show`.
    private(set) var icon: TabIcon?
    /// Whether a click goes to `onClick` (an ask waits), not to the tab.
    var clickable = false
    var onClick: (() -> Void)?

    var dimmed = false {
        didSet { alphaValue = dimmed ? Self.dimmedAlpha : 1 }
    }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.size, height: Self.size))
        image.imageScaling = .scaleProportionallyDown
        text.alignment = .center
        text.font = .systemFont(ofSize: 11)
        for view in [image, text, badge] {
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

    override func hitTest(_ point: NSPoint) -> NSView? {
        clickable && frame.contains(point) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        if clickable { onClick?() } else { super.mouseDown(with: event) }
    }

    /// Shows `icon`; nothing changes when it is the one that shows. A
    /// bounce plays once, when the icon comes.
    func show(_ icon: TabIcon) {
        guard icon != self.icon else { return }
        // Only the badge changed: the picture keeps its effect.
        let samePicture =
            self.icon.map { ($0.picture, $0.tint, $0.motion) == (icon.picture, icon.tint, icon.motion) } ?? false
        self.icon = icon
        badge.badge = icon.badge
        guard !samePicture else { return }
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
            case .rotate: image.addSymbolEffect(.rotate, options: .repeating)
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

    override func draw(_ dirtyRect: NSRect) {
        guard let icon, case .ring(let fraction) = icon.picture else { return }
        Self.drawRing(fraction, color: NSColor(icon.tint), in: bounds)
    }

    /// A picture of `icon` for a menu item (the Window menu's tab, the
    /// agents' menu): the still picture and its badge, with no effect.
    static func picture(of icon: TabIcon) -> NSImage {
        let side = size
        let picture = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            let color = NSColor(icon.tint)
            switch icon.picture {
            case .ring(let fraction):
                drawRing(fraction, color: color, in: rect)
            case .icon(.symbol(let name)):
                if let symbol = symbol(name, color: color) {
                    let fitted = symbol.size.fitted(in: rect.size)
                    symbol.draw(
                        in: NSRect(
                            x: rect.midX - fitted.width / 2, y: rect.midY - fitted.height / 2, width: fitted.width,
                            height: fitted.height))
                } else {
                    drawText("?", color: color, in: rect)
                }
            case .icon(.image(let path)):
                if let file = PaletteCell.image(at: path) { file.draw(in: rect) } else { drawText("?", color: color, in: rect) }
            case .icon(.text(let word)):
                drawText(word, color: color, in: rect)
            }
            if let badge = icon.badge { TabIconBadge.draw(badge, in: rect) }
            return true
        }
        picture.isTemplate = false
        return picture
    }

    private static func drawText(_ word: String, color: NSColor, in rect: NSRect) {
        let line = text(word, color: color)
        let size = line.size()
        line.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
    }

    /// The ring: a faint track, and the arc of the fraction from the top,
    /// clockwise.
    static func drawRing(_ fraction: Double, color: NSColor, in bounds: NSRect) {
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

/// The badge at the top right of a tab's icon: the count of agents that
/// wait in a disk of its colour, or a dot. It takes no clicks.
@MainActor
final class TabIconBadge: NSView {
    /// The count's disk and the dot.
    static let disk: CGFloat = 9
    static let dot: CGFloat = 5

    var badge: TabIcon.Badge? {
        didSet { if badge != oldValue { needsDisplay = true } }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        if let badge { Self.draw(badge, in: bounds) }
    }

    /// Draws `badge` at the top right of `rect` (a view that is not flipped).
    static func draw(_ badge: TabIcon.Badge, in rect: NSRect) {
        switch badge {
        case .dot(let color):
            NSColor(color).setFill()
            NSBezierPath(ovalIn: NSRect(x: rect.maxX - dot, y: rect.maxY - dot, width: dot, height: dot)).fill()
        case .count(let count, let color):
            let circle = NSRect(x: rect.maxX - disk, y: rect.maxY - disk, width: disk, height: disk)
            NSColor(color).setFill()
            NSBezierPath(ovalIn: circle).fill()
            let number = NSAttributedString(
                string: count > 9 ? "9+" : "\(count)",
                attributes: [.font: NSFont.systemFont(ofSize: 7, weight: .bold), .foregroundColor: NSColor.white])
            let size = number.size()
            number.draw(at: NSPoint(x: circle.midX - size.width / 2, y: circle.midY - size.height / 2))
        }
    }
}

extension NSSize {
    /// The size scaled down, keeping its shape, to fit in `box`.
    fileprivate func fitted(in box: NSSize) -> NSSize {
        guard width > 0, height > 0 else { return box }
        let scale = min(box.width / width, box.height / height, 1)
        return NSSize(width: width * scale, height: height * scale)
    }
}
