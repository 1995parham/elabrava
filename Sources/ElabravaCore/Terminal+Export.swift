import Foundation
import GhosttyVt

/// The library's formatter for Copy with Colours, Save History As… and the
/// control socket's `history` (`Export`): plain text, VT sequences or HTML,
/// of the selection, a range of cells, or the whole history and screen.
/// Lines that only wrapped are joined and spaces at their ends dropped, as
/// Copy does; right-to-left text stays in logical order.
extension Terminal {
    /// The colours that show now, a program's OSC 4, 10 and 11 included,
    /// and `fontFamily`.
    public func exportLook(fontFamily: String) -> Export.Look {
        var foreground = GhosttyColorRgb()
        var background = GhosttyColorRgb()
        ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_COLOR_FOREGROUND, &foreground)
        ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_COLOR_BACKGROUND, &background)
        var palette = [GhosttyColorRgb](repeating: GhosttyColorRgb(), count: 256)
        palette.withUnsafeMutableBytes { _ = ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_COLOR_PALETTE, $0.baseAddress) }
        return Export.Look(
            foreground: RGB(foreground), background: RGB(background), palette: palette.map(RGB.init), fontFamily: fontFamily)
    }

    /// Copy with Colours of the cells from one end of `range` to the
    /// other, or of the selection when `range` is nil. Nil when there is
    /// nothing to copy.
    public func coloredText(_ range: SelectionRange? = nil, look: Export.Look) -> Export.ColoredText? {
        let selection: GhosttySelection?
        if let range {
            let (first, last) = range.ordered
            guard let start = ref(GHOSTTY_POINT_TAG_SCREEN, column: first.column, row: first.row),
                let end = ref(GHOSTTY_POINT_TAG_SCREEN, column: last.column, row: last.row)
            else { return nil }
            var made = GhosttySelection()
            made.start = start
            made.end = end
            selection = made
        } else {
            var current = GhosttySelection()
            guard ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_SELECTION, &current) == GHOSTTY_SUCCESS else {
                return nil
            }
            selection = current
        }
        guard let plain = formatted(.plain, selection: selection), !plain.isEmpty,
            let html = formatted(.html, selection: selection)
        else { return nil }
        return Export.ColoredText(html: Export.fragment(html, look: look), plain: String(decoding: plain, as: UTF8.self))
    }

    /// The whole history and screen of the screen that shows, as a file
    /// holds it: plain text or VT with a line end after the last line, HTML as a
    /// page with `look`'s colours and `title`. Nil when the formatter fails.
    public func history(_ format: Export.Format, look: Export.Look, title: String) -> Data? {
        guard var data = formatted(format, selection: nil) else { return nil }
        switch format {
        case .plain:
            if !data.isEmpty, data.last != UInt8(ascii: "\n") { data.append(UInt8(ascii: "\n")) }
            return data
        case .vt:
            // VT output parts lines with `\r\n`, so the cursor goes back to
            // the first column; the last line ends the same way.
            if !data.isEmpty, data.last != UInt8(ascii: "\n") { data.append(contentsOf: [0x0d, 0x0a]) }
            return data
        case .html:
            return Export.page(data, look: look, title: title)
        }
    }

    /// The formatter's bytes, unwrap and trim on and no extras: the
    /// palette stays out of VT output, so a `cat` of it takes the reading
    /// terminal's colours, and out of HTML, which `Export` resolves.
    /// `selection` nil formats the history and the screen.
    func formatted(_ format: Export.Format, selection: GhosttySelection?) -> Data? {
        var formatter: GhosttyFormatter?
        guard ghostty_formatter_terminal_new(nil, &formatter, terminal) == GHOSTTY_SUCCESS, let formatter else {
            return nil
        }
        defer { ghostty_formatter_free(formatter) }
        var emit: GhosttyFormatterFormat =
            switch format {
            case .plain: GHOSTTY_FORMATTER_FORMAT_PLAIN
            case .html: GHOSTTY_FORMATTER_FORMAT_HTML
            case .vt: GHOSTTY_FORMATTER_FORMAT_VT
            }
        var on = true
        var extras = GhosttyFormatterExtras(0)
        ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_EMIT, &emit)
        ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_UNWRAP, &on)
        ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_TRIM, &on)
        ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_EXTRAS, &extras)
        if var selection {
            guard ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_SELECTION, &selection) == GHOSTTY_SUCCESS else {
                return nil
            }
        }
        var bytes: UnsafeMutablePointer<UInt8>?
        var length = 0
        guard ghostty_formatter_format_alloc(formatter, nil, &bytes, &length) == GHOSTTY_SUCCESS else { return nil }
        defer { ghostty_free(nil, bytes, length) }
        guard let bytes else { return Data() }
        return Data(bytes: bytes, count: length)
    }
}
