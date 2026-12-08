import AppKit
import CoreText
import ElabravaCore

/// The letters of one row, drawn with one Core Text call for each face and
/// colour instead of one string for each cell: a full screen of 200 by 60
/// cells took 60 ms a frame with a string for each cell (2026-12-03). Only
/// a cell whose grapheme is one character that its face has a glyph for
/// comes here; the rest (the cascade's fallbacks, icons, combined graphemes,
/// bold Persian) is drawn by `drawGlyph`, as before.
///
/// With a `shaper` (`font.features`), the letters of neighbouring cells in
/// one face and colour are shaped together, so ligatures and character
/// variants apply, and each glyph goes to the cell of its letter. The cell
/// of the cursor is shaped on its own: the cursor draws its letter again,
/// alone, and a ligature across it would not match.
struct GlyphRow {
    private struct Group {
        let font: NSFont
        let color: NSColor
        var glyphs: [CGGlyph] = []
        var positions: [CGPoint] = []
    }

    /// Neighbouring letters of one face and colour, waiting to be shaped:
    /// their UTF-16 text and, for each unit, the left edge of its cell.
    private struct Segment {
        let font: NSFont
        let color: NSColor
        var text: [UInt16] = []
        var edges: [CGFloat] = []
        var next: CGFloat
    }

    private var groups: [Group] = []
    private var segment: Segment?
    private let shaper: GlyphShaper?
    private let cellWidth: CGFloat
    private let cursor: CGFloat?

    /// A row drawn with `shaper` when there is one; `cursor` is the left
    /// edge of the cursor's cell in this row, if it is in it.
    init(shaper: GlyphShaper? = nil, cellWidth: CGFloat = 0, cursor: CGFloat? = nil) {
        self.shaper = shaper
        self.cellWidth = cellWidth
        self.cursor = cursor
    }

    /// Adds `item` at the left edge `x`, or returns false when it needs
    /// `drawGlyph`.
    mutating func add(_ item: ElabravaCore.Cell, x: CGFloat, fonts: TerminalFonts, color: NSColor) -> Bool {
        let units = Array(item.text.utf16)
        guard units.count == 1 || (units.count == 2 && item.text.unicodeScalars.count == 1),
            !fonts.drawsSymbol(item.text)
        else { return false }
        let font = fonts.font(bold: item.bold, italic: item.italic)
        if item.bold, fonts.strokesBold(item.text) { return false }
        var glyphs: [CGGlyph] = [0, 0]
        guard CTFontGetGlyphsForCharacters(font, units, &glyphs, units.count), glyphs[0] != 0 else { return false }
        guard shaper != nil else {
            append(glyphs[0], at: x, font: font, color: color)
            return true
        }
        let joins =
            segment.map { $0.font === font && $0.color == color && $0.next == x && x != cursor && $0.edges.last != cursor }
            ?? false
        if !joins {
            shape()
            segment = Segment(font: font, color: color, next: x)
        }
        segment?.text += units
        segment?.edges += Array(repeating: x, count: units.count)
        segment?.next = x + cellWidth
        return true
    }

    /// Draws the row's glyphs with their baseline one ascent below `top`,
    /// as `NSAttributedString.draw(at:)` puts it, in the flipped view.
    mutating func draw(top: CGFloat, in context: CGContext) {
        shape()
        for group in groups {
            context.saveGState()
            context.textMatrix = .identity
            context.translateBy(x: 0, y: top + group.font.ascender)
            context.scaleBy(x: 1, y: -1)
            context.setFillColor(group.color.cgColor)
            CTFontDrawGlyphs(group.font, group.glyphs, group.positions, group.glyphs.count, context)
            context.restoreGState()
        }
    }

    /// Shapes the waiting segment into the groups.
    private mutating func shape() {
        guard let pending = segment, let shaper else { return }
        segment = nil
        for (glyph, index) in shaper.glyphs(pending.text, font: pending.font) where pending.edges.indices.contains(index) {
            append(glyph, at: pending.edges[index], font: pending.font, color: pending.color)
        }
    }

    private mutating func append(_ glyph: CGGlyph, at x: CGFloat, font: NSFont, color: NSColor) {
        let index =
            groups.firstIndex { $0.font === font && $0.color == color }
            ?? {
                groups.append(Group(font: font, color: color))
                return groups.count - 1
            }()
        groups[index].glyphs.append(glyph)
        groups[index].positions.append(CGPoint(x: x, y: 0))
    }
}

/// The right-to-left runs of the screen, shaped once and drawn again from
/// here while their text, faces and colours stay the same: Core Text's
/// shaping of each Persian run, to measure it and again to draw it, was
/// 40% of a frame (2026-12-03). The view clears it when its fonts change.
/// Each line keeps where it goes in its cells and the edges of each cell
/// (`Bidi.edges`, from the line's carets), so the pointer, the selection
/// and the cursor follow the letters at no cost to a frame.
struct ShapedLines {
    struct Shaped {
        let line: CTLine
        let width: CGFloat
        let ascent: CGFloat
        let placement: Bidi.Placement
        /// Each cell's edges, in cells from the run's left edge.
        let edges: [Bidi.Edge]
    }

    /// A run's text, and for each cell its letter's colour and face, as
    /// `TerminalView.style(_:on:)` packs them.
    struct Key: Hashable {
        var text = ""
        var styles: [UInt32] = []
    }

    private var lines: [Key: Shaped] = [:]
    private var font: NSFont?

    /// The shaped line of `text` under `key`, made with `make` the first
    /// time: `units` is the UTF-16 length of each cell's text in the line,
    /// and `cellWidth` the width of a cell, to place the line in its cells.
    mutating func line(
        for key: Key, font: NSFont, units: () -> [Int], cellWidth: CGFloat, make: () -> NSAttributedString
    ) -> Shaped {
        if self.font !== font {
            lines = [:]
            self.font = font
        }
        if let shaped = lines[key] { return shaped }
        if lines.count >= 1000 { lines = [:] }
        let line = CTLineCreateWithAttributedString(make())
        var ascent: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, nil, nil))
        let units = units()
        let placement = Bidi.placement(width: Double(width), columns: units.count, cellWidth: Double(cellWidth))
        var carets: [Bidi.Caret] = []
        CTLineEnumerateCaretOffsets(line) { offset, index, leading, _ in
            carets.append(Bidi.Caret(index: index, offset: Double(offset), leading: leading))
        }
        let edges = Bidi.edges(units: units, carets: carets, placement: placement, cellWidth: Double(cellWidth))
        let shaped = Shaped(line: line, width: width, ascent: ascent, placement: placement, edges: edges)
        lines[key] = shaped
        return shaped
    }
}

extension TerminalView {
    /// The text a cell puts in its run's line: a space for a blank cell and
    /// for an icon, which is drawn on its own over that space.
    private func lineText(_ item: ElabravaCore.Cell) -> String {
        item.text.isEmpty || fonts.drawsSymbol(item.text) ? " " : item.text
    }

    /// The shaped line of a right-to-left run, from the cache; with the
    /// colour of a block `cursor`, in the text colours under that cursor.
    func shapedLine(_ row: [ElabravaCore.Cell], run: Bidi.Run, on background: RGB, cursor: RGB? = nil)
        -> ShapedLines.Shaped
    {
        let color = { (item: ElabravaCore.Cell) -> NSColor in
            guard let cursor else { return self.glyphColor(item, on: background) }
            return item.invisible ? .clear : NSColor(item.cursorText(on: background, cursor: cursor))
        }
        var key = ShapedLines.Key()
        key.styles.reserveCapacity(run.columns.count)
        for item in row[run.columns] {
            key.text += lineText(item)
            key.text += "\u{0}"
            key.styles.append(style(item, on: background, cursor: cursor))
        }
        return shapedLines.line(
            for: key, font: fonts.regular, units: { row[run.columns].map { lineText($0).utf16.count } },
            cellWidth: cell.width
        ) {
            let text = NSMutableAttributedString()
            for item in row[run.columns] {
                text.append(NSAttributedString(string: lineText(item), attributes: attributes(item, color: color(item))))
            }
            return text
        }
    }

    /// The layouts of a row's right-to-left runs, where `draw(_:run:top:left:)`
    /// puts their cells.
    func layouts(_ row: [ElabravaCore.Cell], runs: [Bidi.Run], on background: RGB) -> [Bidi.Layout] {
        runs.filter(\.rightToLeft).map { Bidi.Layout(run: $0, edges: shapedLine(row, run: $0, on: background).edges) }
    }

    /// The layouts of a viewport row as the view last drew it, for the
    /// pointer (`Terminal.runLayouts`): none when the row's text changed
    /// since, or before the first drawing, and the pointer is mirrored.
    func drawnLayouts(row: Int, texts: [String]) -> [Bidi.Layout] {
        guard let screen = drawnScreen?.screen, screen.rows.indices.contains(row), screen.rows[row].map(\.text) == texts
        else { return [] }
        return layouts(screen.rows[row], runs: Bidi.runs(texts), on: screen.background)
    }

    /// Where the cursor shows, in cells, and its row: on its letter inside
    /// a right-to-left run (`Bidi.span`), so the block, the bar, the text
    /// being composed and the input method's window all go there.
    func cursorSpan(_ screen: Screen) -> (span: Range<Double>, row: Int)? {
        guard let cursor = screen.cursor else { return nil }
        let row = screen.rows.indices.contains(cursor.row) ? screen.rows[cursor.row] : []
        let runs = Bidi.runs(row.map(\.text))
        return (Bidi.span(of: cursor.column, in: runs, layouts: layouts(row, runs: runs, on: screen.background)), cursor.row)
    }

    /// Draws a right-to-left run from the cache of shaped lines (`shapedLine`):
    /// its right edge on the run's last column, or scaled from the run's
    /// first column when the line is wider or narrower than its cells
    /// (`Bidi.placement`). With the colour of a block `cursor`, each letter
    /// has the text colour under that cursor: the cursor draws the run
    /// again, clipped to its cell, so its letter keeps its joined shape.
    func drawRightToLeft(
        _ row: [ElabravaCore.Cell], run: Bidi.Run, top: CGFloat, left: CGFloat, on background: RGB, cursor: RGB? = nil
    ) {
        draw(shapedLine(row, run: run, on: background, cursor: cursor), run: run, top: top, left: left)
    }

    /// Draws a shaped right-to-left line in its run's cells, on the main
    /// face's baseline, as every other letter of the row.
    func draw(_ shaped: ShapedLines.Shaped, run: Bidi.Run, top: CGFloat, left: CGFloat) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let start = left + CGFloat(run.columns.lowerBound) * cell.width
        context.saveGState()
        defer { context.restoreGState() }
        context.textMatrix = .identity
        context.translateBy(x: start + CGFloat(shaped.placement.x), y: top + fonts.inset + fonts.regular.ascender)
        context.scaleBy(x: CGFloat(shaped.placement.scale), y: -1)
        context.textPosition = .zero
        CTLineDraw(shaped.line, context)
    }

    /// What decides a cell's glyph in a shaped line, in one number: the
    /// colour of its letter (`glyphColor`, or the text colour under a block
    /// `cursor` of that colour), faint, invisible, bold and italic.
    func style(_ item: ElabravaCore.Cell, on background: RGB, cursor: RGB?) -> UInt32 {
        let color = cursor.map { item.cursorText(on: background, cursor: $0) } ?? item.colors(on: background).foreground
        var style = UInt32(color.red) << 16 | UInt32(color.green) << 8 | UInt32(color.blue)
        if item.faint { style |= 1 << 24 }
        if item.invisible { style |= 1 << 25 }
        if item.bold { style |= 1 << 26 }
        if item.italic { style |= 1 << 27 }
        if cursor != nil { style |= 1 << 28 }
        return style
    }
}
