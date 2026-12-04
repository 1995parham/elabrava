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
    }
}
