import Foundation

/// What the bell (BEL, ^G) does (`[bell]`).
public struct BellOptions: Sendable, Equatable {
    /// A short flash of the terminal; a frame with no fade under Reduce Motion.
    public var visual: Bool
    /// The system's alert sound.
    public var sound: Bool
    /// For a tab that is not in front: one bounce of the Dock icon and a
    /// bell in the tab's title until the tab is shown.
    public var attention: Bool

    public init(visual: Bool, sound: Bool, attention: Bool) {
        self.visual = visual
        self.sound = sound
        self.attention = attention
    }
}

/// One tab's bell: which effects a ring has, at most one ring in
/// `interval` (a program that writes BEL in a loop does not ring on and
/// on), and the mark in the title until the tab is shown. Times are seconds
/// on one clock (`systemUptime`).
public struct BellWatch: Sendable, Equatable {
    /// The effects of one ring.
    public struct Effects: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let flash = Effects(rawValue: 1 << 0)
        public static let sound = Effects(rawValue: 1 << 1)
        /// Bounce the Dock icon once.
        public static let bounce = Effects(rawValue: 1 << 2)
        /// The tab's title gained the mark.
        public static let mark = Effects(rawValue: 1 << 3)
    }

    /// The least time between two rings that act; a ring sooner is dropped.
    public static let interval: TimeInterval = 0.5

    /// The tab rang while it was not in front and has not been shown since.
    public private(set) var marked = false
    private var lastRing: TimeInterval?

    public init() {}

    /// A ring at `now`; `inFront` when the tab is the one the person sees
    /// (`inFront(appActive:windowKey:miniaturized:takesKeysWithoutActivating:)`). The mark and the bounce come once,
    /// until the tab is shown; the flash only on a tab in front.
    public mutating func ring(at now: TimeInterval, inFront: Bool, options: BellOptions) -> Effects {
        if let lastRing, now - lastRing < Self.interval, now >= lastRing { return [] }
        lastRing = now
        var effects: Effects = []
        if options.sound { effects.insert(.sound) }
        if options.visual, inFront { effects.insert(.flash) }
        if options.attention, !inFront, !marked {
            marked = true
            effects.formUnion([.mark, .bounce])
        }
        return effects
    }

    /// Whether a terminal's window is the one the person sees: it has the
    /// keys, is not in the Dock, and the app is active. A panel that takes the
    /// keys without making the app active (the quick terminal) is in front
    /// with the keys alone, since the app stays inactive while it is used.
    public static func inFront(
        appActive: Bool, windowKey: Bool, miniaturized: Bool, takesKeysWithoutActivating: Bool
    ) -> Bool {
        windowKey && !miniaturized && (appActive || takesKeysWithoutActivating)
    }

    /// The tab is shown: the mark goes. True when there was one.
    @discardableResult
    public mutating func shown() -> Bool {
        defer { marked = false }
        return marked
    }
}

extension Tabs {
    /// The bell in a tab's title, while the tab rang behind.
    public static let bellMark = "🔔"

    /// A tab's title with its state in front: the bell's mark, then the
    /// progress (`ProgressReport.badge`), then `title(programTitle)`.
    public static func title(_ programTitle: String, progress: ProgressReport?, bell: Bool) -> String {
        let badge = progress?.badge ?? ""
        return ([bell ? bellMark : "", badge, title(programTitle)].filter { !$0.isEmpty }).joined(separator: " ")
    }
}
