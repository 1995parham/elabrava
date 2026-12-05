import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Where an image is drawn against the text, as `GhosttyImageLayer` numbers
/// them. A kitty placement's z-index picks its layer: below
/// -1,073,741,824 under the cell backgrounds, below 0 under the text, else
/// over it.
public enum ImageLayer: Int, Sendable, Comparable {
    case belowBackground = 0
    case belowText = 1
    case aboveText = 2

    public static func < (lhs: ImageLayer, rhs: ImageLayer) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// A rectangle in whole pixels, as the library gives the part of an image
/// to draw.
public struct PixelRect: Sendable, Equatable {
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// One rectangle of one image on the screen, from the render state's image
/// list: what to draw, where, how big and in what order. The library's
/// pixels are the cell's pixels of the terminal's last `resize`.
public struct ImagePlacement: Sendable, Equatable {
    /// The image in the kitty storage of the active screen.
    public var imageID: UInt32
    /// Changes when the image's pixels change (a new image under the same
    /// id, an animation's next frame); never reused, so a cache key.
    public var generation: UInt64
    public var layer: ImageLayer
    /// Orders the images of one layer: the lower is drawn first.
    public var z: Int32
    /// The top-left cell in the viewport; negative when the image starts
    /// above or left of it.
    public var column: Int
    public var row: Int
    /// From the top-left corner of that cell, in the library's pixels.
    public var offsetX: Int
    public var offsetY: Int
    /// The size to draw the image at, in the library's pixels.
    public var width: Int
    public var height: Int
    /// The part of the image to draw, in the image's pixels.
    public var source: PixelRect

    public init(
        imageID: UInt32, generation: UInt64, layer: ImageLayer, z: Int32, column: Int, row: Int, offsetX: Int = 0,
        offsetY: Int = 0, width: Int, height: Int, source: PixelRect
    ) {
        self.imageID = imageID
        self.generation = generation
        self.layer = layer
        self.z = z
        self.column = column
        self.row = row
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.width = width
        self.height = height
        self.source = source
    }

    /// The rectangle to draw into, in points from the grid's top left. The
    /// view's cell is fractional and the library's is whole, so the pixels
    /// inside a cell are scaled from one to the other: the image covers
    /// the same cells in both.
    public func frame(cell: CGSize, libraryCell: (width: Int, height: Int)) -> CGRect {
        let scaleX = cell.width / CGFloat(max(libraryCell.width, 1))
        let scaleY = cell.height / CGFloat(max(libraryCell.height, 1))
        return CGRect(
            x: CGFloat(column) * cell.width + CGFloat(offsetX) * scaleX,
            y: CGFloat(row) * cell.height + CGFloat(offsetY) * scaleY,
            width: CGFloat(width) * scaleX, height: CGFloat(height) * scaleY)
    }

    /// The order to draw `placements` in: by layer, then by z-index; the
    /// library's order is kept for equal ones.
    public static func drawingOrder(_ placements: [ImagePlacement]) -> [ImagePlacement] {
        placements.enumerated().sorted { a, b in
            (a.element.layer, a.element.z, a.offset) < (b.element.layer, b.element.z, b.offset)
        }.map(\.element)
    }
}

/// The pixel formats the kitty storage keeps, as `GhosttyKittyImageFormat`
/// numbers them. A PNG is decoded to RGBA before it is stored (`PNG`), so
/// it never comes back.
public enum ImageFormat: Int, Sendable {
    case rgb = 0
    case rgba = 1
    case grayAlpha = 3
    case gray = 4

    /// The bytes of one pixel.
    public var bytesPerPixel: Int {
        switch self {
        case .rgb: 3
        case .rgba: 4
        case .grayAlpha: 2
        case .gray: 1
        }
    }

    /// A `CGImage` of `bytes`, `width` by `height` pixels in this format,
    /// row by row from the top left with no padding; nil when the bytes do
    /// not fill it. The pixels are copied to straight (not premultiplied)
    /// RGBA, the kitty protocol's alpha, so the image outlives the
    /// library's buffer.
    public func image(_ bytes: UnsafeRawBufferPointer, width: Int, height: Int) -> CGImage? {
        let count = width * height
        guard width > 0, height > 0, bytes.count >= count * bytesPerPixel else { return nil }
        var rgba = Data(count: count * 4)
        rgba.withUnsafeMutableBytes { out in
            let out = out.bindMemory(to: UInt8.self)
            let source = bytes.bindMemory(to: UInt8.self)
            switch self {
            case .rgba:
                if let to = out.baseAddress, let from = source.baseAddress { to.update(from: from, count: count * 4) }
            case .rgb:
                for pixel in 0..<count {
                    out[pixel * 4] = source[pixel * 3]
                    out[pixel * 4 + 1] = source[pixel * 3 + 1]
                    out[pixel * 4 + 2] = source[pixel * 3 + 2]
                    out[pixel * 4 + 3] = 255
                }
            case .gray, .grayAlpha:
                let step = bytesPerPixel
                for pixel in 0..<count {
                    let level = source[pixel * step]
                    out[pixel * 4] = level
                    out[pixel * 4 + 1] = level
                    out[pixel * 4 + 2] = level
                    out[pixel * 4 + 3] = step == 2 ? source[pixel * step + 1] : 255
                }
            }
        }
        guard let provider = CGDataProvider(data: rgba as CFData) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: provider, decode: nil,
            shouldInterpolate: true, intent: .defaultIntent)
    }
}

/// The PNG decoder that libghostty-vt asks for: it ships none, and rejects
/// a PNG without one. Only a PNG is read: ImageIO reads many formats, and
/// a program must not reach its TIFF, PSD or JPEG 2000 readers through a
/// kitty image with `f=100`.
public enum PNG {
    /// The eight bytes every PNG starts with.
    static let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    /// The image of the PNG in `data`; nil when it does not start with the
    /// PNG signature or ImageIO cannot read it as a PNG.
    public static func image(_ data: Data) -> CGImage? {
        guard data.starts(with: signature),
            let source = CGImageSourceCreateWithData(
                data as CFData, [kCGImageSourceTypeIdentifierHint: UTType.png.identifier] as CFDictionary),
            CGImageSourceGetType(source) as String? == UTType.png.identifier,
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil), image.width > 0, image.height > 0
        else { return nil }
        return image
    }

    /// Draws `image` into `buffer`, which holds `image.width *
    /// image.height * 4` bytes: straight RGBA, row by row from the top
    /// left. False when no bitmap context can be made on it.
    public static func decode(_ image: CGImage, into buffer: UnsafeMutableRawPointer) -> Bool {
        let (width, height) = (image.width, image.height)
        guard
            let context = CGContext(
                data: buffer, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return false }
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        // A bitmap context keeps premultiplied alpha; the library wants it straight.
        let pixels = buffer.bindMemory(to: UInt8.self, capacity: width * height * 4)
        for pixel in 0..<(width * height) {
            let alpha = Int(pixels[pixel * 4 + 3])
            guard alpha != 0, alpha != 255 else { continue }
            for channel in 0..<3 {
                let index = pixel * 4 + channel
                pixels[index] = UInt8(min(255, (Int(pixels[index]) * 255 + alpha / 2) / alpha))
            }
        }
        return true
    }
}

/// `[images]`: the kitty graphics protocol and the memory its images may
/// take in each screen of a terminal.
public struct ImageOptions: Sendable, Equatable {
    /// False drops every image and turns the protocol off.
    public var enabled: Bool
    /// The storage limit of each screen, in MiB.
    public var memoryLimit: Int

    /// The limits `memory_limit` takes, in MiB.
    public static let memoryLimits = 1...65_536

    public init(enabled: Bool, memoryLimit: Int) {
        self.enabled = enabled
        self.memoryLimit = memoryLimit
    }

    /// The limit to give the library, in bytes: 0 turns the protocol off.
    public var storageLimit: UInt64 { enabled ? UInt64(memoryLimit) * 1024 * 1024 : 0 }
}

extension Cell {
    /// U+10EEEE, the kitty protocol's placeholder: the cell shows a piece of
    /// an image (a virtual placement, as tmux and `icat` use), which the
    /// render state places, so its character is not drawn.
    public static let imagePlaceholder: Unicode.Scalar = "\u{10EEEE}"

    public var isImagePlaceholder: Bool { text.unicodeScalars.first == Cell.imagePlaceholder }
}
