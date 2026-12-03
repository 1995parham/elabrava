import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// Kitty graphics images, drawn into a bitmap: no window, no shell.
@MainActor @Suite struct TerminalViewImagesTests {
    init() { TerminalFonts.register() }

    /// Two by two opaque red pixels, as the protocol sends them.
    private let red = Data(
        [UInt8](repeating: 0, count: 16).enumerated().map { $0.offset % 4 == 0 || $0.offset % 4 == 3 ? 255 : 0 }
    )
    .base64EncodedString()

    /// A view of 10 by 4 cells with `text` written, drawn into a bitmap.
    private func draw(_ text: String) -> (NSBitmapImageRep, TerminalView) {
        let view = TerminalView(settings: .standard, environment: [:])
        let padding = CGFloat(Settings.standard.padding)
        view.setFrameSize(NSSize(width: 10 * view.cell.width + 2 * padding, height: 4 * view.cell.height + 2 * padding))
        view.terminal.write(text)
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        return (rep, view)
    }

    /// The colour at the middle of a cell.
    private func color(_ rep: NSBitmapImageRep, _ view: TerminalView, column: Double, row: Double) -> NSColor {
        let scale = Double(rep.pixelsWide) / Double(view.bounds.width)
        let origin = view.gridOrigin
        let x = (Double(origin.x) + (column + 0.5) * Double(view.cell.width)) * scale
        let y = (Double(origin.y) + (row + 0.5) * Double(view.cell.height)) * scale
        return rep.colorAt(x: Int(x), y: Int(y))!.usingColorSpace(.sRGB)!
    }

    private func isRed(_ color: NSColor) -> Bool { color.redComponent > 0.8 && color.greenComponent < 0.2 }

    private func kitty(_ control: String, _ payload: String) -> String { "\u{1B}_G\(control);\(payload)\u{1B}\\" }

    @Test func anImageCoversItsCells() {
        // Three columns and two rows, at column 2 of row 1.
        let (rep, view) = draw("\r\n  " + kitty("a=T,f=32,s=2,v=2,c=3,r=2,i=1,q=2", red))
        #expect(isRed(color(rep, view, column: 2, row: 1)))
        #expect(isRed(color(rep, view, column: 4, row: 2)))
        #expect(!isRed(color(rep, view, column: 1, row: 1)))
        #expect(!isRed(color(rep, view, column: 5, row: 1)))
        #expect(!isRed(color(rep, view, column: 2, row: 0)))
        #expect(!isRed(color(rep, view, column: 2, row: 3)))
    }

    @Test func anImageIsClippedToTheGrid() {
        // Twenty columns wide from column 8: it stops at the grid's right edge.
        let (rep, view) = draw("        " + kitty("a=T,f=32,s=2,v=2,c=20,r=1,i=1,q=2", red))
        #expect(isRed(color(rep, view, column: 9, row: 0)))
        let scale = Double(rep.pixelsWide) / Double(view.bounds.width)
        let right = Int((Double(view.gridOrigin.x) + 10 * Double(view.cell.width)) * scale) + 2
        #expect(!isRed(rep.colorAt(x: right, y: Int(Double(view.gridOrigin.y + view.cell.height / 2) * scale))!))
    }

    @Test func theLayerDecidesWhatACellBackgroundCovers() {
        // A blue background in columns 0 and 1, then the image over them.
        let blue = "\u{1B}[44m  \u{1B}[0m\r"
        let (under, view) = draw(blue + kitty("a=T,f=32,s=2,v=2,c=2,r=1,i=1,z=-1073741825,q=2", red))
        #expect(!isRed(color(under, view, column: 0, row: 0)))
        let (between, _) = draw(blue + kitty("a=T,f=32,s=2,v=2,c=2,r=1,i=1,z=-1,q=2", red))
        #expect(isRed(color(between, view, column: 0, row: 0)))
    }

    @Test func theTextGoesOverAnImageBelowIt() {
        // A full block in white over the image below the text, and under one above it.
        let block = "\u{1B}[97m\u{2588}\u{1B}[0m\r"
        let (below, view) = draw(block + kitty("a=T,f=32,s=2,v=2,c=1,r=1,i=1,z=-1,q=2", red))
        #expect(!isRed(color(below, view, column: 0, row: 0)))
        let (above, _) = draw(block + kitty("a=T,f=32,s=2,v=2,c=1,r=1,i=1,z=1,q=2", red))
        #expect(isRed(color(above, view, column: 0, row: 0)))
    }

    @Test func aPlaceholderCellShowsTheImageNotAGlyph() {
        let cells = "\u{1B}[38;5;7m\u{10EEEE}\u{0305}\u{0305}\u{10EEEE}\u{0305}\u{030D}\u{1B}[0m"
        let (rep, view) = draw(kitty("a=T,U=1,f=32,s=2,v=2,i=7,c=2,r=1,q=2", red) + cells)
        // The whole of both cells is red: no missing-glyph box over them.
        let scale = Double(rep.pixelsWide) / Double(view.bounds.width)
        let origin = view.gridOrigin
        for x in stride(from: 1, to: 2 * Double(view.cell.width) - 1, by: 1) {
            for y in stride(from: 1, to: Double(view.cell.height) - 1, by: 1) {
                let pixel = rep.colorAt(x: Int((Double(origin.x) + x) * scale), y: Int((Double(origin.y) + y) * scale))!
                #expect(isRed(pixel.usingColorSpace(.sRGB)!), "at \(x), \(y)")
                if !isRed(pixel.usingColorSpace(.sRGB)!) { return }
            }
        }
    }

    @Test func aNewConfigTurnsImagesOff() {
        let (_, view) = draw(kitty("a=T,f=32,s=2,v=2,i=1,q=2", red))
        _ = view.terminal.screen()
        #expect(view.terminal.images().count == 1)
        var settings = Settings.standard
        settings.images.enabled = false
        view.apply(settings)
        _ = view.terminal.screen()
        #expect(view.terminal.images().isEmpty)
    }
}
