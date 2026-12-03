import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// The cell the view gives the terminal: device pixels, for the size
/// reports and the images alike. No window, no shell.
@MainActor @Suite struct TerminalViewSizeTests {
    init() { TerminalFonts.register() }

    private func view() -> TerminalView {
        let view = TerminalView(settings: .standard, environment: [:])
        let padding = CGFloat(Settings.standard.padding)
        view.setFrameSize(NSSize(width: 10 * view.cell.width + 2 * padding, height: 4 * view.cell.height + 2 * padding))
        return view
    }

    @Test func theTerminalGetsTheCellInDevicePixels() {
        let view = view()
        // No window: the scale of a Retina display.
        #expect(view.terminal.cellWidth == Terminal.pixels(points: Double(view.cell.width), scale: 2))
        #expect(view.terminal.cellHeight == Terminal.pixels(points: Double(view.cell.height), scale: 2))
        var replies = Data()
        view.terminal.onReply = { replies.append($0) }
        view.terminal.write("\u{1B}[16t\u{1B}[18t")
        let answer = "\u{1B}[6;\(view.terminal.cellHeight);\(view.terminal.cellWidth)t\u{1B}[8;4;10t"
        #expect(String(decoding: replies, as: UTF8.self) == answer)
    }

    @Test func anImageIsDrawnAtOnePixelToADevicePixel() throws {
        // As many pixels as two cells have: it covers two cells and is half as many points wide.
        let view = view()
        let width = 2 * view.terminal.cellWidth
        let pixels = Data(repeating: 255, count: width * 4).base64EncodedString()
        view.terminal.write("\u{1B}_Ga=T,f=32,s=\(width),v=1,i=1,q=2;\(pixels)\u{1B}\\")
        _ = view.terminal.screen()
        let placement = try #require(view.terminal.images().first)
        let frame = placement.frame(cell: view.cell, libraryCell: (view.terminal.cellWidth, view.terminal.cellHeight))
        #expect(abs(frame.width - 2 * view.cell.width) < 0.001)
        #expect(abs(frame.width - CGFloat(width) / 2) < 1)
    }
}
