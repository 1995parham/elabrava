import Foundation

/// The commands Elabrava sends to tmux in control mode, one line each, and
/// the readers of their replies. Every target is an id (`@1`, `%2`), never
/// a name, so a window that is renamed or moved stays the same target.
public enum TmuxCommand {
    /// The most bytes in one `send-keys`: a paste becomes several commands,
    /// each a line of a few hundred characters.
    public static let keysPerCommand = 256

    /// `send-keys -H`: the bytes in hex, as the pane's program reads them,
    /// so tmux does not take them for key names.
    public static func sendKeys(_ bytes: Data, pane: Int) -> [String] {
        let all = Array(bytes)
        return stride(from: 0, to: all.count, by: keysPerCommand).map { start in
            let chunk = all[start..<min(start + keysPerCommand, all.count)]
            return "send-keys -H -t %\(pane) " + chunk.map { hex($0) }.joined(separator: " ")
        }
    }

    /// The size of this client, which sizes the session's windows.
    public static func size(columns: Int, rows: Int) -> String {
        "refresh-client -C \(max(columns, 1))x\(max(rows, 1))"
    }

    /// The session's windows, one line each (`TmuxWindow(line:)`); the
    /// pane of a window's line is its active pane.
    public static let listWindows =
        "list-windows -F \"#{window_id} #{window_index} #{window_active} #{pane_id} #{window_layout} #{window_name}\""

    /// A pane's cursor and modes (`TmuxPaneInfo(line:)`).
    public static func paneInfo(_ pane: Int) -> String {
        "display-message -p -t %\(pane) \"\(TmuxPaneInfo.format)\""
    }

    /// A pane's history, with its colours (`-e`) and its wrapped lines
    /// joined (`-J`), so the pane's terminal wraps them again at its width.
    /// With no history tmux gives the screen's first line instead, so this
    /// is asked only when `history_size` is not 0.
    public static func history(_ pane: Int) -> String {
        "capture-pane -p -e -J -t %\(pane) -S - -E -1"
    }

    /// A pane's screen, a line for each row (`-N` keeps the spaces at the
    /// ends, with their colours): joined lines would put the cursor on the
    /// wrong row.
    public static func screen(_ pane: Int) -> String {
        "capture-pane -p -e -N -t %\(pane) -S 0"
    }

    /// Output from a pane that tmux paused comes again.
    public static func resume(_ pane: Int) -> String { "refresh-client -A '%\(pane):continue'" }

    public static func killWindow(_ window: Int) -> String { "kill-window -t @\(window)" }
    public static func selectWindow(_ window: Int) -> String { "select-window -t @\(window)" }
    public static func selectPane(_ pane: Int) -> String { "select-pane -t %\(pane)" }
    public static let newWindow = "new-window"
    public static let detach = "detach-client"

    private static func hex(_ byte: UInt8) -> String {
        let digits = Array("0123456789abcdef")
        return String([digits[Int(byte >> 4)], digits[Int(byte & 0x0f)]])
    }
}

/// One window of the session, as `TmuxCommand.listWindows` prints it.
public struct TmuxWindow: Equatable, Sendable {
    public var id: Int
    public var index: Int
    public var active: Bool
    /// The window's active pane.
    public var activePane: Int?
    public var layout: TmuxLayout
    public var name: String

    public init(id: Int, index: Int, active: Bool = false, activePane: Int? = nil, layout: TmuxLayout, name: String) {
        self.id = id
        self.index = index
        self.active = active
        self.activePane = activePane
        self.layout = layout
        self.name = name
    }

    /// `@1 1 1 %2 eb8f,100x30,0,0{…} name`: the name is last, so it may hold spaces.
    public init?(line: String) {
        let words = line.split(separator: " ", maxSplits: 5, omittingEmptySubsequences: false).map(String.init)
        guard words.count >= 5, words[0].hasPrefix("@"), let id = Int(words[0].dropFirst()), let index = Int(words[1]),
            let layout = TmuxLayout(words[4])
        else { return nil }
        self.init(
            id: id, index: index, active: words[2] == "1", activePane: Int(words[3].dropFirst()), layout: layout,
            name: words.count > 5 ? words[5] : "")
    }
}

/// A pane's cursor and the modes its program set, which a capture does
/// not carry: a new terminal for the pane gets them as escape sequences.
public struct TmuxPaneInfo: Equatable, Sendable {
    public var pane: Int
    public var cursorX: Int
    public var cursorY: Int
    public var alternate: Bool
    public var cursorVisible: Bool
    /// DECCKM, the application cursor keys.
    public var applicationCursor: Bool
    /// DECKPAM, the application keypad.
    public var applicationKeypad: Bool
    public var bracketedPaste: Bool
    /// The mouse modes 1000, 1002, 1003 and 1006.
    public var mouseStandard: Bool
    public var mouseButton: Bool
    public var mouseAll: Bool
    public var mouseSGR: Bool
    public var height: Int
    /// The lines in the pane's history.
    public var historySize: Int

    static let format =
        "#{pane_id} #{cursor_x} #{cursor_y} #{alternate_on} #{cursor_flag} #{keypad_cursor_flag} #{keypad_flag} "
        + "#{bracket_paste_flag} #{mouse_standard_flag} #{mouse_button_flag} #{mouse_all_flag} #{mouse_sgr_flag} "
        + "#{pane_height} #{history_size}"

    public init(
        pane: Int, cursorX: Int = 0, cursorY: Int = 0, alternate: Bool = false, cursorVisible: Bool = true,
        applicationCursor: Bool = false, applicationKeypad: Bool = false, bracketedPaste: Bool = false,
        mouseStandard: Bool = false, mouseButton: Bool = false, mouseAll: Bool = false, mouseSGR: Bool = false,
        height: Int = 0, historySize: Int = 0
    ) {
        self.pane = pane
        self.cursorX = cursorX
        self.cursorY = cursorY
        self.alternate = alternate
        self.cursorVisible = cursorVisible
        self.applicationCursor = applicationCursor
        self.applicationKeypad = applicationKeypad
        self.bracketedPaste = bracketedPaste
        self.mouseStandard = mouseStandard
        self.mouseButton = mouseButton
        self.mouseAll = mouseAll
        self.mouseSGR = mouseSGR
        self.height = height
        self.historySize = historySize
    }

    /// The line `format` gives; a flag tmux leaves empty (an older tmux)
    /// counts as off.
    public init?(line: String) {
        let words = line.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        guard words.count == 14, words[0].hasPrefix("%"), let pane = Int(words[0].dropFirst()), let x = Int(words[1]),
            let y = Int(words[2]), let height = Int(words[12])
        else { return nil }
        let on = words.map { $0 == "1" }
        self.init(
            pane: pane, cursorX: x, cursorY: y, alternate: on[3], cursorVisible: words[4] != "0",
            applicationCursor: on[5], applicationKeypad: on[6], bracketedPaste: on[7], mouseStandard: on[8],
            mouseButton: on[9], mouseAll: on[10], mouseSGR: on[11], height: height, historySize: Int(words[13]) ?? 0)
    }

    /// Whether the pane's history is worth a capture: the alternate screen
    /// has none.
    public var hasHistory: Bool { historySize > 0 && !alternate }

    /// The bytes that draw a captured pane on a new terminal of the pane's
    /// size: the history, the screen's rows (on the alternate screen, after
    /// the switch to it), the cursor and the modes.
    public func screen(history: [Data] = [], rows: [Data]) -> Data {
        var out = Data()
        if alternate { out.append(contentsOf: Array("\u{1b}[?1049h".utf8)) }
        for (index, line) in ((alternate ? [] : history) + rows).enumerated() {
            if index > 0 { out.append(contentsOf: [0x0d, 0x0a]) }
            out.append(line)
        }
        var modes = "\u{1b}[0m\u{1b}[\(cursorY + 1);\(cursorX + 1)H"
        if !cursorVisible { modes += "\u{1b}[?25l" }
        if applicationCursor { modes += "\u{1b}[?1h" }
        if applicationKeypad { modes += "\u{1b}=" }
        if bracketedPaste { modes += "\u{1b}[?2004h" }
        if mouseStandard { modes += "\u{1b}[?1000h" }
        if mouseButton { modes += "\u{1b}[?1002h" }
        if mouseAll { modes += "\u{1b}[?1003h" }
        if mouseSGR { modes += "\u{1b}[?1006h" }
        out.append(contentsOf: Array(modes.utf8))
        return out
    }
}
