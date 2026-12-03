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
Sources/ElabravaCore/  no AppKit: the config file, the settings, the Terminal over libghostty-vt, the Pty, the right-to-left runs, the box drawing and text line shapes
Sources/ElabravaUI/    AppKit: the app delegate, the window, the terminal view, the fonts, the notifier
Sources/ElabravaUI/Fonts/  the fonts the app carries, their licenses, and a README with each version and source
Sources/Elabrava/      main.swift only
Tests/ElabravaCoreTests/  swift-testing
Tests/ElabravaUITests/    swift-testing: the fonts, through Bundle.module
Support/               Info.plist, the pinned Ghostty commit, AppIcon.icns (made by `just icon`)
Support/Logo/          the logo (elabrava.svg, the source of the app icon), the flat mark for the README, the concepts
scripts/vt.sh          builds libghostty-vt and packs it as an xcframework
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
- **A C callback is set with `unsafeBitCast(fn, to: UnsafeRawPointer.self)`**, and the `Terminal` reaches itself through `GHOSTTY_TERMINAL_OPT_USERDATA`.

## Right-to-left text

`Bidi.runs` splits a row into left-to-right runs, drawn one grapheme per cell, and right-to-left runs, drawn as one line so that Persian letters join. A right-to-left run keeps its columns; the line is drawn right-aligned to the run's last column. Persian digits are neutral, so a number inside Persian text stays in the Persian run. A character the app draws itself (box drawing, blocks, Powerline) counts as left to right: it ends a right-to-left run, so a tmux border between two Persian panes keeps its column and is not drawn by Core Text inside the Persian line. The program's grid never changes: only the drawing does.

## Drawing the cells

- **Box drawing, block elements and the Powerline triangles are drawn by the app,** not the font, so tmux borders and htop meters join between rows and columns. `BoxDrawing` (core) holds each character's shape as data (the arms of U+2500 to U+257F as a table of `.lhd` codes, the blocks in eighths) and lays it out in whole device pixels; its joins follow Ghostty's `box.zig`. `TerminalView+Decorations.swift` only fills and strokes the pieces, scaled by the window's `backingScaleFactor`. The pieces overlap at the joins, so a translucent colour (faint) is applied once to all of them in one transparency layer; filled one by one, every join is darker. A slanted stroke (a curly underline, a chevron, a diagonal) goes on past the cell edge and the clip cuts it: its flat end would leave a notch at the edge.
- **`Decoration` (core) lays out the underline styles, the strikethrough and the overline** in one cell, so that a curly underline keeps its wave over many cells. The overline sits just above the capital letters: at the top of the cell it looked like the underline of the row above.
- **Faint is half opacity, blink is steady, invisible hides the glyph but not its lines.** Under a block cursor the glyph is drawn again in the cell's background colour, clipped to the cursor so that a wide character or an icon that overflows its cell keeps the rest, except in a right-to-left run, where one glyph alone would lose its joined shape.

## Fonts

`Typeface` (core) holds the choice as data: the default family, the cascade, the files. `TerminalFonts` (UI) registers the files with `CTFontManagerRegisterFontURLs` in the `.process` scope at launch and makes the four faces, each with a `kCTFontCascadeListAttribute` of Vazir Code, Symbols Nerd Font Mono, then `CTFontCopyDefaultCascadeListForLanguages`. The cell size comes from the main family only.

- **`Bundle.module` looks in `Bundle.main.resourceURL`,** so `just app` copies `Elabrava_ElabravaUI.bundle` into `Contents/Resources`. The accessor that SwiftPM's current build system writes has no fallback to the build folder: without the bundle the app stops with `fatalError`. Inside the bundle the fonts are in `Contents/Resources/Fonts` with the command line tools and in `Fonts` with Xcode, so look them up with `url(forResource:withExtension:subdirectory:)`, never by a path.
- **The Persian family is named `Vazir Code WOL`** (the file without Latin glyphs), not `Vazir Code`.
- **Vazir Code is 0.5 em wide and JetBrains Mono 0.6 em,** so Vazir Code gets a `kCTFontMatrixAttribute` in the cascade that makes a letter one cell wide. A `kCTFontSizeAttribute` in a cascade descriptor is ignored; the matrix is not.
- **Vazir Code has no bold or italic face,** so bold and italic Persian look like regular Persian.
- **Symbols Nerd Font Mono is 1 em wide** (about 1.5 cells), so an icon covers part of the next cell; prompts put a space after an icon.

## Agent control

- **The socket** (`ControlSocket`, core) speaks JSON Lines: one request per line (`{"id":1,"method":"send","params":{"tab":1,"text":"ls\r"}}`), one answer per line with the same `id`, either `result` or `error` with a fixed `code` (`no_such_tab`, `bad_request`, `timeout`). The methods and their parameters are in `Control.swift`; the named keys in `Key.swift`, which `TerminalView` uses too.
- **`Terminals`** (UI) maps a tab id to its terminal view and serves the methods on the main queue. A tab is a window until tabs exist.
- **`Elabrava ctl`** (`ControlCommand`) and **`Elabrava mcp`** (`MCPServer`) are modes of the app's own binary, chosen in `main` before AppKit starts. `MCPServer` is a pure function from a request line to answer lines with the socket call injected, so its tests need no app. It serves MCP 2026-07-28 (`server/discover`, the version in each request's `_meta`) and the `initialize` versions before it; the spec allows a server for both eras.
- **`open -n` does not pass the caller's environment** to the app, so `MCPServer` passes `ELABRAVA_SOCKET` and the XDG folders with `--env` when it starts Elabrava.
- **`wait` sees the typed command too**: wait for text that only the output has.

## Folder access

- **A program in a tab reads Desktop, Documents and Downloads with Elabrava's permission** (macOS makes the app the responsible process of its children), so the app's own read of a folder tells what the program gets.
- **`DenialWatch`** (core) finds "Operation not permitted" (EPERM, which TCC gives; EACCES is a file mode and is left alone) in the output, also across two reads, once in ten seconds. **`FolderGuard`** (UI) then reads the three folders away from the main thread, runs `tccutil reset <service> <bundle id>` for each one it cannot read, and reads it again. That read waits until the person answers the dialog (seen in the `tccd` log on 2026-12-03). Each folder is asked again once per launch; the menu item clears that.
- **Read its log** with `/usr/bin/log show --last 5m --info --predicate 'subsystem == "me.parham1995.elabrava"'`; without `--info` the info lines do not show.

## Toolchain traps

- **No Xcode on this machine, only the command line tools.** The app targets macOS 26.
- **A stale `PackageDescription.swiftmodule/*.private.swiftinterface` from Command Line Tools 15.3** made every manifest fail with "reference to member 'v26' cannot be resolved" and then a link error for `Package.__allocating_init`. The fix is to remove the two stale files from `/Library/Developer/CommandLineTools/usr/lib/swift/pm/ManifestAPI/PackageDescription.swiftmodule/` (done on Parham's Mac on 2026-12-03). Without `sudo`, a copy of `ManifestAPI` without them, named in `SWIFTPM_CUSTOM_LIBS_DIR`, works.
- **`UNUserNotificationCenter.current()` aborts outside an app bundle** (`swift run`). `Notifier` checks for a bundle identifier first.
- **This shell has no Screen Recording permission,** so `screencapture -l` fails. To see the drawing, start the app with `ELABRAVA_SNAPSHOT=/path/shot.png`: it writes the window's view to that file two seconds after launch, and again on each `kill -USR1 <pid>`. With the Accessibility permission for the terminal that runs the session, `osascript` and System Events type keys into the window; `keystroke` types only the characters of the current keyboard layout, so send other characters as `printf` escapes.
- **Sign with "Elabrava Signing", not ad hoc.** It is a self-signed code-signing certificate (2026-12-03, valid to 2036-11-30) in Parham's login keychain; the PKCS#12 file and its password are in gopass `macos/elabrava-signing` and `macos/elabrava-signing-p12-base64`. The designated requirement is then the bundle id and the certificate's hash, the same for every build, so macOS keeps the folder grants. `security find-identity -p codesigning` shows it as `CSSMERR_TP_NOT_TRUSTED`; `codesign` signs with it all the same, and TCC needs no trust. On another Mac: `security import <p12> -k ~/Library/Keychains/login.keychain-db -T /usr/bin/codesign`.
- **Keep test configs and sockets outside `~/Documents`.** Each new ad-hoc build is a new app to macOS, so a test config in the repository's `build/` made macOS ask for Documents again at every build, with the app's main thread waiting on the read. During such a run the terminal that ran the session lost its own Documents access too, and `tccutil reset SystemPolicyDocumentsFolder <bundle id>` with one more read brought the dialog back.
- **Test the app as a second copy** with `open -n --env XDG_CONFIG_HOME=…` (`just try`), never with the person's own config, and never copy a test build into `/Applications`.

## Not proven yet

- Desktop notifications in the built app (the tests prove only that OSC 9 and OSC 777 reach `onNotification`).
- The macOS permission prompts that the usage descriptions in `Info.plist` allow.
- Keys beyond the table in `TerminalView` (application cursor mode, the kitty keyboard protocol); the libghostty-vt key encoder replaces the table next.
