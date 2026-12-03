# CLAUDE.md

Guidance for Claude Code in this repository.

## What this is

**Elabrava**: a terminal for macOS in Swift and AppKit, with libghostty-vt (Ghostty's terminal engine as a C library) for the parser and the grid, and Core Text for the text, so Persian and other right-to-left text shows correctly. A Linux front end comes later in its own repository, `1995parham/elabrava-linux` (Rust, GTK 4). The two apps share rules, not code: a rule both keep is written first in [`docs/specs/`](docs/specs/README.md), with the test cases each app must have. A lesson that holds for any desktop app also goes into the `taller` plugin for Claude Code; this file keeps what is about this app.

The repository is **public**. Tests use synthetic text only, never the person's config, shell history or files.

## Commands: always `just`

```bash
just vt      # build/vt/GhosttyVt.xcframework from the Ghostty commit in Support/ghostty.commit
just test    # swift test (builds libghostty-vt first)
just lint    # swift format lint --strict
just format  # swift format in place
just icon    # Support/AppIcon.icns from Support/Logo/elabrava.svg (needs rsvg-convert)
just app     # build/Elabrava.app, ad-hoc signed
just try     # a second copy of the app with the test config in build/try
just release 0.2.0  # write VERSION, commit, tag v0.2.0, push; CI publishes
```

## Layout

```text
Sources/CPty/          C: forkpty and exec of the shell (Swift cannot promise async-signal safety after fork)
Sources/ElabravaCore/  no AppKit: the config file, the settings, the themes, the config's reload and watch, the Terminal over libghostty-vt (its scrolling, selection, search and links in Terminal+*.swift), the tabs' order, the Pty, the right-to-left runs, the box drawing and text line shapes
Sources/ElabravaUI/    AppKit: the app delegate, the live config (LiveConfig), the terminal window (a native tab), the terminal view, the find bar, the link hover, the fonts, the notifier
Sources/ElabravaUI/Fonts/  the fonts the app carries, their licenses, and a README with each version and source
Sources/Elabrava/      main.swift only
Tests/ElabravaCoreTests/  swift-testing
Tests/ElabravaUITests/    swift-testing: the fonts, through Bundle.module
Support/               Info.plist, the pinned Ghostty commit, AppIcon.icns (made by `just icon`)
Support/shell-integration/zsh/  the zsh integration; `just app` copies it to Contents/Resources/shell-integration
Support/Logo/          the logo (elabrava.svg, the source of the app icon), the flat mark for the README, the concepts
scripts/vt.sh          builds libghostty-vt and packs it as an xcframework
scripts/zig.sh         CI only: Zig from ziglang.org, checked by a pinned SHA-256
scripts/signing.sh     CI only: the signing identity from the secrets, in a keychain of its own
docs/specs/            the rules shared with the Linux app
build/                 not committed: the Ghostty checkout, the xcframework, the app, test configs
```

Keep logic in `ElabravaCore`: its tests run in a second and need no window.

## libghostty-vt

- **It is pinned to one Ghostty commit** in `Support/ghostty.commit`. It parses every byte a program writes, so an update is something to read first: read Ghostty's changes to `include/ghostty/vt/` and run the tests.
- **Zig's own xcframework step runs `xcodebuild`,** which the command line tools do not have. `scripts/vt.sh` builds the static library with `zig build -Demit-lib-vt` and writes the xcframework's `Info.plist` and `module.modulemap` itself. It is arm64 only.
- **The library is not thread safe.** Use a `Terminal` from the main thread only. Its callbacks (`onReply`, `onTitle`, `onNotification`, `onBell`) run inside `write`.
- **A sized struct needs its `size` set** before a `get` (`GhosttyRenderStateColors`, `GhosttyRenderStateCursor`). `GhosttyStyle` has no `size` field.
- **The `GHOSTTY_STYLE_FLAG_*` macros do not reach Swift** (they are casts). `StyleFlag` in `Terminal.swift` names the bits of `style.h` (bold, italic, faint, blink, inverse, invisible, strikethrough, overline, then the underline style in bits 8 to 10); keep it equal to the header when the pin moves.
- **The cell colours come as set, not swapped:** `FG_COLOR` and `BG_COLOR` ignore inverse, so `Cell.colors(on:)` swaps them, and a palette underline colour is looked up in `GhosttyRenderStateColors.palette`.
- **`ghostty_mode_new` reaches Swift** (it is `static inline`); the `GHOSTTY_MODE_*` macros that call it do not. `Terminal` reads a mode with `GHOSTTY_TERMINAL_DATA_MODE`.
- **The scrollback's byte limit is 10,000 bytes by default,** which is one page in practice. `Terminal` sets it to no limit and lets `GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_LINES` (`[terminal] scrollback`) decide; 0 lines sets 0 bytes, which keeps no history.
- **The selection is the terminal's own** (`GHOSTTY_TERMINAL_OPT_SELECTION`): the library tracks its ends, so it stays on its text while output arrives, and the render state gives each row's selected columns. A `GhosttySelection` read back is only valid until the next call that changes the terminal. The library's selection gesture tells a click from a double and a triple click by the event times it is given, and its formatter (unwrap and trim on) gives the text the way Ghostty copies it, in logical order.
- **The gesture and the mouse encoder take pixels; `Terminal` takes `GridLocation`s,** in cells with the fraction, and makes pixels with the integer cell size of the last `resize`. The view's cell is fractional, so a point is turned into cells in the view (`GridGeometry`), never into the library's pixels.
- **A C callback is set with `unsafeBitCast(fn, to: UnsafeRawPointer.self)`**, and the `Terminal` reaches itself through `GHOSTTY_TERMINAL_OPT_USERDATA`.

## Keyboard

- **libghostty-vt's key encoder makes every key's bytes** (`KeyEncoder`, `Terminal.encode`, core): the keyboard, the control socket's `keys` and the wheel's arrows on the alternate screen. A `Terminal` has one `KeyEncoder` (`keys`); do not make a second one. Before each key it reads the terminal's modes (`ghostty_key_encoder_set_from_terminal`): application cursor keys, the keypad, modifyOtherKeys, the kitty protocol. That call puts option-as-alt back to false, so it is set after.
- **A key is its macOS key code** (`KeyPress.keyCode`), and `MacKeyCode.keys` maps it to the library's `GhosttyKey` by its place, so ⌃C works with a Persian input source. The text goes without Control, control characters and the function keys' U+F700–U+F8FF, as key/event.h asks; the event borrows the text, so it is cleared before `encode` returns.
- **The encoder follows fixterms: ⌃[, ⌃I and ⌃M are CSI u even without the kitty protocol.** `Terminal.encode` turns them back into ESC, Tab and Return when the kitty flags are 0, because a shell does not read CSI u. It decides by the key code, not by the bytes: with a Persian input source the key of [ types "ج", and the encoder's CSI u carries that letter.
- **The application keypad needs mode 1035 off too:** with 1035 on (the default), the library keeps the keypad numeric, as xterm does.
- **`TerminalView+Keys.swift`** (UI) runs `interpretKeyEvents` for dead keys and input methods, collects `insertText` while it runs, and draws the marked text at the cursor. The Option key that `keyboard.option_as_alt` names is taken out of the event before AppKit looks up the characters, so Option-B gives "b" and the encoder sends ESC b. A key that ends a composition sends only the committed text, unless AppKit also gave it a command (`doCommand(by:)`, such as insertNewline: for Return after 한 or ´): then the key goes to the encoder too. `keyUp` sends a release only for a key whose press went to the encoder (`pressedKeys`), never for a menu shortcut or a key that only composed text. Focus reports (mode 1004) go on the window's key changes and on the first responder's.

## Right-to-left text

`Bidi.runs` splits a row into left-to-right runs, drawn one grapheme per cell, and right-to-left runs, drawn as one line so that Persian letters join. A right-to-left run keeps its columns; the line is drawn right-aligned to the run's last column, so inside a run the glyphs are mirrored. An icon of the symbols font is neutral, so it stays in the run, but it is not drawn in the line: the line has a space of one cell for it, and the view draws it after the line at its mirrored column (`Bidi.visualStart`) with `drawGlyph`, so it is fitted and centred as outside a run. A place the pointer reaches is mirrored back to the program's column (`Bidi.logicalX`, in `Terminal+Selection`), the selection's highlight is mirrored to where the text shows (`Bidi.visualColumns`), and so is the cursor, which sits on the letter of its cell (`Bidi.visualColumn`, through `Screen.cursorPlace`): the block, the composed text and the input method's window (`firstRect`) all use that place. The mirror assumes one cell per letter, which the Vazir Code matrix gives; a ligature such as لا makes the drawn line a little narrower than the run, so the pointer can be off by a fraction of a cell at the run's left end. Persian digits are neutral, so a number inside Persian text stays in the Persian run. A character the app draws itself (box drawing, blocks, Powerline) counts as left to right: it ends a right-to-left run, so a tmux border between two Persian panes keeps its column and is not drawn by Core Text inside the Persian line. The program's grid never changes: only the drawing does.

## Drawing the cells

- **Box drawing, block elements and the Powerline triangles are drawn by the app,** not the font, so tmux borders and htop meters join between rows and columns. `BoxDrawing` (core) holds each character's shape as data (the arms of U+2500 to U+257F as a table of `.lhd` codes, the blocks in eighths) and lays it out in whole device pixels; its joins follow Ghostty's `box.zig`. `TerminalView+Decorations.swift` only fills and strokes the pieces, scaled by the window's `backingScaleFactor`. The pieces overlap at the joins, so a translucent colour (faint) is applied once to all of them in one transparency layer; filled one by one, every join is darker. A slanted stroke (a curly underline, a chevron, a diagonal) goes on past the cell edge and the clip cuts it: its flat end would leave a notch at the edge.
- **`Decoration` (core) lays out the underline styles, the strikethrough and the overline** in one cell, so that a curly underline keeps its wave over many cells. The overline sits just above the capital letters: at the top of the cell it looked like the underline of the row above.
- **Faint is half opacity, blink is steady, invisible hides the glyph but not its lines.** Under a block cursor the glyph is drawn again in the cell's background colour, clipped to the cursor so that a wide character or an icon that overflows its cell keeps the rest. In a right-to-left run one glyph alone would lose its joined shape, so the whole run's line is drawn again in that colour, clipped to the cursor; `TerminalView.rightToLeftLine` lays the line out for both draws, so the two match to the pixel.

## Fonts

`Typeface` (core) holds the choice as data: the default family, the cascade, the files. `TerminalFonts` (UI) registers the files with `CTFontManagerRegisterFontURLs` in the `.process` scope at launch and makes the four faces, each with a `kCTFontCascadeListAttribute` of Vazir Code, Symbols Nerd Font Mono, then `CTFontCopyDefaultCascadeListForLanguages`. The cell size comes from the main family only.

- **`Bundle.module` looks in `Bundle.main.resourceURL`,** so `just app` copies `Elabrava_ElabravaUI.bundle` into `Contents/Resources`. The accessor that SwiftPM's current build system writes has no fallback to the build folder: without the bundle the app stops with `fatalError`. Inside the bundle the fonts are in `Contents/Resources/Fonts` with the command line tools and in `Fonts` with Xcode, so look them up with `url(forResource:withExtension:subdirectory:)`, never by a path.
- **The Persian family is named `Vazir Code WOL`** (the file without Latin glyphs), not `Vazir Code`.
- **Vazir Code is 0.5 em wide and JetBrains Mono 0.6 em,** so Vazir Code gets a `kCTFontMatrixAttribute` in the cascade that makes a letter one cell wide. A `kCTFontSizeAttribute` in a cascade descriptor is ignored; the matrix is not.
- **Vazir Code has no bold or italic face.** The italic faces' cascade gives it a slant in its matrix (`Typeface.persianMatrix`, c = 0.2); a slant does not change an advance, so `Bidi.fit` is unchanged. Bold is a stroke of the glyph's own colour (`Typeface.boldStroke`, a negative `strokeWidth`) on the characters the bold face lacks and Vazir Code has (`TerminalFonts.strokesBold`). macOS 26 ignores the cascade's matrix, so there italic Persian is upright; the stroke is an attribute of the string and works on both.
- **Symbols Nerd Font Mono is 1 em wide** (about 1.5 cells). The cascade's matrix shrinks it to one cell (`Typeface.symbolScale`), and `TerminalView.drawGlyph` (also for an icon inside a right-to-left run) scales an icon that is still wider than its cells (macOS 26) and centres its em box up and down (`Typeface.symbolPlace`): a matrix's translation is ignored, so the lift is the view's. A cell the terminal marks wide (`Cell.wide`) gives the icon two cells. Only the icons the main family lacks are moved: JetBrains Mono's own Powerline glyphs (U+E0A0 to U+E0B3) are one cell already.

## Font size and translucency

- **⌘+, ⌘− and ⌘0 change one tab's font size** (`FontZoom`, core: 6 to 72 points, one point a step below 16 and two above). `TerminalView+Zoom.swift` makes new faces and a new cell and calls `setFrameSize` with the same size, so the grid, the terminal's pixels and the pty's size follow as after a resize. `Terminal.resize` also tells libghostty-vt when only the cell's pixels change.
- **`[window] opacity` applies to the default background only.** `TerminalView.draw` fills the bounds with the screen's background at that alpha; a cell a program colours and the text are drawn as before. The selection and the block cursor have an alpha of their own, so `coverBackground` (`TerminalView+Glass.swift`) then fills their rectangle with the background at full alpha using `.destinationOver`: only what is not yet opaque gets it, and they look as on an opaque window. A translucent window is not opaque, has a clear `backgroundColor` and sets `ignoresMouseEvents = false` (`TerminalWindow+Glass.swift`): left at its default, a click on a pixel of alpha 0 (`opacity = 0`) goes to the window below; with `blur`, an `NSVisualEffectView` (behind the window, always active) is the content view and the terminal view its subview.
- **The snapshot cannot show the blur:** `cacheDisplay` draws the effect view's material, not what is under the window, so a blurred window shows as opaque in the PNG. Without blur the PNG keeps the background's alpha.

## Tabs

- **Each tab is a `TerminalWindow`** (an `NSWindow`) with one `TerminalView`; all have the same `tabbingIdentifier`, so macOS joins them into native tabs. ⌘T calls `addTabbedWindow(_:ordered:)` on the window in front; ⌘N orders a new window in. The `tabbingMode` is `.automatic`, so ⌘N follows the person's "Prefer tabs when opening documents" setting, as in other Mac apps.
- **The tab bar takes room from the content, not from the window.** The content goes under the transparent title bar (`.fullSizeContentView`), so the view's frame does not change when the tab bar comes or goes; `Terminals` observes `contentLayoutRect` and fits the grid again.
- **⌘⇧] and ⌘⇧[ are the `selectNextTab:` and `selectPreviousTab:` actions,** which `TerminalWindow` overrides with the places from the core's `Tabs`; with these selectors AppKit adds no second pair of items to the Window menu. ⌘1 to ⌘9 are hidden menu items with `allowsKeyEquivalentWhenHidden`; ⌘9 is the last tab.
- **The window's appearance follows the background** (`RGB.isDark`), so the title bar and the tab bar stay dark on Costa Brava in the light macOS appearance too.

## Live config and themes

- **`ConfigState`** (core) holds the settings from the file. At launch a key that is not valid takes its default; a later change with an unreadable line (`ConfigFile.unreadable`) or a key that is not valid is refused whole, so a half-saved file never reaches the windows; a file that is gone (`.missing`, also a dangling link) or holds only white space is refused the same way after launch; the same problem is said once (`again` says it anyway, for the menu and `reload`).
- **`ConfigWatch`** (core) watches the file's folder, the folder of the link's target and the file itself with `DispatchSource` file-system sources, opens them again after each change (an editor's rename leaves the old descriptor on a dead file), and calls back 200 ms after the last event, only when the bytes changed. A folder that is not there yet is watched through the nearest one above it.
- **`Theme`** (core) holds Costa Brava Night (the colours from before, exactly) and Day; `Settings` keeps both (`darkTheme`, `lightTheme`, `[theme]` then `[theme.dark]` over Night, `[theme.light]` over Day; `[theme]` is the dark theme's only, because older templates wrote all of Night's colours there) and `theme`, the one that shows. `Settings(config:)` shows the dark one; `appearance(systemIsDark:)` picks by `[theme] mode`. `ThemeTests` hold Day's contrast (WCAG 2).
- **`LiveConfig`** (UI) joins them with `NSApp.effectiveAppearance` (KVO) and calls `onChange` with the new settings; the app delegate then calls `TerminalWindow.apply` and `TerminalView.apply` (`+Settings.swift`) on every tab, and starts or stops the control socket by `[agent] socket` (the stop waits a turn of the main queue, so a `reload` over the socket gets its answer). `Terminal.apply(_ theme:)` sets the default colours and reads `COLOR_PALETTE_DEFAULT`, so a colour a program set stays.

## Agent control

- **The socket** (`ControlSocket`, core) speaks JSON Lines: one request per line (`{"id":1,"method":"send","params":{"tab":1,"text":"ls\r"}}`), one answer per line with the same `id`, either `result` or `error` with a fixed `code` (`no_such_tab`, `bad_request`, `timeout`). The methods and their parameters are in `Control.swift`; the key names in `Key.swift` (`KeyChord`: `shift+f5`, `ctrl+c`, `alt+b`), which go through the same key encoder as the keyboard, with Alt always as Meta.
- **`Terminals`** (UI) maps a tab id to its window and terminal view and serves the methods on the main queue. `open` adds a tab to the window in front (`frontWindow`: the key window, else the main window, else the frontmost one, because the app is often in the background when an agent calls) and does not select it, so the person's tab stays in view and keeps the keys.
- **`Elabrava ctl`** (`ControlCommand`) and **`Elabrava mcp`** (`MCPServer`) are modes of the app's own binary, chosen in `main` before AppKit starts. `MCPServer` is a pure function from a request line to answer lines with the socket call injected, so its tests need no app. It serves MCP 2026-07-28 (`server/discover`, the version in each request's `_meta`) and the `initialize` versions before it; the spec allows a server for both eras.
- **`open -n` does not pass the caller's environment** to the app, so `MCPServer` passes `ELABRAVA_SOCKET` and the XDG folders with `--env` when it starts Elabrava.
- **`wait` sees the typed command too**: wait for text that only the output has.

## Shell integration

- **zsh gets the app's folder as its ZDOTDIR** (`ShellIntegration.environment`, core), and the person's own ZDOTDIR waits in `ELABRAVA_ZSH_ZDOTDIR`. The integration's `.zshenv` puts it back (or unsets ZDOTDIR) before anything else, so zsh then reads the person's `.zprofile`, `.zshrc` and `.zlogin` itself; the folder needs no copies of them. It is put back in `.zshenv`, not later, because `/etc/zshrc` reads `$ZDOTDIR` for HISTFILE. The hooks go in at the first prompt (`_elabrava_deferred_start`), after the person's theme, and the OSC 133 marks go into PS1 so that a redraw writes them again.
- **libghostty-vt parses OSC 133 and OSC 7 itself:** `GHOSTTY_TERMINAL_OPT_SEMANTIC_PROMPT` gives each step (C with the decoded `cmdline_url`, D with the exit status), `GHOSTTY_TERMINAL_DATA_PWD` the folder as sent (`file://host/path`, which `ShellIntegration.folder(fromReport:)` decodes; it drops a host that is not empty, `localhost` or `gethostname`, as Ghostty does, so the integration sends `$HOST` whole and percent-encoded), and `GHOSTTY_TERMINAL_SCROLL_VIEWPORT_DELTA_PROMPT` moves the viewport by prompts (`Terminal+Shell.swift`). The core parses nothing of its own.
- **`CommandWatch`** (core) times a command from C to D on `systemUptime` and writes the notification's text; `ElabravaApp+ShellIntegration.swift` decides whether the tab is in front (the app active, the window not minimized, the tab the selected one of its group) and logs "a command ended behind" in the category `shell` before it calls the `Notifier`.
- **`ZshIntegrationTests`** run `/bin/zsh` on a pseudo terminal with a synthetic home folder, with and without a ZDOTDIR, and check that the person's four files run in order and that the hooks report.

## Scrolling and selection

- **The control socket reads `Terminal.activeScreen()`,** not the viewport: the library keeps a scrolled viewport where it is while output arrives, so `screen` and `wait` would see old rows. It scrolls to the bottom, renders and puts the viewport back by its scrollbar row.
- **A Shift-click returns the anchor** (the end that stays), and a drag after it selects from that anchor; extending again at each drag event moved the anchor when the pointer crossed it. Shift-Page Up and Down scroll only the primary screen; on the alternate screen they go to the program.
- **The core does the work** (`Terminal+Scroll.swift`, `Terminal+Selection.swift`, the pure `ScrollAccumulator`, `SelectionRange` and `GridGeometry`); `TerminalView+Pointer.swift` only turns events into calls. A wheel goes to a program with mouse tracking through the mouse encoder, to a program on the alternate screen with mode 1007 as arrows through the key encoder, else to the viewport. A move with no button (`mouseMoved`, from a tracking area active in the key window) goes through `Terminal.hover`, which clears the event's button and leaves the choice to the encoder: it writes a motion only in any-event tracking (1003), only when the cell changes (`TRACK_LAST_CELL`; every move with SGR-Pixels), and nothing for a place outside the grid, so the view needs no `mouseExited`.
- **`CGEvent.postToPid` reaches the app with keys but not with the mouse or the wheel** (tried on 2026-12-03, with and without the app active), and a menu key equivalent (⌘A, ⌘C) needs the app active. So the mouse path is tested with `NSEvent`s made in `TerminalViewPointerTests`, and a real run checks the keys, Select All, Copy and the drawing.

## Find

- **The search is libghostty-vt's** (`search.h`), driven by `TerminalSearch` (core, `Terminal+Search.swift`): it covers the history and the screen of the active screen, matches across a row that wrapped, and orders the matches newest first (from the bottom up), which is the order of "3 of 12" and of the control socket's `search`. `ghostty_search_run` runs it to the end; the find bar runs it again 100 ms after output or a resize, once per burst, or four times as long as the last search took when that is longer (`Search.refreshDelay`), so a long history cannot hold the main thread.
- **The library compares ASCII letters in either case and every other byte exactly.** Smart case is ours: a query with an upper-case letter keeps only the matches whose text, read with the formatter (unwrap on, trim off), is the query. So a lower-case "é" does not find "É". One formatter reads every match, into a buffer the size of the query.
- **A match from the library is a snapshot** that the next change of the terminal makes stale, so `TerminalSearch` turns it into `GridPoint`s of the whole screen at once. Next and previous are its own, not `ghostty_search_select_next`, because smart case can drop matches; it scrolls with `GHOSTTY_TERMINAL_SCROLL_VIEWPORT_ROW` (`Search.reveal`).
- **A row of the whole screen counts from the oldest row of the history,** so when a full history drops rows, every row moves up. The library drops them a page at a time: with 20 columns a page holds about 2,284 rows, and a limit under one page drops the whole history at once. `TerminalSearch` keeps a tracked cell (`ghostty_terminal_grid_ref_track`) on the screen's last row to know how far the matches moved until the next refresh, and one on the current match's first cell, so a refresh keeps that match also after a resize rewraps the rows. After a new width it shows no highlights until it refreshes.
- **`FindBar`** (UI) is a subview of the `TerminalView` at its top right (`TerminalView+Find.swift`), not a sheet. It takes every mouse button itself: a click that went up to the terminal view took the keys from the field and reached the program. The view gives the search the cells the bar covers (`SearchCover`), and `Search.reveal` scrolls a match out from under it like a match out of view. The view draws the highlights under the text, mirrored in a right-to-left run with `Bidi.visualColumns`, as the selection. Return, Shift-Return and Escape come to the field's delegate as `insertNewline:` and `cancelOperation:`; ⌘G and ⇧⌘G are Edit menu items that reach the view through the responder chain, off while the bar is closed or has no match. The control socket's `search` with `show` opens the bar without making it first responder.
## Links

- **`Links` (core) finds the links** in rows of `LinkCell`s: an OSC 8 URI the library keeps per cell (`ghostty_grid_ref_hyperlink_uri`, read only on rows whose `GHOSTTY_ROW_DATA_HYPERLINK` is set), else a URL in the text with one of the four schemes. The rows of one logical line (`GHOSTTY_ROW_DATA_WRAP`) are searched as one, so a wrapped URL is one `Link` with a span per row. The spans are in the program's columns; the view mirrors them inside a right-to-left run as it mirrors the selection.
- **`Links.target` is the only gate for a click:** http and https with a host, and mailto, open with `NSWorkspace`; a file with no host, `localhost` or the Mac's own name (`Links.localHosts`, from `gethostname`, which GNU `ls --hyperlink` writes) is shown in the Finder (`activateFileViewerSelecting`), never opened, so an app or a script does not run. Everything else gives nil. A hovered link with no target is not underlined.
- **`TerminalView+Links.swift`** (UI) keeps `LinkState`: the hovered link, the pointer's last place (⌘ can go down with no move, through `flagsChanged`) and the opener, a `LinkOpening` that `TerminalViewLinksTests` swaps for a recorder so no browser opens. A ⌘-click that opens a link swallows its drag and release, also when a program has the mouse. The hover is read again after output and after a wheel scroll.
- **`Terminal.links()` reads the viewport; `activeLinks()` reads the bottom of the screen** for the control socket's `links`, as `screen` does. Both read the rows by their place in the whole screen (`GHOSTTY_POINT_TAG_SCREEN`) and go on past the top and the bottom edge while the line wraps, up to `Links.contextRows` rows, so a URL that wraps off a scrolled viewport is not cut at another host. A URL in the text whose start or end is still not read is dropped; `Links.find` keeps only the spans in the visible rows.

## Folder access

- **A program in a tab reads Desktop, Documents and Downloads with Elabrava's permission** (macOS makes the app the responsible process of its children), so the app's own read of a folder tells what the program gets.
- **`DenialWatch`** (core) finds "Operation not permitted" (EPERM, which TCC gives; EACCES is a file mode and is left alone) in the output, also across two reads, once in ten seconds. **`FolderGuard`** (UI) then reads the three folders away from the main thread, runs `tccutil reset <service> <bundle id>` for each one it cannot read, and reads it again. That read waits until the person answers the dialog (seen in the `tccd` log on 2026-12-03). Each folder is asked again once per launch; the menu item clears that.
- **Read its log** with `/usr/bin/log show --last 5m --info --predicate 'subsystem == "me.parham1995.elabrava"'`; without `--info` the info lines do not show.

## Toolchain traps

- **No Xcode on this machine, only the command line tools.** The app targets macOS 26.
- **A stale `PackageDescription.swiftmodule/*.private.swiftinterface` from Command Line Tools 15.3** made every manifest fail with "reference to member 'v26' cannot be resolved" and then a link error for `Package.__allocating_init`. The fix is to remove the two stale files from `/Library/Developer/CommandLineTools/usr/lib/swift/pm/ManifestAPI/PackageDescription.swiftmodule/` (done on Parham's Mac on 2026-12-03). Without `sudo`, a copy of `ManifestAPI` without them, named in `SWIFTPM_CUSTOM_LIBS_DIR`, works.
- **`UNUserNotificationCenter.current()` aborts outside an app bundle** (`swift run`). `Notifier` checks for a bundle identifier first.
- **This shell has no Screen Recording permission,** so `screencapture -l` fails. To see the drawing, start the app with `ELABRAVA_SNAPSHOT=/path/shot.png`: it writes the window in front, with its title bar and tab bar, to that file two seconds after launch, and again on each `kill -USR1 <pid>`. With the Accessibility permission for the terminal that runs the session, `osascript` and System Events type keys into the window; `keystroke` types only the characters of the current keyboard layout, so send other characters as `printf` escapes. Make the test copy frontmost and check that it is before each `keystroke`: keys go to the frontmost app, and what the person types in another app at that moment goes into the test copy.
- **A release is signed in CI with the same identity:** the secrets `ELABRAVA_SIGNING_P12` and `ELABRAVA_SIGNING_PASSWORD` (from the gopass entries below) go to `scripts/signing.sh`, and the job fails when the app's designated requirement is not that certificate. The `brew` job then moves `Casks/elabrava.rb` in `1995parham/homebrew-tap` with the deploy key in the secret `TAP_DEPLOY_KEY` (gopass `token/github/elabrava-release-tap-deploy-key`).
- **CI installs Zig with `scripts/zig.sh`, not `mlugg/setup-zig`,** which still runs on Node.js 20 (2026-12-03). To move Zig, change the version and the SHA-256 there, from `https://ziglang.org/download/index.json`.
- **Sign with "Elabrava Signing", not ad hoc.** It is a self-signed code-signing certificate (2026-12-03, valid to 2036-11-30) in Parham's login keychain; the PKCS#12 file and its password are in gopass `macos/elabrava-signing` and `macos/elabrava-signing-p12-base64`. The designated requirement is then the bundle id and the certificate's hash, the same for every build, so macOS keeps the folder grants. `security find-identity -p codesigning` shows it as `CSSMERR_TP_NOT_TRUSTED`; `codesign` signs with it all the same, and TCC needs no trust. On another Mac: `security import <p12> -k ~/Library/Keychains/login.keychain-db -T /usr/bin/codesign`.
- **Keep test configs and sockets outside `~/Documents`.** Each new ad-hoc build is a new app to macOS, so a test config in the repository's `build/` made macOS ask for Documents again at every build, with the app's main thread waiting on the read. During such a run the terminal that ran the session lost its own Documents access too, and `tccutil reset SystemPolicyDocumentsFolder <bundle id>` with one more read brought the dialog back.
- **Test the app as a second copy** with `open -n --env XDG_CONFIG_HOME=…` (`just try`), never with the person's own config, and never copy a test build into `/Applications`.

## Not proven yet

- Desktop notifications in the built app (the tests prove only that OSC 9 and OSC 777 reach `onNotification`). A real run on 2026-12-03 showed that a `sleep 12` in a tab that was not selected reaches `Notifier.show` (the log says "a command ended behind after 12.0 s" and "a program asks for a notification"), and macOS refused it with "Notifications are not allowed for this application".
- ⌘T in the folder of the tab in front, and ⌘↑ and ⌘↓ with real keys: `TerminalViewShellTests` sends made `NSEvent`s for the arrows, and a real run showed the folder in `ctl list`, which is what ⌘T reads.
- The macOS permission prompts that the usage descriptions in `Info.plist` allow.
- The find bar's keys in the built app (⌘F, typing, Return, ⇧⌘G, Escape): `TerminalViewFindTests` calls the bar's methods, and sends made events for a click on the bar. A real run (2026-12-03) opened the bar through the control socket's `search` with `show` and showed the highlights of many matches, of a Persian word on its letters, of a match across a wrapped row, and the view scrolled to a match in the history. A second run (2026-12-03) dropped 8,834 rows of a full history while the bar was open, and the current match stayed highlighted on its text.
- The block cursor in the built app: it is drawn only in the key window, and agents must not bring the window to the front, so `TerminalViewCursorTests` draws it into a bitmap with `drawsCursor` set.
- The mouse and the wheel in the built app with real events, mouse motion with no button for any-event tracking (mode 1003) included: the tests send made `NSEvent`s to the view, and a real run only shows that nothing arrives without input.
- ⌘ over a link and ⌘-click with real events, the pointing hand and the tooltip: `TerminalViewLinksTests` sends made `NSEvent`s to the view and records the opener; a real run checks only the socket's `links` and the drawing.
- The theme following a change of the macOS appearance while the app runs: the tests call `appearance(systemIsDark:)` and `TerminalView.apply`, and a real run switched light and dark through `[theme] mode` in the file, but agents must not change the person's appearance.
- Input methods that compose more than one character (Japanese, Chinese, Korean) in the window; dead keys are tried (Option-E then E gives é), and the encoder's modes are tried with `cat -v` and vim.
