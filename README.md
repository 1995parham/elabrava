<p align="center"><img src="Support/Logo/mark.svg" width="160" alt="The Elabrava logo: a prompt and a cursor that rises like the sun out of the sea"></p>

# Elabrava

**Elabrava** is a terminal for macOS that shows Persian and other right-to-left text correctly. Its name joins *Ela*, from Elaheh, with *brava*, from the Costa Brava: in Spanish and Catalan, *brava* means wild and brave.

The terminal engine is [libghostty-vt](https://github.com/ghostty-org/ghostty), Ghostty's parser and screen grid as a library. The app around it is native AppKit, and Core Text draws the text, so Persian letters join and right-to-left words read from the right.

## Status

Version 0.1.0 is a first working terminal: native tabs, the Costa Brava colours, a config file, desktop notifications from programs, and right-to-left runs. It is not ready for daily use yet. Bold, italic, faint, inverse and invisible text, the five underline styles of SGR 4 (with the underline colour of SGR 58), strikethrough and overline are drawn. Box drawing, block elements and the Powerline triangles are drawn by the app to fill their cells, so tmux borders and htop meters have no gaps. The block cursor shows the letter under it in the background colour; in Persian text it sits on the letter of its cell, which keeps its joined shape.

## The plan

- **Tabs only.** Elabrava is for use with tmux, so it has tabs and no splits. The tabs are native macOS window tabs (done).
- **Persian first.** An embedded monospaced font with Persian letters, Vazir Code, so the letters join at the width of the grid (done).
- **Notifications.** OSC 9 and OSC 777 as macOS notifications (done), and a notification when a long command finishes in a tab that is not in front.
- **Permissions that come back.** When a program in a tab cannot read a protected folder (`ls ~/Documents` gives "Operation not permitted"), Elabrava asks macOS again, instead of failing without a word (done). A stable signing identity keeps a permission across updates.
- **Agent friendly.** A local control socket and an MCP server, so an agent such as Claude can open a tab, type in it and read the screen.
- **Fast and colourful.** A glyph cache and a Metal renderer, with a frame budget of 8.3 ms at 120 Hz.

## Tabs

Each terminal is a native macOS tab, and the tab shows the title that the program sets (OSC 0 or OSC 2). The tab bar shows when a window has two tabs or more; **Window › Show Tab Bar** shows it always.

| Key | What it does |
| --- | --- |
| ⌘T | A new tab in the window in front, with the shell in the home folder |
| ⌘N | A new window |
| ⌘W | Close the tab |
| ⇧⌘W | Close the window and all its tabs |
| ⇧⌘] and ⇧⌘[ | The next and the previous tab, round from the last to the first |
| ⌘1 to ⌘8 | That tab |
| ⌘9 | The last tab |

When the last tab of the last window closes, Elabrava quits.

## Configuration

One TOML file, `~/.config/elabrava/config.toml` (or under `$XDG_CONFIG_HOME`). Start one with every setting at its default:

```bash
mkdir -p ~/.config/elabrava
build/Elabrava.app/Contents/MacOS/Elabrava --print-config > ~/.config/elabrava/config.toml
```

A key that is missing takes its default. At launch, a key with a value that is not valid also takes its default, and the app names it in an alert.

The app reads the file again when it changes and applies it to every open window: the font, its size, the padding, the colours, `option_as_alt`, the notifications and the control socket (`[agent] socket = false` closes it at once). The scrollback and the shell apply to new tabs. It watches the file's folder, so an editor that saves by replacing the file works, and a config that is a link into a dotfiles repository works too (it also watches the folder of the link's target). A change with a line or a value that is not valid is not taken at all: the windows keep the settings they have, and a short banner at the top of the window names the lines and the keys, once. A file that goes away or becomes empty while the app runs (a link left dangling by a checkout, a file cut short before it is written again) is not taken either; to go back to every default, leave a comment in the file. **Elabrava › Reload Configuration** (⇧⌘,) reads the file at any time, and says the problem again.

`[theme] mode` is `"system"` (the default), `"light"` or `"dark"`. In `"system"` the colours follow the macOS appearance while the app runs: Costa Brava Night (sand on a night sea) when it is dark and Costa Brava Day (deep sea-blue text on warm sand, with a terracotta cursor) when it is light. `[theme.dark]` and `[theme.light]` set each theme's `background`, `foreground`, `cursor`, `selection` and `palette` (16 colours); a key that is missing keeps the theme's own colour. The same keys in `[theme]` itself, as config files had them before, set the dark theme only, so a config made by an older `--print-config` (which wrote all of Night's colours there) still shows Day when macOS is light. A colour that a program sets (OSC 4, 10, 11) stays when the theme changes.

The app carries its fonts and uses them for its own process only, so nothing needs to be installed. `font.family` is JetBrains Mono by default; an empty value, or a family that is not installed, is also JetBrains Mono. A character the family has no glyph for goes to Vazir Code (Persian and Arabic letters), then to Symbols Nerd Font Mono (the icons of shell prompts), then to macOS's own fallback. Vazir Code has no bold or italic face, so bold Persian is drawn with a stroke of its own colour and italic Persian is slanted. An icon is made small enough for its cell (two cells for a character the terminal makes wide), so it does not cover the next letter, also between Persian words.

`[terminal] scrollback` is the number of lines of output a terminal keeps above the screen (10000; 0 keeps none), and `theme.selection` is the colour over selected text, as `#rrggbbaa` where `aa` is how much it covers.

The left Option key types as Alt (Meta), so Option-B sends ESC b to the shell and Emacs, and the right Option key keeps the characters of the layout, such as the Persian ones. `keyboard.option_as_alt` is `"left"`, `"right"`, `"both"` or `"none"`. Keys follow what the program asks for: application cursor keys (vim, less), modifyOtherKeys and the kitty keyboard protocol. Dead keys and input methods work, and the composed text shows at the cursor, on the cursor's letter in Persian text too.

macOS asks once before a program in Elabrava reads Desktop, Documents or Downloads, and then remembers the answer. When the answer was "no" (or an update of the app made macOS forget a "yes"), a program says "Operation not permitted" and macOS does not ask again. Elabrava finds that text in the output, forgets its own answer for that folder with `tccutil reset`, and reads the folder, so the dialog comes back; run the command again after you allow it. A second "no" in the same launch gives one alert with a way to System Settings. **Elabrava › Ask for Folder Access Again** does the same at any time, and `folders.ask_again = false` turns it off.

## Scrolling and selection

The mouse wheel and the trackpad scroll through the history, and Shift-Page Up and Shift-Page Down move it a screen (on the alternate screen, which has no history, they go to the program); a key you type brings the screen back to the bottom. A drag selects text, a double click a word and a triple click a line, and Shift-click extends the selection. **Edit › Copy** (⌘C) copies it as the program wrote it, so Persian copies in logical order, and **Edit › Select All** (⌘A) selects the history too. The selection stays on its text while output arrives. When a program asks for the mouse (vim, htop, tmux with `mouse on`), the clicks and the wheel go to it, and a program that asks for every motion (any-event tracking, mode 1003) also gets the pointer's moves over the window with the keys, once per cell; hold Option to select all the same. On the alternate screen of a program that did not ask for the mouse (`less`, `man`), the wheel sends the arrow keys. A click on Persian text selects the word you see under the pointer, and the highlight covers the text that ⌘C copies. The control socket's `screen` and `wait` always read the bottom of the screen, also while you read the history.

## Agents

An agent such as Claude Code can open a terminal in Elabrava, type in it and read its screen, with no Accessibility permission and no screenshots.

- **The control socket.** `open` adds a tab to the window in front without selecting it, `list` lists the tabs and `close` closes one; a tab keeps its id while it is open. The running app listens on a Unix socket: `$ELABRAVA_SOCKET`, else `$XDG_STATE_HOME/elabrava/control.sock`, else `~/.local/state/elabrava/control.sock`. Its folder is `0700` and the socket is `0600`. Each shell in Elabrava gets `ELABRAVA_SOCKET` and `ELABRAVA_TAB`. `[agent] socket = false` in the config turns it off, also while the app runs, and `true` turns it on again.
- **`Elabrava ctl`** sends one request and prints the JSON answer: `list`, `open`, `send`, `keys`, `screen`, `wait`, `close` and `reload`, which reads the config file again and answers `bad_config` with the problem when the file has one. A key name has modifiers before it (`ctrl+c`, `alt+b`, `shift+f5`), and a key sends what the keyboard sends in that program. For example, `Elabrava ctl send tab=1 'text="ls\r"'`, `Elabrava ctl keys tab=1 keys=ctrl+c,up` and `Elabrava ctl wait tab=1 text=done timeout_ms=5000`. The exit code is 0 for an answer, 1 for an error answer and 2 when no Elabrava runs.
- **`Elabrava mcp`** is an MCP server over stdio with the tools `elabrava_open`, `elabrava_send`, `elabrava_keys`, `elabrava_screen`, `elabrava_wait`, `elabrava_list` and `elabrava_close`. It speaks MCP 2026-07-28 (`server/discover`) and the older versions with `initialize`. `elabrava_open` starts the app when it does not run.

To add it to Claude Code, run this once, with the path of your copy of the app:

```bash
claude mcp add --scope user elabrava -- /Applications/Elabrava.app/Contents/MacOS/Elabrava mcp
```

WARNING: Any program that runs as your user can connect to the socket and type in your shells. That is the same trust as your own shell has. Set `[agent] socket = false` if you do not want it.

## Install

```bash
brew install --cask 1995parham/tap/elabrava
```

Elabrava needs macOS 26 on Apple silicon. A release is signed with Elabrava's own certificate and is not notarized, so the cask removes the quarantine flag after it installs the app.

## Building

You need the Xcode command line tools, [just](https://github.com/casey/just) and Zig 0.17 (`brew install just zig`).

```bash
just test   # build libghostty-vt once, then run the tests
just app    # build/Elabrava.app
just try    # start a second copy with a test config in build/try
```

`just app` signs with a code-signing identity named "Elabrava Signing" when your keychain has one, and ad hoc when it does not. macOS keeps a folder permission for a signing identity, so with one the permissions stay from build to build; with an ad-hoc signature each build is a new app to macOS, which asks again.

## License

GPL-3.0. libghostty-vt is MIT. The fonts in [`Sources/ElabravaUI/Fonts`](Sources/ElabravaUI/Fonts/README.md) keep their own licenses: [JetBrains Mono](https://github.com/JetBrains/JetBrainsMono) is OFL-1.1, [Vazir Code](https://github.com/rastikerdar/vazir-code-font) is under the Bitstream Vera license with its changes in the public domain, and [Symbols Nerd Font](https://github.com/ryanoasis/nerd-fonts) is MIT.
