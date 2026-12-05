/// A finger on a touch screen (macOS 27): what each gesture does in the
/// terminal. A trackpad is not a touch screen; its touches stay the mouse's
/// and the wheel's.
public enum TouchGesture: Sendable, Equatable {
    /// One finger touched and lifted without moving.
    case tap
    /// Two taps in one place, as a double click.
    case doubleTap
    /// One finger held still, then moved, then lifted.
    case pressBegan, pressMoved, pressEnded

    /// What the gesture does. A tap gives the terminal the keys and, when
    /// the program asked for the mouse, clicks there. A finger has no
    /// Option key, so a double tap and a long press select even then, as
    /// Option and the mouse do.
    public func action(programHasMouse: Bool) -> TouchAction {
        switch self {
        case .tap: programHasMouse ? .click : .focus
        case .doubleTap: .selectWord
        case .pressBegan: .startSelection
        case .pressMoved: .extendSelection
        case .pressEnded: .endSelection
        }
    }
}

/// What the terminal does for a `TouchGesture`.
public enum TouchAction: Sendable, Equatable {
    /// The terminal takes the keys; the program gets nothing.
    case focus
    /// The terminal takes the keys and the program gets a press and a
    /// release of the left button.
    case click
    /// The word under the finger, as a double click selects it.
    case selectWord
    /// A selection starts at the finger, follows it, and ends where it lifts.
    case startSelection, extendSelection, endSelection
}

/// Turns a one-finger drag on a touch screen into rows to scroll. Touch
/// scrolling is direct: the text follows the finger, so a finger that moves
/// down shows older rows. The rows then go where the wheel's go
/// (`Terminal.wheel`): the viewport, a program that asked for the mouse, or
/// the arrow keys on the alternate screen.
public struct TouchScroll: Sendable, Equatable {
    private var last = 0.0
    private var rows = ScrollAccumulator()

    public init() {}

    /// A finger touched: nothing moved yet.
    public mutating func began() {
        last = 0
        rows.reset()
    }

    /// The rows to move for the finger's place now, negative into the
    /// history, as `ScrollAccumulator.rows` gives them. `translation` is how
    /// far the finger moved down since it touched, in points (negative when
    /// it moved up); `rowHeight` is the height of a row in points.
    public mutating func moved(to translation: Double, rowHeight: Double) -> Int {
        let delta = translation - last
        last = translation
        // A finger moving down is a trackpad scrolling up with natural
        // scrolling: both bring the older rows into view.
        return rows.rows(delta: delta, precise: true, rowHeight: rowHeight)
    }
}
