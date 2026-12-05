# CLAUDE.md

Guidance for Claude Code in this repository.

## What this is

**Elabrava**: a terminal for macOS in Swift and AppKit, with libghostty-vt (Ghostty's terminal engine as a C library) for the parser and the grid, and Core Text for the text, so Persian and other right-to-left text shows correctly. A Linux front end comes later in its own repository, `1995parham/elabrava-linux` (Rust, GTK 4). The two apps share rules, not code: a rule both keep is written first in [`docs/specs/`](docs/specs/README.md), with the test cases each app must have. A lesson that holds for any desktop app also goes into the `taller` plugin for Claude Code; this file keeps what is about this app.

The repository is **public**. Tests use synthetic text only, never the person's config, shell history or files.

This file holds the rules. The stories behind them (what broke, dated real runs) are in [`docs/history.md`](docs/history.md), and what is not proven in the built app yet is in [`docs/not-proven.md`](docs/not-proven.md): read it before a real run, and move a line out of it when a run proves it.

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
Sources/ElabravaCore/  no AppKit: the config file, the settings, the themes, the config's reload and watch, the Terminal over libghostty-vt (its scrolling, selection, search, links, progress reports, program status, clipboard, images and the answers to identity queries in Terminal+*.swift), the progress, the program status and the bell's rules, the agents view's lines (`Agents`), the clipboard rules, the tabs' order, the Pty, the right-to-left runs, the box drawing and text line shapes, the hotkey parser, the quick terminal's frames, the session and the closed tabs, the command palette's fuzzy match and ranking, the PNG decoder for images, the secure input's decision, the pointer's shapes (OSC 22), what a finger on a touch screen does (`TouchGesture`, `TouchScroll`), the tmux tabs' program, sessions, clients and command (`TmuxTabs`), tmux's prefix bindings and windows for the palette (`TmuxBindings`, `TmuxWindows`), the modes of the pane a tmux client shows (`TmuxPaneModes`), the kitty images of a tmux tab and their store across a restart (`KittyImageLog`, `TmuxImageStore`), tmuxp's layouts (`TmuxLayouts`), ssh's hosts (`SSHHosts`), ⌘T's list of them (`TmuxPicker`) and an ssh tab's connecting again (`Reconnect`)
Sources/ElabravaUI/    AppKit: the app delegate (with the tmux tabs in `ElabravaApp+TmuxTabs`), the making of a tab's view and window (`TerminalFactory`), the live config (LiveConfig), the terminal window (a native tab), the terminal view, the find bar and the palette's glass (`GlassPanel`), the link hover, the fonts, the notifier, the quick terminal's panel and its Carbon hotkey, the progress strip, the bell's flash and the Dock's progress, the agents view and the menu bar's item (`AgentsController`), the session's keeper, the command palette, the images in the terminal view, the touch screen's gestures, the secure keyboard entry's owner, the network and the wake for an ssh tab that waits (`ConnectionWatch`)
Sources/ElabravaUI/Fonts/  the fonts the app carries, their licenses, and a README with each version and source
Sources/Elabrava/      main.swift only
Tests/ElabravaCoreTests/  swift-testing
Tests/ElabravaUITests/    swift-testing: the fonts, through Bundle.module
Support/               Info.plist, the pinned Ghostty commit, AppIcon.icns (made by `just icon`)
Support/shell-integration/zsh/  the zsh integration; `just app` copies it to Contents/Resources/shell-integration
Support/xterm-elabrava.terminfo  the terminfo entry; `just app` compiles it into Contents/Resources/terminfo
Support/shell-integration/remote/elabrava.sh  the script a person sources on a server, for bash and zsh
Support/Logo/          the logo (elabrava.svg, the source of the app icon), the flat mark for the README, the concepts
scripts/vt.sh          builds libghostty-vt and packs it as an xcframework
scripts/zig.sh         CI only: Zig from ziglang.org, checked by a pinned SHA-256
scripts/signing.sh     CI only: the signing identity from the secrets, in a keychain of its own
docs/specs/            the rules shared with the Linux app
docs/history.md        the stories behind the rules here
docs/not-proven.md     what no test or real run has shown yet
build/                 not committed: the Ghostty checkout, the xcframework, the app, test configs
```

Keep logic in `ElabravaCore`: its tests run in a second and need no window.

## libghostty-vt

- **It is pinned to one Ghostty commit** in `Support/ghostty.commit`. It parses every byte a program writes, so read Ghostty's changes to `include/ghostty/vt/` before an update, and run the tests.
- **Zig's own xcframework step runs `xcodebuild`,** which the command line tools do not have. `scripts/vt.sh` builds the static library with `zig build -Demit-lib-vt` and writes the xcframework's `Info.plist` and `module.modulemap` itself. It is arm64 only.
- **The library is not thread safe.** Use a `Terminal` from the main thread only. Its callbacks (`onReply`, `onTitle`, `onNotification`, `onBell`, `onProgress`, `onAgentStatus`, `onCopy`, `onClipboardRead`) run inside `write`.
- **A sized struct needs its `size` set** before a `get` (`GhosttyRenderStateColors`, `GhosttyRenderStateCursor`). `GhosttyStyle` has no `size` field.
- **The `GHOSTTY_STYLE_FLAG_*` macros do not reach Swift** (they are casts). `StyleFlag` in `Terminal.swift` names the bits of `style.h` (bold, italic, faint, blink, inverse, invisible, strikethrough, overline, then the underline style in bits 8 to 10); keep it equal to the header when the pin moves.
- **The cell colours come as set, not swapped:** `FG_COLOR` and `BG_COLOR` ignore inverse, so `Cell.colors(on:)` swaps them, and a palette underline colour is looked up in `GhosttyRenderStateColors.palette`.
- **`ghostty_mode_new` reaches Swift** (it is `static inline`); the `GHOSTTY_MODE_*` macros that call it do not. `Terminal` reads a mode with `GHOSTTY_TERMINAL_DATA_MODE`.
- **The scrollback's byte limit is 10,000 bytes by default,** about one page. `Terminal` sets it to no limit and lets `GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_LINES` (`[terminal] scrollback`) decide; 0 lines sets 0 bytes, which keeps no history.
- **The selection is the terminal's own** (`GHOSTTY_TERMINAL_OPT_SELECTION`): it stays on its text while output arrives, and the render state gives each row's selected columns. A `GhosttySelection` read back is valid only until the next call that changes the terminal. The library's gesture tells a double and a triple click by the event times, and its formatter (unwrap and trim on, `Terminal.formattedText`) gives the text as Ghostty copies it, in logical order.
- **The gesture and the mouse encoder take pixels; `Terminal` takes `GridLocation`s,** in cells with the fraction, and makes pixels with the integer cell size of the last `resize`. The view's cell is fractional, so a point is turned into cells in the view (`GridGeometry`), never into the library's pixels.
- **Size reports come from the library** (`Terminal+Size.swift`): `GHOSTTY_TERMINAL_OPT_SIZE` gives it the grid and the cell of the last `resize`, and it answers XTWINOPS `CSI 14 t`, `16 t`, `18 t`, `19 t` and the first mode 2048 report through `onReply`. The mode 2048 report after a resize is written by `ghostty_terminal_resize` itself. The pty's `ws_xpixel` and `ws_ypixel` are the same pixels from the spawn (`Pty` takes the pixels with the grid).
- **A C callback is set with `unsafeBitCast(fn, to: UnsafeRawPointer.self)`**, and the callback reaches its `Terminal` with `Terminal.from(_:)` (through `GHOSTTY_TERMINAL_OPT_USERDATA`).
- **A tracked grid ref may outlive its terminal:** `terminal_free` detaches every tracked ref, so freeing one later is safe (`CommandLogTests.theLogOutlivesItsTerminal` fails if a new pin breaks this).

## Pty

- **`Pty` writes without blocking:** bytes that do not fit wait in `pending`, in order, and a `DispatchSourceWrite` drains them; closing drops them. EOF closes the sources, and the fd closes only after both cancel handlers ran. `terminate` sends SIGHUP and reaps with a process source, and is safe to call twice and from `deinit`. Sizes are clamped to `UInt16`.
- **A program that cannot run is refused before the spawn** (`access(X_OK)`, a relative path checked against `directory`): `Pty.Failure.notExecutable`, which prints as strerror text. If `execve` still fails, the child writes `elabrava: cannot run <path>` to fd 2 and exits 127.

## Keyboard

- **libghostty-vt's key encoder makes every key's bytes** (`KeyEncoder`, `Terminal.encode`): the keyboard, the control socket's `keys` and the wheel's arrows on the alternate screen. A `Terminal` has one `KeyEncoder` (`keys`); do not make a second one. Before each key it reads the terminal's modes (`ghostty_key_encoder_set_from_terminal`); that call puts option-as-alt back to false, so it is set after.
- **A key is its macOS key code** (`KeyPress.keyCode`), and `MacKeyCode.keys` maps it to the library's `GhosttyKey` by its place, so ⌃C works with a Persian input source. The text goes without Control, control characters and the function keys' U+F700–U+F8FF, as key/event.h asks; the event borrows the text, so it is cleared before `encode` returns.
- **The encoder follows fixterms: ⌃[, ⌃I and ⌃M are CSI u even without the kitty protocol.** `Terminal.encode` turns them back into ESC, Tab and Return when the kitty flags are 0, because a shell does not read CSI u. It decides by the key code, not by the bytes: with a Persian input source the key of [ types "ج".
- **The application keypad needs mode 1035 off too:** with 1035 on (the default), the library keeps the keypad numeric, as xterm does.
- **`TerminalView+Keys.swift`** runs `interpretKeyEvents` for dead keys and input methods, collects `insertText`, and draws the marked text at the cursor. The Option key that `keyboard.option_as_alt` names is taken out of the event before AppKit looks up the characters, so Option-B sends ESC b. A key that ends a composition sends only the committed text, unless AppKit also gave it a command (`doCommand(by:)`, such as insertNewline: for Return after 한): then the key goes to the encoder too. `keyUp` sends a release only for a key whose press went to the encoder (`pressedKeys`). Focus reports (mode 1004) go on the window's key changes and on the first responder's.

## Right-to-left text

`Bidi.runs` splits a row into left-to-right runs, drawn one grapheme per cell, and right-to-left runs, drawn as one line so that Persian letters join. A right-to-left run keeps its columns; the line is drawn right-aligned to the run's last column, so inside a run the glyphs are mirrored. An icon of the symbols font stays in the run but is drawn after the line at its mirrored column (`Bidi.visualStart`) with `drawGlyph`; the line has a one-cell space for it. The pointer is mirrored back to the program's column (`Bidi.logicalX`, in `Terminal+Selection`), the selection's highlight to where the text shows (`Bidi.visualColumns`), and so is the cursor (`Bidi.visualColumn`, through `Screen.cursorPlace`), which the block, the composed text and the input method's window (`firstRect`) all use. The mirror assumes one cell per letter, which the Vazir Code matrix gives; a ligature such as لا can put the pointer off by a fraction of a cell at the run's left end. Persian digits are neutral, so a number inside Persian text stays in the run. A character the app draws itself (box drawing, blocks, Powerline) counts as left to right, so a tmux border between two Persian panes keeps its column. The program's grid never changes: only the drawing does.

## Drawing the cells

- **Box drawing, block elements and the Powerline triangles and half circles (U+E0B0 to U+E0B7) are drawn by the app,** so borders, meters and a status bar's caps join between rows and columns; the half circle is half an ellipse as tall as the cell. `BoxDrawing` (core) holds each shape as data (the arms of U+2500 to U+257F as `.lhd` codes, the blocks in eighths) laid out in whole device pixels; its joins follow Ghostty's `box.zig`. `TerminalView+Decorations.swift` only fills and strokes, scaled by `backingScaleFactor`. A translucent colour (faint) is applied once to all pieces in one transparency layer, or every join is darker. A slanted stroke goes on past the cell edge and the clip cuts it, or its flat end leaves a notch.
- **`Decoration` (core) lays out the underline styles, the strikethrough and the overline** in one cell, so a curly underline keeps its wave over many cells. The overline sits just above the capital letters, not at the cell's top.
- **The cursor** (rules in [`docs/specs/cursor.md`](docs/specs/cursor.md)): its shape, blink and colour come from the render state (`Screen.cursorShape`, `cursorBlinks`, `cursorColor`), so DECSCUSR and OSC 12 decide; `[cursor]` sets `GHOSTTY_TERMINAL_OPT_DEFAULT_CURSOR_STYLE` and `_BLINK`, and `Terminal.write` applies it again whenever the other screen comes to show (`followCursorDefaults`). `CursorShape.pieces` (core) lays out the pieces; `TerminalView+Cursor.swift` draws them, none in a view with no window (so drawing tests see no cursor). The blink runs on a one-shot timer only in the key window and redraws only the cursor's row. `Cell.cursorText(on:cursor:)` picks the letter's colour under a block.
- **Faint is half opacity, blink is steady, invisible hides the glyph but not its lines.** Under a block cursor the glyph is drawn again in the cell's background colour, clipped to the cursor. In a right-to-left run the whole run's line is drawn again, clipped to the cursor, from the same shaped line (`TerminalView.drawRightToLeft`), so the two match to the pixel.

## Fonts

`Typeface` (core) holds the choice as data: the default family, the cascade, the files. `TerminalFonts` (UI) registers the files with `CTFontManagerRegisterFontURLs` (`.process`) at launch and makes the four faces, each with a `kCTFontCascadeListAttribute` of Vazir Code, Symbols Nerd Font Mono, then `CTFontCopyDefaultCascadeListForLanguages`. The cell size comes from the main family only.

- **The app does not use `Bundle.module`; `TerminalFonts.fontsFolder` finds the fonts in `Contents/Resources/Elabrava_ElabravaUI.bundle`,** where `just app` copies the bundle. SwiftPM's generated accessor differs between toolchains and can `fatalError` on another Mac, and a CI check does not see it because the build folder is still there. Inside the bundle the fonts are in `Contents/Resources/Fonts` (command line tools) or `Fonts` (Xcode). `Bundle.module` is only the fallback for `swift test`.
- **Maple Mono is the second main family** (`Typeface.families`), the plain build, not `Maple Mono NF`: Symbols Nerd Font Mono draws the icons. It is 0.6 em wide, as JetBrains Mono, and has its own Powerline glyphs.
- **`font.style` names a face of the main family by its style name** (`TerminalFonts.font(family:style:size:)`, matched on `kCTFontStyleNameAttribute`, else the Regular). The bold and italic faces come from it by symbolic traits. The app carries Maple Mono's Medium and Medium Italic, not JetBrains Mono's.
- **`font.line_height` makes the cell taller, and `TerminalFonts.inset` (half of what it adds) moves every letter down:** the glyph rows, the right-to-left lines, `drawGlyph`, the marked text and the decorations' baseline (`lineMetrics`). A new way of drawing text in a cell must add `inset` too. Box drawing, the cursor, the selection and images fill the whole cell.
- **`font.features` puts `kCTFontFeatureSettingsAttribute` on the four faces and makes a `GlyphShaper`.** `GlyphRow` shapes neighbouring cells of one face and colour once (cached) and puts each glyph at the cell of its letter (`CTRunGetStringIndices`), which keeps the grid. The cursor's cell is a segment of its own. With the list empty there is no shaper. `Typeface.featureSettings` turns `calt`, `liga` and `clig` off unless the list names them, since Core Text turns them on by default.
- **The Persian family is named `Vazir Code WOL`** (the file without Latin glyphs), not `Vazir Code`.
- **Vazir Code is 0.5 em wide and JetBrains Mono 0.6 em,** so Vazir Code gets a `kCTFontMatrixAttribute` in the cascade that makes a letter one cell wide. A `kCTFontSizeAttribute` in a cascade descriptor is ignored; the matrix is not.
- **Vazir Code has no bold or italic face.** Italic is a slant in its matrix (`Typeface.persianMatrix`, c = 0.2); bold is a stroke of the glyph's own colour (`Typeface.boldStroke`) on the characters the bold face lacks (`TerminalFonts.strokesBold`). macOS 27 applies the cascade's matrix, so the italic faces draw Persian slanted and fitted with no face of its own (`TerminalFontsTests`).
- **Symbols Nerd Font Mono is 1 em wide.** The cascade's matrix shrinks it to one cell (`Typeface.symbolScale`; `noIconIsWiderThanItsCell` checks every icon), and `TerminalView.drawGlyph` centres it across its cells and its em box up and down (`Typeface.symbolPlace`): a matrix's translation is ignored. A wide cell (`Cell.wide`) gives the icon two cells. JetBrains Mono's own Powerline glyphs (U+E0A0 to U+E0B3) are not moved.

## Images

- **libghostty-vt does the kitty graphics protocol:** it parses the commands, inflates zlib, keeps the images per screen with a byte limit (`GHOSTTY_TERMINAL_OPT_KITTY_IMAGE_STORAGE_LIMIT`, 10 MB by default, 0 turns it off), answers queries, plays animations when ticked, and places every placement, Unicode placeholders and relative placements included. The app draws.
- **The PNG decoder is the app's** (`PNG`, ImageIO): the library ships none. It reads only a PNG (the signature, the type hint and `CGImageSourceGetType`), so a program cannot reach ImageIO's other readers through `f=100`. It is a process-global `ghostty_sys_set(GHOSTTY_SYS_OPT_DECODE_PNG)`, installed once by `Terminal.installDecoder`. It decodes into the buffer the library's allocator gives, through a premultiplied bitmap context, and makes the alpha straight again.
- **The render state's image list is what to draw** (`Terminal.images()`): read it after `screen()`, again only when `GHOSTTY_RENDER_STATE_DATA_IMAGE_PLACEMENTS_GENERATION` changes; never draw from the storage's placement iterator too. The pixels (`image(for:)`) become a `CGImage` cached by image id and generation. Read them before the terminal changes: a handle is valid only until the next write.
- **The library's pixels are device pixels:** `Terminal.resize` gets the cell in whole device pixels of the display (`TerminalView.pixelCell`, `Terminal.pixels(points:scale:)`), and `ImagePlacement.frame` scales by the ratio to the view's fractional cell. A move to a display of another scale resizes again (`viewDidChangeBackingProperties`).
- **`TerminalView+Images.swift` draws three layers:** below the backgrounds, below the text row by row (clipped to the row), and above the text; each clipped to the grid. A placeholder cell (U+10EEEE) draws no glyph. `tickImages` ticks the animations and asks for one redraw when the next frame is due.
- **The file medium (`t=f`) and the temporary file medium (`t=t`) are off;** inline and shared memory work. The pinned library opens the named path before it checks the folder, with a blocking `open` on the main queue, so a FIFO or a callout tty from a program over ssh would freeze every tab, and a path in `~/Documents` would start a TCC prompt. Turn `t=t` on only when the library checks the path first or opens it with `O_NONBLOCK`.

## Font size and translucency

- **⌘+, ⌘− and ⌘0 change one tab's font size** (`FontZoom`: 6 to 72 points, one point a step below 16 and two above). `TerminalView+Zoom.swift` makes new faces and a new cell and calls `setFrameSize` with the same size, so the grid, the pixels and the pty's size follow.
- **`[window] opacity` applies to the default background only.** The selection and the block cursor have an alpha of their own, so `coverBackground` (`TerminalView+Glass.swift`) fills under them with `.destinationOver`. A translucent window is not opaque, has a clear `backgroundColor` and sets `ignoresMouseEvents = false`, or a click on a pixel of alpha 0 goes to the window below; with `blur`, an `NSVisualEffectView` is the content view and the terminal view its subview. The snapshot cannot show the blur.

## Tabs

- **Each tab is a `TerminalWindow`** with one `TerminalView`; the same `tabbingIdentifier` joins them into native tabs. ⌘T calls `addTabbedWindow(_:ordered:)` on the window in front; ⌘N orders a new window in, and `.automatic` tabbing follows the person's "Prefer tabs" setting. `TerminalFactory` makes each tab's view and window.
- **The tab bar takes room from the content, not from the window** (`.fullSizeContentView`); `Terminals` observes `contentLayoutRect` and fits the grid again. `GridGeometry.grid(width:height:padding:titlebar:)` and `NSWindow.titlebarHeight` give the grid.
- **Window › Move Tab to New Window and Merge All Windows are AppKit's own `moveTabToNewWindow:` and `mergeAllWindows:`** on items of our Window menu, so the command palette lists them (it walks only the items the menu has) and AppKit adds no second pair. AppKit disables the move for a tab alone in its window. A tab keeps its id, its `Terminals` entry and its terminal; only its window's tab group changes.
- **The control socket's `open` with `window: true`** opens the tab with no `beside`, gives it the frame ⌘N gives (`Terminals.cascade`) and orders it just behind the window in front (`Terminals.orderIn`; in front when that window is not on the screen), so the person's window keeps the keys. A test swaps `orderIn` for a recorder: `order(.below:)` relative to a window that is not on the screen shows the new one. `elabrava_open` with only `window` on a newly started app gives the app's first tab, which has a window of its own already.
- **⌘⇧] and ⌘⇧[ are `selectNextTab:` and `selectPreviousTab:`,** which `TerminalWindow` overrides with the core's `Tabs`; with these selectors AppKit adds no second pair to the Window menu. ⌘1 to ⌘9 are hidden items with `allowsKeyEquivalentWhenHidden`; ⌘9 is the last tab.
- **The window's appearance follows the background** (`RGB.isDark`).
- **A view leaves its window cleanly:** `TerminalView.leaveWindow()` removes its observers and stops the autoscroll timer, from `hangUp` and `viewWillMove(toWindow:)`; `viewDidMoveToWindow` starts them again (blur re-parents the view).

## Live config and themes

- **`ConfigState`** (core) holds the settings from the file. At launch a key that is not valid takes its default; a later change with an unreadable line (`ConfigFile.unreadable`: also a key set twice, which reads as missing, and text after a value or a header other than a comment) or a key that is not valid is refused whole; a file that is gone (`.missing`, also a dangling link) or holds only white space is refused the same way after launch; the same problem is said once (`again` says it anyway, for the menu and `reload`).
- **`ConfigWatch`** (core) watches the file's folder, the link target's folder and the file with `DispatchSource` sources, opens them again after each change (an editor's rename leaves the old descriptor on a dead file), and calls back 200 ms after the last event, only when the bytes changed. A folder not there yet is watched through the nearest one above it.
- **`Theme`** (core) holds Costa Brava Night and Day; `Settings` keeps both (`[theme]` then `[theme.dark]` over Night, `[theme.light]` over Day; `[theme]` is the dark theme's only, because older templates wrote Night's colours there) and `theme`, the one that shows, picked by `appearance(systemIsDark:)` and `[theme] mode`. `ThemeTests` hold Day's contrast (WCAG 2).
- **`LiveConfig`** (UI) joins them with `NSApp.effectiveAppearance` (KVO) and calls `onChange`; `ElabravaApp.apply(_:environment:)` then applies the settings to every tab, the control socket (its stop waits a turn of the main queue, so a `reload` over the socket gets its answer), secure input and the quick terminal. `Terminal.apply(_ theme:)` sets the default colours and keeps a colour a program set.
- **Light and dark reports** (`Terminal+ColorScheme.swift`): `Settings.colorScheme` is computed from the theme that shows (dark when its background is). The library answers `CSI ? 996 n` but sends nothing on a change, so `Terminal.apply(_: ColorScheme)` writes the report when mode 2031 is set.

## Sessions

- **`Session`** (core) is the model and the file: the windows back to front, each with its frame, its tabs (folder and title) and the selected place, as JSON with sorted keys in `session.json` of the state folder (`Session.stateFolder`: `ELABRAVA_STATE`, else `XDG_STATE_HOME/elabrava`, else `~/.local/state/elabrava`), written to a temporary file (0600) and renamed, in a 0700 folder. Not NSWindowRestoration, so the Linux app can read it. A folder that is gone becomes the home folder (`FileManager.isFolder(atPath:)`); a frame no screen shows moves to the main screen. `ClosedTabs` is ⇧⌘T's stack of 10.
- **`SessionKeeper`** (UI) reads the `TerminalWindow`s (never the quick terminal) into a `Session` in `applicationWillTerminate`, and opens it again at launch through `Terminals.open(directory:beside:)`, each tab beside the one before. The first tab of each window has `tabbingMode = .disallowed`, so "Prefer tabs: always" does not join two saved windows. `Terminals.onClosing` gives it each closing tab while it is still in its group.
- **SIGTERM quits like ⌘Q,** so `kill` saves the session. The app ignores SIGTERM and SIGUSR1 to catch them, and an ignored signal survives `execve`, so `cpty.c` sets both back to the default in the child. It also closes every descriptor above 2 in the child (from `proc_pidinfo(PROC_PIDLISTFDS)`, its room made before fork), since Foundation's `Pipe` is not close-on-exec.
- **`-ApplePersistenceIgnoreState YES` without `ELABRAVA_STATE` keeps no session,** so a test copy cannot change the person's. `Session.ignoresPersistence` reads only the arguments. A real check sets `ELABRAVA_STATE` to its own folder and quits with `kill <pid>`.

## tmux tabs

- **The rules are in [`docs/specs/tmux-tabs.md`](docs/specs/tmux-tabs.md).** `[tmux] tabs` makes each tab a plain tmux client (`exec tmux new-session -A -s name` through the shell), so the prefix, the status bar and copy mode are tmux's own. The app has no tmux control mode (`tmux -CC`): libghostty-vt drops its DCS, and the screen shows nothing until tmux detaches (`TerminalTests.tmuxControlModeIsDroppedWithNoHarm`).
- **⌘T's list is the command palette's view** (`showPalette` with `placeholder` and `rank`): `TmuxPicker.rank` is `Palette.rank` plus "New Session", and the line ids (`session:`, `layout:`, `host:`, `shell`) say what a line opens (`TmuxPicker.target`, `TmuxOpener`). The commands are tested in `/bin/sh` with fake programs; the ssh test's host shell is a fake too, because a real login shell runs `path_helper`, which could find the person's tmux.
- **A session's tab is found by pid:** `TmuxTabs.clients` maps each client's pid to its session, and a tab's `TerminalView.pid` is its client's, because the shell `exec`s tmux. An ssh tab is remembered in `tmuxHostTabs`. ⌘T and `ctl session` share `showTmuxTab`. tmux is asked off the main thread (`TmuxTabs.ask`), so ⌘T's list, `ctl session` and `ctl status pane=` come when tmux answered. `TmuxTabs.lines`, `sessions` and `clients` give nil for a failure and `[]` for no server; saved images are deleted only when tmux answered.
- **An ssh tab sets `TERM=xterm-256color` itself:** its command runs with `-c`, where the zsh integration's `ssh` function is not loaded.
- **A tab and the session list drop `TMUX` and `TMUX_PANE`** (`TmuxTabs.outside`), or tmux goes to the server of the pane the app was started from. A check from a shell inside tmux must run tmux with `env -u TMUX`: `TMUX_TMPDIR` alone does not move a command off the pane's server.
- **An argument that ends in `;` is escaped** (`TmuxTabs.argument`), or tmux reads it as a command separator.
- **An ssh tab connects again** (`[tmux] reconnect`, item 17 of the spec): `Reconnect` (core) is the state machine, `TerminalView+Reconnect.swift` carries out its actions, `ConnectionWatch` (`NWPathMonitor`, the wake) calls `connectionReturned` on every view. Only a host's tab has a `reconnect.watch`; its end of file asks `Pty.exitStatus` (which reaps, so `terminate` signals no reused pid) before it decides. The command runs again through `startProgram` in the same view: `pty` is nil while the tab waits, and `viewDidMoveToWindow` must not start it then (a tab moved to a new window). The leave of the alternate screen is written only from it: `CSI ? 1049 l` on the primary screen puts the cursor back over the history. Tests use a fake ssh as the view's shell, so no login shell runs.

## Quick terminal

- **`[quick_terminal]` is off by default.** The core holds the hotkey's parser (`Hotkey`: modifiers, then a `Key` name or one US-layout character, which needs ctrl, alt or cmd), the panel's frames (`QuickTerminal.shown` and `hidden`, in AppKit's screen coordinates) and the pointer's screen (`QuickTerminal.screen`).
- **The hotkey is Carbon's `RegisterEventHotKey`** (`GlobalHotkey`): no Accessibility permission, and it fails when another app holds the keys (`ctl quick` says `registered: false`). The handler holds the object unretained, so `unregister` comes first. A reload that changes the hotkey or `enabled` registers it again or gives it back (`QuickTerminalController.apply`, which also gives the panel the new colours; the height and `hide_on_blur` apply at the next show).
- **The panel** (`QuickTerminalPanel`) is borderless and `.nonactivatingPanel`, so the other windows do not come forward. It floats, joins all Spaces and full-screen Spaces, is left out of the Window menu, the Dock's list and ⌘`, and holds one terminal (`tabbingMode = .disallowed`). It is made on the first show through `Terminals.open(make:)`, so it is a tab of the control socket; `frontWindow` skips it. Hiding is `orderOut`; the shell's exit or ⌘W closes it.
- **A test never shows the panel or registers the hotkey,** and neither may a real check on the person's Mac: run the test copy with `enabled = false` and use only `ctl quick action=status`.

## Command palette

- **`Fuzzy` (core) matches** the query's letters in order, one grapheme at a time, folded (case, diacritics, the harakat, the zero-width joiners, the Arabic ي and ك as ی and ک), finding the best place: a letter is worth 16, the text's start 24 more, a word start (after a space, a mark, a ZWNJ, or a camel-case hump) 16 more, a letter right after the last 12 more, and a gap costs 3 plus 1 per skipped letter. `Fuzzy.utf16Ranges` gives the `NSRange`s. `Palette.rank` matches the title, else the keywords (8 less, no highlight) or the detail (16 less), and breaks ties by recent use, then the shorter title.
- **`CommandPalette`** (UI) is a subview of the `TerminalView` at its top middle and a `GlassPanel` (see `FindBar`), not a panel: the window keeps the keys, the snapshot shows it, and closing it gives the first responder back. Its list never takes the keys, and `PaletteTable` runs a click in `mouseDown` with no tracking loop, so a test can send it a made event. Up, Down, ⌃P, ⌃N, Page Up, Page Down, Return and Escape come to the field's delegate as commands. It swallows clicks and the wheel outside its list, `TerminalView.mouseMoved` skips motion over it, and it closes when its window resigns key. `add` joins lines that come later.
- **`CommandPaletteController`** (UI) walks the main menu itself and asks each item's target, found through the responder chain from the terminal view, whether it is enabled: `NSMenu.update` would ask the palette's field. Hidden items, the window list and the palette's own item are left out. An item runs with `NSApp.sendAction` after the palette closed, from the palette's own `onPick`, so each window's palette runs in its window. `PaletteOpening` opens the config file (tests swap it). `PaletteHistory` lives while the app runs, never in the defaults.
- **tmux's bindings are palette lines** (`TmuxBindings`, `CommandPaletteController.tmuxEntries`) when the view's pid is a tmux client's: `list-keys -T prefix -F` with fields parted by U+001F, the prefix from `prefix` (else `prefix2`), and a pick runs `send-keys -K -c <client> <prefix> <key>` (tmux 3.4+). The bindings and windows are asked off the main thread (`tmuxEntries(for:then:)`): the palette opens at once and they join it; `ctl palette` answers after tmux. Every tmux query runs with `-u`: without a UTF-8 locale, which an app from the Dock lacks, tmux writes the separator, Persian or an emoji as `_`.
- **⇧⌘P is free:** no other menu item has it (`CommandPaletteTests` checks); the menu takes it before the terminal view. `ElabravaApp.showCommandPalette` opens the palette over `NSApp.keyWindow`, else the front tab.

## tmux in a tab

- **A tmux tab's images come back after a restart** (`KittyImageLog`, `TmuxImageStore`, `TerminalView.onOutputData`, `replayImages`): only images in placeholder cells, by session, in `images/` of the state folder (0700, files 0600), written on a serial utility queue (`save(waiting: true)` at quit). The replay waits for the output that enters the alternate screen, because images are kept per screen, and goes in with `onReply` unset.
- **The tabs follow tmux by one look every 2 seconds** (`TmuxWatch`, `ElabravaApp.lookAtTmux`): one `list-windows -a`. A new session waits one look before it gets a tab; an empty answer is no look. Everything done to tmux is a tmux command (`select-window`, `select-pane`, `copy-mode`, `send-keys -X search-backward-text`), never keys typed into a client.
- **A tmux tab has no foreground rule for program status:** its group never holds anything but the "shell", so `ForegroundWatch` would drop each record at once (`TerminalView.agentReported` checks `TmuxPaneModes.isTmux`).
- **Secure input in a tmux tab reads the pane's tty** (`TmuxPaneModes`, `TerminalView.promptModes`): only when the tab's pty is raw and its foreground binary is `tmux`. The tty is opened and closed for each read, or the pty outlives the pane. `list-clients` runs off the main thread, at most once a second and one at a time; a read uses the last answer.

## Agent control

- **The socket** (`ControlSocket`, core) speaks JSON Lines: one request per line (`{"id":1,"method":"send","params":{"tab":1,"text":"ls\r"}}`), one answer per line with the same `id`, either `result` or `error` with a fixed `code` (`no_such_tab`, `bad_request`, `timeout`, `bad_config`, `no_such_command`). The methods are in `Control.swift`; the key names in `Key.swift` (`KeyChord`: `shift+f5`, `ctrl+c`, `alt+b`), through the same key encoder, with Alt as Meta.
- **The socket is the user's only:** a folder of another user or one others may write to is refused (so not `/tmp` itself), it is bound under umask 077, and a peer of another user (`getpeereid`) is closed. A connection holds at most 64 waiting requests and 64 MiB of answers, and is not read while more than 1 MiB waits (`ControlServer.Limits`). A `wait` regex is compiled once, at most 1000 characters, and each look gives up after 50 ms (`Control.Pattern.regexBudget`). A status name refuses `:=;`, line breaks and control or format characters but keeps ZWNJ.
- **`Terminals`** (UI) maps a tab id to its window and view and serves the methods on the main queue. `open` adds a tab to the window in front, or a new window with `window` (`frontWindow`: the key window, else the main, else the frontmost) and does not select it, so the person's tab keeps the keys.
- **`Elabrava ctl`** (`ControlCommand`) and **`Elabrava mcp`** (`MCPServer`) are modes of the app's binary, chosen in `main` before AppKit starts. `MCPServer` is a pure function from a request line to answer lines with the socket call injected. It serves MCP 2026-07-28 (`server/discover`, the version in each request's `_meta`) and the `initialize` versions before it.
- **`open -n` does not pass the caller's environment,** so `MCPServer` passes `ELABRAVA_SOCKET` and the XDG folders with `--env`.
- **`wait` sees the typed command too**: wait for text that only the output has.

## Shell integration

The rules are in [`docs/specs/command-output.md`](docs/specs/command-output.md) and [`docs/specs/remote-shell.md`](docs/specs/remote-shell.md).

- **zsh gets the app's folder as its ZDOTDIR** (`ShellIntegration.environment`), and the person's own waits in `ELABRAVA_ZSH_ZDOTDIR`. The integration's `.zshenv` puts it back (or unsets ZDOTDIR) first, not later, because `/etc/zshrc` reads `$ZDOTDIR` for HISTFILE; zsh then reads the person's files itself. The hooks go in at the first prompt (`_elabrava_deferred_start`), after the person's theme, and the OSC 133 marks go into PS1 so a redraw writes them again. The state folder is made under `umask 077`.
- **libghostty-vt parses OSC 133 and OSC 7; the core parses nothing of its own:** `GHOSTTY_TERMINAL_OPT_SEMANTIC_PROMPT` gives each step (C with `cmdline_url`, D with the exit status), `GHOSTTY_TERMINAL_DATA_PWD` the folder as sent (decoded by `ShellIntegration.shellFolder(fromReport:)`), and `GHOSTTY_TERMINAL_SCROLL_VIEWPORT_DELTA_PROMPT` moves by prompts (`Terminal+Shell.swift`).
- **`CommandWatch`** (core) times a command from C to D on `systemUptime`; `ElabravaApp+ShellIntegration.swift` notifies only when the tab is behind (`BellWatch.inFront`, not minimized, the selected tab), with the settings at the command's end.
- **`CommandLog`** (core, `Terminal+Commands.swift`) keeps three tracked cells per command (`ghostty_terminal_grid_ref_track`) and reads the output only when asked, with the formatter. With no history (`scrollback = 0`) the library moves a dropped cell to the top left instead of dropping it, so a cell no longer after its prompt counts as gone. The tracked cells are on the primary screen but the formatter reads the screen that shows. The formatter reads the whole output on the main thread before `lines` cuts it. `TerminalView+CommandOutput.swift` draws the marks and serves the menu items and the socket's `output` and `commands`.
- **A folder on another host is shown, never opened** (`ShellFolder`): `Terminal.folder` is only a folder of this Mac, and ⌘T (`Terminals.folder(of:)`), the session and ⇧⌘T read only it; `shellFolder.shown` goes to `ctl list`, the command log and the palette. `Terminal.folderChanged` drops a `host:` title when a local folder follows; `SessionKeeper.title(of:view:)` saves a server tab with no title.
- **The server script** (`remote/elabrava.sh`) must parse in both bash and zsh (no `() {}` or `always`; zsh-only syntax only inside zsh's branch). bash marks a command from PS0 with `${_elabrava_remote_none[_elabrava_remote_ran=1]-}` (an array subscript is arithmetic) and takes the line from `history 1` only when `HISTCMD` moved. Encode with `printf -v`, never a `$(…)` per byte, and take lengths under `LC_ALL=C` in a `local` of its own. Behind tmux only OSC 7 passes; the rest needs the passthrough, which `elabrava_notify` uses. `RemoteShellScriptTests` run it in zsh, the newest bash and `/bin/bash` 3.2 on a pty.
- **`ZshIntegrationTests`** run `/bin/zsh` on a pty with a synthetic home, with and without a ZDOTDIR.

## Progress and the bell

The rules are in [`docs/specs/progress-and-bell.md`](docs/specs/progress-and-bell.md).

- **libghostty-vt parses OSC 9;4** (`Terminal+Progress.swift`) and clamps the percent; it does not reach `onNotification`. `ProgressWatch` (core) keeps a tab's report; `TerminalView+Progress.swift` runs its timer. `DockProgress` draws the icon with a bar into `NSDockTile.contentView`.
- **The tab shows its state in its title** (`Tabs.title(_:progress:bell:)`), since a native tab has no room for a bar, and in a `ProgressStrip` drawn in `draw(_:)`, not with layers, so the snapshot shows it.
- **`BellWatch.inFront`** is the rule for "in front" everywhere: the window key and not minimized and the app active, or the quick terminal's non-activating panel with the keys.

## Tab colours

The rules are in [`docs/specs/tab-colors.md`](docs/specs/tab-colors.md).

- **`TabColors` (core) reads the rules, matches them and picks the colour** (`TabColors.color`: `ctl color`'s choice, else the first rule, else OSC 6 with `from_programs`). A pattern matches Unicode scalars, not graphemes: a ZWNJ joins its Persian letter into one grapheme. A broken rule is refused with its place and why, appended to the key in `Settings.refused`.
- **`TerminalView+TabColor.swift` gathers the inputs and shows the colour.** `tabColorChanged()` runs on the title, the folder (`Terminal.onFolder`), OSC 133 C and D (an ssh command's host, `SSHHosts.destination(ofCommand:)`), OSC 6, `showsSession`, `choose` and `apply`. The session comes from the app: set when it opens a tmux tab, then from `TmuxTabs.clients` every 2 s, only while a `session` rule exists (`lookAtTabSessions`).
- **The strip is a subview (`TabColorStrip`) at the top under the tab bar; the progress strip goes below it** (`placeProgress` places both). It is not part of `TerminalView.draw`, so the partial redraw is untouched.
- **The tab bar cannot be coloured** (see the vault's trap and 0.4.6), so the title carries the nearest emoji square (`TabColors.mark`), after the lock and before the other marks. A session and a closed tab save the title with `TabColors.withoutMark`.
- **A tmux tab's name is `givenTitle` (`give(title:)`), not `window.title`:** `showTitle` writes the window's title from `baseTitle` (the program's, else the given one), so a mark or a bell keeps the session's name. Never compare `window.title` with a name: it may carry the square.
- **OSC 6 comes through the library's unknown sequence callback** (`Terminal+TabColor.swift`, `GHOSTTY_TERMINAL_OPT_UNKNOWN_SEQUENCE` with a 64-byte limit); the library does not implement it.

## Program status (OSC 7501)

The rules (records, the mark, the notices and their 3-second limit, when records end) are in [`docs/specs/program-status.md`](docs/specs/program-status.md).

- **libghostty-vt parses and checks OSC 7501** (`Terminal+AgentStatus.swift`), decodes `title` and `msg`, and answers `OSC 7501 ; ?` only while the callback is set: `[agent_status] enabled = false` sets it to NULL. RIS clears with no id. The library keeps no records: `AgentStatusWatch` (core) does, and `current` gives the title's mark and the Dock's badge.
- **Program text is cleaned** (`ProgramText.cleaned`: control and Unicode format characters go, except ZWNJ) in status reports, tab titles, OSC 9 and 777 notifications, the command line in a notice and tmux alert titles. `Tabs.title` drops a lock in front of a program's title, so only `SecureInput.title` puts one there; `onTitle` sets the composed title as it is. A notice's title and body go in a first strong isolate (FSI…PDI). The Notifier logs program text as `.private`.
- **A held notice** waits in `status.heldNotice` (a `DispatchWorkItem` until `heldUntil`) and `releaseHeld` sends it. Notices go through `onAgentNotification` (with the record's pane, so `Notifier.onOpen` shows the tab on a click), else `onNotification`; `[notifications] desktop` gates them.
- **A record keeps its tmux pane and the time it took its state.** `ctl status pane=` writes the report with `TerminalView.receiveStatus`, which sets `status.reportingPane` around the write (the callback runs inside it). A pane's records are keyed apart from the tab's own, a `clear` reaches only its pane, and they never follow the tab's foreground group (`programEnded` leaves them, and a pane's report notes no group); they go when tmux no longer lists the pane (`keepPanes`).
- **`AgentsController` (UI) is the one view of all records:** Window › Agents… (⌥⌘A; the palette lists it as a menu item) is the palette's view with `Agents.items`, `ctl agents` gives `Agents.json`, the menu bar's item (`[agent_status] menu_bar`) shows `Agents.summary` and builds its menu in `menuNeedsUpdate`. Panes' windows come from `TmuxPaneSearch.panes`, asked off the main thread only when a record has a pane. A test swaps `showWindow` and `makeMenuBar` for recorders and sets `tmux` to nil: no window comes forward and no item enters the person's menu bar. It refreshes on every `status.onChange` and window close.
- **Without shell integration `ForegroundWatch` (core) ends working and blocked records:** it notes the pty's foreground group (`Pty.foregroundGroup`, `tcgetpgrp` on the master) and calls `programEnded` when the group holds no process but the shell (`ProcessGroup.members`, `proc_listpids` with `PROC_PGRP_ONLY`); `checkForeground` runs after each output chunk, on the secure input poll and on `ctl list`. Each change calls `onChange`, so `ctl wait status=` looks again. The Dock's badge counts again on each window's `willClose` (`ElabravaApp.watchBlocked`).

## Scrolling and selection

- **The control socket reads `Terminal.activeScreen()`,** not the viewport, which stays where it is while output arrives: it scrolls to the bottom, renders and puts the viewport back.
- **A Shift-click returns the anchor,** and a drag after it selects from that anchor. Shift-Page Up and Down scroll only the primary screen.
- **The core does the work** (`Terminal+Scroll.swift`, `Terminal+Selection.swift`, `ScrollAccumulator`, `SelectionRange`, `GridGeometry`); `TerminalView+Pointer.swift` only turns events into calls. A wheel goes to a program with mouse tracking, as arrows to the alternate screen with mode 1007, else to the viewport. A move with no button goes through `Terminal.hover`, which leaves the choice to the encoder (only 1003, only when the cell changes, nothing outside the grid).
- **`CGEvent.postToPid` reaches the app with keys but not with the mouse or the wheel,** and a menu key equivalent needs the app active. Test the mouse with made `NSEvent`s (`TerminalViewPointerTests`).
- **A touch screen (macOS 27) goes through gesture recognizers** (`TerminalView+Touch.swift`; the rules in `TouchGesture` and `TouchScroll`, core): a one-finger pan scrolls through `Terminal.wheel` with the text following the finger, a tap gives the keys and clicks only for a program with the mouse, a double tap selects a word (`Terminal.selectWord`), a long press then a drag selects. Their `buttonMask` is 0, `allowedTouchTypes` is `.direct` (the default on macOS 27) and they delay the mouse events AppKit makes from a finger, so a gesture they take does not also click; the delegate keeps out every other mouse event and the trackpad (`mayBeTouch`) and a touch on a subview (`ownsTouch`). `NSResponder`'s `touchesBegan` is for the trackpad's indirect touches only. AppKit sets a recognizer's state, so `TerminalViewTouchTests` calls the handlers.

## Clipboard

The rules are in [`docs/specs/clipboard.md`](docs/specs/clipboard.md) and [`docs/specs/paste-protection.md`](docs/specs/paste-protection.md).

- **libghostty-vt parses OSC 52** (also OSC 1337 Copy and kitty's OSC 5522) and calls `..._CLIPBOARD_WRITE` and `..._CLIPBOARD_READ` (`Terminal+Clipboard.swift`); `Clipboard` (core) decides. An OSC 52 payload is bounded only by the parser (8 MiB of base64), so the 1 MiB limit is ours.
- **A read must be answered before its callback returns,** or the library answers with an empty clipboard. For `read = "ask"` the terminal replies DENIED with `heldAnswer` set, and `WRITE_PTY` appends the library's empty answer to it instead of calling `onReply`; `Clipboard.ReadRequest(emptyAnswer:)` takes the letter and the terminator from those bytes for the late answer.
- **Installing the read callback enables kitty paste events (mode 5522),** which the app does not use; a follow-up read with `granted` is served whatever `read` says.
- **`TerminalView+Clipboard.swift`** keeps `ClipboardState`: the pasteboard (tests give a named one, never the person's), the asker (an `NSAlert` sheet with `beginSheetModal`, never `runModal`; tests record), and the answer's output.
- **A paste is `Terminal.pasteData`** (`ghostty_paste_encode`; `\r\n` becomes `\n` first). `pastedText(from:)` prefers file URLs, quoted by `PastedFiles`. Paste protection (`PasteProtection`, `pasteChecked`) searches `ESC [201~` in the bytes, since a combining mark after `~` hides it from `String.contains`. Escape on the sheet is caught by `PastePreview.performKeyEquivalent`.
- **tmux 3.8 keeps 2004 on for every pane** but drops the frame for a pane that did not ask, so with a tmux client in the foreground group `TmuxClient` (core) finds its socket from `KERN_PROCARGS2` and asks for `bracket_paste_flag` off the main thread, and checks `client_tty`.
- **A real check saves the person's pasteboard first** and puts it back at the end. Agents must not click the sheet; the snapshot does not show it.

## Identity queries

The rules are in [`docs/specs/identity.md`](docs/specs/identity.md) and [`docs/specs/terminfo.md`](docs/specs/terminfo.md).

- **`Terminal+Identity.swift` answers what the library parses** (`GHOSTTY_TERMINAL_OPT_DEVICE_ATTRIBUTES`, `..._XTVERSION`, `..._TERMINFO_NAME`). Replies go through `WRITE_PTY`, so tests read them with `onReply` (`IdentityTests`). DA1's 52 is read at each query from `clipboard.write`. Other XTGETTCAP keys come from Ghostty's `xterm-ghostty` map inside the library.
- **`Terminal.terminfoName` is both `TERM` (`Pty`) and `TN`:** `xterm-elabrava` when the bundle has the entry (`Terminfo.bundled`), else xterm-256color, which the tests get.
- **`xterm-elabrava` must stay under 4096 bytes compiled** (macOS's ncurses 6.0). `just app` uses `/usr/bin/tic`, which fails above the limit; Homebrew's tic writes a larger entry that only ncurses 6.1+ reads. Add a capability only with a `TerminfoTests` test that writes it (`tput -T xterm-elabrava`) to a `Terminal` and checks its effect. `Pty` sets `TERMINFO` to the bundle's folder, and a person's own `TERMINFO` goes to the front of `TERMINFO_DIRS`.
- **ssh's `TERM` comes from the zsh integration's `ssh` function** (`[shell_integration] ssh_terminfo`, `ELABRAVA_SSH_TERMINFO`, the hosts in `ssh-terminfo` of the state folder). `ssh -G` prints `requesttty false` for `-T` and RequestTTY no.
- **`Terminal.version` is the bundle's version only in the app's own bundle** (`me.parham1995.elabrava`), else "0.0.0", so a test run is the same everywhere. The XTVERSION callback's memory must outlive the call: a `strdup` made once.

## Find

- **The search is libghostty-vt's** (`search.h`), driven by `TerminalSearch` (`Terminal+Search.swift`): the history and the screen, across wrapped rows, newest first. `ghostty_search_run` runs to the end, so the find bar runs it again 100 ms after output or a resize, or four times as long as the last search took (`Search.refreshDelay`).
- **The library compares ASCII letters in either case and other bytes exactly.** Smart case is ours: a query with an upper-case letter keeps only matches whose text (formatter, unwrap on, trim off) is the query.
- **A match is a snapshot** that the next change makes stale, so `TerminalSearch` turns it into `GridPoint`s at once. Next and previous are its own, not `ghostty_search_select_next`, because smart case can drop matches (`Search.reveal` scrolls).
- **A row counts from the oldest row of the history,** so dropped rows (a page at a time) move every row up. `TerminalSearch` tracks a cell on the last row and one on the current match, so a refresh keeps the match after a rewrap.
- **`FindBar`** is a subview at the top right, not a sheet, and takes every mouse button itself, or a click reaches the program. It is a `GlassPanel`, as the command palette is: an `NSGlassEffectView` with `effectIsInteractive`, tinted with the theme's background at 0.6 for the text's contrast, whose `contentView` (`content`) holds the controls; a click on the glass goes up the responder chain to the panel, which drops it. Its `cornerConfiguration` is an override (the property is read-only), `.corners(radius: .containerConcentric(radius))`, and `viewDidChangeEffectiveCornerRadii` gives the glass the largest effective radius, since the glass has one `cornerRadius`. The snapshot does not show the glass, so the tests check its structure, not its look. `SearchCover` gives the search the cells the bar covers. ⌘G and ⇧⌘G are Edit items. The socket's `search` with `show` opens the bar without making it first responder.

## Links

The rules are in [`docs/specs/links.md`](docs/specs/links.md) and [`docs/specs/pointer-shapes.md`](docs/specs/pointer-shapes.md).

- **`Links` (core) finds the links** in rows of `LinkCell`s: an OSC 8 URI (`ghostty_grid_ref_hyperlink_uri`, only on rows with `GHOSTTY_ROW_DATA_HYPERLINK`), else a URL in the text; rows joined by `GHOSTTY_ROW_DATA_WRAP` are one line. `Links.target` is the only gate for a click; a file is shown in the Finder (`activateFileViewerSelecting`), never opened.
- **`TerminalView+Links.swift`** keeps `LinkState`; `LinkOpening` is swapped for a recorder in tests, so no browser opens. `Terminal.links()` reads the viewport and `activeLinks()` the bottom of the screen (the socket's `links`), both past the edges up to `Links.contextRows`.
- **`PointerShape`** (core) maps OSC 22's shape (`GHOSTTY_TERMINAL_DATA_MOUSE_SHAPE`); `NSCursor.shaped` turns it into an `NSCursor`. `TerminalView+PointerShape.swift` shows it only while the window is in front (`BellWatch.inFront`) and the pointer is over the view and none of its subviews, because every native tab gets output and has the same frame. Tests swap `show` and `hide`, so a test never moves or hides the person's pointer. `NSCursor.iBeam` is nil before `NSApplication.shared` exists.

## Secure keyboard entry

The rules are in [`docs/specs/secure-input.md`](docs/specs/secure-input.md).

- **`SecureInput` (core) decides; `Pty.localModes` reads `c_lflag` on the master side.** A tab wants secure input when the menu's choice is on and it has the keys (`SecureKeyboard.keyed`), or at a prompt with `auto_secure_input`.
- **`SecureKeyboard` (UI) is the only caller of `EnableSecureEventInput`.** macOS counts enables, so `SecureInput.update` keeps at most one outstanding; `applicationWillTerminate` calls `stop`. It follows `NSApp.keyWindow` and polls every 0.25 s in the common run-loop modes. A prompt's start or end in the output calls `onPasswordPrompt`; a line sent at a prompt reads the termios again (`SecureInput.checksAfterLine`). `SessionKeeper` saves titles through `SecureInput.withoutLock`.
- **The menu's choice is the config's `[security] secure_input`** at launch and when the file changes that value; it is not in UserDefaults.
- **A test never calls Carbon:** `SecureKeyboardTests` swaps `enable` and `disable`. A real check reads `secure_input` in `ctl list` of a copy behind the person's app (`ioreg -l -w 0 | grep kCGSSessionSecureInputPID` shows the holder).

## Folder access

- **A program in a tab reads Desktop, Documents and Downloads with Elabrava's permission** (the app is its responsible process), so the app's own read tells what the program gets.
- **`DenialWatch`** (core) finds "Operation not permitted" (EPERM; EACCES is left alone) in the output, also across two reads, once in ten seconds. **`FolderGuard`** (UI) reads the three folders off the main thread, runs `tccutil reset <service> <bundle id>` for each it cannot read, and reads it again, which waits for the person's answer. Each folder is asked once per launch; the menu item clears that.
- **Read its log** with `/usr/bin/log show --last 5m --info --predicate 'subsystem == "me.parham1995.elabrava"'`; without `--info` the info lines do not show.

## Drawing speed

- **A frame is 8.3 ms at 120 Hz.** `ELABRAVA_SPEED=1 swift test -c release --filter TerminalViewSpeedTests` prints the time of the screen read, a full frame (200 by 60 coloured cells with Persian and box drawing; about 12 ms) and one row. Measure a change of the drawing before and after.
- **Letters are drawn by row** (`GlyphRow`, `TerminalView+Glyphs.swift`): one `CTFontDrawGlyphs` call per face and colour. Fallbacks, icons, combined graphemes, box drawing and bold Persian keep `drawGlyph`.
- **A right-to-left run is shaped once** (`ShapedLines`, keyed by text and a 32-bit style per cell, cleared on a font change and at 1000 lines). Its baseline is the main face's ascent.
- **Output redraws only the rows it changed** (`TerminalView+Redraw.swift`): `Terminal.changedRows()` reads the dirty rows without consuming them, and the view marks them and the cursor's rows with half a cell more above and below; `draw(_:)` skips rows away from the dirty area. A scroll, a resize or an image redraws all. `TerminalViewRedrawTests` checks that a partial redraw equals a full one.

## Toolchain traps

- **No Xcode on this machine, only the command line tools** (27.2, Swift 6.4), and `Package.swift` asks for tools 6.4. The app targets macOS 27. CI pins Xcode 27.2 on the `xcode-27` image so its Swift matches; move both together.
- **A stale `PackageDescription.swiftmodule/*.private.swiftinterface` from Command Line Tools 15.3** makes every manifest fail ("reference to member 'v26' cannot be resolved"). Remove the two stale files from `/Library/Developer/CommandLineTools/usr/lib/swift/pm/ManifestAPI/PackageDescription.swiftmodule/`, or without `sudo` name a copy of `ManifestAPI` without them in `SWIFTPM_CUSTOM_LIBS_DIR`.
- **`UNUserNotificationCenter.current()` aborts outside an app bundle** (`swift run`). `Notifier` checks for a bundle identifier first.
- **This shell has no Screen Recording permission,** so `screencapture -l` fails. Start the app with `ELABRAVA_SNAPSHOT=/path/shot.png`: it writes the window in front, title bar and tab bar included, two seconds after launch and on each `kill -USR1 <pid>`. With the Accessibility permission, `osascript` and System Events type keys; `keystroke` types only the current layout's characters, so send others as `printf` escapes. Make the test copy frontmost and check it before each `keystroke`, or the keys go to another app.
- **A release is signed in CI with the same identity:** the secrets `ELABRAVA_SIGNING_P12` and `ELABRAVA_SIGNING_PASSWORD` go to `scripts/signing.sh`, and the job fails when the designated requirement is not that certificate. The `brew` job moves `Casks/elabrava.rb` in `1995parham/homebrew-tap` with the deploy key in `TAP_DEPLOY_KEY` (gopass `token/github/elabrava-release-tap-deploy-key`).
- **A test on a pty starts no login shell (`login: false`) and waits for a mark with a 30 s deadline, never for a fixed time.** The CI runner is shared and slow at times. Only the zsh integration tests and `argumentsFollowTheProgramsName` start a login shell. A program in a test waits for the test's input (`head -n 1`, not `sleep 1`). Each wait ends with a `#require` on its mark. The speed test takes the median. A timeout in the app ends by the clock, not only by a timer (`holdStarted`). Check a fix under load: the pty suites under `yes > /dev/null` on twice as many processes as cores.
- **CI installs Zig with `scripts/zig.sh`, not `mlugg/setup-zig`.** To move Zig, change the version and the SHA-256 there, from `https://ziglang.org/download/index.json`.
- **Sign with "Elabrava Signing", not ad hoc.** It is a self-signed code-signing certificate (valid to 2036-11-30) in Parham's login keychain; the PKCS#12 and its password are in gopass `macos/elabrava-signing` and `macos/elabrava-signing-p12-base64`. The designated requirement is then the same for every build, so macOS keeps the folder grants. `security find-identity -p codesigning` shows `CSSMERR_TP_NOT_TRUSTED`; `codesign` and TCC do not care. On another Mac: `security import <p12> -k ~/Library/Keychains/login.keychain-db -T /usr/bin/codesign`.
- **Keep test configs and sockets outside `~/Documents`,** or each new ad-hoc build makes macOS ask for Documents again, with the main thread waiting on the read.
- **Test the app as a second copy** with `open -n --env XDG_CONFIG_HOME=…` (`just try`), never with the person's own config, and never copy a test build into `/Applications`.
