/// The arithmetic of ⌘+, ⌘− and ⌘0: the font size of one window in steps.
/// A step is one point up to 16 and two points above it, so a size stays
/// on that grid after one step, and the size stays in `sizes`, the same
/// range that `font.size` takes.
public enum FontZoom {
    /// The sizes a window can have, in points.
    public static let sizes = 6.0...72.0
    /// The size where the step grows from one point to two.
    static let bigSteps = 16.0

    /// One step, as the menu and the control socket's `zoom` name it.
    public enum Step: String, Sendable, Equatable, CaseIterable {
        /// ⌘+: one step larger.
        case larger = "in"
        /// ⌘−: one step smaller.
        case smaller = "out"
        /// ⌘0: the size of the config file.
        case reset
    }

    /// The size after `step` from `size`; `configured` is the size that
    /// `reset` goes back to.
    public static func apply(_ step: Step, to size: Double, configured: Double) -> Double {
        switch step {
        case .larger: larger(than: size)
        case .smaller: smaller(than: size)
        case .reset: configured
        }
    }

    /// The next size on the grid above `size`: the next whole point below
    /// 16, the next even point from 16 up, never above 72.
    public static func larger(than size: Double) -> Double {
        let next = size < bigSteps ? (size + 1).rounded(.down) : ((size + 2) / 2).rounded(.down) * 2
        return min(max(next, sizes.lowerBound), sizes.upperBound)
    }

    /// The next size on the grid below `size`: the next even point down to
    /// 16, the next whole point below it, never below 6.
    public static func smaller(than size: Double) -> Double {
        let next = size > bigSteps ? max(((size - 2) / 2).rounded(.up) * 2, bigSteps) : (size - 1).rounded(.up)
        return max(min(next, sizes.upperBound), sizes.lowerBound)
    }
}
