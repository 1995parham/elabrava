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
just app     # build/Elabrava.app, ad-hoc signed
just try     # a second copy of the app with the test config in build/try
just release 0.2.0  # write VERSION, commit, tag v0.2.0, push; CI publishes
```

## Layout

```text
Sources/CPty/          C: forkpty and exec of the shell (Swift cannot promise async-signal safety after fork)
Sources/ElabravaCore/  no AppKit: the config file, the settings, the Terminal over libghostty-vt, the Pty, the right-to-left runs
Sources/ElabravaUI/    AppKit: the app delegate, the window, the terminal view, the fonts, the notifier
Sources/ElabravaUI/Fonts/  the fonts the app carries, their licenses, and a README with each version and source
Sources/Elabrava/      main.swift only
Tests/ElabravaCoreTests/  swift-testing
Tests/ElabravaUITests/    swift-testing: the fonts, through Bundle.module
Support/               Info.plist, the pinned Ghostty commit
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
- **The `GHOSTTY_STYLE_FLAG_*` macros do not reach Swift** (they are casts). `Terminal.cell` reads the bits directly: bold is bit 0, italic bit 1.
- **A C callback is set with `unsafeBitCast(fn, to: UnsafeRawPointer.self)`**, and the `Terminal` reaches itself through `GHOSTTY_TERMINAL_OPT_USERDATA`.

## Right-to-left text

`Bidi.runs` splits a row into left-to-right runs, drawn one grapheme per cell, and right-to-left runs, drawn as one line so that Persian letters join. A right-to-left run keeps its columns; the line is drawn right-aligned to the run's last column. Persian digits are neutral, so a number inside Persian text stays in the Persian run. The program's grid never changes: only the drawing does.

## Fonts

`Typeface` (core) holds the choice as data: the default family, the cascade, the files. `TerminalFonts` (UI) registers the files with `CTFontManagerRegisterFontURLs` in the `.process` scope at launch and makes the four faces, each with a `kCTFontCascadeListAttribute` of Vazir Code, Symbols Nerd Font Mono, then `CTFontCopyDefaultCascadeListForLanguages`. The cell size comes from the main family only.

- **`Bundle.module` looks in `Bundle.main.resourceURL`,** so `just app` copies `Elabrava_ElabravaUI.bundle` into `Contents/Resources`. The accessor that SwiftPM's current build system writes has no fallback to the build folder: without the bundle the app stops with `fatalError`. Inside the bundle the fonts are in `Contents/Resources/Fonts` with the command line tools and in `Fonts` with Xcode, so look them up with `url(forResource:withExtension:subdirectory:)`, never by a path.
- **The Persian family is named `Vazir Code WOL`** (the file without Latin glyphs), not `Vazir Code`.
- **Vazir Code is 0.5 em wide and JetBrains Mono 0.6 em,** so Vazir Code gets a `kCTFontMatrixAttribute` in the cascade that makes a letter one cell wide. A `kCTFontSizeAttribute` in a cascade descriptor is ignored; the matrix is not.
- **Vazir Code has no bold or italic face,** so bold and italic Persian look like regular Persian.
- **Symbols Nerd Font Mono is 1 em wide** (about 1.5 cells), so an icon covers part of the next cell; prompts put a space after an icon.

## Toolchain traps

- **No Xcode on this machine, only the command line tools.** The app targets macOS 26.
- **A stale `PackageDescription.swiftmodule/*.private.swiftinterface` from Command Line Tools 15.3** made every manifest fail with "reference to member 'v26' cannot be resolved" and then a link error for `Package.__allocating_init`. The fix is to remove the two stale files from `/Library/Developer/CommandLineTools/usr/lib/swift/pm/ManifestAPI/PackageDescription.swiftmodule/` (done on Parham's Mac on 2026-12-03). Without `sudo`, a copy of `ManifestAPI` without them, named in `SWIFTPM_CUSTOM_LIBS_DIR`, works.
- **`UNUserNotificationCenter.current()` aborts outside an app bundle** (`swift run`). `Notifier` checks for a bundle identifier first.
- **This shell has no Screen Recording permission,** so `screencapture -l` fails. To see the drawing, start the app with `ELABRAVA_SNAPSHOT=/path/shot.png`: it writes the window's view to that file two seconds after launch, and again on each `kill -USR1 <pid>`. With the Accessibility permission for the terminal that runs the session, `osascript` and System Events type keys into the window; `keystroke` types only the characters of the current keyboard layout, so send other characters as `printf` escapes.
- **Test the app as a second copy** with `open -n --env XDG_CONFIG_HOME=…` (`just try`), never with the person's own config, and never copy a test build into `/Applications`.

## Not proven yet

- Desktop notifications in the built app (the tests prove only that OSC 9 and OSC 777 reach `onNotification`).
- The macOS permission prompts that the usage descriptions in `Info.plist` allow.
- Keys beyond the table in `TerminalView` (application cursor mode, the kitty keyboard protocol); the libghostty-vt key encoder replaces the table next.
