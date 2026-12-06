import CoreGraphics
import Foundation

/// The quick terminal: a panel that a global hotkey slides down from the top
/// of the screen with the pointer, and the same hotkey hides again. This is
/// its settings (`[quick_terminal]`) and the places of the panel; the panel
/// itself is the UI's `QuickTerminalPanel`.
///
/// The rectangles are in AppKit's screen coordinates: the origin is at the
/// bottom left of the main screen and y grows upwards.
public enum QuickTerminal {
    /// `[quick_terminal]`, resolved.
    public struct Options: Sendable, Equatable {
        /// Off by default: a global hotkey takes its keys from every app.
        public var enabled: Bool
        public var hotkey: Hotkey
        /// The panel's height as a share of the screen's, from 0.1 to 1.
        public var height: Double
        /// Hide the panel when another window or app takes the keys.
        public var hideOnBlur: Bool
        /// A session of tmux's default server that the panel's terminal
        /// attaches to, or makes; empty for a plain shell.
        public var tmuxSession: String
        /// A session of its own for each project: the scratch pad shows
        /// `<tmuxSession>-<project>` for the tab in front (`ScratchPad`).
        public var perProject: Bool

        public init(
            enabled: Bool, hotkey: Hotkey, height: Double, hideOnBlur: Bool, tmuxSession: String = "", perProject: Bool = false
        ) {
            self.enabled = enabled
            self.hotkey = hotkey
            self.height = height
            self.hideOnBlur = hideOnBlur
            self.tmuxSession = tmuxSession
            self.perProject = perProject
        }
    }

    /// The heights the config may ask for.
    public static let heights: ClosedRange<Double> = 0.1...1

    /// The time the panel takes to slide in or out, in seconds; none when
    /// the person asks macOS to reduce motion.
    public static let slide = 0.18

    /// What the control socket's `quick` asks for.
    public enum Action: String, Sendable, Equatable, CaseIterable {
        case show
        case hide
        case toggle
        case status
    }

    /// What the control socket's `quick` answers.
    public struct Status: Sendable, Equatable {
        public var enabled: Bool
        public var hotkey: Hotkey
        /// Whether macOS gave the app the hotkey; another app may hold it.
        public var registered: Bool
        public var visible: Bool
        /// The panel's tab id; nil before it is first shown.
        public var tab: Int?

        public init(enabled: Bool, hotkey: Hotkey, registered: Bool, visible: Bool, tab: Int?) {
            self.enabled = enabled
            self.hotkey = hotkey
            self.registered = registered
            self.visible = visible
            self.tab = tab
        }

        public var json: JSON {
            [
                "enabled": .bool(enabled), "hotkey": .string(hotkey.description), "registered": .bool(registered),
                "visible": .bool(visible), "tab": tab.map(JSON.int) ?? .null,
            ]
        }
    }

    /// The panel's frame when it is shown on a screen with the frame
    /// `screen` and the visible frame `visible` (the screen without the menu
    /// bar and the Dock): as wide as the visible frame, its top at the
    /// menu bar's bottom edge, `height` of the screen's height tall but no
    /// taller than the visible frame. In whole points.
    public static func shown(screen: CGRect, visible: CGRect, height: Double) -> CGRect {
        let share = min(max(height, heights.lowerBound), heights.upperBound)
        let tall = min((screen.height * share).rounded(), visible.height.rounded(.down))
        let top = visible.maxY.rounded(.down)
        let left = visible.minX.rounded()
        return CGRect(x: left, y: top - tall, width: visible.maxX.rounded() - left, height: tall)
    }

    /// Where the panel slides from and back to: the shown frame moved up by
    /// its height, so its bottom edge is at the menu bar.
    public static func hidden(shown: CGRect) -> CGRect {
        shown.offsetBy(dx: 0, dy: shown.height)
    }

    /// The index of the screen whose frame holds `point` (the pointer), else
    /// nil. An edge belongs to one screen only, as `NSMouseInRect` decides
    /// in unflipped coordinates: the left and top
    /// edges are in, the right and bottom edges are out, so the pointer at
    /// the very top of a screen (y is its `maxY`) is on that screen.
    public static func screen(containing point: CGPoint, in frames: [CGRect]) -> Int? {
        frames.firstIndex { point.x >= $0.minX && point.x < $0.maxX && point.y > $0.minY && point.y <= $0.maxY }
    }
}
