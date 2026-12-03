import AppKit
import ElabravaCore

/// The images of the kitty graphics protocol, drawn at their cells: under
/// the cell backgrounds, between them and the text, or over the text, by
/// their layer (`ImagePlacement.layer`), and clipped to the grid.
extension TerminalView {
    /// Draws the images of `layer` from `placements` (in drawing order),
    /// clipped to `clip`: the grid, or one row for the images under the
    /// text, which `draw` paints row by row between the backgrounds and
    /// the glyphs.
    func drawImages(_ placements: [ImagePlacement], layer: ImageLayer, clip: CGRect) {
        guard placements.contains(where: { $0.layer == layer }), let context = NSGraphicsContext.current?.cgContext
        else { return }
        let origin = gridOrigin
        let libraryCell = (terminal.cellWidth, terminal.cellHeight)
        for placement in placements where placement.layer == layer {
            let frame = placement.frame(cell: cell, libraryCell: libraryCell).offsetBy(dx: origin.x, dy: origin.y)
            guard frame.intersects(clip), let image = part(of: placement) else { continue }
            context.saveGState()
            context.clip(to: clip)
            // The view is flipped and `CGContext.draw` puts row 0 at the bottom.
            context.translateBy(x: frame.minX, y: frame.maxY)
            context.scaleBy(x: 1, y: -1)
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(origin: .zero, size: frame.size))
            context.restoreGState()
        }
    }

    /// The rectangle of the grid's cells.
    func gridRect(columns: Int, rows: Int) -> CGRect {
        CGRect(origin: gridOrigin, size: CGSize(width: CGFloat(columns) * cell.width, height: CGFloat(rows) * cell.height))
    }

    /// The part of the image a placement shows: the whole image, or the
    /// source rectangle a program asked for.
    private func part(of placement: ImagePlacement) -> CGImage? {
        guard let image = terminal.image(for: placement) else { return nil }
        let source = placement.source
        if source.x == 0, source.y == 0, source.width == image.width, source.height == image.height { return image }
        return image.cropping(to: CGRect(x: source.x, y: source.y, width: source.width, height: source.height))
    }

    /// Plays the images' animations: moves them to the frame due now and
    /// asks for one redraw when the next frame is due. Called before each
    /// frame is read.
    func tickImages() {
        guard let due = terminal.tickAnimations() else { return }
        // Not sooner than a frame at 120 Hz.
        let delay = max(due - ProcessInfo.processInfo.systemUptime, 1.0 / 120)
        guard !imageRedrawPending else { return }
        imageRedrawPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            imageRedrawPending = false
            needsDisplay = true
        }
    }
}
