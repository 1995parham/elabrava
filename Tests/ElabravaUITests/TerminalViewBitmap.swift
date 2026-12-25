import AppKit

@testable import ElabravaUI

extension TerminalView {
    /// A bitmap for `cacheDisplay(in:to:)` with the device pixels the view's
    /// cell is made for. `bitmapImageRepForCachingDisplay` takes the scale of
    /// the machine's display for a view with no window: 1 on the CI runner,
    /// where the edges of the cells then fall inside pixels. The colour space
    /// stays the one AppKit picks.
    func bitmap(in rect: CGRect) -> NSBitmapImageRep {
        let native = bitmapImageRepForCachingDisplay(in: rect)!
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int((rect.width * fonts.scale).rounded(.up)),
            pixelsHigh: Int((rect.height * fonts.scale).rounded(.up)), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        bitmap.size = rect.size
        return bitmap.retagging(with: native.colorSpace)!
    }
}
