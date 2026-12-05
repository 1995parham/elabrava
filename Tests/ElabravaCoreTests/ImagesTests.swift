import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import ElabravaCore

@Suite struct ImagesTests {
    /// A terminal with cells of 10 by 20 pixels, which images need, and
    /// what it answers.
    private func terminal(columns: Int = 20, rows: Int = 6, settings: Settings = .standard) -> (Terminal, Replies) {
        let terminal = Terminal(columns: columns, rows: rows, settings: settings)
        terminal.resize(columns: columns, rows: rows, cellWidth: 10, cellHeight: 20)
        let replies = Replies()
        terminal.onReply = { replies.text += String(decoding: $0, as: UTF8.self) }
        return (terminal, replies)
    }

    private final class Replies { var text = "" }

    /// An APC G command: the kitty graphics protocol.
    private func kitty(_ control: String, _ payload: String = "") -> String {
        "\u{1B}_G\(control);\(payload)\u{1B}\\"
    }

    /// Two by two pixels: red, green, blue and a half-transparent white.
    private let rgba: [UInt8] = [255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 255, 128]

    /// The straight RGBA bytes of a `CGImage` that `ImageFormat.image` made.
    private func bytes(_ image: CGImage) -> [UInt8] {
        [UInt8](image.dataProvider!.data! as Data)
    }

    /// A PNG of `rgba`, made with ImageIO.
    private func png(width: Int, height: Int, rgba: [UInt8]) -> Data {
        file(.png, width: width, height: height, rgba: rgba)
    }

    /// A file of `type` holding `rgba`, made with ImageIO.
    private func file(_ type: UTType, width: Int, height: Int, rgba: [UInt8]) -> Data {
        let image = rgba.withUnsafeBytes { ImageFormat.rgba.image($0, width: width, height: height)! }
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    @Test func aQueryIsAnsweredOK() {
        let (terminal, replies) = terminal()
        // What `kitty +kitten icat` and other programs ask to learn the protocol is there.
        terminal.write(kitty("i=31,s=1,v=1,a=q,t=d,f=24", "AAAA"))
        #expect(replies.text == "\u{1B}_Gi=31;OK\u{1B}\\")
        // A query stores nothing.
        _ = terminal.screen()
        #expect(terminal.images().isEmpty)
    }

    @Test func anImageShowsAtTheCursor() {
        let (terminal, _) = terminal()
        terminal.write("ab")
        terminal.write(kitty("a=T,f=32,s=2,v=2,i=7,q=2", Data(rgba).base64EncodedString()))
        _ = terminal.screen()
        let placement = try! #require(terminal.images().first)
        #expect(placement.imageID == 7)
        #expect(placement.column == 2 && placement.row == 0)
        #expect(placement.width == 2 && placement.height == 2)
        #expect(placement.source == PixelRect(x: 0, y: 0, width: 2, height: 2))
        #expect(placement.layer == .aboveText)
        let image = try! #require(terminal.image(for: placement))
        #expect(image.width == 2 && image.height == 2)
        #expect(bytes(image) == rgba)
        // Read again for the same generation, it is the same object.
        #expect(terminal.image(for: placement) === image)
    }

    @Test func anImageScrollsWithTheText() {
        let (terminal, _) = terminal()
        terminal.write("\r\n\r\n")
        // Three rows tall; the cursor goes to its last row, row 4.
        terminal.write(kitty("a=T,f=32,s=2,v=2,i=1,r=3,q=2", Data(rgba).base64EncodedString()))
        _ = terminal.screen()
        #expect(terminal.images().first?.row == 2)
        terminal.write(String(repeating: "\r\n", count: 4))
        _ = terminal.screen()
        // Four rows down from row 4 of six: the screen scrolled by three,
        // and the image went with its text, to row -1.
        #expect(terminal.images().first?.row == -1)
        terminal.write(String(repeating: "\r\n", count: 3))
        _ = terminal.screen()
        #expect(terminal.images().isEmpty)
        // Back in the history, it shows with its text again.
        terminal.scroll(rows: -4)
        _ = terminal.screen()
        #expect(terminal.images().first?.row == 0)
    }

    @Test func aPNGIsDecoded() {
        let (terminal, replies) = terminal()
        let pixels: [UInt8] = [10, 20, 30, 255, 200, 100, 50, 64]
        let encoded = png(width: 2, height: 1, rgba: pixels).base64EncodedString()
        // In chunks of four characters, as programs send a large image.
        var chunks: [String] = []
        var rest = Substring(encoded)
        while !rest.isEmpty {
            chunks.append(String(rest.prefix(4)))
            rest = rest.dropFirst(4)
        }
        for (index, chunk) in chunks.enumerated() {
            let more = index < chunks.count - 1 ? 1 : 0
            terminal.write(kitty(index == 0 ? "a=T,f=100,i=9,m=\(more)" : "m=\(more)", chunk))
        }
        #expect(replies.text == "\u{1B}_Gi=9;OK\u{1B}\\")
        _ = terminal.screen()
        let placement = try! #require(terminal.images().first)
        let image = try! #require(terminal.image(for: placement))
        #expect(image.width == 2 && image.height == 1)
        let decoded = bytes(image)
        #expect(Array(decoded[0..<4]) == [10, 20, 30, 255])
        // The alpha comes back straight: the colour of a translucent pixel
        // within the rounding of premultiplied alpha.
        #expect(decoded[7] == 64)
        for (got, want) in zip(decoded[4..<7], pixels[4..<7]) { #expect(abs(Int(got) - Int(want)) <= 4) }
    }

    @Test func onlyAPNGIsDecoded() {
        let made = PNG.image(png(width: 2, height: 2, rgba: rgba))
        #expect(made?.width == 2 && made?.height == 2)
        // ImageIO reads these too; a program must not reach those readers.
        for type in [UTType.tiff, .jpeg, .bmp] {
            #expect(PNG.image(file(type, width: 2, height: 2, rgba: rgba)) == nil, "\(type.identifier)")
            let (terminal, replies) = terminal()
            terminal.write(
                kitty("a=T,f=100,i=5", file(type, width: 2, height: 2, rgba: rgba).base64EncodedString()))
            #expect(replies.text.contains("i=5;E"), "\(type.identifier)")
            _ = terminal.screen()
            #expect(terminal.images().isEmpty, "\(type.identifier)")
        }
        // The signature alone is not a PNG.
        #expect(PNG.image(Data(PNG.signature + [UInt8](repeating: 0, count: 32))) == nil)
    }

    @Test func rgbaIsCopiedAsItIs() {
        // Bytes past the image are left out.
        let image = (rgba + [9, 9, 9, 9]).withUnsafeBytes { ImageFormat.rgba.image($0, width: 2, height: 2) }
        #expect(image.map(bytes) == rgba)
        #expect(rgba.dropLast().withUnsafeBytes { ImageFormat.rgba.image($0, width: 2, height: 2) } == nil)
    }

    @Test func placeholderCellsShowAVirtualPlacement() {
        let (terminal, _) = terminal()
        // A virtual placement of two cells (U=1), then its two cells: the
        // image id in the colour, the row and the column in the marks.
        terminal.write(kitty("a=T,U=1,f=32,s=2,v=2,i=7,c=2,r=1,q=2", Data(rgba).base64EncodedString()))
        terminal.write("  \u{1B}[38;5;7m\u{10EEEE}\u{0305}\u{0305}\u{10EEEE}\u{0305}\u{030D}\u{1B}[0m")
        let screen = terminal.screen()
        #expect(screen.rows[0][2].isImagePlaceholder && screen.rows[0][3].isImagePlaceholder)
        #expect(!screen.rows[0][1].isImagePlaceholder)
        let placement = try! #require(terminal.images().first)
        #expect(placement.imageID == 7 && placement.column == 2 && placement.row == 0)
        #expect(placement.layer == .belowText)
    }

    @Test func aBrokenPNGIsRefused() {
        let (terminal, replies) = terminal()
        terminal.write(kitty("a=T,f=100,i=4", Data("not a png".utf8).base64EncodedString()))
        #expect(replies.text.contains("i=4;E"))
        _ = terminal.screen()
        #expect(terminal.images().isEmpty)
    }

    @Test func theZIndexPicksTheLayer() {
        let (terminal, _) = terminal()
        let data = Data(rgba).base64EncodedString()
        terminal.write(kitty("a=T,f=32,s=2,v=2,i=1,z=5,q=2", data))
        terminal.write(kitty("a=T,f=32,s=2,v=2,i=2,z=-1,q=2", data))
        terminal.write(kitty("a=T,f=32,s=2,v=2,i=3,z=-1073741825,q=2", data))
        terminal.write(kitty("a=T,f=32,s=2,v=2,i=4,z=-3,q=2", data))
        _ = terminal.screen()
        let images = terminal.images()
        #expect(images.map(\.imageID) == [3, 4, 2, 1])
        #expect(images.map(\.layer) == [.belowBackground, .belowText, .belowText, .aboveText])
    }

    @Test func aPlacementTakesItsCellsAndItsPart() {
        let (terminal, _) = terminal()
        let data = Data(rgba).base64EncodedString()
        // Two columns and one row, from the image's right column.
        terminal.write(kitty("a=T,f=32,s=2,v=2,i=1,c=2,r=1,x=1,w=1,q=2", data))
        _ = terminal.screen()
        let placement = try! #require(terminal.images().first)
        #expect(placement.width == 20 && placement.height == 20)
        #expect(placement.source == PixelRect(x: 1, y: 0, width: 1, height: 2))
    }

    @Test func offMeansNoImages() {
        var settings = Settings.standard
        settings.images.enabled = false
        let (terminal, replies) = terminal(settings: settings)
        terminal.write(kitty("a=T,f=32,s=2,v=2,i=1", Data(rgba).base64EncodedString()))
        _ = terminal.screen()
        #expect(terminal.images().isEmpty)
        #expect(!replies.text.contains("OK"))
        // Turned on again, a program can send one.
        terminal.apply(Settings.standard.images)
        terminal.write(kitty("a=T,f=32,s=2,v=2,i=1,q=2", Data(rgba).base64EncodedString()))
        _ = terminal.screen()
        #expect(terminal.images().count == 1)
    }

    @Test func aTemporaryFileIsNotRead() throws {
        let (terminal, _) = terminal()
        // The library opens the file before it checks it, on the main thread.
        let file = URL(filePath: NSTemporaryDirectory()).appending(path: "tty-graphics-protocol-\(UUID().uuidString)")
        try Data(rgba).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        terminal.write(kitty("a=T,t=t,f=32,s=2,v=2,i=5,q=2", Data(file.path.utf8).base64EncodedString()))
        _ = terminal.screen()
        #expect(terminal.images().isEmpty)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test func aFileOutsideTheTemporaryFolderIsNotRead() throws {
        let (terminal, _) = terminal()
        let folder = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".elabrava-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "tty-graphics-protocol-image")
        try Data(rgba).write(to: file)
        for medium in ["f", "t"] {
            terminal.write(kitty("a=T,t=\(medium),f=32,s=2,v=2,i=6,q=2", Data(file.path.utf8).base64EncodedString()))
        }
        _ = terminal.screen()
        #expect(terminal.images().isEmpty)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test func anAnimationPlays() {
        let (terminal, _) = terminal()
        let red = Data([255, 0, 0, 255] as [UInt8]).base64EncodedString()
        let blue = Data([0, 0, 255, 255] as [UInt8]).base64EncodedString()
        terminal.write(kitty("a=T,f=32,s=1,v=1,i=8,q=2", red))
        // A second frame, shown for 50 ms, then play in a loop.
        terminal.write(kitty("a=f,f=32,s=1,v=1,i=8,z=50,q=2", blue))
        terminal.write(kitty("a=a,i=8,s=3,v=1,q=2"))
        #expect(terminal.tickAnimations() != nil)
        _ = terminal.screen()
        let first = try! #require(terminal.images().first)
        let due = try! #require(terminal.tickAnimations(now: ProcessInfo.processInfo.systemUptime + 1))
        _ = terminal.screen()
        let second = try! #require(terminal.images().first)
        #expect(second.generation != first.generation)
        #expect(due > ProcessInfo.processInfo.systemUptime)
    }

    @Test func noImageNoAnimation() {
        let (terminal, _) = terminal()
        terminal.write("text")
        #expect(terminal.tickAnimations() == nil)
    }

    // MARK: Pure parts

    @Test func theFrameScalesTheLibrarysPixelsToTheCell() {
        let placement = ImagePlacement(
            imageID: 1, generation: 1, layer: .aboveText, z: 0, column: 3, row: -1, offsetX: 5, offsetY: 10, width: 40,
            height: 60, source: PixelRect(x: 0, y: 0, width: 4, height: 6))
        // The library's cell is 8 by 17, the view's 8.4 by 17.5.
        let frame = placement.frame(cell: CGSize(width: 8.4, height: 17.5), libraryCell: (8, 17))
        #expect(abs(frame.minX - (3 * 8.4 + 5 * 8.4 / 8)) < 1e-9)
        #expect(abs(frame.minY - (-17.5 + 10 * 17.5 / 17)) < 1e-9)
        // Five cells wide, as in the library.
        #expect(abs(frame.width - 5 * 8.4) < 1e-9)
        #expect(abs(frame.height - 60 * 17.5 / 17) < 1e-9)
    }

    @Test func theDrawingOrderIsLayerThenZ() {
        func make(_ id: UInt32, _ layer: ImageLayer, _ z: Int32) -> ImagePlacement {
            ImagePlacement(
                imageID: id, generation: 1, layer: layer, z: z, column: 0, row: 0, width: 1, height: 1,
                source: PixelRect(x: 0, y: 0, width: 1, height: 1))
        }
        let order = ImagePlacement.drawingOrder([
            make(1, .aboveText, 2), make(2, .belowText, -5), make(3, .aboveText, 0), make(4, .aboveText, 0),
            make(5, .belowBackground, .min),
        ])
        #expect(order.map(\.imageID) == [5, 2, 3, 4, 1])
    }

    @Test func everyFormatBecomesStraightRGBA() {
        let rgb: [UInt8] = [1, 2, 3, 4, 5, 6]
        let gray: [UInt8] = [7, 8]
        let grayAlpha: [UInt8] = [9, 100, 10, 200]
        #expect(rgb.withUnsafeBytes { bytes(ImageFormat.rgb.image($0, width: 2, height: 1)!) } == [1, 2, 3, 255, 4, 5, 6, 255])
        #expect(gray.withUnsafeBytes { bytes(ImageFormat.gray.image($0, width: 1, height: 2)!) } == [7, 7, 7, 255, 8, 8, 8, 255])
        #expect(
            grayAlpha.withUnsafeBytes { bytes(ImageFormat.grayAlpha.image($0, width: 2, height: 1)!) }
                == [9, 9, 9, 100, 10, 10, 10, 200])
        // Too few bytes for the size: no image.
        #expect(rgb.withUnsafeBytes { ImageFormat.rgba.image($0, width: 2, height: 1) } == nil)
    }

    @Test func theSettingsTakeTheImagesSection() {
        let settings = Settings(config: ConfigFile(text: "[images]\nenabled = false\nmemory_limit = 64\n"))
        #expect(settings.images == ImageOptions(enabled: false, memoryLimit: 64))
        #expect(settings.images.storageLimit == 0)
        #expect(Settings.standard.images.storageLimit == 320 * 1024 * 1024)
        let broken = Settings(config: ConfigFile(text: "[images]\nmemory_limit = 0\nenabled = 1\n"))
        #expect(broken.images == Settings.standard.images)
        #expect(broken.refused == ["images.enabled", "images.memory_limit"])
    }
}
