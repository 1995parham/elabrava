import CoreGraphics
import Foundation
import GhosttyVt

/// What a `Terminal` keeps for its images between frames: the render
/// state's image iterator, the last list and the `CGImage`s by image id.
final class ImageState {
    let iterator: GhosttyRenderStateImageIterator
    /// The list's generation when `placements` was read; nil before the first read.
    var listGeneration: UInt64?
    var placements: [ImagePlacement] = []
    /// Each image's pixels for the generation they were read at.
    var cache: [UInt32: (generation: UInt64, image: CGImage)] = [:]

    init() {
        var made: GhosttyRenderStateImageIterator?
        precondition(ghostty_render_state_image_iterator_new(nil, &made) == GHOSTTY_SUCCESS && made != nil)
        iterator = made!
    }

    deinit { ghostty_render_state_image_iterator_free(iterator) }
}

/// Images a program sends with the kitty graphics protocol. The library
/// keeps them, decodes them (a PNG through `PNG`, which it asks for) and
/// places them; the render state of the last `screen()` lists where each
/// one shows, and the storage gives its pixels.
extension Terminal {
    /// Installs the PNG decoder, once for the process: the library's system
    /// options are global and are set before a terminal exists.
    static let installDecoder: Void = {
        let decode: GhosttySysDecodePngFn = { _, allocator, data, length, out in
            guard let data, let out else { return false }
            let png = Data(bytes: data, count: length)
            guard let (width, height) = PNG.size(png) else { return false }
            let (bytes, overflow) = (width * height).multipliedReportingOverflow(by: 4)
            // The allocator says no to an image larger than the storage may take.
            guard !overflow, let buffer = ghostty_alloc(allocator, bytes) else { return false }
            guard PNG.decode(png, width: width, height: height, into: buffer) else {
                ghostty_free(allocator, buffer, bytes)
                return false
            }
            out.pointee = GhosttySysImage(width: UInt32(width), height: UInt32(height), data: buffer, data_len: bytes)
            return true
        }
        ghostty_sys_set(GHOSTTY_SYS_OPT_DECODE_PNG, unsafeBitCast(decode, to: UnsafeRawPointer.self))
    }()

    /// Turns the protocol on or off and sets its memory limit. Off (a limit
    /// of 0) drops every image. Images may come inline, from a temporary
    /// file in the temporary folder or from shared memory, which a program
    /// on this Mac uses for speed; never from any other file.
    public func apply(_ options: ImageOptions) {
        var limit = options.storageLimit
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_KITTY_IMAGE_STORAGE_LIMIT, &limit)
        var shared = options.enabled
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_KITTY_IMAGE_MEDIUM_SHARED_MEM, &shared)
        if options.enabled {
            let folder = URL(filePath: NSTemporaryDirectory()).resolvingSymlinksInPath().path
            folder.withCString { pointer in
                var text = GhosttyString(
                    ptr: UnsafeRawPointer(pointer).assumingMemoryBound(to: UInt8.self), len: strlen(pointer))
                _ = ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_KITTY_IMAGE_MEDIUM_TEMP_FILE, &text)
            }
        } else {
            ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_KITTY_IMAGE_MEDIUM_TEMP_FILE, nil)
        }
    }

    /// The images of the last `screen()` in the order to draw them (by
    /// layer, then z-index). The list is read again only when the library
    /// says it changed.
    public func images() -> [ImagePlacement] {
        var generation: UInt64 = 0
        ghostty_render_state_get(render, GHOSTTY_RENDER_STATE_DATA_IMAGE_PLACEMENTS_GENERATION, &generation)
        if imageState.listGeneration == generation { return imageState.placements }
        var iterator: GhosttyRenderStateImageIterator? = imageState.iterator
        ghostty_render_state_get(render, GHOSTTY_RENDER_STATE_DATA_IMAGE_ITERATOR, &iterator)
        var found: [ImagePlacement] = []
        while ghostty_render_state_image_iterator_next(iterator) {
            if let placement = placement(iterator) { found.append(placement) }
        }
        let placements = ImagePlacement.drawingOrder(found)
        imageState.listGeneration = generation
        imageState.placements = placements
        // An image off the list keeps no pixels here; the storage still has it.
        let shown = Set(placements.map(\.imageID))
        imageState.cache = imageState.cache.filter { shown.contains($0.key) }
        return placements
    }

    /// The pixels of a placement's image, read from the storage once per
    /// image generation. Call it after the `screen()` the placement came
    /// from, before the terminal changes.
    public func image(for placement: ImagePlacement) -> CGImage? {
        if let cached = imageState.cache[placement.imageID], cached.generation == placement.generation {
            return cached.image
        }
        guard let storage = kittyGraphics(), let handle = ghostty_kitty_graphics_image(storage, placement.imageID)
        else { return nil }
        var width: UInt32 = 0
        var height: UInt32 = 0
        var format = GHOSTTY_KITTY_IMAGE_FORMAT_RGBA
        var pixels = GhosttyString()
        guard ghostty_kitty_graphics_image_get(handle, GHOSTTY_KITTY_GRAPHICS_IMAGE_DATA_WIDTH, &width) == GHOSTTY_SUCCESS,
            ghostty_kitty_graphics_image_get(handle, GHOSTTY_KITTY_GRAPHICS_IMAGE_DATA_HEIGHT, &height) == GHOSTTY_SUCCESS,
            ghostty_kitty_graphics_image_get(handle, GHOSTTY_KITTY_GRAPHICS_IMAGE_DATA_FORMAT, &format) == GHOSTTY_SUCCESS,
            ghostty_kitty_graphics_image_get(handle, GHOSTTY_KITTY_GRAPHICS_IMAGE_DATA_PIXELS, &pixels) == GHOSTTY_SUCCESS,
            let kind = ImageFormat(rawValue: Int(format.rawValue)), let start = pixels.ptr
        else { return nil }
        let bytes = UnsafeRawBufferPointer(start: start, count: pixels.len)
        guard let image = kind.image(bytes, width: Int(width), height: Int(height)) else { return nil }
        imageState.cache[placement.imageID] = (placement.generation, image)
        return image
    }

    /// Moves every playing animation to the frame due now and gives the time
    /// the next one is due, in seconds of `systemUptime`; nil when nothing
    /// plays. Call it once before each frame is drawn.
    public func tickAnimations(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> TimeInterval? {
        guard let storage = kittyGraphics() else { return nil }
        var stored: UInt64 = 0
        // 0: the storage never held an image, so nothing can play.
        guard ghostty_kitty_graphics_get(storage, GHOSTTY_KITTY_GRAPHICS_DATA_GENERATION, &stored) == GHOSTTY_SUCCESS,
            stored != 0
        else { return nil }
        var next: UInt64 = 0
        guard ghostty_kitty_graphics_animation_tick(storage, UInt64(now * 1000), &next) == GHOSTTY_SUCCESS else {
            return nil
        }
        return TimeInterval(next) / 1000
    }

    /// The kitty storage of the active screen, valid until the terminal changes.
    private func kittyGraphics() -> GhosttyKittyGraphics? {
        var storage: GhosttyKittyGraphics?
        guard ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_KITTY_GRAPHICS, &storage) == GHOSTTY_SUCCESS else {
            return nil
        }
        return storage
    }

    /// The iterator's entry, nil for a protocol other than kitty's.
    private func placement(_ iterator: GhosttyRenderStateImageIterator?) -> ImagePlacement? {
        func read<T>(_ key: GhosttyRenderStateImageData, _ value: T) -> T {
            var value = value
            _ = withUnsafeMutablePointer(to: &value) { ghostty_render_state_image_get(iterator, key, $0) }
            return value
        }
        let kind = read(GHOSTTY_RENDER_STATE_IMAGE_DATA_PROTOCOL, GHOSTTY_IMAGE_PROTOCOL_MAX_VALUE)
        guard kind == GHOSTTY_IMAGE_PROTOCOL_KITTY else { return nil }
        let layer = read(GHOSTTY_RENDER_STATE_IMAGE_DATA_LAYER, GHOSTTY_IMAGE_LAYER_ABOVE_TEXT)
        return ImagePlacement(
            imageID: read(GHOSTTY_RENDER_STATE_IMAGE_DATA_IMAGE_ID, UInt32(0)),
            generation: read(GHOSTTY_RENDER_STATE_IMAGE_DATA_IMAGE_GENERATION, UInt64(0)),
            layer: ImageLayer(rawValue: Int(layer.rawValue)) ?? .aboveText,
            z: read(GHOSTTY_RENDER_STATE_IMAGE_DATA_Z, Int32(0)),
            column: Int(read(GHOSTTY_RENDER_STATE_IMAGE_DATA_VIEWPORT_COL, Int32(0))),
            row: Int(read(GHOSTTY_RENDER_STATE_IMAGE_DATA_VIEWPORT_ROW, Int32(0))),
            offsetX: Int(read(GHOSTTY_RENDER_STATE_IMAGE_DATA_CELL_OFFSET_X, UInt32(0))),
            offsetY: Int(read(GHOSTTY_RENDER_STATE_IMAGE_DATA_CELL_OFFSET_Y, UInt32(0))),
            width: Int(read(GHOSTTY_RENDER_STATE_IMAGE_DATA_PIXEL_WIDTH, UInt32(0))),
            height: Int(read(GHOSTTY_RENDER_STATE_IMAGE_DATA_PIXEL_HEIGHT, UInt32(0))),
            source: PixelRect(
                x: Int(read(GHOSTTY_RENDER_STATE_IMAGE_DATA_SOURCE_X, UInt32(0))),
                y: Int(read(GHOSTTY_RENDER_STATE_IMAGE_DATA_SOURCE_Y, UInt32(0))),
                width: Int(read(GHOSTTY_RENDER_STATE_IMAGE_DATA_SOURCE_WIDTH, UInt32(0))),
                height: Int(read(GHOSTTY_RENDER_STATE_IMAGE_DATA_SOURCE_HEIGHT, UInt32(0)))))
    }
}
