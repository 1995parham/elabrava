import Foundation
import GhosttyVt

/// The size reports a program asks for: XTWINOPS `CSI 14 t` (the text area
/// in pixels), `CSI 16 t` (a cell in pixels), `CSI 18 t` and `CSI 19 t`
/// (the grid in cells), and the in-band reports of mode 2048. The library
/// writes each answer through `onReply`; this gives it the size of the
/// last `resize`. It sends a mode 2048 report on its own when a `resize`
/// changes the grid or the cell.
extension Terminal {
    /// The pixels of a cell that is `points` wide (or high) on a display of
    /// `scale` device pixels to the point, as the terminal reports it: whole
    /// device pixels, as kitty and Ghostty report them, so that a program
    /// that sizes an image by the cell shows it at its own resolution on a
    /// Retina display. Never less than one.
    public static func pixels(points: Double, scale: Double) -> Int {
        guard points.isFinite, scale.isFinite, points > 0, scale > 0 else { return 1 }
        return max(Int((points * scale).rounded()), 1)
    }

    /// Answers the library's size queries with the grid and the cell of the
    /// last `resize`, the same numbers it places images with.
    func connectSize() {
        let size: GhosttyTerminalSizeFn = { _, userdata, out in
            guard let userdata, let out else { return false }
            let terminal = Unmanaged<Terminal>.fromOpaque(userdata).takeUnretainedValue()
            out.pointee.rows = UInt16(clamping: terminal.rowCount)
            out.pointee.columns = UInt16(clamping: terminal.columns)
            out.pointee.cell_width = UInt32(clamping: terminal.cellWidth)
            out.pointee.cell_height = UInt32(clamping: terminal.cellHeight)
            return true
        }
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_SIZE, unsafeBitCast(size, to: UnsafeRawPointer.self))
    }
}
