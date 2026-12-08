import AppKit
import ElabravaCore
import Foundation
import Testing

@testable import ElabravaUI

/// The cursor's shapes, the hollow block of a window behind and the blink,
/// drawn into a bitmap: no window, no window server, no shell. Set
/// `ELABRAVA_TEST_PICTURES` to a folder to keep the pictures.
@MainActor @Suite struct TerminalViewCursorShapeTests {
    init() { TerminalFonts.register() }

    /// A view of 20 by 6 cells with `text` written to it.
    private func view(_ text: String) -> TerminalView {
        let view = TerminalView(settings: .standard, environment: [:])
        let padding = CGFloat(Settings.standard.padding)
        // Whole points, so `picture` gives exactly `scale` pixels a point.
        view.setFrameSize(
            NSSize(
                width: (20 * view.cell.width + 2 * padding).rounded(.up),
                height: (6 * view.cell.height + 2 * padding).rounded(.up)))
        view.terminal.write(text)
        return view
    }

    /// The view drawn into a bitmap of `scale` pixels per point, the same on
    /// every machine: the view's own bitmap takes the main screen's scale,
    /// and CI has no display, so it gets 1 there.
    private func picture(_ view: TerminalView, focused: Bool = true, scale: Int = 2, name: String) -> NSBitmapImageRep {
        view.drawsCursor = focused
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width) * scale, pixelsHigh: Int(view.bounds.height) * scale,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        bitmap.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        if let folder = ProcessInfo.processInfo.environment["ELABRAVA_TEST_PICTURES"], !folder.isEmpty {
            try? bitmap.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
        return bitmap
    }

    /// The pixels of one cell of row 0 as (x, y, colour) with x and y from
    /// 0 to 1 inside the cell, so a test asks where in the cell a colour is.
    private func pixels(_ bitmap: NSBitmapImageRep, _ view: TerminalView, column: Int) -> [(Double, Double, NSColor)] {
        pixels(bitmap, view, from: Double(column))
    }

    /// As `pixels(_:_:column:)`, for one cell's width from `x`, in cells.
    private func pixels(_ bitmap: NSBitmapImageRep, _ view: TerminalView, from x: Double) -> [(Double, Double, NSColor)] {
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        let padding = CGFloat(Settings.standard.padding)
        let left = Int(((padding + CGFloat(x) * view.cell.width) * scale).rounded(.up))
        let right = Int(((padding + CGFloat(x + 1) * view.cell.width) * scale).rounded(.down))
        let top = Int((padding * scale).rounded(.up))
        let bottom = Int(((padding + view.cell.height) * scale).rounded(.down))
        return (top..<bottom).flatMap { y in
            (left..<right).map { x in
                (
                    Double(x - left) / Double(right - left - 1), Double(y - top) / Double(bottom - top - 1),
                    bitmap.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
                )
            }
        }
    }

    /// Whether `color` is the theme's cursor colour, as an opaque fill.
    private func isCursor(_ color: NSColor) -> Bool {
        let cursor = NSColor(Settings.standard.cursor).usingColorSpace(.sRGB)!
        return abs(color.redComponent - cursor.redComponent) < 0.05
            && abs(color.greenComponent - cursor.greenComponent) < 0.05
            && abs(color.blueComponent - cursor.blueComponent) < 0.05
    }

    /// The share of the cell's pixels in the cursor colour where `inside` holds.
    private func cursorShare(
        _ bitmap: NSBitmapImageRep, _ view: TerminalView, column: Int, _ inside: (Double, Double) -> Bool
    ) -> Double {
        cursorShare(bitmap, view, from: Double(column), inside)
    }

    private func cursorShare(
        _ bitmap: NSBitmapImageRep, _ view: TerminalView, from x: Double, _ inside: (Double, Double) -> Bool
    ) -> Double {
        let part = pixels(bitmap, view, from: x).filter { inside($0.0, $0.1) }
        return Double(part.filter { isCursor($0.2) }.count) / Double(max(1, part.count))
    }

    @Test func aBarIsAThinLineAtTheLeftThatLeavesTheLetter() {
        let view = view("hello\u{1b}[3D\u{1b}[6 q")
        let shot = picture(view, name: "shape-bar")
        #expect(cursorShare(shot, view, column: 2) { x, _ in x < 0.05 } > 0.9)
        #expect(cursorShare(shot, view, column: 2) { x, _ in x > 0.3 } == 0)
        // The letter "l" is still drawn in its own colour.
        let plain = picture(view, focused: true, name: "shape-bar-again")
        #expect(cursorShare(plain, view, column: 2) { _, _ in true } < 0.3)
        #expect(cursorShare(shot, view, column: 3) { _, _ in true } == 0)
    }

    @Test func anUnderlineIsALineAtTheBottomThatLeavesTheLetter() {
        let view = view("hello\u{1b}[3D\u{1b}[4 q")
        let shot = picture(view, name: "shape-underline")
        // The thin line can fall between device pixels and be smoothed into
        // the rows beside it, so its pixels only lean to the cursor colour.
        let cursor = NSColor(Settings.standard.cursor).usingColorSpace(.sRGB)!
        let background = NSColor(Settings.standard.background).usingColorSpace(.sRGB)!
        func distance(_ a: NSColor, _ b: NSColor) -> Double {
            abs(a.redComponent - b.redComponent) + abs(a.greenComponent - b.greenComponent)
                + abs(a.blueComponent - b.blueComponent)
        }
        let bottom = pixels(shot, view, column: 2).filter { $0.1 > 0.75 }
        let leaning = bottom.filter { distance($0.2, cursor) < distance($0.2, background) }.count
        #expect(Double(leaning) > 0.05 * Double(bottom.count))
        #expect(cursorShare(shot, view, column: 2) { _, y in y < 0.6 } == 0)
    }

    @Test func aBlockCoversTheCell() {
        let view = view("hello\u{1b}[3D\u{1b}[2 q")
        let shot = picture(view, name: "shape-block")
        // The block is the cursor colour at 75% over the background, so it
        // is near the cursor colour but not on it; the cell is filled.
        let cell = pixels(shot, view, column: 2)
        let background = NSColor(Settings.standard.background).usingColorSpace(.sRGB)!
        let filled = cell.filter { abs($0.2.redComponent - background.redComponent) > 0.2 }.count
        #expect(Double(filled) > 0.7 * Double(cell.count))
    }

    @Test func aWindowBehindShowsTheOutlineOfABlockForEveryShape() {
        for number in [2, 4, 6] {
            let view = view("hello\u{1b}[3D\u{1b}[\(number) q")
            let shot = picture(view, focused: false, name: "shape-hollow-\(number)")
            // The edges are in the cursor colour, the middle is not.
            #expect(cursorShare(shot, view, column: 2) { _, y in y < 0.02 } > 0.8, "CSI \(number) q")
            #expect(cursorShare(shot, view, column: 2) { _, y in y > 0.98 } > 0.8, "CSI \(number) q")
            #expect(cursorShare(shot, view, column: 2) { x, _ in x > 0.98 } > 0.8, "CSI \(number) q")
            #expect(cursorShare(shot, view, column: 2) { x, y in abs(x - 0.5) < 0.3 && abs(y - 0.5) < 0.3 } == 0)
        }
    }

    @Test func inPersianTextTheBarIsOnTheRightOfTheLetterItShowsOn() throws {
        // The cursor is on "ن" (column 6), which shows at column 2, a
        // fraction of a cell to the right: the space is narrower than a cell.
        let view = view("سلام دنیا\u{1b}[3D\u{1b}[6 q")
        let shot = picture(view, name: "shape-bar-rtl")
        let shown = try #require(view.cursorSpan(view.terminal.screen())).span
        #expect(abs(shown.lowerBound - 2) < 0.1)
        #expect(cursorShare(shot, view, from: shown.lowerBound) { x, _ in x > 0.95 } > 0.9)
        #expect(cursorShare(shot, view, from: shown.lowerBound) { x, _ in x < 0.7 } == 0)
        #expect(cursorShare(shot, view, column: 6) { _, _ in true } == 0)
    }

    @Test func theOffHalfOfTheBlinkDrawsNoCursorAndAKeyBringsItBack() {
        let view = view("hello\u{1b}[3D\u{1b}[5 q")
        view.cursorBlink.on = false
        let off = picture(view, name: "blink-off")
        #expect(cursorShare(off, view, column: 2) { _, _ in true } == 0)
        // A window behind does not blink: the outline shows.
        let behind = picture(view, focused: false, name: "blink-off-behind")
        #expect(cursorShare(behind, view, column: 2) { _, y in y < 0.02 } > 0.8)

        // A key shows it at once and redraws only the cursor's row.
        view.drawnCursorRow = 0
        #expect(view.cursorRowRect == view.rowRect(0))
        view.cursorTyped()
        #expect(view.cursorBlink.on)
        let on = picture(view, name: "blink-on")
        #expect(cursorShare(on, view, column: 2) { x, _ in x < 0.05 } > 0.9)
    }

    @Test func aMenuShortcutLeavesTheBlinkAlone() {
        let view = view("hello\u{1b}[5 q")
        view.cursorBlink.on = false
        let copy = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
            characters: "c", charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8)!
        view.keyDown(with: copy)
        #expect(!view.cursorBlink.on)
    }

    @Test func withNoWindowTheCursorDoesNotBlink() {
        let view = view("\u{1b}[1 q")
        _ = picture(view, name: "blink-no-window")
        view.updateBlink()
        #expect(view.cursorBlink.timer == nil)
        #expect(view.cursorBlink.on)
    }
}
