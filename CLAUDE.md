# CLAUDE.md

Guidance for Claude Code in this repository.

## What this is

**Elabrava**: a terminal for macOS in Swift and AppKit, with libghostty-vt (Ghostty's terminal engine as a C library) for the parser and the grid, and Core Text for the text, so Persian and other right-to-left text shows correctly. A Linux front end comes later in its own repository, `1995parham/elabrava-linux` (Rust, GTK 4). The two apps share rules, not code: a rule both keep is written first in [`docs/specs/`](docs/specs/README.md), with the test cases each app must have. A lesson that holds for any desktop app also goes into the `taller` plugin for Claude Code; this file keeps what is about this app.

The repository is **public**. Tests use synthetic text only, never the person's config, shell history or files.

This file holds the rules. The stories behind them (what broke, dated real runs) are in [`docs/history.md`](docs/history.md), and what is not proven in the built app yet is in [`docs/not-proven.md`](docs/not-proven.md): read it before a real run, and move a line out of it when a run proves it. [`docs/manual-check.md`](docs/manual-check.md) holds the steps a person runs by hand before a release.

## Commands: always `just`

```bash
just vt      # build/vt/GhosttyVt.xcframework from the Ghostty commit in Support/ghostty.commit
just test    # swift test (builds libghostty-vt first)
just lint    # swift format lint --strict
just format  # swift format in place
just icon    # Support/AppIcon.icns from Support/Logo/elabrava.svg (needs rsvg-convert)
just app     # build/Elabrava.app, ad-hoc signed
just try     # a second copy of the app with the test config in build/try
just release 0.2.0  # write VERSION, commit, tag v0.2.0, push; CI leaves a draft
just sign 0.2.0     # on Parham's Mac: sign the draft and publish it
```

## Layout

```text
Sources/CPty/          C: forkpty and exec of the shell
Sources/ElabravaCore/  no AppKit: the config, the Terminal over libghostty-vt, and every rule that needs no window
Sources/ElabravaUI/    AppKit: the app delegate, the windows and the views, the panels, the notices
Sources/Elabrava/      main.swift only
Tests/                 swift-testing: ElabravaCoreTests and ElabravaUITests
Support/               Info.plist, the pinned Ghostty commit, the icon, the launch agent, the shell integration, the terminfo entry
integrations/          the status hooks for Claude Code and other coding agents
scripts/               the libghostty-vt build and CI's helpers
docs/                  the architecture, the shared specs, the history, what is not proven, the manual check
```

Keep logic in `ElabravaCore`: its tests run in a second and need no window. The full layout, file by file, is in [`docs/architecture.md`](docs/architecture.md#layout).

## Before you change a part

[`docs/architecture.md`](docs/architecture.md) holds how each part is built and its traps. Read the section of the part you change before you edit it, and update that section in the same commit: [Pty](docs/architecture.md#pty), [Keyboard](docs/architecture.md#keyboard), [Right-to-left text](docs/architecture.md#right-to-left-text), [Drawing the cells](docs/architecture.md#drawing-the-cells), [Fonts](docs/architecture.md#fonts), [Images](docs/architecture.md#images), [Font size and translucency](docs/architecture.md#font-size-and-translucency), [Tabs](docs/architecture.md#tabs), [Broadcast input](docs/architecture.md#broadcast-input), [Live config and themes](docs/architecture.md#live-config-and-themes), [Sessions](docs/architecture.md#sessions), [tmux tabs](docs/architecture.md#tmux-tabs), [Quick terminal](docs/architecture.md#quick-terminal), [Command palette](docs/architecture.md#command-palette), [tmux in a tab](docs/architecture.md#tmux-in-a-tab), [Agent control](docs/architecture.md#agent-control), [Shell integration](docs/architecture.md#shell-integration), [Notifications](docs/architecture.md#notifications), [Progress and the bell](docs/architecture.md#progress-and-the-bell), [Tab colours](docs/architecture.md#tab-colours), [Program status (OSC 7501)](docs/architecture.md#program-status-osc-7501), [Scrolling and selection](docs/architecture.md#scrolling-and-selection), [Scroll indicator](docs/architecture.md#scroll-indicator), [Clipboard](docs/architecture.md#clipboard), [Identity queries](docs/architecture.md#identity-queries), [Find](docs/architecture.md#find), [Links](docs/architecture.md#links), [Hints](docs/architecture.md#hints), [Secure keyboard entry](docs/architecture.md#secure-keyboard-entry), [Passwords](docs/architecture.md#passwords), [Folder access](docs/architecture.md#folder-access), [Drawing speed](docs/architecture.md#drawing-speed).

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

## Toolchain traps

- **No Xcode on this machine, only the command line tools** (27.2, Swift 6.4), and `Package.swift` asks for tools 6.4. The app targets macOS 27. CI pins Xcode 27.2 on the `xcode-27` image so its Swift matches; move both together.
- **A stale `PackageDescription.swiftmodule/*.private.swiftinterface` from Command Line Tools 15.3** makes every manifest fail ("reference to member 'v26' cannot be resolved"). Remove the two stale files from `/Library/Developer/CommandLineTools/usr/lib/swift/pm/ManifestAPI/PackageDescription.swiftmodule/`, or without `sudo` name a copy of `ManifestAPI` without them in `SWIFTPM_CUSTOM_LIBS_DIR`.
- **`UNUserNotificationCenter.current()` aborts outside an app bundle** (`swift run`). `Notifier` checks for a bundle identifier first.
- **This shell has no Screen Recording permission,** so `screencapture -l` fails. Start the app with `ELABRAVA_SNAPSHOT=/path/shot.png`: it writes the window in front, title bar and tab bar included, two seconds after launch and on each `kill -USR1 <pid>`. With a glass panel open (the palette, the find bar) `cacheDisplay` draws only the panel, so `TerminalWindow.snapshot` draws the window without the panels and copies each panel's place from a second drawing with them; the picture has the glass's colour, not its blur. With the Accessibility permission, `osascript` and System Events type keys; `keystroke` types only the current layout's characters, so send others as `printf` escapes. Make the test copy frontmost and check it before each `keystroke`, or the keys go to another app.
- **CI has no signing key.** On a tag it builds the app from source and leaves a draft release with `Elabrava-<version>-unsigned.zip`. `just sign <version>` on Parham's Mac (`scripts/sign.sh`) waits for that zip, checks it against GitHub's digest and the app's version, signs it with the hardened runtime (`scripts/codesign.sh`, never `codesign` by hand: a build signed with the key and without it lets any program act as the app), checks the certificate's SHA-1 in the designated requirement, uploads `Elabrava-<version>.zip` in its place and publishes. The `brew` workflow (`brew.yaml`) starts on the publish and moves `Casks/elabrava.rb` in `1995parham/homebrew-tap` with the deploy key in `TAP_DEPLOY_KEY` (gopass `token/github/elabrava-release-tap-deploy-key`); run it by hand with the tag when it failed.
- **A test on a pty starts no login shell (`login: false`) and waits for a mark with a 30 s deadline, never for a fixed time.** The CI runner is shared and slow at times. Only the zsh, bash and fish integration tests and `argumentsFollowTheProgramsName` start a login shell. A program in a test waits for the test's input (`head -n 1`, not `sleep 1`). Each wait ends with a `#require` on its mark. The speed test takes the median. A timeout in the app ends by the clock, not only by a timer (`holdStarted`). Check a fix under load: the pty suites under `yes > /dev/null` on twice as many processes as cores.
- **CI installs Zig with `scripts/zig.sh`, not `mlugg/setup-zig`.** To move Zig, change the version and the SHA-256 there, from `https://ziglang.org/download/index.json`.
- **Each action in `ci.yaml` is pinned to a full commit SHA,** with its tag in a comment, and each job names its permissions. Dependabot (`.github/dependabot.yml`) moves the pins after a cooldown of seven days. A release waits for `zizmor` (the workflows), `gitleaks` (`scripts/gitleaks.sh`, every commit) and `tested`. `codeql` reads the C of `Sources/CPty` and puts its results in the Security tab; it adds Swift when CodeQL supports Swift 6.4. Before a change to a workflow, run `uvx zizmor .` with `GH_TOKEN` set. The release job uses no cache: its libghostty-vt is built from source.
- **A tag runs no tests.** `test` and `app` run on a push to main and on a pull request, each on a runner of its own. On a tag, `tested` waits for the `test` and `app` jobs of the ci run of the push to main with the same commit, and fails when one of them failed or the run does not exist, so push the commit to main first (`just release` does). The other jobs of that run do not count, so a `codeql` job that gets no macOS runner does not stop a release. When `test` or `app` fails by chance, run the failed jobs again, then the tag's `tested` job.
- **The `test` job restores SwiftPM's `.build` from the last run** and runs `just test -Xswiftc -enable-incremental-file-hashing`: a checkout gives each file a new mtime, and only the file hashing keeps the unchanged files from a new build. A stale build is cleared by a change of the cache key. Zig is installed only when the libghostty-vt cache misses.
- **Sign with "Elabrava Firma 2026", not ad hoc.** It is a self-signed code-signing certificate (RSA 3072, SHA-1 `885bdd29ba3dc58b1c7784bab315b20da5f9612b`, valid to 2036-12-18) in Parham's login keychain; the PKCS#12 and its password are in the 1Password item of the same name, and nowhere else. A new key is made only for a reason (an unknown action SHA in a job that had it, a lost Mac, a leak of the item); `docs/history.md` says why this one replaced "Elabrava Signing". The designated requirement is then the same for every build, so macOS keeps the folder grants. `security find-identity -p codesigning` shows `CSSMERR_TP_NOT_TRUSTED`; `codesign` and TCC do not care. On another Mac: `security import <p12> -k ~/Library/Keychains/login.keychain-db -T /usr/bin/codesign`. macOS's `security import` takes only a PKCS#12 with PBE-SHA1-3DES; OpenSSL 3 and 4 need `-keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1`.
- **Keep test configs and sockets outside `~/Documents`,** or each new ad-hoc build makes macOS ask for Documents again, with the main thread waiting on the read.
- **Test the app as a second copy** with `open -n --env XDG_CONFIG_HOME=…` (`just try`), never with the person's own config, and never copy a test build into `/Applications`.
