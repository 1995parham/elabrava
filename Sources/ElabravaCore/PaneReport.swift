import Foundation

/// Elabrava's companion to the program status protocol
/// (`docs/specs/remote-program-status.md`): `OSC 7502 ; pane=%3 ST` names
/// the tmux pane that the next OSC 7501 report comes from. OSC 7501 has no
/// key for a pane, and a program in a tmux pane on an ssh host cannot reach
/// the control socket's `status`, so it sends both sequences, in one write,
/// through tmux's passthrough.
public enum PaneReport {
    /// The OSC's number.
    public static let code = "7502"
    /// How long a named pane waits for its OSC 7501 report.
    public static let lifetime: TimeInterval = 1

    /// The pane an OSC body names (`7502;pane=%3`): tmux's pane id, `%`
    /// and up to 9 digits. Pairs are `key=value` parted by `:`; the last
    /// `pane` wins and other keys are left for later revisions. Nil for
    /// another OSC, no pane, or a pane that is not tmux's form.
    public static func pane(ofSequence content: String) -> String? {
        guard let semicolon = content.firstIndex(of: ";"), content[..<semicolon] == code else { return nil }
        var pane: Substring?
        for pair in content[content.index(after: semicolon)...].split(separator: ":") {
            guard let equals = pair.firstIndex(of: "="), pair[..<equals] == "pane" else { continue }
            pane = pair[pair.index(after: equals)...]
        }
        guard let pane, pane.count >= 2, pane.count <= 10, pane.first == "%",
            pane.dropFirst().allSatisfy({ $0.isASCII && $0.isNumber })
        else { return nil }
        return String(pane)
    }

    /// The pane an OSC 7502 named, until the next report takes it or its
    /// `lifetime` ends.
    public struct Pending: Sendable, Equatable {
        private var pane: String?
        private var at: TimeInterval = 0

        public init() {}

        /// OSC 7502 named `pane` at `now`; a later one replaces it.
        public mutating func name(_ pane: String, at now: TimeInterval) {
            self.pane = pane
            at = now
        }

        /// The pane of the OSC 7501 report at `now`: the named one when it
        /// is not older than `lifetime`, else nil. Either way it is used up.
        public mutating func take(at now: TimeInterval) -> String? {
            defer { pane = nil }
            guard let pane, now >= at, now - at <= PaneReport.lifetime else { return nil }
            return pane
        }
    }
}
