import Foundation

/// A reply to an agent from the agents view (`docs/specs/program-status.md`,
/// What each app does, 7): a line of text and Enter, sent to the agent's
/// tmux pane with `send-keys -t`, on the default server here or on a host
/// over its tab's shared connection (`RemoteTmux`). Keys never go through a
/// tab's tmux client.
public enum AgentReply {
    /// What the view says on Tab over a tab's own record.
    public static let noPane = "Only an agent in a tmux pane can be answered."
    /// The right side of a line whose record was answered.
    public static let answered = "answered"
    /// The right side of a line whose reply tmux did not take.
    public static let notSent = "not sent"

    /// The reply field's placeholder for `agent`.
    public static func placeholder(_ agent: Agents.Agent) -> String { "Reply to \(agent.place)…" }

    /// The text as it is sent: one line, every control character (Unicode
    /// Cc: newline, tab, ESC, DEL, the C1 ones) gone, nothing else changed;
    /// nil when nothing but spaces is left.
    public static func cleaned(_ text: String) -> String? {
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: text.unicodeScalars.filter { $0.properties.generalCategory != .control })
        let line = String(scalars)
        return line.trimmingCharacters(in: .whitespaces).isEmpty ? nil : line
    }

    /// tmux's arguments that send `text` to `pane` as typed text, then
    /// Enter: one call, the text literal (`-l`) after `--`, so a text that
    /// starts with `-` is no flag, and a trailing `;` written `\;`, so tmux
    /// keeps it as text. Nil for a pane that is not tmux's `%` and digits.
    public static func arguments(pane: String, text: String) -> [String]? {
        guard pane.count >= 2, pane.first == "%", pane.dropFirst().allSatisfy({ $0.isASCII && $0.isNumber }) else {
            return nil
        }
        return ["send-keys", "-t", pane, "-l", "--", TmuxTabs.argument(text), ";", "send-keys", "-t", pane, "Enter"]
    }

    /// Sends `text` to a pane of the default server here (`server`, a `-L`
    /// name, for a test); false when tmux fails or does not answer within 2
    /// seconds.
    public static func local(
        pane: String, text: String, tmux: String, environment: [String: String], server: String? = nil
    ) -> Bool {
        guard let arguments = arguments(pane: pane, text: text) else { return false }
        return succeeds(
            running: tmux, ["-u"] + (server.map { ["-L", $0] } ?? []) + arguments, environment: environment, timeout: 2)
    }

    /// Sends `text` to a pane on `host`, over the connection its tab
    /// shares; false when ssh or tmux fails or does not answer within 5
    /// seconds.
    public static func remote(
        pane: String, text: String, host: String, controlPath: String, ssh: String = "/usr/bin/ssh",
        environment: [String: String]
    ) -> Bool {
        guard let arguments = arguments(pane: pane, text: text) else { return false }
        return succeeds(
            running: ssh, RemoteTmux.arguments(host: host, controlPath: controlPath, tmux: arguments),
            environment: environment, timeout: 5)
    }

    /// Whether `program` ends well within `timeout`. Unlike
    /// `TmuxTabs.lines`, no server running is a failure: there is no pane
    /// to send to.
    static func succeeds(running program: String, _ arguments: [String], environment: [String: String], timeout: TimeInterval)
        -> Bool
    {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        process.environment = TmuxTabs.outside(environment)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        let timer = DispatchWorkItem { [process] in if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        process.waitUntilExit()
        timer.cancel()
        return process.terminationReason == .exit && process.terminationStatus == 0
    }

    /// The key of the record a reply answered: its pane (after its host),
    /// its id, the time it took its state, its state, kind and message, so
    /// a new state, a new question or a new message is a record that nobody
    /// answered yet. Nil for a tab's own record.
    public static func key(_ agent: Agents.Agent) -> String? {
        guard let pane = agent.pane else { return nil }
        let report = agent.report
        return [
            Agents.windowKey(pane: pane, host: agent.host), report.id, "\(agent.since)", report.state.rawValue,
            report.kind?.rawValue ?? "", report.message,
        ].joined(separator: "\u{1F}")
    }

    /// What the view says when the record changed while the person typed.
    public static let changed = "The agent's question changed. Nothing was sent."

    /// Whether a reply written for `agent` may still go to its pane, from
    /// the records of now: its record is there, and when it was or is
    /// blocked, it is the same question (`key`). So an answer never goes to
    /// another question, and a "continue" never answers a permission that
    /// came while the person typed. The message of a working agent changes
    /// all the time and does not count.
    public static func isCurrent(_ agent: Agents.Agent, in agents: [Agents.Agent]) -> Bool {
        guard
            let now = agents.first(where: {
                $0.tab == agent.tab && $0.pane == agent.pane && $0.host == agent.host && $0.report.id == agent.report.id
            })
        else { return false }
        guard agent.report.state == .blocked || now.report.state == .blocked else { return true }
        return key(now) == key(agent)
    }

    /// The view's lines (`Agents.items` of `agents`) with "answered" or
    /// "not sent" on the right of each line whose record has a reply in
    /// `replies` (by `key`: true when tmux took it).
    public static func marked(_ items: [PaletteItem], agents: [Agents.Agent], replies: [String: Bool]) -> [PaletteItem] {
        items.map { item in
            guard let agent = Agents.agent(item.id, in: agents), let sent = key(agent).flatMap({ replies[$0] }) else {
                return item
            }
            var item = item
            item.shortcut = sent ? answered : notSent
            return item
        }
    }
}
