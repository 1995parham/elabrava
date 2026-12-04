import AppKit
import ElabravaCore

/// The parts of a cell that are not its glyph: the colours of inverse, faint
/// and invisible text, the underline, strikethrough and overline, the box
/// drawing and block characters, and the glyph under the cursor. The shapes
/// come from the core (`Decoration`, `BoxDrawing`) in device pixels; this
/// file only fills and strokes them.
extension TerminalView {
    /// The colour of a cell's glyph and lines: inverse and faint applied,
    /// clear for invisible text.
    func textColor(_ item: ElabravaCore.Cell, on screen: RGB) -> NSColor {
        let color = NSColor(item.colors(on: screen).foreground)
        return item.faint ? color.withAlphaComponent(Cell.faintOpacity) : color
    }

    /// The colour of a cell's glyph only: as `textColor`, clear when invisible.
    func glyphColor(_ item: ElabravaCore.Cell, on screen: RGB) -> NSColor {
        item.invisible ? .clear : textColor(item, on: screen)
    }

    /// Draws a box drawing, block or Powerline character to fill its cell;
    /// false when the font draws it.
    func drawBox(_ item: ElabravaCore.Cell, in rect: CGRect, color: NSColor) -> Bool {
        guard BoxDrawing.handles(item.text) else { return false }
        guard !item.invisible else { return true }
        let scale = backingScale
        draw(
            BoxDrawing.pieces(item.text, width: rect.width * scale, height: rect.height * scale), in: rect, color: color)
        return true
    }

    /// Draws the underline, strikethrough and overline of each cell of a row.
    func drawLines(_ row: [ElabravaCore.Cell], top: CGFloat, left: CGFloat, on screen: RGB) {
        var metrics: Decoration.Metrics?
        for (x, item) in row.enumerated() where item.underline != .none || item.strikethrough || item.overline {
            let rect = CGRect(x: left + CGFloat(x) * cell.width, y: top, width: cell.width, height: cell.height)
            if metrics == nil { metrics = lineMetrics }
            guard let metrics else { continue }
            let text = textColor(item, on: screen)
            var underline = item.underlineColor.map { NSColor($0) } ?? text
            if item.faint { underline = underline.withAlphaComponent(Cell.faintOpacity) }
            for (piece, inUnderlineColor) in Decoration.pieces(item, metrics) {
                draw([piece], in: rect, color: inUnderlineColor ? underline : text)
            }
        }
    }

    /// Draws the glyph of the cell under a block cursor of colour `cursor`
    /// again, in the cell's background colour or, when that is too close to
    /// the cursor's, in black or white (`Cell.cursorText`), so that it stays
    /// readable on the cursor. Only the
    /// part on the cursor is drawn again: a wide character or an icon that
    /// overflows its cell keeps the rest in its own colour. In a
    /// right-to-left run the whole run's line is drawn again, clipped to the
    /// cursor, so the letter keeps its joined shape; `rect` is then the
    /// cell's place on screen (`Bidi.visualColumn`), not its column, and
    /// `left` is the grid's left edge.
    func drawUnderCursor(
        _ row: [ElabravaCore.Cell], column: Int, in rect: CGRect, left: CGFloat, on screen: RGB, cursor: RGB
    ) {
        guard row.indices.contains(column), !row[column].text.isEmpty, !row[column].invisible,
            let context = NSGraphicsContext.current?.cgContext
        else { return }
        let item = row[column]
        if let run = Bidi.rightToLeftRun(containing: column, in: Bidi.runs(row.map(\.text))) {
            // The same shaped line as the row's, in the cursor's colours,
            // so the two match to the pixel.
            context.saveGState()
            defer { context.restoreGState() }
            context.clip(to: rect)
            drawRightToLeft(row, run: run, top: rect.minY, left: left, on: screen, cursor: cursor)
            return
        }
        let color = NSColor(item.cursorText(on: screen, cursor: cursor))
        if drawBox(item, in: rect, color: color) { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: rect)
        drawGlyph(item, in: rect, color: color)
    }

    // MARK: Pieces in device pixels

    private var backingScale: CGFloat { window?.backingScaleFactor ?? 2 }

    /// The font's lines in one cell, in device pixels.
    var lineMetrics: Decoration.Metrics {
        let font = fonts.regular
        let scale = Double(backingScale)
        return Decoration.Metrics(
            width: cell.width * scale, height: cell.height * scale, baseline: (fonts.inset + font.ascender) * scale,
            underline: -font.underlinePosition * scale, strikethrough: font.xHeight / 2 * scale,
            overline: (font.capHeight + max(1, font.underlineThickness)) * scale,
            thickness: max(1, font.underlineThickness) * scale)
    }

    func draw(_ pieces: [BoxDrawing.Piece], in rect: CGRect, color: NSColor) {
        guard !pieces.isEmpty, let context = NSGraphicsContext.current?.cgContext else { return }
        let scale = 1 / backingScale
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: rect)
        // From the cell's pixels to the view's points.
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: scale, y: scale)
        // The pieces overlap where lines join. A translucent colour (faint
        // text) is applied once to all of them, so that a join is not darker
        // than its lines.
        let alpha = color.alphaComponent
        let color = color.withAlphaComponent(1)
        if alpha < 1 {
            context.setAlpha(alpha)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        defer { if alpha < 1 { context.endTransparencyLayer() } }
        for piece in pieces {
            switch piece {
            case .fill(let box, let opacity):
                context.setFillColor(color.withAlphaComponent(color.alphaComponent * opacity).cgColor)
                context.fill(CGRect(x: box.x, y: box.y, width: box.width, height: box.height))
            case .polygon(let points):
                guard let first = points.first else { continue }
                context.setFillColor(color.cgColor)
                context.move(to: CGPoint(first))
                for point in points.dropFirst() { context.addLine(to: CGPoint(point)) }
                context.closePath()
                context.fillPath()
            case .path(let steps):
                context.setFillColor(color.cgColor)
                add(steps, to: context)
                context.closePath()
                context.fillPath()
            case .stroke(let steps, let width):
                context.setStrokeColor(color.cgColor)
                context.setLineWidth(width)
                context.setLineCap(.butt)
                context.setLineJoin(.miter)
                add(steps, to: context)
                context.strokePath()
            }
        }
    }

    private func add(_ steps: [BoxDrawing.Step], to context: CGContext) {
        for step in steps {
            switch step {
            case .move(let point): context.move(to: CGPoint(point))
            case .line(let point): context.addLine(to: CGPoint(point))
            case .curve(let first, let second, let end):
                context.addCurve(to: CGPoint(end), control1: CGPoint(first), control2: CGPoint(second))
            }
        }
    }
}

extension CGPoint {
    fileprivate init(_ point: BoxDrawing.Point) { self.init(x: point.x, y: point.y) }
}
