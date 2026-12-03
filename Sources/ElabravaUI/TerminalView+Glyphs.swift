import AppKit
import CoreText
import ElabravaCore

/// The letters of one row, drawn with one Core Text call for each face and
/// colour instead of one string for each cell: a full screen of 200 by 60
/// cells took 60 ms a frame with a string for each cell (2026-12-03). Only
/// a cell whose grapheme is one character that its face has a glyph for
/// comes here; the rest (the cascade's fallbacks, icons, combined graphemes,
/// bold Persian) is drawn by `drawGlyph`, as before.
struct GlyphRow {
    private struct Group {
        let font: NSFont
        let color: NSColor
        var glyphs: [CGGlyph] = []
        var positions: [CGPoint] = []
    }

    private var groups: [Group] = []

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
        let index =
            groups.firstIndex { $0.font === font && $0.color == color }
            ?? {
                groups.append(Group(font: font, color: color))
                return groups.count - 1
            }()
        groups[index].glyphs.append(glyphs[0])
        groups[index].positions.append(CGPoint(x: x, y: 0))
        return true
    }

    /// Draws the row's glyphs with their baseline one ascent below `top`,
    /// as `NSAttributedString.draw(at:)` puts it, in the flipped view.
    func draw(top: CGFloat, in context: CGContext) {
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
}

/// The right-to-left runs of the screen, shaped once and drawn again from
/// here while their text, faces and colours stay the same: Core Text's
/// shaping of each Persian run, to measure it and again to draw it, was
/// 40% of a frame (2026-12-03). The view clears it when its fonts change.
struct ShapedLines {
    struct Shaped {
        let line: CTLine
        let width: CGFloat
        let ascent: CGFloat
    }

    /// A run's text, and for each cell its letter's colour and face, as
    /// `TerminalView.style(_:on:)` packs them.
    struct Key: Hashable {
        var text = ""
        var styles: [UInt32] = []
    }

    private var lines: [Key: Shaped] = [:]
    private var font: NSFont?

    /// The shaped line of `text` under `key`, made with `make` the first time.
    mutating func line(for key: Key, font: NSFont, make: () -> NSAttributedString) -> Shaped {
        if self.font !== font {
            lines = [:]
            self.font = font
        }
        if let shaped = lines[key] { return shaped }
        if lines.count >= 1000 { lines = [:] }
        let line = CTLineCreateWithAttributedString(make())
        var ascent: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, nil, nil))
        let shaped = Shaped(line: line, width: width, ascent: ascent)
        lines[key] = shaped
        return shaped
    }
}

extension TerminalView {
    /// Draws a right-to-left run from the cache of shaped lines: its right
    /// edge on the run's last column, or scaled from the run's first column
    /// when the line is wider or narrower than its cells (`Bidi.fit`). The
    /// baseline is the main face's, as for every other letter of the row.
    /// With the colour of a block `cursor`, each letter has the text colour
    /// under that cursor: the cursor draws the run again, clipped to its
    /// cell, so its letter keeps its joined shape.
    func drawRightToLeft(
        _ row: [ElabravaCore.Cell], run: Bidi.Run, top: CGFloat, left: CGFloat, on background: RGB, cursor: RGB? = nil
    ) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let color = { (item: ElabravaCore.Cell) -> NSColor in
            guard let cursor else { return self.glyphColor(item, on: background) }
            return item.invisible ? .clear : NSColor(item.cursorText(on: background, cursor: cursor))
        }
        var key = ShapedLines.Key()
        key.styles.reserveCapacity(run.columns.count)
        for item in row[run.columns] {
            key.text += item.text.isEmpty || fonts.drawsSymbol(item.text) ? " " : item.text
            key.text += "\u{0}"
            key.styles.append(style(item, on: background, cursor: cursor))
        }
        let shaped = shapedLines.line(for: key, font: fonts.regular) {
            let text = NSMutableAttributedString()
            for item in row[run.columns] {
                let blank = item.text.isEmpty || fonts.drawsSymbol(item.text)
                text.append(NSAttributedString(string: blank ? " " : item.text, attributes: attributes(item, color: color(item))))
            }
            return text
        }
        let start = left + CGFloat(run.columns.lowerBound) * cell.width
        let scale = CGFloat(Bidi.fit(width: Double(shaped.width), columns: run.columns.count, cellWidth: Double(cell.width)))
        let fits = abs(scale - 1) <= 0.01
        let x = fits ? start + CGFloat(run.columns.count) * cell.width - shaped.width : start
        context.saveGState()
        defer { context.restoreGState() }
        context.textMatrix = .identity
        context.translateBy(x: x, y: top + fonts.regular.ascender)
        context.scaleBy(x: fits ? 1 : scale, y: -1)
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
