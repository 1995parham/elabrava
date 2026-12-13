import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// ⌘T's list with `[tmux] tabs`: the command palette's view with the
/// picker's lines and ranking, and the tab each line opens. The view is in
/// no window, so it starts no shell and nothing shows on the screen.
@MainActor @Suite struct TmuxPickerViewTests {
    init() { _ = NSApplication.shared }

    @Test func theListFindsALineOrMakesASession() throws {
        let view = TerminalView(settings: .standard, environment: [:])
        let items = TmuxPicker.items(
            sessions: ["Main"], layouts: [TmuxLayouts.Layout(name: "avee", path: "/l/avee.yaml", session: "Avee Health")],
            hosts: [SSHHosts.Host(name: "death-star.home")])
        var picked: [String] = []
        let palette = view.showPalette(
            items: items, recent: [], focus: false, placeholder: ElabravaApp.tmuxPickerPlaceholder, rank: TmuxPicker.rank
        ) { picked.append($0.id) }
        #expect(palette.field.placeholderString == "Open a session, a tmuxp layout or an ssh host")
        #expect(palette.rows.map(\.item.title) == ["Main", "avee", "death-star.home", "Shell Tab"])
        #expect(palette.selected == 0)
        palette.filter("notes")
        #expect(palette.rows.map(\.item.title) == ["New Session “notes”"])
        #expect(palette.perform(#selector(NSResponder.insertNewline(_:))))
        #expect(picked == ["session:notes"])
        // The pick closed the palette; the command palette's own is as it was.
        #expect(view.commandPalette == nil)
        #expect(
            view.showPalette(items: [], recent: [], focus: false) { _ in }.field.placeholderString == "Search actions and tabs")
    }

    @Test func aLineShowsItsIconInItsTint() {
        let colors = CommandPalette.Colors(
            text: .white, dim: .gray, match: .yellow, selection: .blue, theme: Settings.standard.theme)
        let cell = PaletteCell()
        cell.frame = NSRect(x: 0, y: 0, width: 400, height: CommandPalette.rowHeight)
        let row = { (item: PaletteItem) in Palette.rank([item], query: "", recent: [])[0] }
        cell.show(
            row(PaletteItem(id: "a", title: "Main", shortcut: "Session", icon: .symbol("terminal.fill"), tint: .palette(2))),
            colors: colors)
        cell.layout()
        let green = NSColor(Settings.standard.theme.palette[2])
        #expect(cell.icon.image != nil && cell.icon.contentTintColor == green)
        #expect(cell.shortcut.attributedStringValue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == green)
        #expect(cell.title.frame.minX > cell.icon.frame.maxX)
        // An emoji is text; a word that is no symbol shows as it is.
        cell.show(row(PaletteItem(id: "b", title: "avee", icon: .text("🩺"))), colors: colors)
        #expect(cell.icon.image == nil && cell.iconText.stringValue == "🩺")
        cell.show(row(PaletteItem(id: "c", title: "x", icon: .symbol("no.such.symbol"))), colors: colors)
        #expect(cell.iconText.stringValue == "no.such.symbol")
        // No icon: the title starts where it did.
        cell.show(row(PaletteItem(id: "d", title: "Copy")), colors: colors)
        cell.layout()
        #expect(cell.icon.image == nil && cell.iconText.stringValue.isEmpty && cell.title.frame.minX == 10)
    }

    /// The reads the preview ran, by line, with an answer naming the line;
    /// the shell and a session that does not run have none, as
    /// `TmuxPickerPreview.work` gives. With `holdsFirst`, the first read
    /// runs until `hold` is signalled.
    final class Reads: @unchecked Sendable {
        private let lock = NSLock()
        private var ran: [TmuxPicker.Target] = []
        let hold = DispatchSemaphore(value: 0)
        var holdsFirst = false

        var targets: [TmuxPicker.Target] { lock.withLock { ran } }

        func work(_ target: TmuxPicker.Target) -> (@Sendable () -> [String]?)? {
            if target == .shell || target == .session("notes") { return nil }
            return { [self] in
                let first = lock.withLock {
                    ran.append(target)
                    return ran.count == 1
                }
                if holdsFirst && first { hold.wait() }
                return ["read \(target)"]
            }
        }
    }

    private func pickerPalette() -> CommandPalette {
        let view = TerminalView(settings: .standard, environment: [:])
        let items = TmuxPicker.items(
            sessions: ["Main"], layouts: [TmuxLayouts.Layout(name: "avee", path: "/l/avee.yaml", session: "Avee Health")],
            hosts: [SSHHosts.Host(name: "death-star.home")])
        return view.showPalette(
            items: items, recent: [], focus: false, placeholder: ElabravaApp.tmuxPickerPlaceholder, rank: TmuxPicker.rank
        ) { _ in }
    }

    private func waitForPreview(_ palette: CommandPalette, _ text: String) async throws {
        for _ in 0..<300 where palette.preview.stringValue != text { try await Task.sleep(for: .milliseconds(10)) }
        try #require(palette.preview.stringValue == text)
    }

    @Test func theSelectedLinesPreviewShowsBelowTheList() async throws {
        let reads = Reads()
        let palette = pickerPalette()
        let listOnly = CommandPalette.header + 4 * CommandPalette.rowHeight + CommandPalette.inset
        _ = TmuxPickerPreview(palette: palette, work: reads.work)
        try await waitForPreview(palette, "read session(\"Main\")")
        #expect(!palette.preview.isHidden)
        #expect(palette.preferredHeight == listOnly + CommandPalette.previewLine + 2 * CommandPalette.inset)
        #expect(palette.perform(#selector(NSResponder.moveDown(_:))))
        try await waitForPreview(palette, "read layout(path: \"/l/avee.yaml\")")
        #expect(palette.perform(#selector(NSResponder.moveDown(_:))))
        try await waitForPreview(palette, "read host(\"death-star.home\")")
        // The shell has nothing to show: hidden at once, with no read.
        #expect(palette.perform(#selector(NSResponder.moveDown(_:))))
        #expect(palette.preview.isHidden)
        #expect(palette.preferredHeight == listOnly)
        // Nor has "New Session" of a session that does not run.
        palette.filter("notes")
        #expect(palette.preview.isHidden)
        #expect(reads.targets == [.session("Main"), .layout(path: "/l/avee.yaml"), .host("death-star.home")])
    }

    @Test func movingFastReadsTheRunningLineAndTheLastOneOnly() async throws {
        let reads = Reads()
        reads.holdsFirst = true
        let palette = pickerPalette()
        _ = TmuxPickerPreview(palette: palette, work: reads.work)
        // Main's read runs; the keys still move through the list.
        #expect(palette.perform(#selector(NSResponder.moveDown(_:))))
        #expect(palette.perform(#selector(NSResponder.moveDown(_:))))
        #expect(palette.selected == 2)
        for _ in 0..<300 where reads.targets.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(reads.targets == [.session("Main")])
        #expect(palette.preview.isHidden)
        reads.hold.signal()
        try await waitForPreview(palette, "read host(\"death-star.home\")")
        #expect(reads.targets == [.session("Main"), .host("death-star.home")])
    }

    @Test func theReadsOfALineAreItsSessionItsFileOrItsHostsEntry() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("elabrava-picker-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent(".ssh"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func write(_ name: String, _ text: String) throws {
            try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        try write(
            "tmux",
            "#!/bin/sh\n[ \"$*\" = '-u -L picker capture-pane -p -J -S -40 -t =Main:' ] || exit 7\nprintf 'ok\\n'\n")
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: folder.appendingPathComponent("tmux").path)
        try write("avee.yaml", "windows:\n  - window_name: api\n    panes: [just run]\n")
        try write(".ssh/config", "Host death-star.home\n  HostName 192.168.78.4\n")
        let work = TmuxPickerPreview.work(
            tmux: folder.path + "/tmux", environment: [:], server: "picker", home: folder.path, sessions: ["Main"])
        #expect(work(.session("Main"))?() == ["ok"])
        #expect(work(.layout(path: folder.path + "/avee.yaml"))?() == ["api: just run"])
        #expect(work(.host("death-star.home"))?() == ["HostName 192.168.78.4"])
        // "New Session" of a session that does not run, and the shell, read
        // nothing.
        #expect(work(.session("notes")) == nil)
        #expect(work(.shell) == nil)
    }

    @Test func eachLineOpensItsTab() throws {
        let layout = TmuxLayouts.Layout(name: "avee", path: "/l/avee.yaml", session: "Avee Health")
        let opener = TmuxOpener(tmux: "/t/tmux", tmuxp: "/t/tmuxp", layouts: [layout], session: "Main")
        #expect(opener.tab(for: .session("work"))! == (TmuxTabs.command(tmux: "/t/tmux", session: "work"), "work"))
        let avee = try #require(opener.tab(for: .layout(path: "/l/avee.yaml")))
        #expect(avee == (TmuxLayouts.command(tmux: "/t/tmux", tmuxp: "/t/tmuxp", layout: layout), "Avee Health"))
        #expect(
            opener.tab(for: .host("death-star.home"))! == (
                SSHHosts.command(host: "death-star.home", session: "Main"), "death-star.home"
            ))
        // The shell opens as without tmux; a layout that is gone, or with no
        // tmuxp, too.
        #expect(opener.tab(for: .shell) == nil)
        #expect(opener.tab(for: .layout(path: "/l/gone.yaml")) == nil)
        let without = TmuxOpener(tmux: "/t/tmux", tmuxp: nil, layouts: [layout], session: "Main")
        #expect(without.tab(for: .layout(path: "/l/avee.yaml")) == nil)
        // `[tmux] ssh_agent`: a host's command links a forwarded agent.
        let agent = TmuxOpener(tmux: "/t/tmux", tmuxp: nil, layouts: [], session: "Main", sshAgent: true)
        #expect(
            agent.tab(for: .host("death-star.home"))! == (
                SSHHosts.command(host: "death-star.home", session: "Main", agent: true), "death-star.home"
            ))
    }
}

/// What `[tmux] tabs` opens at launch and which session a line shows.
@MainActor @Suite struct TmuxTabsContextTests {
    let main = TmuxLayouts.Layout(name: "main", path: "/l/main.yaml", session: "Main")
    let me = TmuxLayouts.Layout(name: "me", path: "/l/me.yaml", session: nil)

    func context(layout: String, tmuxp: String? = "/t/tmuxp") -> TmuxTabsContext {
        TmuxTabsContext(
            tmux: "/t/tmux", tmuxp: tmuxp, options: TmuxTabs.Options(enabled: true, session: "Main", layout: layout),
            environment: [:], home: "/h", layouts: tmuxp == nil ? [] : [main, me])
    }

    @Test func theFirstTabIsTheLayoutWhenOneIsSet() {
        let plain = (command: TmuxTabs.command(tmux: "/t/tmux", session: "Main"), title: "Main")
        let none = context(layout: "").startTab()
        #expect(none.tab == plain && none.problem == nil)
        let layout = context(layout: "main").startTab()
        #expect(layout.tab == (TmuxLayouts.command(tmux: "/t/tmux", tmuxp: "/t/tmuxp", layout: main), "Main"))
        #expect(layout.problem == nil)
        let missing = context(layout: "gone").startTab()
        #expect(missing.tab == plain && missing.problem == "[tmux] layout is gone, but tmuxp has no such layout.")
        let noTmuxp = context(layout: "main", tmuxp: nil).startTab()
        #expect(noTmuxp.tab == plain && noTmuxp.problem == "[tmux] layout is main, but tmuxp was not found.")
    }

    @Test func thisMacsLayoutComesBeforeTheLayoutSet() {
        var mine = TmuxLayouts.Layout(name: "nobinobi", path: "/l/hosts/nobinobi.yaml", session: "Work")
        mine.forHost = true
        let found = TmuxTabsContext(
            tmux: "/t/tmux", tmuxp: "/t/tmuxp", options: TmuxTabs.Options(enabled: true, session: "Main", layout: "main"),
            environment: [:], home: "/h", layouts: [main, me, mine])
        let start = found.startTab()
        #expect(start.tab == (TmuxLayouts.command(tmux: "/t/tmux", tmuxp: "/t/tmuxp", layout: mine), "Work"))
        #expect(start.problem == nil)
        // No layout of this Mac: `layout`.
        #expect(context(layout: "main").startTab().tab.title == "Main")
    }

    @Test func aLineShowsItsSession() {
        let context = context(layout: "")
        #expect(context.session(of: .session("work")) == "work")
        #expect(context.session(of: .layout(path: "/l/main.yaml")) == "Main")
        #expect(context.session(of: .layout(path: "/l/me.yaml")) == nil)
        #expect(context.session(of: .host("h")) == nil)
        #expect(context.session(of: .shell) == nil)
    }
}
