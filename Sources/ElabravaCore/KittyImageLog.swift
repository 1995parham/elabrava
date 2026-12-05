import Foundation

/// The kitty graphics commands of the images that a tmux tab shows with
/// Unicode placeholder cells (`U=1`), kept so that a new terminal can be
/// given them again. tmux keeps the placeholder cells in its panes and
/// draws them again when a client attaches, but not the images, which only
/// the terminal had: after Elabrava restarts, the cells would be empty.
/// The log reads the program's output as it goes by, keeps each image's
/// transmission (in all its chunks) and its virtual placements, forgets an
/// image that is deleted or sent again, and past `limit` bytes the image
/// used longest ago. An image placed in another way is drawn at the cursor
/// and is not tmux's to draw again, so it is not kept.
public struct KittyImageLog: Sendable {
    /// One image: its commands, in order, as they came.
    struct Image: Sendable {
        var commands: [Data]
        /// A virtual placement (`U=1`) shows it in placeholder cells.
        var placed: Bool
        var size: Int { commands.reduce(0) { $0 + $1.count } }
    }

    /// The bytes the kept images may take.
    public let limit: Int
    /// By id, oldest first.
    private var images: [(id: UInt32, image: Image)] = []
    /// A command that has started but not ended in what came so far.
    private var partial: Data?
    /// The end of the last output when it may be the start of a command
    /// (`ESC`, `ESC _`).
    private var carry = Data()
    /// The image whose chunks are coming (`m=1`).
    private var chunked: UInt32?
    /// Goes up each time the kept images change, so a store knows when to
    /// save.
    public private(set) var changes = 0

    private static let start = Data([0x1B, 0x5F, 0x47])  // ESC _ G
    private static let end = Data([0x1B, 0x5C])  // ESC \
    /// A command longer than this is not an image anyone would keep.
    private static let longest = 64 << 20

    public init(limit: Int = 32 << 20) {
        self.limit = limit
    }

    /// Whether no image is kept.
    public var isEmpty: Bool { !images.contains { $0.image.placed } }

    /// The bytes of the kept images.
    public var size: Int { images.filter(\.image.placed).reduce(0) { $0 + $1.image.size } }

    /// The commands that put every kept image back, oldest first. A log fed
    /// these is the same log, so they are also what is saved.
    public var replay: Data {
        var data = Data()
        for (_, image) in images where image.placed {
            for command in image.commands { data += command }
        }
        return data
    }

    /// Reads output of the program.
    public mutating func feed(_ output: Data) {
        var data = carry.isEmpty ? output : carry + output
        carry = Data()
        while !data.isEmpty {
            if var command = partial {
                // The end's ESC may be the last byte of what came before.
                let from = max(command.startIndex, command.endIndex - 1)
                command += data
                guard let end = command[from...].firstRange(of: Self.end) else {
                    partial = command.count > Self.longest ? nil : command
                    return
                }
                partial = nil
                take(Data(command[..<end.upperBound]))
                data = Data(command[end.upperBound...])
                continue
            }
            guard let start = data.firstRange(of: Self.start) else {
                // The end may be the first bytes of the next command.
                if data.last == 0x1B {
                    carry = Data([0x1B])
                } else if data.count >= 2, data.suffix(2) == Data([0x1B, 0x5F]) {
                    carry = Data([0x1B, 0x5F])
                }
                return
            }
            partial = Data()
            data = Data(data[start.lowerBound...])
        }
    }

    /// One whole command, `ESC _ G` to `ESC \`.
    private mutating func take(_ command: Data) {
        let body = command.dropFirst(Self.start.count).dropLast(Self.end.count)
        let control = body.firstIndex(of: 0x3B).map { body[body.startIndex..<$0] } ?? body[...]
        var keys: [String: String] = [:]
        for pair in String(decoding: control, as: UTF8.self).split(separator: ",") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            if parts.count == 2 { keys[String(parts[0])] = String(parts[1]) }
        }
        let more = keys["m"] == "1"
        // A chunk after the first names only m (and q).
        if let id = chunked, keys["a"] == nil, keys["i"] == nil {
            if let index = images.firstIndex(where: { $0.id == id }) {
                images[index].image.commands.append(command)
                changes += 1
            }
            if !more { chunked = nil }
            return
        }
        chunked = nil
        let id = keys["i"].flatMap { UInt32($0) } ?? 0
        let virtual = keys["U"] == "1"
        switch keys["a"] ?? "t" {
        case "t", "T":
            guard id != 0 else { return }
            images.removeAll { $0.id == id }
            images.append((id, Image(commands: [command], placed: keys["a"] == "T" && virtual)))
            if more { chunked = id }
        case "p":
            guard id != 0, virtual, let index = images.firstIndex(where: { $0.id == id }) else { return }
            var entry = images.remove(at: index)
            entry.image.commands.append(command)
            entry.image.placed = true
            images.append(entry)
        case "d":
            switch keys["d"] ?? "a" {
            case "a", "A": images.removeAll()
            case "i", "I": images.removeAll { $0.id == id }
            default: break
            }
        default:
            return
        }
        changes += 1
        trim()
    }

    /// Forgets the images used longest ago until the kept ones fit.
    private mutating func trim() {
        var total = images.reduce(0) { $0 + $1.image.size }
        while total > limit, let first = images.first {
            // The image whose chunks are still coming stays.
            if first.id == chunked, images.count == 1 { break }
            total -= first.image.size
            images.removeFirst()
        }
    }
}
