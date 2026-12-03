import GhosttyVt

/// The pointer's shape over the terminal. A program asks for one by its CSS
/// name with OSC 22 (`ESC ] 22 ; pointer ESC \`); libghostty-vt parses the
/// name, and this is the closest shape macOS has, or the arrow for a name
/// with none (help, progress, wait, all-scroll). The UI turns it into an
/// `NSCursor`.
public enum PointerShape: Equatable, Sendable {
    case arrow
    /// The I-beam: the library's shape before any OSC 22, as in Ghostty.
    case text
    case verticalText
    case pointingHand
    case crosshair
    case contextualMenu
    case dragLink
    case dragCopy
    case openHand
    case closedHand
    case notAllowed
    case columnResize
    case rowResize
    /// An edge or a corner of a frame; `outward` only (`n-resize`), or both
    /// ways (`ns-resize`).
    case frameResize(FrameEdge, outwardOnly: Bool)
    case zoomIn
    case zoomOut

    /// The edge or the corner a frame is resized from.
    public enum FrameEdge: Sendable {
        case top, left, bottom, right, topLeft, topRight, bottomLeft, bottomRight
    }

    init(_ shape: GhosttyMouseShape) {
        switch shape {
        case GHOSTTY_MOUSE_SHAPE_CONTEXT_MENU: self = .contextualMenu
        case GHOSTTY_MOUSE_SHAPE_POINTER: self = .pointingHand
        case GHOSTTY_MOUSE_SHAPE_CELL, GHOSTTY_MOUSE_SHAPE_CROSSHAIR: self = .crosshair
        case GHOSTTY_MOUSE_SHAPE_TEXT: self = .text
        case GHOSTTY_MOUSE_SHAPE_VERTICAL_TEXT: self = .verticalText
        case GHOSTTY_MOUSE_SHAPE_ALIAS: self = .dragLink
        case GHOSTTY_MOUSE_SHAPE_COPY: self = .dragCopy
        case GHOSTTY_MOUSE_SHAPE_MOVE, GHOSTTY_MOUSE_SHAPE_GRAB: self = .openHand
        case GHOSTTY_MOUSE_SHAPE_GRABBING: self = .closedHand
        case GHOSTTY_MOUSE_SHAPE_NO_DROP, GHOSTTY_MOUSE_SHAPE_NOT_ALLOWED: self = .notAllowed
        case GHOSTTY_MOUSE_SHAPE_COL_RESIZE: self = .columnResize
        case GHOSTTY_MOUSE_SHAPE_ROW_RESIZE: self = .rowResize
        case GHOSTTY_MOUSE_SHAPE_N_RESIZE: self = .frameResize(.top, outwardOnly: true)
        case GHOSTTY_MOUSE_SHAPE_E_RESIZE: self = .frameResize(.right, outwardOnly: true)
        case GHOSTTY_MOUSE_SHAPE_S_RESIZE: self = .frameResize(.bottom, outwardOnly: true)
        case GHOSTTY_MOUSE_SHAPE_W_RESIZE: self = .frameResize(.left, outwardOnly: true)
        case GHOSTTY_MOUSE_SHAPE_NE_RESIZE: self = .frameResize(.topRight, outwardOnly: true)
        case GHOSTTY_MOUSE_SHAPE_NW_RESIZE: self = .frameResize(.topLeft, outwardOnly: true)
        case GHOSTTY_MOUSE_SHAPE_SE_RESIZE: self = .frameResize(.bottomRight, outwardOnly: true)
        case GHOSTTY_MOUSE_SHAPE_SW_RESIZE: self = .frameResize(.bottomLeft, outwardOnly: true)
        case GHOSTTY_MOUSE_SHAPE_EW_RESIZE: self = .frameResize(.right, outwardOnly: false)
        case GHOSTTY_MOUSE_SHAPE_NS_RESIZE: self = .frameResize(.top, outwardOnly: false)
        case GHOSTTY_MOUSE_SHAPE_NESW_RESIZE: self = .frameResize(.topRight, outwardOnly: false)
        case GHOSTTY_MOUSE_SHAPE_NWSE_RESIZE: self = .frameResize(.topLeft, outwardOnly: false)
        case GHOSTTY_MOUSE_SHAPE_ZOOM_IN: self = .zoomIn
        case GHOSTTY_MOUSE_SHAPE_ZOOM_OUT: self = .zoomOut
        default: self = .arrow
        }
    }

    /// The shape that shows: the pointing hand over a link ⌘ hovers, else
    /// the program's.
    public static func shown(requested: PointerShape, overLink: Bool) -> PointerShape {
        overLink ? .pointingHand : requested
    }
}

extension Terminal {
    /// The pointer's shape the program asked for with OSC 22; the I-beam
    /// until it asks. A full reset (RIS) keeps it, as in Ghostty.
    public var pointerShape: PointerShape {
        var shape = GHOSTTY_MOUSE_SHAPE_TEXT
        guard ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_MOUSE_SHAPE, &shape) == GHOSTTY_SUCCESS else {
            return .text
        }
        return PointerShape(shape)
    }
}
