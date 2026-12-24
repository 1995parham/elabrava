import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// Window › Agents…, the menu bar's item and `ctl agents`, over tabs whose
/// windows are never ordered in: the window to show and the menu bar's
/// item are recorders, and there is no tmux, so nothing reaches the
/// person's screen, menu bar or tmux server.
@MainActor @Suite struct AgentsControllerTests {
    /// Records the menu bar's item.
    final class MenuBar: AgentsMenuBar {
        var title: String?
        var removed = false
        func show(_ title: String, menu: NSMenu) {
            self.title = title
            removed = false
        }
        func remove() {
            title = nil
            removed = true
        }
    }

    let terminals = Terminals()
    let agents: AgentsController
    var shown: [NSWindow] { shownWindows.windows }
    let shownWindows = Shown()
    let bar = MenuBar()

    final class Shown { var windows: [NSWindow] = [] }

    init() {
        _ = NSApplication.shared
        TerminalFonts.register()
        terminals.makeWindow = { _, _, _ in
            let view = TerminalView(settings: .standard, environment: [:])
            let window = TerminalWindow(
                contentRect: NSRect(x: 0, y: 0, width: 720, height: 480), styleMask: [.titled, .closable, .resizable],
                backing: .buffered, defer: true)
            window.setTerminal(view, settings: .standard)
            return (window, view)
        }
        agents = AgentsController(terminals: terminals)
        agents.tmux = { nil }
        agents.controlPath = { nil }
        agents.showWindow = { [shownWindows] in shownWindows.windows.append($0) }
        agents.makeMenuBar = { [bar] in bar }
        agents.now = { 0 }
    }

    private func osc(_ body: String) -> String { "\u{1b}]7501;\(body)\u{07}" }

    private func base64(_ text: String) -> String { Data(text.utf8).base64EncodedString() }

    /// A tab titled `title` with the reports written to it.
    private func tab(_ title: String, _ reports: String...) -> (id: Int, window: NSWindow, view: TerminalView) {
        let tab = terminals.open()!
        tab.view.terminal.write("\u{1b}]2;\(title)\u{07}" + reports.map(osc).joined())
        return tab
    }

    /// A control request's answer.
    private func handle(_ line: String) async -> JSON? {
        guard case .success(let request) = Control.parse(line) else { return nil }
        return await withCheckedContinuation { done in
            terminals.handle(request) { done.resume(returning: JSON(line: $0.line)) }
        }
    }

    @Test func theViewListsTheMostUrgentFirstAndReturnShowsTheTab() {
        let first = tab("build", "state=working:app=cargo:progress=40")
        let second = tab("agent", "state=blocked:kind=permission:app=claude-code:msg=\(base64("Edit main.swift?"))")
        _ = tab("idle", "state=idle")
        agents.show(over: first.view)
        let palette = try! #require(first.view.commandPalette)
        #expect(palette.field.placeholderString == Agents.placeholder)
        // The idle tab comes last, dimmed.
        #expect(palette.rows.map(\.item.title) == ["✋ agent", "● build", "idle"])
        #expect(palette.rows.first?.item.detail == "asks for permission · claude-code · Edit main.swift?")
        #expect(palette.rows.map(\.item.dimmed) == [false, false, true])
        let cell = try! #require(palette.table.view(atColumn: 0, row: 2, makeIfNecessary: true) as? PaletteCell)
        let grey = cell.detail.attributedStringValue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        #expect(cell.title.attributedStringValue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == grey)
        palette.filter("cargo")
        #expect(palette.rows.map(\.item.title) == ["● build"])
        palette.filter("")
        #expect(palette.perform(#selector(NSResponder.insertNewline(_:))))
        #expect(shown == [second.window])
        #expect(first.view.commandPalette == nil)
    }

    @Test func noAgentIsOneLine() {
        let only = tab("zsh")
        agents.show(over: only.view)
        let palette = try! #require(only.view.commandPalette)
        #expect(palette.rows.map(\.item.title) == ["No agents report a status"])
        #expect(palette.perform(#selector(NSResponder.insertNewline(_:))))
        #expect(shown.isEmpty)
    }

    @Test func aPanesReportKeepsItsPaneAndTheSocketListsIt() async throws {
        let main = tab("Main")
        terminals.tabOfPane = { [id = main.id] _, then in then(id) }
        terminals.onAgents = { [agents] reply in agents.handle(reply: reply) }
        let one = await handle(#"{"id":1,"method":"status","params":{"pane":"%1","state":"working","app":"claude-code"}}"#)
        #expect(one?["result"]?["id"] == .int(main.id))
        _ = await handle(#"{"id":2,"method":"status","params":{"pane":"%2","state":"blocked","app":"claude-code"}}"#)
        _ = await handle(#"{"id":3,"method":"status","params":{"tab":\#(main.id),"state":"done","title":"tests"}}"#)
        #expect(main.view.status.agent.entries.map(\.pane) == [nil, "%1", "%2"])
        let answer = try #require(await handle(#"{"id":4,"method":"agents"}"#))
        let list = try #require(answer["result"]?["agents"]?.array)
        #expect(list.map { $0["pane"] } == [.string("%2"), .string("%1"), .null])
        #expect(list.map { $0["state"] } == [.string("blocked"), .string("working"), .string("done")])
        #expect(list.first?["place"] == .string("Main %2"))
        #expect(list.first?["tab"] == .int(main.id))
        // The pane's own clear leaves the others.
        _ = await handle(#"{"id":5,"method":"status","params":{"pane":"%2","state":"clear"}}"#)
        #expect(main.view.status.agent.entries.map(\.pane) == [nil, "%1"])
        // A click on a notice, or a pick, of a pane shows its tab.
        agents.show(tab: main.id, pane: "%1")
        #expect(shown == [main.window])
        agents.show(tab: 999, pane: nil)
        #expect(shown == [main.window])
    }

    @Test func ctlReplyAnswersAPanesAgentAndMarksItsLine() async throws {
        let sends = Sends()
        agents.send = sends.work
        terminals.onReply = { [agents] in agents.reply(pane: $0, host: $1, text: $2, then: $3) }
        let main = paneTab([("%3", "state=blocked:kind=permission:app=claude-code")])
        let free: (String, String) -> Bool = { _, _ in false }
        #expect(main.view.status.agent.nextReminder(after: 60, at: 0, held: free) != nil)
        let answer = try #require(await handle(#"{"id":1,"method":"reply","params":{"pane":"%3","text":"yes"}}"#))
        // Answered: its record gets no reminder.
        #expect(main.view.status.agent.nextReminder(after: 60, at: 0, held: free) == nil)
        #expect(answer["result"]?["agent"]?["pane"] == .string("%3"))
        #expect(answer["result"]?["agent"]?["place"] == .string("Main %3"))
        #expect(sends.sent.map(\.text) == ["yes"])
        #expect(sends.sent.map(\.target) == [AgentPreview.Target(pane: "%3")])
        // The view says it was answered, as for a reply from the view.
        agents.show(over: main.view)
        #expect(try #require(main.view.commandPalette).rows.first?.item.shortcut == "answered")
        // Only a pane that has a record: not another pane, a host's pane of the same id, or the tab.
        for params in [#"{"pane":"%4","text":"yes"}"#, #"{"pane":"%3","host":"death-star","text":"yes"}"#] {
            let refused = try #require(await handle(#"{"id":2,"method":"reply","params":\#(params)}"#))
            #expect(refused["error"]?["code"] == .string("no_such_agent"))
        }
        #expect(sends.sent.count == 1)
        // tmux failing, or no tmux to ask, is not sent.
        sends.answer = false
        let failed = try #require(await handle(#"{"id":3,"method":"reply","params":{"pane":"%3","text":"go on"}}"#))
        #expect(failed["error"]?["code"] == .string("not_sent"))
        sends.reachable = false
        let none = try #require(await handle(#"{"id":4,"method":"reply","params":{"pane":"%3","text":"go on"}}"#))
        #expect(none["error"]?["code"] == .string("not_sent"))
        #expect(sends.sent.map(\.text) == ["yes", "go on", "go on"])
        agents.show(over: main.view)
        #expect(try #require(main.view.commandPalette).rows.first?.item.shortcut == "not sent")
    }

    @Test func aHostsPaneIsNamedAndShownOverItsSharedConnection() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("elabrava-agents-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // A fake ssh: each call's arguments go to a file of their own, and a
        // list-panes call answers with the host's one pane.
        let ssh = folder.appendingPathComponent("ssh").path
        // tmux parts the fields with U+001F (`TmuxBindings.separator`).
        let separator = "\u{1F}"
        try """
        #!/bin/sh
        n=$(ls "\(folder.path)" | grep -c '^call')
        for a; do echo "$a"; done > "\(folder.path)/call$n"
        case "$*" in *list-panes*) printf '%%3\(separator)Main\(separator)2\(separator)claude\(String(repeating: separator, count: 7))\\n' ;; esac
        """.write(toFile: ssh, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ssh)
        agents.ssh = ssh
        agents.controlPath = { "/s/ssh/%C" }
        let host = tab("death-star")
        host.view.tabColor.host = "death-star"
        host.view.terminal.write("\u{1b}]7502;pane=%3\u{07}" + osc("state=done:app=claude-code"))
        let named = await withCheckedContinuation { done in agents.named { done.resume(returning: $0) } }
        #expect(named.map(\.place) == ["Main: 2 claude (death-star)"])
        // Return runs tmux on the host, never on the server here.
        agents.show(tab: host.id, pane: "%3")
        #expect(shown == [host.window])
        let call = folder.appendingPathComponent("call1").path
        for _ in 0..<300 where !FileManager.default.fileExists(atPath: call) { try await Task.sleep(for: .milliseconds(10)) }
        let arguments = try String(contentsOfFile: call, encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(
            arguments.prefix(9) == [
                "-o", "ControlMaster=no", "-o", "ControlPath=/s/ssh/%C", "-o", "BatchMode=yes", "-T", "--", "death-star",
            ])
        #expect(arguments.last?.contains("select-window") == true)
        #expect(arguments.last?.contains("=Main:2") == true)
    }

    /// The captures the preview asked for, with an answer for each pane;
    /// with `holdsFirst`, the first capture runs until `hold` is signalled.
    final class Captures {
        var targets: [AgentPreview.Target] = []
        let hold = DispatchSemaphore(value: 0)
        var holdsFirst = false

        func work(_ target: AgentPreview.Target) -> (@Sendable () -> [String]?)? {
            targets.append(target)
            let held = holdsFirst && targets.count == 1 ? hold : nil
            return {
                held?.wait()
                return AgentPreview.lines(["$ make \(target.pane)", "", "ok"])
            }
        }
    }

    /// A tab with a record for each pane, in the order of the reports.
    private func paneTab(_ reports: [(pane: String, body: String)]) -> (id: Int, window: NSWindow, view: TerminalView) {
        let main = tab("Main")
        for report in reports { main.view.terminal.write("\u{1b}]7502;pane=\(report.pane)\u{07}" + osc(report.body)) }
        return main
    }

    private func waitForPreview(_ palette: CommandPalette, _ text: String) async throws {
        for _ in 0..<300 where palette.preview.stringValue != text { try await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func theSelectedPanesLastLinesShowBelowTheList() async throws {
        let captures = Captures()
        agents.capture = captures.work
        let main = paneTab([("%3", "state=blocked:kind=permission:app=claude-code")])
        main.view.terminal.write(osc("state=working:app=cargo"))
        agents.show(over: main.view)
        let palette = try #require(main.view.commandPalette)
        #expect(palette.rows.map(\.item.title) == ["✋ Main %3", "● Main"])
        let listOnly = CommandPalette.header + 2 * CommandPalette.rowHeight + CommandPalette.inset
        try await waitForPreview(palette, "$ make %3\nok")
        #expect(palette.preview.stringValue == "$ make %3\nok")
        #expect(!palette.preview.isHidden)
        #expect(palette.preferredHeight == listOnly + 2 * CommandPalette.previewLine + 2 * CommandPalette.inset)
        #expect(captures.targets == [AgentPreview.Target(pane: "%3")])
        // A long line stays on one line: two lines are two lines tall.
        palette.showPreview([String(repeating: "x", count: 400), "ok"])
        let size = try #require(palette.preview.cell).cellSize(forBounds: NSRect(x: 0, y: 0, width: 300, height: 1000))
        #expect(size.height == 2 * CommandPalette.previewLine)
        // The tab's own record has no pane: no preview and no capture.
        #expect(palette.perform(#selector(NSResponder.moveDown(_:))))
        #expect(palette.preview.isHidden)
        #expect(palette.preferredHeight == listOnly)
        #expect(captures.targets.count == 1)
    }

    @Test func movingFastCapturesTheRunningLineAndTheLastOneOnly() async throws {
        let captures = Captures()
        captures.holdsFirst = true
        agents.capture = captures.work
        let main = paneTab([
            ("%1", "state=blocked:app=claude-code"), ("%2", "state=error:app=claude-code"),
            ("%3", "state=working:app=claude-code"),
        ])
        agents.show(over: main.view)
        let palette = try #require(main.view.commandPalette)
        // %1's capture runs; the keys still move through the list.
        #expect(palette.perform(#selector(NSResponder.moveDown(_:))))
        #expect(palette.perform(#selector(NSResponder.moveDown(_:))))
        #expect(palette.selected == 2)
        #expect(captures.targets.map(\.pane) == ["%1"])
        #expect(palette.preview.isHidden)
        captures.hold.signal()
        try await waitForPreview(palette, "$ make %3\nok")
        #expect(palette.preview.stringValue == "$ make %3\nok")
        #expect(captures.targets.map(\.pane) == ["%1", "%3"])
    }

    /// The replies the view sent; each one's send answers `answer`, and
    /// none can run while `reachable` is false.
    final class Sends {
        var sent: [(target: AgentPreview.Target, text: String)] = []
        var answer = true
        var reachable = true

        func work(_ target: AgentPreview.Target, _ text: String) -> (@Sendable () -> Bool)? {
            sent.append((target, text))
            guard reachable else { return nil }
            let answer = answer
            return { answer }
        }
    }

    private func waitForMark(_ palette: CommandPalette, _ mark: String) async throws {
        for _ in 0..<300 where palette.rows.first?.item.shortcut != mark { try await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func tabRepliesToTheSelectedPanesAgentAndTheViewStays() async throws {
        agents.capture = Captures().work
        let sends = Sends()
        agents.send = sends.work
        let main = paneTab([("%3", "state=blocked:kind=permission:app=claude-code")])
        main.view.terminal.write(osc("state=working:app=cargo"))
        agents.show(over: main.view)
        let palette = try #require(main.view.commandPalette)
        palette.filter("claude")
        #expect(palette.rows.map(\.item.title) == ["✋ Main %3"])
        #expect(palette.perform(#selector(NSResponder.insertTab(_:))))
        #expect(palette.field.placeholderString == "Reply to Main %3…")
        #expect(palette.field.stringValue == "")
        // The prompt keeps its line.
        #expect(palette.perform(#selector(NSResponder.moveDown(_:))))
        #expect(palette.selected == 0)
        // Only spaces are refused, and the field stays.
        palette.field.stringValue = "   "
        #expect(palette.perform(#selector(NSResponder.insertNewline(_:))))
        #expect(sends.sent.isEmpty)
        #expect(palette.asking != nil)
        palette.field.stringValue = "yes\n"
        #expect(palette.perform(#selector(NSResponder.insertNewline(_:))))
        #expect(sends.sent.map(\.text) == ["yes"])
        #expect(sends.sent.map(\.target) == [AgentPreview.Target(pane: "%3")])
        // Back to the list, with its query and line; nothing came forward.
        #expect(palette.asking == nil)
        #expect(palette.field.stringValue == "claude")
        #expect(palette.field.placeholderString == Agents.placeholder)
        #expect(main.view.commandPalette === palette)
        #expect(palette.selected == 0)
        #expect(shown.isEmpty)
        try await waitForMark(palette, "answered")
        #expect(palette.rows.first?.item.shortcut == "answered")
        // A view opened later says it too, until the record changes.
        agents.show(over: main.view)
        #expect(try #require(main.view.commandPalette).rows.first?.item.shortcut == "answered")
        main.view.terminal.write("\u{1b}]7502;pane=%3\u{07}" + osc("state=blocked:kind=question:app=claude-code"))
        agents.show(over: main.view)
        let later = try #require(main.view.commandPalette)
        #expect(later.rows.first?.item.title == "❓ Main %3")
        #expect(later.rows.first?.item.shortcut == "now")
        // Escape goes back with nothing sent; plain Return still shows the tab.
        #expect(later.perform(#selector(NSResponder.insertTab(_:))))
        later.field.stringValue = "no"
        #expect(later.perform(#selector(NSResponder.cancelOperation(_:))))
        #expect(later.asking == nil)
        #expect(main.view.commandPalette === later)
        #expect(sends.sent.count == 1)
        #expect(later.perform(#selector(NSResponder.insertNewline(_:))))
        #expect(shown == [main.window])
    }

    @Test func aTabsOwnRecordCannotBeAnsweredAndAFailedSendSaysSo() async throws {
        agents.capture = Captures().work
        let sends = Sends()
        sends.answer = false
        agents.send = sends.work
        let main = paneTab([("%3", "state=blocked:app=claude-code")])
        main.view.terminal.write(osc("state=working:app=cargo"))
        agents.show(over: main.view)
        let palette = try #require(main.view.commandPalette)
        #expect(palette.perform(#selector(NSResponder.moveDown(_:))))
        #expect(palette.rows[palette.selected].item.title == "● Main")
        #expect(palette.perform(#selector(NSResponder.insertTab(_:))))
        #expect(palette.asking == nil)
        #expect(palette.preview.stringValue == AgentReply.noPane)
        #expect(!palette.preview.isHidden)
        #expect(sends.sent.isEmpty)
        // tmux does not take it.
        #expect(palette.perform(#selector(NSResponder.moveUp(_:))))
        #expect(palette.perform(#selector(NSResponder.insertTab(_:))))
        palette.field.stringValue = "continue"
        #expect(palette.perform(#selector(NSResponder.insertNewline(_:))))
        try await waitForMark(palette, "not sent")
        #expect(palette.rows.first?.item.shortcut == "not sent")
        // No tmux to ask: not sent at once.
        sends.reachable = false
        sends.answer = true
        #expect(palette.perform(#selector(NSResponder.insertTab(_:))))
        palette.field.stringValue = "yes"
        #expect(palette.perform(#selector(NSResponder.insertNewline(_:))))
        #expect(palette.rows.first?.item.shortcut == "not sent")
        #expect(sends.sent.map(\.text) == ["continue", "yes"])
    }

    @Test func noAgentLineTakesNoReply() {
        let sends = Sends()
        agents.send = sends.work
        let only = tab("zsh")
        agents.show(over: only.view)
        let palette = try! #require(only.view.commandPalette)
        #expect(palette.perform(#selector(NSResponder.insertTab(_:))))
        #expect(palette.asking == nil)
        #expect(sends.sent.isEmpty)
    }

    /// A fake tmux at `folder/tmux` that answers `list-panes` with `panes`
    /// and `list-clients` with `clients`.
    private func fakeTmux(in folder: URL, panes: [String], clients: [String]) throws -> String {
        let tmux = folder.appendingPathComponent("tmux").path
        let script =
            "#!/bin/sh\ncase \"$*\" in\n*list-panes*) /bin/cat '\(folder.path)/panes' ;;\n*list-clients*) /bin/cat '\(folder.path)/clients' ;;\nesac\n"
        try script.write(toFile: tmux, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tmux)
        try panes.map { $0 + "\n" }.joined().write(toFile: folder.path + "/panes", atomically: true, encoding: .utf8)
        try clients.map { $0 + "\n" }.joined().write(toFile: folder.path + "/clients", atomically: true, encoding: .utf8)
        return tmux
    }

    @Test func thePanesOptionsGiveTheTabOfTheirSessionItsAgents() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("elabrava-options-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let main = tab("Main")
        let work = tab("Work", "state=done:app=cargo")
        let pid = try #require(main.view.pid)
        let separator = "\u{1F}"
        func pane(_ id: String, _ session: String, _ options: [String]) -> String {
            ([id, session, "1", "claude"] + options + ["node"]).joined(separator: separator)
        }
        // Main's client shows %3 (blocked since 40 s ago) and %4 (idle);
        // %5's session has no tab.
        let tmux = try fakeTmux(
            in: folder,
            panes: [
                pane("%3", "Main", ["blocked", "permission", "claude-code", "elabrava", "Edit main.swift?", "960"]),
                pane("%4", "Main", ["idle", "", "claude-code", "dotfiles", "", "990"]),
                pane("%5", "Other", ["working", "", "claude-code", "", "", "990"]),
            ],
            clients: ["\(pid) /dev/ttys9 /dev/ttys8 Main"])
        agents.tmux = { (tmux, [:], nil) }
        agents.now = { 500 }
        agents.unixNow = { 1000 }
        agents.apply(AgentStatusOptions(enabled: true, notify: true, menuBar: true))
        // The look reads them, without the view.
        agents.lookAtPaneOptions()
        for _ in 0..<300 where main.view.status.agent.entries.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(main.view.status.agent.entries.map(\.pane) == ["%3", "%4"])
        #expect(main.view.status.agent.entries.map(\.since) == [460, 490])
        #expect(main.view.status.agent.current?.state == .blocked)
        #expect(work.view.status.agent.entries.map(\.pane) == [nil])
        #expect(bar.title == "✋ 1 ✓ 1")
        // Once a look: the next one waits for a tab to open.
        try "".write(toFile: folder.path + "/panes", atomically: true, encoding: .utf8)
        agents.lookAtPaneOptions()
        try await Task.sleep(for: .milliseconds(100))
        #expect(main.view.status.agent.entries.count == 2)
        // The options go: so do the records that came from them.
        try [pane("%3", "Main", ["", "", "", "", "", ""])].joined().write(
            toFile: folder.path + "/panes", atomically: true, encoding: .utf8)
        agents.wantPaneOptions()
        agents.lookAtPaneOptions()
        for _ in 0..<300 where !main.view.status.agent.entries.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(main.view.status.agent.entries.isEmpty)
    }

    @Test func aHostsPaneOptionsGoToItsTab() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("elabrava-host-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let ssh = folder.appendingPathComponent("ssh").path
        // printf's format: `%%` is a `%`.
        let fields = ["%%7", "Main", "0", "zsh", "done", "", "claude-code", "api", "تمام شد", "990", "zsh"]
        try """
        #!/bin/sh
        printf '\(fields.joined(separator: "\u{1F}"))\\n'
        """.write(toFile: ssh, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ssh)
        agents.ssh = ssh
        agents.controlPath = { "/s/ssh/%C" }
        agents.now = { 500 }
        agents.unixNow = { 1000 }
        let host = tab("death-star")
        host.view.tabColor.host = "death-star"
        let named = await withCheckedContinuation { done in agents.named { done.resume(returning: $0) } }
        #expect(named.map(\.place) == ["Main: 0 zsh (death-star)"])
        #expect(named.map(\.detail) == ["done · api · تمام شد"])
        #expect(named.map(\.since) == [490])
    }

    /// The unsets of panes' options asked for, each with its condition.
    final class Unsets {
        var unset: [(target: AgentPreview.Target, command: String?)] = []

        func work(_ target: AgentPreview.Target, _ command: String?) -> (@Sendable () -> Bool)? {
            unset.append((target, command))
            return { true }
        }
    }

    @Test func optionsAnEndedAgentLeftBehindGiveNoRecordAndAreUnset() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("elabrava-left-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let unsets = Unsets()
        agents.unset = unsets.work
        let main = tab("Main")
        let pid = try #require(main.view.pid)
        let separator = "\u{1F}"
        // %3 says blocked with only zsh in the pane; %4's agent is done.
        let tmux = try fakeTmux(
            in: folder,
            panes: [
                (["%3", "Main", "1", "zsh", "blocked", "permission", "codex", "", "", "960", "zsh"]),
                (["%4", "Main", "2", "zsh", "done", "", "claude-code", "", "", "990", "zsh"]),
            ].map { $0.joined(separator: separator) },
            clients: ["\(pid) /dev/ttys9 /dev/ttys8 Main"])
        agents.tmux = { (tmux, [:], nil) }
        agents.apply(AgentStatusOptions(enabled: true, notify: true, menuBar: false))
        _ = await withCheckedContinuation { done in agents.named { done.resume(returning: $0) } }
        #expect(main.view.status.agent.entries.map(\.pane) == ["%4"])
        #expect(unsets.unset.map(\.target) == [AgentPreview.Target(pane: "%3")])
        #expect(unsets.unset.map(\.command) == ["zsh"])
        // Off, nothing is unset.
        agents.apply(AgentStatusOptions(enabled: false, notify: true, menuBar: false))
        _ = await withCheckedContinuation { done in agents.named { done.resume(returning: $0) } }
        #expect(unsets.unset.count == 1)
    }

    @Test func commandDeleteDismissesALineAndUnsetsItsPanesOptions() {
        agents.capture = Captures().work
        let unsets = Unsets()
        agents.unset = unsets.work
        let main = paneTab([("%3", "state=blocked:kind=permission:app=claude-code"), ("%4", "state=working:app=codex")])
        main.view.terminal.write(osc("state=done:app=cargo"))
        agents.show(over: main.view)
        let palette = try! #require(main.view.commandPalette)
        #expect(palette.rows.map(\.item.title) == ["✋ Main %3", "● Main %4", "✓ Main"])
        #expect(palette.perform(#selector(NSResponder.moveDown(_:))))
        let delete = #selector(NSResponder.deleteToBeginningOfLine(_:))
        #expect(palette.perform(delete))
        // The line and its record go; the line after it takes its place.
        #expect(palette.rows.map(\.item.title) == ["✋ Main %3", "✓ Main"])
        #expect(palette.selected == 1)
        #expect(main.view.status.agent.entries.map(\.pane) == [nil, "%3"])
        #expect(unsets.unset.map(\.target) == [AgentPreview.Target(pane: "%4")])
        #expect(unsets.unset.map(\.command) == [nil])
        // A tab's own record is only removed.
        #expect(palette.perform(delete))
        #expect(palette.rows.map(\.item.title) == ["✋ Main %3"])
        #expect(palette.selected == 0)
        #expect(unsets.unset.count == 1)
        // In the reply field ⌘⌫ is the field's own.
        #expect(palette.perform(#selector(NSResponder.insertTab(_:))))
        #expect(!palette.perform(delete))
        #expect(palette.perform(#selector(NSResponder.cancelOperation(_:))))
        #expect(palette.rows.count == 1)
        // The last one leaves the line that says there is none.
        #expect(palette.perform(delete))
        #expect(palette.rows.map(\.item.title) == [Agents.noneTitle])
        #expect(main.view.status.agent.entries.isEmpty)
        #expect(unsets.unset.map(\.target.pane) == ["%4", "%3"])
        #expect(!palette.perform(delete))
        #expect(palette.rows.map(\.item.title) == [Agents.noneTitle])
    }

    @Test func theMenuBarCountsTheAgentsAndGoesWithThem() {
        agents.apply(AgentStatusOptions(enabled: true, notify: true, menuBar: true))
        #expect(agents.menuBar == nil)
        let blocked = tab("agent", "state=blocked:kind=question:app=claude-code")
        let working = tab("build", "state=working")
        agents.refresh()
        #expect(bar.title == "✋ 1 ● 1")
        agents.menuNeedsUpdate(agents.menu)
        #expect(agents.menu.items.map(\.title) == ["❓ agent — asks a question · claude-code — now", "● build — working — now"])
        agents.pick(agents.menu.items[1])
        #expect(shown == [working.window])
        // The records go: so does the item.
        blocked.view.terminal.write(osc("state=clear"))
        working.view.terminal.write(osc("state=clear"))
        agents.refresh()
        #expect(bar.removed)
        #expect(agents.menuBar == nil)
        // Off, or with the reports off, there is none.
        blocked.view.terminal.write(osc("state=blocked"))
        agents.apply(AgentStatusOptions(enabled: true, notify: true, menuBar: false))
        #expect(agents.menuBar == nil)
        agents.apply(AgentStatusOptions(enabled: false, notify: true, menuBar: true))
        #expect(agents.menuBar == nil)
    }

    @Test func optionCommandAIsTheOnlyItemOnItsKeys() {
        func items(_ menu: NSMenu) -> [NSMenuItem] { menu.items.flatMap { $0.submenu.map(items) ?? [$0] } }
        let menu = ElabravaApp.menu()
        let onA = items(menu).filter {
            $0.keyEquivalent.lowercased() == "a" && $0.keyEquivalentModifierMask.contains(.command)
                && $0.keyEquivalentModifierMask.contains(.option)
        }
        #expect(onA.map(\.title) == ["Agents…"])
        #expect(onA.first?.action == #selector(ElabravaApp.showAgents(_:)))
        // The command palette lists it as a menu item, found by other words too.
        let line = PaletteItem(
            id: "menu:Window/Agents…", title: "Agents…", detail: "Window", shortcut: "⌥⌘A",
            keywords: Palette.keywords(forMenuTitle: "Agents…"))
        #expect(Palette.rank([line], query: "program status").map(\.item.title) == ["Agents…"])
    }

    @Test func aReplyNeverGoesToAnotherQuestion() async throws {
        agents.capture = Captures().work
        let sends = Sends()
        agents.send = sends.work
        let main = paneTab([
            ("%3", "state=blocked:kind=question:app=claude-code:msg=\(base64("One?"))"), ("%4", "state=working:app=codex"),
        ])
        agents.show(over: main.view)
        let palette = try #require(main.view.commandPalette)
        #expect(palette.perform(#selector(NSResponder.insertTab(_:))))
        palette.field.stringValue = "yes"
        // A click on another line while the person types changes nothing.
        palette.layoutSubtreeIfNeeded()
        let line = palette.table.rect(ofRow: 1)
        palette.table.mouseDown(
            with: try #require(
                NSEvent.mouseEvent(
                    with: .leftMouseDown, location: palette.table.convert(NSPoint(x: line.midX, y: line.midY), to: nil),
                    modifierFlags: [], timestamp: 1, windowNumber: main.window.windowNumber, context: nil, eventNumber: 0,
                    clickCount: 1, pressure: 1)))
        #expect(palette.selected == 0)
        // Another question took the place of the first.
        main.view.terminal.write(
            "\u{1b}]7502;pane=%3\u{07}" + osc("state=blocked:kind=question:app=claude-code:msg=\(base64("Two?"))"))
        #expect(palette.perform(#selector(NSResponder.insertNewline(_:))))
        #expect(sends.sent.isEmpty)
        #expect(palette.asking != nil)
        #expect(palette.field.stringValue == "yes")
        #expect(palette.preview.stringValue == AgentReply.changed)
    }

    @Test func aReplyToAWorkingAgentStopsOnlyForAQuestion() throws {
        agents.capture = Captures().work
        let main = paneTab([("%4", "state=working:app=codex:msg=\(base64("a"))")])
        let agent = try #require(agents.agents.first)
        main.view.terminal.write("\u{1b}]7502;pane=%4\u{07}" + osc("state=working:app=codex:msg=\(base64("b"))"))
        #expect(AgentReply.isCurrent(agent, in: agents.agents))
        main.view.terminal.write("\u{1b}]7502;pane=%4\u{07}" + osc("state=blocked:kind=permission:app=codex"))
        #expect(!AgentReply.isCurrent(agent, in: agents.agents))
        #expect(!AgentReply.isCurrent(agent, in: []))
    }
}
