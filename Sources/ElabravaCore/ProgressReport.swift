import Foundation

/// What a program says about the progress of its work with OSC 9;4 (from
/// ConEmu; Ghostty, Windows Terminal and systemd write it). libghostty-vt
/// parses it and clamps the percent to 0...100.
public struct ProgressReport: Sendable, Equatable {
    /// The states of OSC 9;4, by the names `ctl list` gives them.
    public enum State: String, Sendable {
        /// 0: the program's progress is gone.
        case remove
        /// 1: a percent.
        case set
        /// 2: the work failed; the percent is optional.
        case error
        /// 3: work goes on with no percent.
        case indeterminate
        /// 4: the work waits; the percent is optional.
        case pause
    }

    public var state: State
    /// 0 to 100; nil when the program sent none.
    public var percent: Int?

    public init(_ state: State, percent: Int? = nil) {
        self.state = state
        self.percent = percent.map { min(max($0, 0), 100) }
    }

    /// How much of the bar is full, 0 to 1; nil for a bar with no end that
    /// moves (indeterminate). As in Ghostty, error and pause with no percent
    /// fill the bar, and set with no percent is empty.
    public var fraction: Double? {
        if let percent { return Double(percent) / 100 }
        switch state {
        case .set: return 0
        case .error, .pause: return 1
        case .indeterminate, .remove: return nil
        }
    }

    /// The tab title's prefix: "42%", "⏸ 42%", "⚠ 42%", "⋯".
    public var badge: String {
        let percent = percent.map { "\($0)%" }
        return switch state {
        case .remove: ""
        case .set: percent ?? "0%"
        case .indeterminate: "⋯"
        case .pause: ["⏸", percent].compactMap(\.self).joined(separator: " ")
        case .error: ["⚠", percent].compactMap(\.self).joined(separator: " ")
        }
    }

    /// As `ctl list` gives it: the state and the percent (null when none).
    public var json: JSON {
        ["state": .string(state.rawValue), "percent": percent.map { .int($0) } ?? .null]
    }
}

/// One tab's progress: the last report, which a remove, the end of the
/// shell's command (OSC 133 D) or `timeout` seconds with no report clears,
/// as Ghostty does. Times are seconds on one clock (`systemUptime`).
public struct ProgressWatch: Sendable, Equatable {
    /// A report that is not repeated in this many seconds goes away: a
    /// program that died or was stopped leaves no bar behind.
    public static let timeout: TimeInterval = 15

    /// What shows now; nil for no progress.
    public private(set) var report: ProgressReport?
    /// When the program last reported.
    public private(set) var updated: TimeInterval = 0

    public init() {}

    /// The time at which the report goes away if no other comes.
    public var deadline: TimeInterval? { report == nil ? nil : updated + Self.timeout }

    /// A report from the program. True when what shows changed; a report
    /// that repeats the last one only moves the deadline.
    @discardableResult
    public mutating func receive(_ new: ProgressReport, at now: TimeInterval) -> Bool {
        let shown = new.state == .remove ? nil : new
        updated = now
        defer { report = shown }
        return shown != report
    }

    /// The shell's command ended: the report goes. True when there was one.
    @discardableResult
    public mutating func commandEnded() -> Bool {
        defer { report = nil }
        return report != nil
    }

    /// Clears the report when its deadline is past. True when it did.
    @discardableResult
    public mutating func expire(at now: TimeInterval) -> Bool {
        guard let deadline, now >= deadline else { return false }
        report = nil
        return true
    }

    /// The report the Dock shows: the front tab's when it has one, else the
    /// one reported last in any tab.
    public static func dock<Tab: Equatable>(_ tabs: [(tab: Tab, watch: ProgressWatch)], front: Tab?) -> ProgressReport? {
        if let front, let report = tabs.first(where: { $0.tab == front })?.watch.report { return report }
        return tabs.filter { $0.watch.report != nil }.max { $0.watch.updated < $1.watch.updated }?.watch.report
    }
}
