import Foundation

/// A tmux window's layout: a tree of cells in columns and rows, whose
/// leaves are panes. tmux writes it in two forms, and both are read:
///
/// - the classic one, `eb8f,100x30,0,0{50x30,0,0,1,49x30,51,0,2}`: a
///   checksum, then each cell as `WxH,X,Y`, followed by `,pane` for a
///   pane, `{…}` for cells side by side or `[…]` for cells one above the
///   other;
/// - the JSON of tmux 3.8 (`{"V":2,"L":{"t":"h","w":…,"c":[…]}}`), which a
///   client gets with the `new-layouts` flag and `list-windows` prints
///   outside control mode.
///
/// Neighbouring cells leave one column or row between them for tmux's
/// border, which `dividers` gives.
public struct TmuxLayout: Equatable, Sendable {
    public indirect enum Content: Equatable, Sendable {
        case pane(Int)
        /// Cells from left to right.
        case leftRight([TmuxLayout])
        /// Cells from top to bottom.
        case topBottom([TmuxLayout])
    }

    public var width: Int
    public var height: Int
    public var x: Int
    public var y: Int
    public var content: Content

    public init(width: Int, height: Int, x: Int, y: Int, content: Content) {
        self.width = width
        self.height = height
        self.x = x
        self.y = y
        self.content = content
    }

    /// A pane's place in the window, in cells.
    public struct Place: Equatable, Sendable {
        public var pane: Int
        public var x: Int
        public var y: Int
        public var width: Int
        public var height: Int

        public init(pane: Int, x: Int, y: Int, width: Int, height: Int) {
            self.pane = pane
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
    }

    /// The border between two neighbouring cells: a column `length` rows
    /// long (`vertical`), or a row `length` columns long, starting at `x`, `y`.
    public struct Divider: Equatable, Sendable {
        public var vertical: Bool
        public var x: Int
        public var y: Int
        public var length: Int

        public init(vertical: Bool, x: Int, y: Int, length: Int) {
            self.vertical = vertical
            self.x = x
            self.y = y
            self.length = length
        }
    }

    /// A layout in either form, or nil when the text is neither.
    public init?(_ text: String) {
        if text.hasPrefix("{") {
            guard let json = JSON(line: text), let root = json["L"], let layout = Self.node(root) else { return nil }
            self = layout
            return
        }
        var reader = Reader(Array(text.utf8))
        // The checksum: four hex digits and a comma.
        guard reader.skip(through: UInt8(ascii: ",")), let layout = reader.cell(), reader.atEnd else { return nil }
        self = layout
    }

    /// The panes, in the layout's order (left to right, top to bottom).
    public var panes: [Place] {
        switch content {
        case .pane(let id): [Place(pane: id, x: x, y: y, width: width, height: height)]
        case .leftRight(let cells), .topBottom(let cells): cells.flatMap(\.panes)
        }
    }

    /// The borders between neighbouring cells, at every depth.
    public var dividers: [Divider] {
        switch content {
        case .pane: return []
        case .leftRight(let cells):
            let own = zip(cells, cells.dropFirst()).map { left, _ in
                Divider(vertical: true, x: left.x + left.width, y: y, length: height)
            }
            return own + cells.flatMap(\.dividers)
        case .topBottom(let cells):
            let own = zip(cells, cells.dropFirst()).map { top, _ in
                Divider(vertical: false, x: x, y: top.y + top.height, length: width)
            }
            return own + cells.flatMap(\.dividers)
        }
    }

    // MARK: JSON

    /// A node of the JSON form: `t` is `p` (a pane, `I` its id as `%2`),
    /// `h` (children side by side) or `v` (one above the other).
    private static func node(_ json: JSON) -> TmuxLayout? {
        guard case .string(let kind)? = json["t"], let width = int(json["w"]), let height = int(json["h"]),
            let x = int(json["x"]), let y = int(json["y"])
        else { return nil }
        let content: Content
        switch kind {
        case "p":
            guard case .string(let id)? = json["I"], let pane = Int(id.dropFirst()) else { return nil }
            content = .pane(pane)
        case "h", "v":
            guard case .array(let list)? = json["c"] else { return nil }
            let cells = list.compactMap(node)
            guard cells.count == list.count, !cells.isEmpty else { return nil }
            content = kind == "h" ? .leftRight(cells) : .topBottom(cells)
        default:
            return nil
        }
        return TmuxLayout(width: width, height: height, x: x, y: y, content: content)
    }

    private static func int(_ json: JSON?) -> Int? {
        if case .int(let number)? = json { return number }
        return nil
    }

    // MARK: The classic form

    private struct Reader {
        let bytes: [UInt8]
        var index = 0

        init(_ bytes: [UInt8]) { self.bytes = bytes }

        var atEnd: Bool { index == bytes.count }

        mutating func skip(through byte: UInt8) -> Bool {
            guard let found = bytes[index...].firstIndex(of: byte) else { return false }
            index = found + 1
            return true
        }

        mutating func take(_ byte: UInt8) -> Bool {
            guard index < bytes.count, bytes[index] == byte else { return false }
            index += 1
            return true
        }

        mutating func number() -> Int? {
            let start = index
            while index < bytes.count, (0x30...0x39).contains(bytes[index]) { index += 1 }
            return index > start ? Int(String(decoding: bytes[start..<index], as: UTF8.self)) : nil
        }

        /// `WxH,X,Y` and then a pane id, `{…}` or `[…]`.
        mutating func cell() -> TmuxLayout? {
            guard let width = number(), take(UInt8(ascii: "x")), let height = number(), take(UInt8(ascii: ",")),
                let x = number(), take(UInt8(ascii: ",")), let y = number()
            else { return nil }
            let content: Content
            if take(UInt8(ascii: ",")) {
                guard let pane = number() else { return nil }
                content = .pane(pane)
            } else if take(UInt8(ascii: "{")) {
                guard let cells = cells(until: UInt8(ascii: "}")) else { return nil }
                content = .leftRight(cells)
            } else if take(UInt8(ascii: "[")) {
                guard let cells = cells(until: UInt8(ascii: "]")) else { return nil }
                content = .topBottom(cells)
            } else {
                return nil
            }
            return TmuxLayout(width: width, height: height, x: x, y: y, content: content)
        }

        mutating func cells(until close: UInt8) -> [TmuxLayout]? {
            var cells: [TmuxLayout] = []
            repeat {
                guard let cell = cell() else { return nil }
                cells.append(cell)
            } while take(UInt8(ascii: ","))
            return take(close) ? cells : nil
        }
    }
}
