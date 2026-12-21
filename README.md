<p align="center"><img src="Support/Logo/mark.svg" width="160" alt="The Elabrava logo: a prompt and a cursor that rises like the sun out of the sea"></p>

# Elabrava

[![Release](https://img.shields.io/github/v/release/1995parham/elabrava?sort=semver)](https://github.com/1995parham/elabrava/releases/latest)
[![CI](https://github.com/1995parham/elabrava/actions/workflows/ci.yaml/badge.svg?branch=main)](https://github.com/1995parham/elabrava/actions/workflows/ci.yaml)
[![macOS 27](https://img.shields.io/badge/macOS-27-black?logo=apple)](#install)
[![License: GPL-3.0](https://img.shields.io/github/license/1995parham/elabrava)](LICENSE)

**Elabrava** is a terminal for macOS that shows Persian and other right-to-left text correctly. Its name joins *Ela*, from Elaheh, with *brava*, from the Costa Brava: in Spanish and Catalan, *brava* means wild and brave.

The terminal engine is [libghostty-vt](https://github.com/ghostty-org/ghostty), Ghostty's parser and screen grid as a library. The app around it is native AppKit, and Core Text draws the text, so Persian letters join and right-to-left words read from the right.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/images/elabrava-light.png">
  <img alt="Elabrava with three coloured tabs, a blocked agent's hand in the first, and a tmux session whose panes show Persian text, a git log and a table of services" src="docs/images/elabrava-dark.png">
</picture>

## Status

Elabrava is in daily use; the badge above gives the latest release, and [the releases](https://github.com/1995parham/elabrava/releases) say what each one changed. It has native tabs, the Costa Brava colours in a dark and a light theme, a config file that applies live, right-to-left runs, desktop notifications, zsh shell integration, find, links, font zoom, a quick terminal, the clipboard over OSC 52, progress reports and the bell, command output for agents, session restore, a command palette, images with the kitty graphics protocol, flags and other emoji sequences, synchronized output, the program status of AI agents (OSC 7501), pointer shapes (OSC 22), light and dark reports (mode 2031), size reports (mode 2048), answers to identity queries (DA1, XTVERSION, XTGETTCAP) and Secure Keyboard Entry. Bold, italic, faint, inverse and invisible text, the five underline styles of SGR 4 (with the underline colour of SGR 58), strikethrough and overline are drawn. Box drawing, block elements and the Powerline triangles and half circles are drawn by the app to fill their cells, so tmux borders, htop meters and the caps of a status bar have no gaps, also with a taller `line_height`. The cursor is a block, a bar or an underline, as the config or the program sets it, and it blinks; the block shows the letter under it in the background colour, and in Persian text the cursor sits on the letter of its cell, which keeps its joined shape.

## The plan

- **Tabs only.** Elabrava is for use with tmux, so it has tabs and no splits. The tabs are native macOS window tabs (done).
- **Persian first.** An embedded monospaced font with Persian letters, Vazir Code, so the letters join at the width of the grid (done).
- **Notifications.** OSC 9 and OSC 777 as macOS notifications (done), and a notification when a long command finishes in a tab that is not in front (done, for zsh, bash and fish), a banner when macOS refuses them and a command of your own for every notice (done).
- **Permissions that come back.** When a program in a tab cannot read a protected folder (`ls ~/Documents` gives "Operation not permitted"), Elabrava asks macOS again, instead of failing without a word (done). A stable signing identity keeps a permission across updates.
- **Agent friendly.** A local control socket and an MCP server, so an agent such as Claude can open a tab, type in it and read the screen (done).
- **Fast and colourful.** Core Text on the CPU, with a frame budget of 8.3 ms at 120 Hz: only the rows that changed are drawn again, and letters are drawn a row at a time (done). A Metal renderer waits until a measurement shows the need.

## Tabs

Each terminal is a native macOS tab, and the tab shows the title that the program sets (OSC 0 or OSC 2). The tab bar shows when a window has two tabs or more; **Window › Show Tab Bar** shows it always. **Window › Move Tab to New Window** takes the tab in front out into a window of its own, and **Window › Merge All Windows** puts every window's tabs into the window in front; the tab bar's drag does both too.

| Key | What it does |
| --- | --- |
| ⌘T | A new tab in the window in front, with the shell in the folder of the tab in front (the home folder when its shell did not report one) |
| ⌘N | A new window (also the button at the right end of the title bar) |
| ⌘W | Close the tab |
| ⇧⌘W | Close the window and all its tabs |
| ⇧⌘T | Reopen the tab closed last, in its folder and in its window when that window is still open (up to the last 10 tabs) |
| ⇧⌘] and ⇧⌘[, or ⌘→ and ⌘← | The next and the previous tab, round from the last to the first |
| ⌘1 to ⌘8 | That tab |
| ⌘9 | The last tab |
| ⌘↑ and ⌘↓ | The previous and the next prompt in the history (with the shell integration) |

When the last tab of the last window closes, Elabrava quits, unless the quick terminal is on.

### Broadcast input

**Window › Broadcast Input** (⌥⌘I) sends what you type in a window's tab to every tab of that window, for example the same command to several ssh hosts. Each tab gets the keys as its own program asked for them, so an arrow works in a shell and in vim at the same time. A paste or a drop goes to every tab too; when paste protection would ask, it asks once, as for a program without bracketed paste, and your answer goes for all tabs. Every tab of the broadcast shows 📡 in its title, and `Elabrava ctl list` gives `broadcast: true` for it. A new tab in the window joins the broadcast, a tab you move to another window leaves it, and it ends when you choose the menu item again or close the window. The mouse, the wheel and the control socket's `send` and `keys` go to one tab only, and the quick terminal is never part of a broadcast.

A tab that asks for a password (sudo, ssh, `read -s`: the terminal's echo is off) gets no broadcast keys, and while the tab you type in asks for one, nothing goes to the other tabs. So a password you type for one host never reaches another.

## Tab colours

Give tabs a colour by rules, so you tell them apart at a glance: production hosts red, your `Main` tmux session orange, a work folder blue.

![Three tabs in red, blue and orange; the first tab's icon is a hand, because its agent waits for permission, and the second's icon shows that its agent works](docs/images/tab-colors.png)

```toml
[tab_colors]
rules = ["host:prod-* #e5484d", "session:Main #fd9720", "folder:~/work/** blue", "title:*vim* magenta"]
style = "both"
from_programs = true
```

Each rule is `"kind:pattern colour"`, and the first rule that matches a tab gives its colour. The kinds:

- **`host`**: the ssh host the tab is on. That is the host of an ssh tab of ⌘T's tmux list, the host a shell on a server reports with its folder ([On a server](#on-a-server)), and the host of an `ssh` command that runs in the tab (with the shell integration), without the user: `ssh deploy@prod-1` is `prod-1`. The colour goes when ssh ends.
- **`session`**: the tmux session of a [tmux tab](#tmux-tabs). Elabrava asks tmux every 2 seconds, so a client that switches sessions changes colour too.
- **`folder`**: the shell's folder on this Mac.
- **`title`**: the tab's title.

In a pattern `*` is any text and `?` one character, and case is ignored. In a folder, `*` stays in one folder's name, `**` crosses folders, `~` is your home, and `~/work/**` is `~/work` and every folder in it. A colour is `#rgb`, `#rrggbb`, or a colour of the theme: `black`, `red`, `green`, `yellow`, `blue`, `magenta`, `cyan`, `white`, or `bright-red` and so on, which follow light and dark. The list stays on one line; a rule that cannot be read is named in the banner with what is wrong ("rule 2, "hots:prod red": the kind is host, session, folder or title").

`style` says where the colour shows: `"strip"`, a thin line along the top of the terminal under the tab bar (a program's progress bar goes below it); `"title"`, a coloured square (🟥 🟧 🟨 🟩 🟦 🟪 🟫 ⬛ ⬜, the nearest to the colour) before the tab's title, which the tab bar shows, also in full screen; or `"both"`, the default. macOS has no way to colour a native tab itself, so the square stands in for it. A program can colour its own tab with iTerm2's OSC 6 (`printf '\e]6;1;bg;red;brightness;229\a'`, then `green` and `blue`; `printf '\e]6;1;bg;*;default\a'` takes it away) when no rule colours it; `from_programs = false` turns that off. `Elabrava ctl color tab=1 color=#e5484d` colours a tab over the rules until `Elabrava ctl color tab=1 color=` gives it back to them. The rules are in [`docs/specs/tab-colors.md`](docs/specs/tab-colors.md).

Each tab also has an icon at the right end of its tab in the tab bar, as ⌘T's list shows the same thing: a host, a tmux session or a shell, chosen by `[tmux] picker`'s rules, in the tab's colour. The icon shows the state of an agent in the tab too (a red hand, question mark or key while it waits for you, a triangle when it failed, a green check when it is done, a pulse while it works) and a program's progress as a ring. While the tab bar shows, the title leaves the colour's square, the agent's mark and the percent to the icon; a tab alone in its window has no tab bar, so its title keeps them. The icon of a tab behind the selected one is dimmed. An ssh tab that lost its connection shows a red sign, and a turning arrow while it connects again. A small badge counts the agents that wait for you when more than one does, or is a dot: red when the last command failed, and in the text colour when output came to a tab behind (a status bar's clock does not count). Hold the pointer on a tab to read all of this in words. While an agent asks for a permission, click its icon for Allow, Always Allow and Deny, as on its notice. The Window menu and the agents' menu in the menu bar show the same icons. `icons = false` turns them all off.

## Sessions

When Elabrava quits (⌘Q, a logout, a restart for an update, or `kill`), it saves its windows: where each window is, its tabs in order, each tab's folder and title, and the selected tab. At the next launch it opens them again. Each tab gets a **new shell** in its folder: the programs that ran and their output are not kept. A tab gets its folder from the shell integration (or any shell that reports OSC 7); a folder that is gone, or a tab whose shell reported none, opens in the home folder. A window that was on a screen that is not there now opens in the middle of the main screen. The quick terminal is not saved. `[session] restore = false` turns this off and removes the saved session.

The session is a JSON file, `session.json`, in Elabrava's state folder: `$ELABRAVA_STATE`, else `$XDG_STATE_HOME/elabrava`, else `~/.local/state/elabrava`. Only you can read it: the file is `0600`, and a state folder that Elabrava makes is `0700`. A copy started with `-ApplePersistenceIgnoreState YES` on its command line (as `just try` does) reads and writes no session unless `ELABRAVA_STATE` names a folder for it, so a test copy never changes your own; the same key set in the global defaults (`defaults write -g`) does not count.

## tmux tabs

With `[tmux] tabs = true`, each tab is a tmux client of one session, and tmux is as in any terminal: your prefix key, status bar, copy mode, menus and popups all work. At launch Elabrava opens a tab for each session of tmux's default server, in place of the saved session, and selects the tab of `[tmux] session` (`"Main"` by default). When no session runs, it makes that one. ⌘T opens a list, as the command palette does, with the running sessions, your [tmuxp](https://github.com/tmux-python/tmuxp) layouts and the hosts of `~/.ssh/config` (and the files it includes). Type to find one, then press Return:

- **A session** is attached. A name that no session has gives "New Session", which makes it.
- **A tmuxp layout** (from `$TMUXP_CONFIGDIR`, `~/.config/tmuxp` or `~/.tmuxp`, as tmuxp looks) is loaded with `tmuxp load -d` when its session does not run, and then attached, so the tab is that session's.
- **An ssh host** gets `ssh -t`, and on the host its login shell runs `tmux new-session -A -s` with `[tmux] session`; a host without tmux gives its login shell. The server gets `TERM=xterm-256color`. Your prefix key then goes to the tmux on the host.
- **Shell Tab** opens a plain shell.

Below the list, a preview shows what the selected line opens: the last lines of a session's current pane, a layout's windows and their commands, or a host's lines in `~/.ssh/config` (`HostName`, `User`, `ProxyJump`…); Elabrava never connects to the host for it.

A session or a host that has a tab already is shown in that tab; no second tab opens for it. `Elabrava ctl session name=Main` (or `layout=avee`, `host=death-star`) does the same from a script, such as a key binding of tmux.

`[tmux] layout` names a tmuxp layout (its file's name without `.yaml`) that makes the session at launch when no session runs, so `layout = "main"` gives the windows of `main.yaml` after a reboot, not an empty session. A layout named after the Mac's host name (`hostname -s`), in tmuxp's folder or in its `hosts` folder (`~/.config/tmuxp/hosts/<host>.yaml`), wins over it, so one dotfiles repository can hold a layout for each computer; ⌘T lists it first, marked "this Mac". `host_layout = false` turns this off.

Each line of ⌘T has an icon and a colour: its kind's own, the colour of its tab from `[tab_colors]`, or yours from `[tmux] picker`. A rule is `kind:pattern icon` with a colour after it or not, and the icon is an emoji, an SF Symbol's name or the path of an image, such as a project's logo:

```toml
[tmux]
picker = ["layout:main house.fill", "host:prod-* server.rack red", "session:hatchup* ~/Pictures/hatchup.png"]
```

Closing a tab detaches; the session goes on. A detach (prefix d) closes the tab.

The tmux server runs under Elabrava's own launch agent (it shows in System Settings › General › Login Items), not under the tab that started it. macOS gives the programs in tmux the Documents, Desktop and Downloads access of the app that started the server, and when that app quits or is upgraded the programs can lose it with no dialog; the agent stays and keeps Elabrava's access. A server that ran before the agent keeps going until it ends (`tmux kill-server`), and the next tab starts the agent's; a banner at launch says so. It applies while Elabrava uses tmux (`[tmux] tabs` or a scratch pad session); if you turn Elabrava off in Login Items, a banner says that too. `[tmux] launch_agent = false` turns it off.

When an ssh tab loses its connection (a new Wi-Fi, a sleep, a server restart), ssh ends with its own error (exit 255), but the tab stays: tmux on the host keeps your session, and connecting again brings it all back. The tab shows a dim line of Elabrava's, "[Elabrava] Connection to web1 lost (exit 255). Return: connect again · Escape or ⌘W: close", and ⚠︎ before its title. Return runs the same ssh again in the same tab, below its history; Escape closes it; other keys go nowhere. With `[tmux] reconnect = "auto"`, Elabrava connects again by itself (↻ in the title, with a countdown): at once when the network comes back or the Mac wakes, else after 2, 5, 10 and 30 seconds and then every minute, for 30 minutes, after which it waits for Return. `"off"` closes the tab, as before. Any other end of ssh (you typed `exit`, or detached) closes the tab. `Elabrava ctl list` gives the tab's `connection` (`connected`, `lost` or `reconnecting`).

Your ssh agent keeps working in tmux (`[tmux] ssh_agent = true`, the default). tmux takes `SSH_AUTH_SOCK` from each client that attaches, so an ssh login into your Mac with no agent used to leave the panes made after it without one; Elabrava takes `SSH_AUTH_SOCK` out of tmux's `update-environment` on its own server and gives the server its agent. On a host, when your ssh config forwards the agent (`ForwardAgent yes`; Elabrava never forwards it by itself), each connection of an ssh tab, also after a reconnect, points `~/.ssh/elabrava/agent-<session>.sock` on the host at the new forwarded agent and gives the session that path, so `git push` in an old pane still works after the connection came back. A session whose `SSH_AUTH_SOCK` you set to something else (such as ssh-agent-switcher) is left alone. A shell that started earlier, with the shell integration or the server script, takes tmux's agent again at its next prompt; it runs tmux only when its own agent is gone. `ssh_agent = false` changes nothing.

The command palette (⇧⌘P) lists every window of every session as "Main: 2 nvim", with the folder of its active pane: picking one shows that session's tab and makes the window its current one. A password prompt in a tmux pane (sudo, ssh, gopass) turns on Secure Keyboard Entry and the 🔒 as in a plain tab, also in a shell that ran `tmux attach`. Images that a program shows with Unicode placeholder cells (`chafa` and `icat` in tmux) come back when Elabrava restarts: tmux keeps the cells, and Elabrava keeps each session's images (up to 32 MiB) in its state folder and gives them to the session's new tab.

The tabs follow tmux. A session that a script or another terminal makes while Elabrava runs, and that no client shows, gets a tab behind the one in front (`[tmux] follow = false` turns this off). When a window's bell rings, or with tmux's `monitor-activity` or `monitor-silence` on, when it has output or goes silent, a notification names it ("Main: 2 nvim") while its session's tab is not in front (`[tmux] notify = false` turns this off); tmux itself sends the client a bell, so the tab gets its 🔔 as well. "Search All tmux Panes" in the command palette lists the lines of every pane (its screen and the last 2000 lines of its history) and finds the ones that hold what you type; picking one shows its tab, window and pane, and tmux's copy mode finds the line (`search-backward-text`). A hook in a pane, such as a coding agent's, can set its tab's status with `Elabrava ctl status` (see [Program status for agents](#program-status-for-agents)). The rules are in [`docs/specs/tmux-tabs.md`](docs/specs/tmux-tabs.md).

Elabrava does not speak tmux's control mode: `tmux -CC` in a tab shows nothing of tmux until it detaches. Use `[tmux] tabs` or a plain `tmux` instead.

## Quick terminal

A global hotkey slides a terminal down from the top of the screen that has the pointer, above every other window and on the Space you are on; the same hotkey slides it up again. Its shell keeps running while it is hidden, so the next press brings back the same session. It hides by itself when you click another window (`hide_on_blur`), and ⌘W in it ends its shell. With Reduce Motion on in System Settings › Accessibility › Display, it shows and hides without the slide.

It is off by default, because the hotkey is taken from every app while Elabrava runs. To turn it on, set this in the config file. Elabrava takes a change at once, as for the other settings: a new hotkey, `enabled` and the colours apply when you save, and `height` and `hide_on_blur` at the next show.

```toml
[quick_terminal]
enabled = true
hotkey = "ctrl+`"   # modifiers (ctrl, alt or option, shift, cmd or command) and a key: "cmd+shift+t", "f12"
height = 0.4        # a share of the screen's height, from 0.1 to 1.0
hide_on_blur = true
tmux_session = ""   # a tmux session to attach to (or make), so the panel's work outlives Elabrava
per_project = false # with tmux_session: a scratch session for each project, "scratch-<session>"
```

**Window › Scratch Pad** (⌥⌘S, also in the command palette) shows and hides the same panel, also with `enabled = false`, so you can use it from Elabrava without taking a global hotkey. With `tmux_session` (for example `"scratch"`) the panel is a client of that tmux session: its windows and panes outlive Elabrava, and with `[tmux] tabs` the session gets no tab of its own, though ⌘T still lists it.

With `per_project = true` as well, the scratch pad follows the project of the tab in front. When that tab shows the tmux session `hatchup`, ⌥⌘S and the hotkey show `scratch-hatchup`, made in the folder of `hatchup`'s active pane when it does not run yet; a tab without tmux gives its folder's name (`scratch-elabrava`; `.` and `:` become `_`), and a tab with neither gives plain `scratch`. The panel keeps its one terminal: its tmux client switches to the project's session, so the next press for the same project shows the same scratch pad. With `[tmux] tabs`, no `scratch-…` session gets a tab of its own; ⌘T still lists them. `Elabrava ctl quick` shows the panel with the session it has.

The hotkey needs no Accessibility permission. Only a function key (`f1` to `f12`) may stand alone; every other key, Space and Return too, needs ctrl, alt or cmd. When another app already holds the same keys, macOS refuses them, and `Elabrava ctl quick` says `"registered": false`. With the quick terminal on, Elabrava keeps running after its last window closes, and a click on its Dock icon opens a new window.

## Font size

**View › Bigger** (⌘+ or ⌘=), **View › Smaller** (⌘−) and **View › Actual Size** (⌘0) change the font size of the tab in front, from 6 to 72 points: one point at a time up to 16 points, and two points above. Actual Size goes back to `font.size`. The window keeps its size, so a bigger font gives fewer columns and rows, and the program gets the new size as after a resize. The control socket's `zoom` (`step` is `in`, `out` or `reset`) does the same for a tab.

## Command palette

**View › Command Palette** (⇧⌘P) opens a search field over a list at the top of the window, as in Spotlight or VS Code. It lists every menu item that works now, with its keys, every open tab as "Go to Tab: …" with its folder, and **Open Config File** (which writes the config file with every setting at its default when there is none, then opens it in your editor) and **Show Config Folder**. Type a few letters of a name in order: "nt" finds New Tab, "zoom in" finds Bigger, and Persian tab titles are found too, also with the Arabic ي and ك. A name that starts with the letters, words that start with them and letters that follow each other come first, and the letters that match are highlighted. Up and Down (or ⌃P and ⌃N) move, Return or a click runs the line, and Escape or ⇧⌘P closes the palette and gives the keys back to the terminal. With the field empty, the lines you used last come first. The control socket's `palette` gives what a text finds, and with `show=true` opens the palette with it.

![The command palette over a build's output, with "copy" finding the items for the last command](docs/images/command-palette.png)

**Help › Keyboard Shortcuts** (⌘/) is the same list with only the lines that have a key: your `[keybindings]` first, then the menu's items, then, in a tmux tab, tmux's prefix bindings with their notes. Type to find a key or what it does; Return runs it. `Elabrava ctl help client=<pid>` opens it over the tab whose tmux client has that pid, so tmux's `prefix + ?` can open it (the binding is in [`docs/specs/keybindings.md`](docs/specs/keybindings.md)).

![Help › Keyboard Shortcuts: your bindings first, then the menu's keys](docs/images/keyboard-shortcuts.png)

![The same view in a tmux tab, filtered by "split": tmux's prefix bindings and your own](docs/images/keyboard-shortcuts-tmux.png)

Over a tab whose program is a tmux client (a tab of `[tmux] tabs`, or a shell that ran `exec tmux`), the palette also lists tmux's prefix bindings, marked tmux, with the prefix and the key at the right (⌃Space f). A line is the binding's note (`bind-key -N "Switch to a session" f …`), or its command when it has no note, and the command is found by its words too. Picking it runs the binding in that tab's tmux, as the prefix and the key would (`tmux send-keys -K`), so a popup or a prompt opens in the tab. Give your own bindings a note with `-N` to find them by name. With `[tmux] tabs`, it also lists every tmux window (see above).

## Emoji, flags and smooth redraws

A flag (two regional indicator letters), an emoji with a skin tone, a ZWJ sequence such as a family and a letter with its marks take one cell, two wide for an emoji: Elabrava turns on grapheme clustering (mode 2027) by default, as Ghostty does, and a program may turn it off. Apple Color Emoji draws them, inside Persian text too.

A program that writes inside synchronized output (mode 2026, as neovim and tmux do) is shown only when its frame is complete, so a redraw never shows half of the old screen and half of the new one. A program that holds the screen for more than a second is shown anyway.

The view redraws only the rows that output changed, draws the letters of a row with one call for each face and colour, and shapes a Persian run once. A full screen of 200 by 60 coloured cells takes about 12 ms to draw, and a changed row about 3 ms (`ELABRAVA_SPEED=1 swift test -c release --filter TerminalViewSpeedTests`).

## Notifications

Elabrava gives a desktop notification when a program asks for one (OSC 9, OSC 777), when a long command ends behind (see "Shell integration"), when an agent behind becomes blocked, done or fails (see "Program status for agents") and when a tmux window behind rings its bell (see "tmux tabs"). `[notifications] desktop = false` turns them all off.

macOS may refuse them, for example after you said no once. Elabrava then says so once a launch, in a small banner at the bottom of the front tab: "Notifications are off for Elabrava", with **Open Settings**, which opens System Settings at Elabrava's notifications. **Elabrava › Turn On Notifications…** does the same, and shows only while macOS does not let them through. `Elabrava ctl list` gives `notifications`: `allowed`, `denied`, `not_determined` (macOS has not asked yet) or `unavailable`. When the notice of a blocked, done or failed agent cannot go, the Dock icon bounces once instead.

`[notifications] command` runs a command of your own for every notice, also when macOS refuses it, so you can forward notices to your phone. It runs through `/bin/sh -c`, in your home folder, and gets the notice only in its environment: `ELABRAVA_NOTICE_TITLE`, `ELABRAVA_NOTICE_BODY`, `ELABRAVA_NOTICE_KIND` (`command`, `program`, `blocked`, `done`, `error`, `bell`, `activity` or `silence`), `ELABRAVA_NOTICE_TAB` and `ELABRAVA_NOTICE_PANE` (when known). Quote them as variables; never paste them into the command yourself. With `command_when = "away"` (the default) it runs only while the screen is locked or after `away_after` seconds (300) with no keyboard or mouse input; `"always"` runs it for every notice. It may run 10 seconds and is then killed; one runs at a time for each kind, and only the newest notice of a kind waits. A failure goes to the log, never to a dialog. For example, with [ntfy](https://ntfy.sh):

```toml
[notifications]
command = "curl -s -H \"Title: $ELABRAVA_NOTICE_TITLE\" -d \"$ELABRAVA_NOTICE_BODY\" https://ntfy.sh/my-topic"
```

## Configuration

One TOML file, `~/.config/elabrava/config.toml` (or under `$XDG_CONFIG_HOME`). Start one with every setting at its default:

```bash
mkdir -p ~/.config/elabrava
build/Elabrava.app/Contents/MacOS/Elabrava --print-config > ~/.config/elabrava/config.toml
```

A key that is missing takes its default. At launch, a key with a value that is not valid also takes its default, and the app names it in an alert.

The app reads the file again when it changes and applies it to every open window: the font, its size, the padding, the colours, `option_as_alt`, the clipboard settings, the notifications and the control socket (`[agent] socket = false` closes it at once). The scrollback and the shell apply to new tabs. It watches the file's folder, so an editor that saves by replacing the file works, and a config that is a link into a dotfiles repository works too (it also watches the folder of the link's target). A change with a line or a value that is not valid is not taken at all: the windows keep the settings they have, and a short banner at the top of the window names the lines and the keys, once. A file that goes away or becomes empty while the app runs (a link left dangling by a checkout, a file cut short before it is written again) is not taken either; to go back to every default, leave a comment in the file. **Elabrava › Reload Configuration** (⇧⌘,) reads the file at any time, and says the problem again.

`[theme] mode` is `"system"` (the default), `"light"` or `"dark"`. In `"system"` the colours follow the macOS appearance while the app runs: Costa Brava Night (sand on a night sea) when it is dark and Costa Brava Day (deep sea-blue text on warm sand, with a terracotta cursor) when it is light. `[theme.dark]` and `[theme.light]` set each theme's `background`, `foreground`, `cursor`, `selection` and `palette` (16 colours); a key that is missing keeps the theme's own colour. The same keys in `[theme]` itself, as config files had them before, set the dark theme only, so a config made by an older `--print-config` (which wrote all of Night's colours there) still shows Day when macOS is light. A colour that a program sets (OSC 4, 10, 11, 12) stays when the theme changes. A program can ask whether the theme is light or dark (`CSI ? 996 n`; the background decides, as for the window's title bar, so a `[theme.light]` with a dark background is dark), and a program that sets mode 2031 hears of each change, from the macOS appearance or from the config file, so Neovim 0.11 and later switch `background` with the terminal; the colour queries (OSC 10, 11) then answer the new theme's colours.

A theme file in Ghostty's format can set each theme's colours, so a Ghostty theme works as it is. `[theme.dark] name = "Nord"` and `[theme.light] name = "..."` look the name up in `~/.config/elabrava/themes` (or `$XDG_CONFIG_HOME/elabrava/themes`), then in Ghostty's own `~/.config/ghostty/themes`, then in the themes that `/Applications/Ghostty.app` carries; the first file found is taken. `file = "~/dotfiles/naz.theme"` names a file by its path instead (a relative path is in the config file's folder). As with the colour keys, `name` and `file` in `[theme]` itself are the dark theme's, and `[theme.dark]`'s are over them. The file's `background`, `foreground`, `cursor-color`, `selection-background` (which covers all) and `palette = 0=#rrggbb` to `15` set the theme's colours; a colour the file does not set keeps the theme's own, and the other keys of Ghostty (`cursor-text`, `selection-foreground`, palette colours above 15) are left alone. The colour keys of the config come after the file, so remove those you want the file to set (the template writes all of them). A file that is missing, that is not UTF-8 or that has a colour the app cannot read is named in the banner with its path and the line; at launch the theme then has its own colours, and a later change keeps the settings the app has. The app watches the theme file as it watches the config, so a change of the file applies at once.

The app carries its fonts and uses them for its own process only, so nothing needs to be installed. `font.family` is JetBrains Mono by default; an empty value, or a family that is not installed, is also JetBrains Mono. The app also carries Maple Mono, so `family = "Maple Mono"` works on a Mac that does not have it installed. A character the family has no glyph for goes to Vazir Code (Persian and Arabic letters), then to Symbols Nerd Font Mono (the icons of shell prompts), then to macOS's own fallback. Vazir Code has no bold or italic face, so bold Persian is drawn with a stroke of its own colour and italic Persian is slanted. An icon is made small enough for its cell (two cells for a character the terminal makes wide), so it does not cover the next letter, also between Persian words.

Three more keys of `[font]` shape the text. `style` picks a weight of the family for the regular and italic text, such as `"Medium"` (the app carries Maple Mono's Medium); bold text keeps the family's Bold, and a style the family does not have is its Regular. `line_height` makes each line taller by a factor from 1.0 to 2.0 (`1.1` adds a tenth), with the text in the middle of the taller cell; box drawing still joins between the rows. `features` turns on OpenType features of the family, as Ghostty writes them: `"calt"` (Maple Mono's and JetBrains Mono's ligatures), `"cv04"` (a character variant), `"-liga"` to turn one off, and `"cv04=2"` for a value. The ligatures are off unless the list names them, and each glyph keeps the cell of its letter; the cell under the cursor is drawn on its own, so the cursor never splits a ligature. For example, Ghostty's `font-style = Medium`, `adjust-cell-height = 10%` and `font-feature = calt, cv04=1` are `style = "Medium"`, `line_height = 1.1` and `features = ["calt", "cv04"]`.

`window.opacity` (0.0 to 1.0, 1.0 by default) makes the window's background translucent: the text, the cursor, the selection and every cell a program colours stay opaque. With `window.blur = true` and an opacity below 1.0, what is under the window is blurred. `window.scrollbar` is `"auto"`, `"always"` or `"never"` (see [Scrolling and selection](#scrolling-and-selection)).

`[terminal] scrollback` is the number of lines of output a terminal keeps above the screen (10000; 0 keeps none), and `theme.selection` is the colour over selected text, as `#rrggbbaa` where `aa` is how much it covers.

The left Option key types as Alt (Meta), so Option-B sends ESC b to the shell and Emacs, and the right Option key keeps the characters of the layout, such as the Persian ones. `keyboard.option_as_alt` is `"left"`, `"right"`, `"both"` or `"none"`. Keys follow what the program asks for: application cursor keys (vim, less), modifyOtherKeys and the kitty keyboard protocol. Dead keys and input methods work, and the composed text shows at the cursor, on the cursor's letter in Persian text too.

`[keybindings]` binds your own keys, one line each: `"chord" = "action"`. A chord is modifiers (`cmd`, `ctrl`, `alt` or `opt`, `shift`) and a key name or one character of a US keyboard. It is a key by its place, so `cmd+d` works with a Persian input source too. A binding comes before the menus and the program, in a tab and in the quick terminal, so any key may be bound, ⌘Q and ⌘W too. The actions are `text:` (types the text; `\e`, `\n`, `\r`, `\t`, `\x1b` and `\u{6F1}` work in every quoted string of the file), `keys:` (presses keys through the encoder, as `ctrl+a c`), `menu:` (runs a menu item, as `menu:Window > Move Tab to New Window`), `tmux:` (runs a tmux command at the active pane of the tab's tmux client, off the main thread; in a host's tab on the host; nothing in a tab without tmux) and `none` (gives the key to the program instead of the menu). A binding that cannot be read is named with why, and the others still bind. The control socket's `keys` does not go through the bindings. The rules are in [`docs/specs/keybindings.md`](docs/specs/keybindings.md).

```toml
[keybindings]
"cmd+d" = "tmux:split-window -h -c '#{pane_current_path}'"
"cmd+shift+d" = "tmux:split-window -v -c '#{pane_current_path}'"
"cmd+k" = "none"
```

macOS asks once before a program in Elabrava reads Desktop, Documents or Downloads, and then remembers the answer. When the answer was "no" (or an update of the app made macOS forget a "yes"), a program says "Operation not permitted" and macOS does not ask again. Elabrava finds that text in the output, forgets its own answer for that folder with `tccutil reset`, and reads the folder, so the dialog comes back; run the command again after you allow it. It does this each time a folder is refused, also when macOS takes back a "yes" while the app runs. Only after you answer "no" to the dialog does Elabrava stop asking in that launch; it then shows an alert with a way to System Settings. **Elabrava › Ask for Folder Access Again** does the same at any time, and `folders.ask_again = false` turns it off.

## Shell integration

Elabrava starts zsh with hooks of its own, and you change nothing in your own files. The app carries the hooks in `Contents/Resources/shell-integration/zsh` and starts zsh with `ZDOTDIR` set to that folder. Its `.zshenv` puts your own `ZDOTDIR` back at once (or unsets it, as before), so zsh reads your `.zshenv`, `.zprofile`, `.zshrc` and `.zlogin` from your own folder in its usual order, and a shell you start inside sees your `ZDOTDIR` as before. At the first prompt the hooks add OSC 133 marks (where each prompt, each command line and each command's output start, and each command's exit status) and OSC 7 (the host and the folder, percent-encoded). libghostty-vt reads both. Elabrava takes a folder as a folder of this Mac only when its host is this Mac (or empty, or `localhost`); a folder on a server is shown with its host (below).

- A new tab (⌘T) opens in the folder of the tab in front, and `Elabrava ctl list` shows each tab's folder.
- ⌘↑ and ⌘↓ move through the history from prompt to prompt.
- Each tab keeps its last 100 commands: the command line, the folder, the exit status, how long it ran, and where its output is on the screen and in the history. **Edit › Copy Output of Last Command** (⌥⌘C) copies the last command's output as the program wrote it (Persian in logical order), and **Edit › Select Output of Last Command** selects it and scrolls to it. The control socket's `output` and `commands` read them too. Output that the history no longer keeps is gone.
- A thin mark in the left padding shows the row of each prompt where a command is typed, red when its command failed (an exit status that is not 0). `[command_output] marks = false` hides the marks.
- Each finished command is a block, from its prompt to its last line of output. With the pointer over it, a bar beside it in the left padding shows its rows, green when it succeeded and red when it failed. A click on the bar, or a right click anywhere in the block, gives a menu for that command: **Copy Command**, **Copy Output**, **Copy Command and Output**, **Copy as Markdown** (the command line, its folder, exit status and time, and its output in a fenced block, cut to its last 200 lines), **Select Output**, **Run Again** (it types the command line and Return, only while the shell waits at an empty prompt), and **Ask Agent**. The Edit menu and the command palette have the same items for the last command (**Copy Last Command**, **Run Last Command Again**, …). A program that asked for the mouse (vim, htop, tmux with `mouse on`) still gets the clicks; Option-right-click gives the menu there. `[command_output] blocks = false` turns the bar and the menu off. **Select All** (⌘A) selects the last command's output, and a second ⌘A selects everything. Blocks come from the shell's marks, so they show in a shell tab and over ssh to a server with the script below, but not in a tmux tab: tmux keeps the marks to itself (see "Behind tmux").
- **Ask Agent** needs `[command_output] agent`, the command line of an agent such as `agent = "claude"`. It opens a new tab beside the block, in the command's folder, that runs the agent with one argument: "Explain this command's result and what to do next:" and the block as Markdown. The question goes through an environment variable, so the shell never reads it as code, whatever the output holds. The tab ends when the agent ends; try the agent's command in a shell first, because a command that cannot start ends the tab at once.
- A command that ran longer than `[shell_integration] notify_after` seconds (10; 0 turns it off) and ends while its tab is not the selected tab, or while Elabrava is not the active app, gives a desktop notification with the command line, the exit status and how long it ran. `[notifications] desktop = false` turns these off too.
- A click on what you typed at the prompt moves the shell's cursor there: Elabrava sends the arrow keys from the cursor to the clicked character (a wide character and a Persian letter count as one, and a click past the end goes to the end). It works only while the shell waits at its prompt, on the line where the cursor is, and not for a drag, a click with a modifier, a full-screen program, a program that takes the mouse or a tmux tab. `[shell_integration] click_moves_cursor = false` turns it off.
- `ssh` gives a server `TERM=xterm-256color`, since a server does not have Elabrava's terminfo entry, or installs the entry there with `[shell_integration] ssh_terminfo = true` (see "What programs see").

bash and fish get the same, also with nothing changed in your files:

- **bash** starts in POSIX mode with `ENV` naming `shell-integration/bash/elabrava.bash`; that file turns POSIX mode off at once and reads `/etc/profile` and your `~/.bash_profile` (or `~/.bash_login`, or `~/.profile`) as a login bash does, then adds its hooks after your own `PROMPT_COMMAND`. macOS's own `/bin/bash` (3.2) ignores `ENV`, so it starts with `--rcfile` instead and reads the same files; it is then not a login shell (`logout` refuses and `~/.bash_logout` is not read). bash 4.4 and later marks commands from PS0; bash 3.2 from a DEBUG trap, which it skips when you have a DEBUG trap of your own. A command that did not go into the history (a leading space with `HISTCONTROL=ignorespace`) is marked without its command line.
- **fish** finds `shell-integration/fish/vendor_conf.d/elabrava.fish` because Elabrava puts the folder first in `XDG_DATA_DIRS`; the file puts `XDG_DATA_DIRS` back at once. fish 4.0 and later writes the marks and the folder itself, so the file adds only `ssh`; an older fish gets them from the file (without the end-of-prompt mark, so Run Again stays off there).

The rules for all three are in [`docs/specs/shell-integration.md`](docs/specs/shell-integration.md). `[shell_integration] enabled = false` starts the shell as before. Other shells get no hooks; a shell that writes OSC 133 and OSC 7 itself gets the same features.

### On a server

The app carries a script for a shell on a server, for bash and zsh: `Contents/Resources/shell-integration/remote/elabrava.sh` (also in this repository under `Support/shell-integration/remote/`). It needs nothing on the server but the shell. Copy it and source it from the shell's startup file:

```bash
scp /Applications/Elabrava.app/Contents/Resources/shell-integration/remote/elabrava.sh server:.elabrava.sh
ssh server "echo '[ -r ~/.elabrava.sh ] && . ~/.elabrava.sh' >> ~/.bashrc"   # ~/.zshrc for zsh
```

The shell then sends the same marks as Elabrava's own zsh, its folder with the server's name (OSC 7), and a title of the server's name and the folder, or the program's name while one runs (`ELABRAVA_TITLE=0`, set before that line, leaves the title to your prompt). When ssh ends, Elabrava drops that title at the local shell's next prompt, and a tab on a server is saved with no title. bash reports each command from version 4.4 on; an older bash only its prompts and its folder. bash reads the command line from its history, so a command it keeps out of the history (a leading space with `HISTCONTROL=ignorespace`, a repeat with `ignoredups`, `set +o history`) is reported without its line. `ELABRAVA_HOST=name` reports another name than the server's own. The script also works in a local shell inside tmux, and it sends the OSC 133 marks that tmux reads, so it replaces hooks of your own that send them.

Over ssh **without tmux**, everything works as for a local shell: ⌘↑ and ⌘↓, the commands and their output, the notification after a long command, the marks. The `ssh` command itself is not a command to Elabrava: the server's first prompt ends it, with no exit status, so a long ssh session sends no notification, and ssh's own exit status (255 for a dropped connection) goes to the server's last command. The folder is shown as `server:/path` in `Elabrava ctl list` (with the server in `host`), the commands and the command palette. A new tab (⌘T), ⇧⌘T and a restored session never open a folder of a server here: they open in the home folder.

**Behind tmux** (on your Mac or on the server) tmux reads what the shell sends and passes on only part of it:

- The folder of the active pane, with its host, when tmux has `set-titles on` and the `osc7` terminal feature: `set -as terminal-features ',xterm-256color:osc7:progressbar'` (the progress bar, OSC 9;4, needs `progressbar`). tmux sends it again when you switch panes, and an empty one for a pane that reported none.
- The title through `set-titles-string`: `#T` or `#{pane_title}` there shows the script's `server:/path`.
- The bell, so tmux's own `pane-command-finished` hook can ring for a long command.
- Not the marks (OSC 133): tmux keeps them for its copy mode and its `pane_command_*` formats, and the commands, their blocks, ⌘↑ and ⌘↓ do not work in a tmux tab. Not the notifications (OSC 9, OSC 777) or the program status (OSC 7501) either, unless a program wraps them in tmux's passthrough (`allow-passthrough on`), which reaches Elabrava only from a pane that shows. `elabrava_notify "title" "body"` from the script does this: `make; elabrava_notify "Build done"`. `elabrava_status STATE [key=value …]` does it for a program status, with an OSC 7502 for the pane in `TMUX_PANE`, so the agents view finds the pane: `elabrava_status working app=deploy title=Deploy msg='Step 2 of 5'`, then `elabrava_status done app=deploy`. Its keys are `kind`, `progress`, `id`, `app`, `title` and `msg`, with the title and the message as plain text; anything else is refused with status 2. A program status that came through the passthrough stays until a program clears it, because the next prompt does not reach Elabrava.

In a tmux pane on the server whose ssh agent is gone (the connection that forwarded it ended), the script takes tmux's agent again at the next prompt; this is the only time it runs a program, and `ELABRAVA_SSH_AGENT=0` turns it off.

The details and the limits are in [the spec](docs/specs/remote-shell.md).

## Progress and the bell

A program that reports its progress with OSC 9;4 (from ConEmu; systemd, winget and other tools write it) gets a thin bar along the top of its terminal and the percent in front of its tab's title, such as "42% make". The bar is in the accent colour, orange while the program pauses (⏸) and red after an error (⚠); with no percent a short piece goes back and forth (⋯), and it stays still with Reduce Motion. The Dock icon shows the same bar for the tab in front, or else for the tab that reported last. The progress goes when the program removes it, when the shell's command ends, and 15 seconds after the last report, as in Ghostty. `Elabrava ctl list` gives each tab's `progress` (its `state` and `percent`, or null).

A program's bell (^G) flashes the terminal and plays the alert sound. When its tab is not in front (the quick terminal with the keys counts as in front), the Dock icon bounces once and the tab's title gets a 🔔 until you show the tab; `ctl list` gives it as `bell`. At most one bell in half a second acts. `[bell] visual`, `sound` and `attention` turn each part off; with Reduce Motion the flash is a frame that does not fade.

## Program status for agents

A coding agent, a build or a deploy can say what it does with the program status protocol, OSC 7501 (`printf '\e]7501;state=blocked:kind=permission:app=claude-code:msg=%s\a' "$(printf 'Run the tests?' | base64)"`). The tab's title then shows a mark: ● working, ✓ done, ✋ blocked on a permission, ❓ blocked on a question, 🔑 blocked on a login, ❗ error; idle shows none. When a program in a tab that is not in front becomes blocked or done, a notification says so and names the tab (for an agent in a tmux pane, also when the tab is in front but tmux shows another window, or another pane of a zoomed window) (once per change, at most one in 3 seconds for each tab, though a done one does not hold back a blocked one; a change held back comes at the end of the 3 seconds, as one notification for what the tab says then, when the tab is still behind and still blocked or done), and the Dock icon's badge counts the tabs that are blocked. A program may report several records by `id`; the tab shows the most urgent one. The shell's next prompt removes the idle, working and blocked records, and showing the tab removes the done and error ones; a tmux pane's done and error records stay in Window › Agents… after that, seen, until the pane reports again, clears them or closes. Also without shell integration (a shell other than zsh, bash and fish, or `[shell_integration] enabled = false`), the working and blocked records go when the program that had the terminal ends and the shell takes the terminal back, so a program that quits or crashes does not leave a ● or a ✋ behind. `Elabrava ctl list` gives each tab's `status` (the state, `kind`, `percent`, `app`, `title`, `message` and every record in `records`, or null), and `ctl wait tab=1 status=blocked` waits for a state (`none` for no status). Elabrava answers the protocol's support query (`OSC 7501 ; ?`). `[agent_status] enabled = false` drops the reports and leaves the query unanswered; `notify = false` keeps the marks without notifications. With `remind_after = 600` (seconds: 0, the default, is off, else 60 to 86400), a program that stays blocked that long, on the same question, gets one more notification, "Still waiting: …", under the same rules (none while you look at its tab or pane); once for each thing it asks, none after a reply from Window › Agents… or `ctl reply`, and an open `ctl ask` holds it until the ask has ended, so it never brings a second Allow and Deny.

**Window › Agents…** (⌥⌘A, also in the command palette) lists every program that reports a status, in every tab and tmux pane, in the command palette's view: blocked first, then failed, working and done, the latest change first, and idle ones last, dimmed. Each line has the mark and the place (the tmux window, such as "Main: 2 claude", or the tab's title), what it needs or does ("asks for permission", "working 40%"), its name and message, and how long ago it changed. Type to filter; the selected line of a tmux pane shows the pane's last lines below the list. Return shows the tab and, for a tmux pane, selects that window and pane. Tab on a tmux pane's line answers its agent without leaving the list: type the reply ("yes", "continue"), and Return sends it to the pane with Enter, here or on an ssh host, and the line then says "answered" until the agent reports something new; Escape goes back without sending. Only an agent in a tmux pane can be answered. ⌘⌫ on a line dismisses it, for an agent that ended and left its line behind; for a tmux pane it also unsets the pane's agent options, so the line does not come back until the agent reports again. `Elabrava ctl reply pane=%3 text=yes` (with `host=` for a pane on an ssh host) sends a reply the same way from a script: only to a pane that reports a status, and it answers `no_such_agent` for any other pane and `not_sent` when tmux did not take it. Any program of yours that can reach the control socket, another agent too, can therefore answer an agent's own prompt in its pane, as `ctl send` could already type into a tab. A click on a status notification does the same. With `[agent_status] menu_bar = true` an item in the menu bar counts them (`✋ 2 ● 1`) and its menu lists them; it hides while no program reports. `Elabrava ctl agents` (and the MCP tool `elabrava_agents`) gives the same list as JSON, so agents can see each other. An agent's hook may also keep its state in its tmux pane's options (`@agent_state`, `@agent_kind`, `@agent_app`, `@agent_title`, `@agent_msg`, `@agent_since`, set with `tmux set-option -p`); Elabrava reads them with the panes when it starts, when a tab opens for a session and when the list opens, so after a restart, or on a second computer attached to the same tmux, every running agent shows at once. Options that say working or blocked while the pane runs only a shell (the agent was killed, or its hook ran by hand) show no line, and Elabrava unsets them; done and error stay until you dismiss them. The rules are in [`docs/specs/program-status.md`](docs/specs/program-status.md).

A program that cannot write on its tab's screen, such as an agent's hook that runs with no terminal, reports with `Elabrava ctl status state=blocked kind=permission app=claude-code msg="Run the tests?"` (also `progress`, `id` and `title`; `state=clear` takes a record away). In a tmux pane it names `$TMUX_PANE`, and Elabrava finds the tab whose tmux client shows that pane's session, so the report reaches the right tab after a restart too; elsewhere it names `$ELABRAVA_TAB`, or the `tab` you give.

`Elabrava ctl ask app=claude-code msg="Allow Bash: npm test?"` reports the same blocked permission request and waits for your answer: its notification has **Allow** and **Deny** (Allow needs the Mac unlocked), and `ctl ask` answers `{"decision": "allow"}`, `"deny"` or `"none"`. With `always="Bash(npm test:*)"`, a short text that names a rule, the notification also has **Always Allow** (it needs the Mac unlocked too) and says the rule in its body; a click on it answers `"always"`, and the program keeps the rule itself. It answers `none` at once when no notification goes (you see the tab or pane, or notifications are off), and later when you click the notification itself or dismiss it, when the program reports something else, or after `timeout_ms` (25000 by default, at most 60000); the notification then goes. Only your click allows: no socket method and nothing a program writes on the screen can answer an ask (`ctl reply` types into the agent's pane, it does not answer the notification). macOS shows the buttons on an alert, or when you hold the pointer over a banner.

An agent in a tmux pane on an ssh host has no socket to reach, so it names its pane with Elabrava's own sequence, OSC 7502, right before its OSC 7501 report, both in one write through tmux's passthrough: `printf '\ePtmux;\e\e]7502;pane=%s\a\e\e]7501;state=done:app=claude-code\a\e\\' "$TMUX_PANE"`. A tab that ⌘T opened for a host runs ssh as the master of a shared connection (`ControlMaster`, its socket in the state folder), and Elabrava runs tmux on the host over it: Window › Agents… names the pane's window and host ("Main: 2 claude (death-star)"), drops the records of a pane that closed, and Return selects the pane on the host, with no new login and no keys typed. The rules are in [`docs/specs/remote-program-status.md`](docs/specs/remote-program-status.md); a proposal to add a `pane` key to the protocol itself is in [`docs/proposals/program-status-pane.md`](docs/proposals/program-status-pane.md).


### Claude Code

Claude Code does not send OSC 7501 itself. The plugin `elabrava-status` in this repository reports its state with hooks: idle when a session starts, working on a prompt, blocked on a permission or a question, done at the end of a turn with the start of Claude's last answer, error when a turn fails, and clear when the session ends, with each subagent as a record of its own (`id=sub/<type>-<id>`). It reports through the control socket and on the terminal (OSC 7502 and 7501, through tmux's passthrough), so it works on this Mac, in tmux, and on an ssh host whose tmux an Elabrava tab shows; in tmux it also keeps the state in the pane's options, for Elabrava and the tmux status bar. Install it from the menu, **Elabrava › Install Claude Code Plugin…** (also in the command palette): it runs your own `claude` through your login shell and says how it went, and the item has a check mark once Claude Code has the plugin. Or in Claude Code:

```
/plugin install elabrava-status --marketplace 1995parham/elabrava
```

On a Claude Code older than 2.1.275, run `/plugin marketplace add 1995parham/elabrava` and then `/plugin install elabrava-status@elabrava`. To keep it in your settings instead, add the marketplace and turn the plugin on in `~/.claude/settings.json`:

```json
{
  "extraKnownMarketplaces": {
    "elabrava": { "source": { "source": "github", "repo": "1995parham/elabrava" }, "autoUpdate": true }
  },
  "enabledPlugins": { "elabrava-status@elabrava": true }
}
```

On a permission request in a tab or pane you do not see, the notification has **Allow** and **Deny**, and your click goes back to Claude Code as the hook's decision. When Claude Code suggests an allow rule for the request, the notification also has **Always Allow** and names the rule, such as `Bash(npm test:*)`; a click allows and Claude Code keeps that rule where it suggested, such as the project's `.claude/settings.local.json`. Only suggested allow rules go on, never a change of the permission mode or of the working folders; with no click within 25 seconds, a click on the notification itself, or a dismissed one, Claude Code asks in its own prompt as before. It needs `jq`, and in tmux `set -g allow-passthrough all`, so a pane that is not shown reaches the terminal too. The plugin is in [`integrations/claude-code`](integrations/claude-code).

### Other coding agents

Codex, Gemini CLI, GitHub Copilot CLI, Grok Build and Amp report the same way through their own hooks (a plugin for Amp): a script in `integrations/<agent>/` maps the agent's events to states, and the shared `integrations/lib/elabrava-report.sh` sends them (the control socket, OSC 7502 and 7501 on the terminal, and the tmux pane's options), with the agent's name as `app`. Each needs `jq` and, in tmux, `set -g allow-passthrough all`. Clone the repository once, and keep its folders together:

```sh
git clone https://github.com/1995parham/elabrava ~/.local/share/elabrava
```

### Codex

Put the hooks of [`integrations/codex/hooks.json`](integrations/codex/hooks.json) into `~/.codex/hooks.json`, then trust them with `/hooks` in Codex. Each hook runs the script; for example:

```json
{ "hooks": { "Stop": [{ "hooks": [{ "type": "command", "command": "$HOME/.local/share/elabrava/integrations/codex/elabrava-status.sh", "timeout": 5 }] }] } }
```

It reports idle when a session starts, working on a prompt, blocked on a permission request, done at the end of a turn, error when a model request fails, idle after an interrupt, and clear when the session ends. Codex has no hook for a question to the person. Without hooks, `notify = ["/bin/bash", "/full/path/to/integrations/codex/elabrava-status.sh"]` in `~/.codex/config.toml` reports only done, since `notify` gets only `agent-turn-complete`. More in [`integrations/codex`](integrations/codex).

### Gemini CLI

Put the `hooks` of [`integrations/gemini-cli/settings.json`](integrations/gemini-cli/settings.json) into `~/.gemini/settings.json`; for example:

```json
{ "hooks": { "AfterAgent": [{ "hooks": [{ "name": "elabrava-status", "type": "command", "command": "$HOME/.local/share/elabrava/integrations/gemini-cli/elabrava-status.sh", "timeout": 5000 }] }] } }
```

It reports idle when a session starts, working on a prompt, blocked on a tool permission, done at the end of a turn and clear when the session ends. Gemini CLI has no hook for a failed turn or a question. More in [`integrations/gemini-cli`](integrations/gemini-cli).

### GitHub Copilot CLI

Copy the hooks file into Copilot's user hooks folder:

```sh
mkdir -p ~/.copilot/hooks
cp ~/.local/share/elabrava/integrations/copilot-cli/elabrava.json ~/.copilot/hooks/
```

It reports idle when a session starts, working on a prompt, blocked on a permission or a question, done at the end of a turn, error on an error that is not recoverable, and clear when the session ends. More in [`integrations/copilot-cli`](integrations/copilot-cli).

### Grok Build

Copy the hooks file into the personal hooks folder of xAI's Grok Build TUI (`grok`):

```sh
mkdir -p ~/.grok/hooks
cp ~/.local/share/elabrava/integrations/grok-build/hooks.json ~/.grok/hooks/elabrava.json
```

It reports idle when a session starts, working on a prompt, done at the end of a turn, error when a turn ends with an API error, and clear when the session ends. Grok Build's docs do not say what its Notification hook carries, so a permission prompt or a question is not reported. More in [`integrations/grok-build`](integrations/grok-build).

### Amp

Copy the plugin into Amp's system plugins, then reload Amp's configuration (`thread: reload configuration`):

```sh
mkdir -p ~/.config/amp/plugins
cp ~/.local/share/elabrava/integrations/amp/elabrava.ts ~/.config/amp/plugins/
```

It reports idle when a thread session starts, working on a prompt, done or error at the end of a turn, idle when you cancel it, and clear when Amp quits. Amp has no plugin event for a permission prompt or a question. More in [`integrations/amp`](integrations/amp).

aider's [`--notifications-command`](https://aider.chat/docs/usage/notifications.html) runs only when a reply ends and is waiting for input, with no details, so it can report only done: `aider --notifications --notifications-command '/Applications/Elabrava.app/Contents/MacOS/Elabrava ctl status state=done app=aider'` (on this Mac only). opencode is not covered yet: its plugin docs for the new version list no event names and no way to run a process. Cursor's old `cursor-agent` CLI is now Grok Build (above).

## Scrolling and selection

The mouse wheel and the trackpad scroll through the history, and Shift-Page Up and Shift-Page Down move it a screen (on the alternate screen, which has no history, they go to the program); a key you type brings the screen back to the bottom. A drag selects text, a double click a word and a triple click a line, and Shift-click extends the selection. **Edit › Copy** (⌘C) copies it as the program wrote it, so Persian copies in logical order, and **Edit › Select All** (⌘A) selects the history too. The selection stays on its text while output arrives. When a program asks for the mouse (vim, htop, tmux with `mouse on`), the clicks and the wheel go to it, and a program that asks for every motion (any-event tracking, mode 1003) also gets the pointer's moves over the window with the keys, once per cell; hold Option to select all the same. On the alternate screen of a program that did not ask for the mouse (`less`, `man`), the wheel sends the arrow keys. A click on Persian text selects the word you see under the pointer, and the highlight covers the text that ⌘C copies. The control socket's `screen` and `wait` always read the bottom of the screen, also while you read the history. On a touch screen, a finger drags the text to scroll, a tap gives the terminal the keys (and clicks when a program asks for the mouse), a double tap selects a word, and a long press then a drag selects.

A thin bar at the right edge shows where the screen is in the history, as macOS's overlay scrollers do. `[window] scrollbar = "auto"` (the default) shows it while you read the history, while the pointer is near the right edge and for a second after a scroll, then it fades; `"always"` shows it whenever there is history, and `"never"` hides it. Drag its knob to scroll, or click above or below the knob to move a screen; a click on the bar never reaches the program. It does not show on the alternate screen (vim, less, tmux), which has no history.

## Clipboard

A program in a tab can put text on the clipboard with OSC 52: tmux with `set-clipboard on`, Neovim's OSC 52 provider, or a shell's copy on a server over ssh. libghostty-vt reads OSC 52, iTerm2's OSC 1337 Copy and kitty's clipboard protocol (OSC 5522); Elabrava takes the text, up to 1 MiB of UTF-8. Only the standard clipboard (`c`, or no letter, as tmux sends it) is the macOS pasteboard; a write to X11's selection (`s`) or primary selection (`p`) is ignored, so a program that copies every selection as on Linux cannot replace what you copied. `[clipboard] write = "deny"` turns writes off.

A program can also ask to read the clipboard (OSC 52 with `?`). `[clipboard] read` is `"deny"` by default, and the program gets an empty answer. With `"ask"` a sheet on the tab's window says which tab asks and how much text you copied; the program gets the text only after you click **Allow**, and an empty answer after **Don’t Allow**. The sheet holds neither the app nor the other tabs, and a second read while it is up gets the empty answer at once. A program that stopped waiting before you answered (most wait a few seconds) gets the answer as input, which a shell shows as stray text. With `"allow"` every read is answered at once. A program that reads the clipboard can send it anywhere, also from another machine.

⌘V pastes what you copied in another app. A program that set bracketed paste (zsh, Neovim, Claude Code) gets the text marked as a paste, so a shell does not run each line of it at once, a tab in it does not start a completion, and an editor does not indent each line again. Files copied in Finder paste as their full paths, quoted for the shell, and you can drop files or text on the window too.

A paste that could run commands asks first. When the program in the tab did not turn on bracketed paste (`sh`, `cat`, a shell on an old server) and the text holds a line end, each line would run as it arrives, so a sheet shows the start of the text and the number of lines, with **Cancel** (Return and Escape) and **Paste**. A control character that edits the command line (⌃A, ⌃K, ⌃Y) asks too, and so does text that holds the end of a bracketed paste (`ESC [201~`), also for a program with bracketed paste. In tmux, which keeps bracketed paste on for every pane, Elabrava asks the tmux server whether the active pane turned it on; tmux on a server over ssh cannot be asked, so there the paste goes by what that tmux says to the terminal. The control socket's `send` and `keys` are not pastes and never ask. `[clipboard] paste_protection = false` turns this off.

**Edit › Copy with Colours** (⌥⇧⌘C) copies the selection with its colours, bold, italic and underlines: as HTML for a browser or a mail, as RTF for Notes, Pages and TextEdit, and as plain text for everything else. The colours are those the tab shows now (the theme and any colour a program changed), the font is your `[font] family` first, and Persian text keeps its order and reads right to left in a browser. A command block's menu has **Copy with Colours** too, for that command's output. A copy of more than 2 MiB of HTML (about 10,000 rows) has HTML and text only, because making the RTF would take seconds.

**Shell › Save History As…** (⇧⌘S) saves the whole history and the screen of the tab to a file, as plain text or as an HTML page with the colours; choose the format under the file name. The file is written whole or not at all, and only you can read it, because a history can hold secrets. On the alternate screen (vim, less, a tmux client) the history is that screen only.

`[clipboard] copy_on_select = true` copies a selection as soon as the mouse button goes up, as on Linux. `[clipboard] notice = true` shows "Copied 12 characters" at the top of the tab for a moment after each copy (⌘C, copy on select or a program's write); it is off by default.

## What programs see

A program in a tab runs with `TERM=xterm-elabrava`, `COLORTERM=truecolor` and `TERM_PROGRAM=Elabrava`. `xterm-elabrava` is Elabrava's own terminfo entry: xterm-256color and what Elabrava does beyond it (curly, dotted and coloured underlines, overline, OSC 8 links, synchronized output, the cursor's shape and colour, OSC 52, focus reports, extended keys, left and right margins, the progress bar and OSC 7). The app carries it in `Contents/Resources/terminfo`, and `TERMINFO` points there, so `infocmp -x` and `tput` read it and tmux uses it. A program that asks gets these answers: XTVERSION (`CSI > q`) says `Elabrava 0.3.1` (the app's version), XTGETTCAP `TN` says `xterm-elabrava`, as `TERM` does, and the primary device attributes (`CSI c`) say `CSI ? 62 ; 6 ; 22 ; 52 c`: a VT220 with selective erase, ANSI colour and the clipboard. The secondary attributes (`CSI > c`) say a VT220 (`1;0;0`). The clipboard (52) is in the answer only while `[clipboard] write` allows a program to write it.

tmux reads the entry for each client. To have it turn on the features it does not read from terminfo, and show them in `#{client_termfeatures}`, add this to `tmux.conf`:

```tmux
set -as terminal-features ',xterm-elabrava:RGB:usstyle:overline:strikethrough:cstyle:ccolour:clipboard:hyperlinks:sync:focus:extkeys:margins:osc7:progressbar:title:bpaste:mouse:256'
```

**ssh.** A server does not have the entry. With the shell integration (zsh, bash or fish), `ssh` gives the server `TERM=xterm-256color`; `[shell_integration] ssh_terminfo = true` installs the entry in the server's `~/.terminfo` with its `tic` on the first connection to each user, host and port (a second connection without a terminal does it, so a password is asked twice that once), and that server then gets `xterm-elabrava`. A server without `tic` is noted as `user@host:port no` in `ssh-terminfo` in the state folder and is not tried again; remove that line to try again. Without the integration (another shell, `[shell_integration] enabled = false`), ssh sends `xterm-elabrava`, and on a server without the entry `less`, `vim` and `htop` say "unknown terminal type" or work as a dumb terminal. Either put `SetEnv TERM=xterm-256color` under `Host *` in `~/.ssh/config`, or install the entry on the server once: `infocmp -x xterm-elabrava | ssh server -- tic -x -`. A `dircolors` file of your own that lists `TERM` names (`TERM xterm-256color`, and no `TERM xterm*`) gives an empty `LS_COLORS` for `xterm-elabrava`, so `ls` and zsh's completion lose their colours outside tmux: add `TERM xterm-elabrava` to it (GNU's own database has `TERM xterm*`, which matches). `sudo` takes `TERMINFO` out of a program's environment, so a program under `sudo` on your Mac does not find the entry; `sudo TERM=xterm-256color …`, or the entry in your own `~/.terminfo` (`infocmp -x xterm-elabrava | tic -x -`), helps there.

Neovim reads the 52 (or, when it is not there, asks XTGETTCAP for `Ms`, which also names OSC 52) and turns on its OSC 52 clipboard provider, which it uses when no other clipboard tool is there: on macOS it uses `pbcopy` and `pbpaste`, so the provider matters on a server over ssh. Copying (`"+y`) then reaches your Mac's clipboard. Pasting (`"+p`) asks the terminal to read the clipboard, which `[clipboard] read = "deny"` refuses: Neovim gets an empty answer and pastes nothing, without an error and without waiting the ten seconds it waits for a terminal that does not answer. Paste with ⌘V instead, or set `[clipboard] read` to `"ask"` or `"allow"`.

## Find

**Edit › Find** (⌘F) opens a find bar at the top right of the terminal. It finds the text in the history and on the screen as you type, also across a line that wrapped, highlights every match and shows the count, such as "3 of 12". Case is ignored unless the text has an upper-case letter (smart case). Persian and Arabic text is found as the command palette finds it: the Arabic ي and ك find the Persian ی and ک and the other way round, the harakat, the zero-width non-joiner and the tatweel are ignored, and so are diacritics (`cafe` finds `café`). The `.*` button, or ⌥⌘R in the bar, makes the text a regular expression (`err(or)?\b`, `^error \d+`), over the same folded text; `^` and `$` hold at each line, and a match never goes past the end of a line. A pattern that does not compile turns red and finds nothing. A regular expression runs for at most 50 ms each time: when it needs more, the bar shows the newest matches and a `+` after the count. The first match is the newest one, at the bottom; Return or ⌘G goes to the next one, up into the history, and Shift-Return or ⇧⌘G goes back. The view scrolls to show the match, also when the bar covers it. Escape closes the bar and gives the keys back to the terminal. Persian text is found too, and its highlight is on the letters you see. `[search] match` and `[search] current` are the colours over the matches and over the current one, as `#rrggbbaa`.

![The find bar with "error" and its three matches highlighted in a build's output](docs/images/find.png)

## Cursor

```toml
[cursor]
style = "block"
blink = true
```

`style` is `"block"`, `"bar"` or `"underline"`. A program can set its own shape with DECSCUSR (`CSI Ps SP q`), as Neovim does in insert mode and zsh in vi mode, and `CSI 0 q` or a reset goes back to the config's. A bar and an underline leave the letter visible; in Persian text the bar is on the right of the letter, where text goes in. The cursor blinks when `blink = true` or the program asks for it, but it stays solid while you type, in a window that is not in front (which shows the outline of a block) and with Reduce Motion. A change of the file applies to every tab at once, unless a program set its own shape. The cursor has the theme's `cursor` colour until a program sets its own with OSC 12 (`printf '\e]12;#ff0000\e\\'`); OSC 112 gives the theme's back. The letter under a block cursor is drawn in the colour of its cell's background, or in black or white when that background is too close to the cursor's colour.

## Images

Programs can show images with the [kitty graphics protocol](https://sw.kovidgoyal.net/kitty/graphics-protocol/): `kitty +kitten icat picture.png`, `chafa`, `yazi`, `timg`, Neovim's image plugins and others. An image takes cells on the screen and scrolls with the text around it; one that scrolls off the top goes into the history with its text and shows again when you scroll back. A program chooses whether it is drawn over the text, under it or under the cell backgrounds (the z-index). Images in RGB, RGBA and PNG work, also sent in chunks and zlib-compressed, and so do images placed with Unicode placeholder cells (as `icat` and tmux use), placements relative to another one, and animations. A program can send the pixels in the escape sequence or through shared memory. Elabrava does not open a file that a program names, not even a temporary file, so `icat --transfer-mode=file` and `--transfer-mode=temp-file` do not work, and `icat` without options sends the image in the sequence. A query (`a=q`, which programs send to learn whether the terminal has the protocol) gets an OK. In a tab of `[tmux] tabs`, the images in placeholder cells come back after a restart of Elabrava.

![A picture of the sea and the sun drawn in the terminal with the kitty graphics protocol](docs/images/images.png)

```toml
[images]
enabled = true
memory_limit = 320
```

`memory_limit` is the memory the images of one screen may take, in MiB (the normal screen and the alternate screen each have their own); past it the oldest images go. `enabled = false` drops every image, and programs see a terminal without images. A change applies to every tab at once.

The terminal reports its cell in device pixels, as kitty and Ghostty do (`CSI 16 t`, `CSI 14 t` and the pty's pixel size), so on a Retina display an image is drawn with one of its pixels to one pixel of the screen. A program that turns on mode 2048 gets the new size in cells and pixels after each resize, also when the font size or the display changes. The control socket's `screen` shows a placeholder cell as its character, U+10EEEE.

## Links

Hold ⌘ and point at a link: it gets an underline and the pointer becomes a hand. ⌘-click opens it. A link is an OSC 8 hyperlink that a program writes (GNU `ls --hyperlink`, `gcc`, `delta`), or a URL in the text that starts with `http://`, `https://`, `mailto:` or `file://`; text with no scheme, such as `example.com/x`, is not a link. Punctuation at the end of a URL and a closing bracket with no opening one in the URL are not part of it, a URL that wraps to the next row is one link, and Persian text around a URL does not change it. Only http, https and mailto links open, in the browser or the mail app. A `file://` link with no host, `localhost` or this Mac's own name (which `ls --hyperlink` writes) shows the file in the Finder and does not open it; no link runs a program, and other schemes do nothing. When the text of an OSC 8 link is not its target, the target shows as a tooltip before you click. `[links] enabled = false` turns this off. The control socket's `links` lists the links on the screen.

A file with a line, as compilers, `rg -n`, Swift, Go, Rust and Python print it (`src/main.rs:12:5`, `Program.cs(12,5)`, `File "x.py", line 12`), is a link too, when it is a file of this Mac that is there; a relative path is read from the shell's folder. ⌘-click shows it in the Finder, or with `[links] editor` opens it in your editor at the line: `editor = "nvim +{line} {file}"`, `"code --goto {file}:{line}:{column}"` or `"zed {file}:{line}"`. The command is split into words as a shell does (with `'…'`, `"…"` and `\`), but nothing in it expands, and `{file}`, `{line}` and `{column}` are filled into each word after, so a file name can never add a word or a command. In a tmux tab the editor opens in a new tmux window of the tab's session; in any other tab, in a new tab beside it. A tab on another host (ssh, or a shell that reports a folder of a server) never opens a file.

Text that names an issue or a ticket without its URL can be a link too, with a rule in `[links] rules`: a regular expression and the URL to build, where `$1` is its first group. Write it in single quotes, which keep the backslashes, and keep the list on one line:

```toml
[links]
rules = ['(?i)\binfrastructure #(\d+) https://github.com/acme/infrastructure/issues/$1', '\b([A-Z][A-Z0-9]+-\d+)\b https://acme.atlassian.net/browse/$1']
```

## Hints

**Edit › Hints** (⇧⌘H) puts a short label over each URL, file (with or without a line), git hash and IP address on the screen, on the alternate screen and in tmux too. Type a label to copy its text. Type it with Shift to open it: a URL in the browser, a file with a line in `[links] editor`, another file in the Finder; anything else (a hash, an address, a file on another host) is pasted into the program. Escape or any other key leaves, and no key reaches the program while the labels show. The matches nearest the cursor get the shortest labels, and the same text gets the same label. Output that moves a match takes the labels away.

```toml
[hints]
# The labels' keys: two letters or more, each once.
alphabet = "asdfghjkl"
# More regular expressions; one with a group gives the group's text. A
# backslash is written twice.
patterns = ["[A-Z]+-\\d+", "sha256:([0-9a-f]{64})"]
```

`Elabrava ctl hints tab=1` gives the labels and the matches a person would see, with no side effect. The rules are in [`docs/specs/hints.md`](docs/specs/hints.md).

## The pointer

Over the terminal the pointer is the I-beam. A program may ask for another shape with OSC 22 and a CSS cursor name (`printf '\e]22;pointer\e\\'`): Elabrava shows the closest macOS pointer, such as the hand for `pointer` and `grab`, the crosshair, the resize arrows of an edge, a column or a row, the copy and link badges and the "not allowed" sign; a name macOS has no pointer for (`help`, `wait`, `progress`, `all-scroll`) shows the arrow. The shape stays until the program asks for another one (`text` gives the I-beam back), also after a reset. While ⌘ is over a link the hand wins. A key you type hides the pointer until the mouse moves; `[mouse] hide_while_typing = false` keeps it.

## Secure keyboard entry

**Elabrava › Secure Keyboard Entry** turns on macOS's secure input, as in Terminal and iTerm2: while Elabrava is the active app, your keys go to it only, and no other app can read them with an event tap. It goes off while another app is active and on again when you come back, and it ends when Elabrava quits. With `auto_secure_input` (on by default) it also turns on by itself while the tab with the keys asks for a password: sudo, ssh, gopass and the shell's `read -s` turn the terminal's echo off but still read a line, which Elabrava sees in the terminal's settings (in a tmux tab, the settings of the pane that tmux shows). A 🔒 in a tab's title shows that the tab wants secure input: with the menu item on, the tab you type in (or typed in last, while Elabrava is behind), and with `auto_secure_input`, any tab that asks for a password, also a tab behind. `Elabrava ctl list` gives the same as `secure_input`.

```toml
[security]
secure_input = false
auto_secure_input = true
```

`secure_input` sets the menu item at launch, and again when you change it in the file; the menu item keeps its choice until Elabrava quits. To keep it on, set `secure_input = true`. A setting in the file, not in the macOS defaults, is what the Linux app can read too.

## Passwords

Elabrava asks for a passphrase or a password in a panel over the tab that needs it, and can keep it in your login keychain. A saved secret goes out only after Touch ID or your Mac's password, each time. The panel's field turns on Secure Keyboard Entry while you type.

**gpg.** Make Elabrava gpg-agent's pinentry in `~/.gnupg/gpg-agent.conf`, then reload the agent:

```text
pinentry-program /Applications/Elabrava.app/Contents/Resources/bin/pinentry-elabrava
```

```bash
gpgconf --reload gpg-agent
```

gopass, `git commit -S` and `gpg --decrypt` then ask in the panel over the tab that runs them (also in a tmux pane). Tick "Save in Keychain" once, and the next unlock needs only Touch ID. When gpg-agent finds a saved passphrase wrong, Elabrava forgets it. When Elabrava is not running, `pinentry-elabrava` runs `pinentry-mac`, `pinentry-curses` or `pinentry-tty` in its place, or the program in `ELABRAVA_PINENTRY_FALLBACK`; a script that picks a pinentry for ssh logins into your Mac can keep doing so and call `pinentry-elabrava` for the GUI case.

**sudo and ssh.** Each tab gets `SUDO_ASKPASS` and `SSH_ASKPASS` that name `elabrava-askpass`, so `sudo -A` asks in the panel and can save the password. ssh uses it when it has no terminal (`ssh-add` from a script) or with `SSH_ASKPASS_REQUIRE=prefer`, also for its questions about a key's use. A `SSH_ASKPASS` of your own stays.

**Fill Password (⌥⌘F).** Edit › Fill Password… keeps passwords of your own (a name and the password, typed twice) and types the one you pick into the tab, with Return, after Touch ID. This works anywhere a password prompt is: sudo on a server, a database console, a tmux pane over ssh. It goes to the tab in front only, never to the other tabs of Broadcast Input. The panel warns when Elabrava sees no password prompt in the tab; over ssh it cannot see one.

**gpg on a server.** Forward your Mac's gpg-agent to the server, and the server's gpg asks in Elabrava's panel over the tab in front, with your keychain and Touch ID. In `~/.ssh/config`, with the paths that `gpgconf --list-dirs agent-socket` prints on the server and `gpgconf --list-dirs agent-extra-socket` prints on your Mac:

```text
Host web1
    RemoteForward /run/user/1000/gnupg/S.gpg-agent /Users/you/.gnupg/S.gpg-agent.extra
```

The server's sshd needs `StreamLocalBindUnlink yes`. Elabrava takes no password request from a server's screen: its answer would go back as typed input, and Elabrava cannot see which program on the server reads it.

```toml
[secrets]
keychain = true  # the box, the saved secrets and Fill Password
askpass = true   # SUDO_ASKPASS and SSH_ASKPASS in each tab
```

The items are generic passwords with the service `Elabrava` in your login keychain; Keychain Access shows and removes them. Any program that runs as you can ask through the control socket (`Elabrava ctl secret description="Password for web1:"`), but it never gets a saved secret without your Touch ID, and never a Fill Password item.

## Agents

An agent such as Claude Code can open a terminal in Elabrava, type in it and read its screen, with no Accessibility permission and no screenshots.

- **`Elabrava ctl`** sends one request and prints the JSON answer: `list`, `open`, `send`, `keys`, `screen`, `wait` (for a `text`, a `regex` or a program `status`), `search`, `close`, `links` (each link on the screen with its `url`, its `text` and its cells by `row` and `columns`), `zoom` (`step=in`, `out` or `reset`; it answers the new `font_size`), `quick` (`action=show`, `hide`, `toggle` or `status`), `output` (a finished command's `command`, `output`, `exit`, `seconds` and `folder`; `index=0` is the last command, 1 the one before, `lines=N` gives only the last N lines and `skipped` says how many it left out, and `complete` is false when the history dropped its first lines; while a full-screen program such as `less` shows the alternate screen, it answers `alternate_screen`), `commands` (the finished commands, the last first, and the one that runs now), `history` (the whole history and screen as `format=plain`, `html` or `vt`, in `text` with its `bytes`; with `path=/absolute/file` it writes the file instead and answers the `path`; an answer holds at most 8 MiB, so a longer history answers `too_large` and needs `path`), `palette` (the command palette's lines for `text`, best first; `show=true` opens the palette in the tab's window with the text and `show=false` closes it, without taking the keys), `session` (with `[tmux] tabs`: `name=`, `layout=` or `host=` shows the tab of that tmux session, tmuxp layout or ssh host, and opens one when there is none; it answers the tab and `opened`), `status`, `ask`, `agents` and `reply` (see Program status for agents), `hints` (each match of the viewport with its `label`, `kind`, `text`, `value` and cells, as Edit › Hints would show them), `color` (`color=#e5484d`, `#rgb` or a theme colour such as `red` colours the tab over `[tab_colors]`, `color=` gives it back to the rules; see [Tab colours](#tab-colours)) and `reload`, which reads the config file again and answers `bad_config` with the problem when the file has one. A key name has modifiers before it (`ctrl+c`, `alt+b`, `shift+f5`), and a key sends what the keyboard sends in that program. For example, `Elabrava ctl send tab=1 'text="ls\r"'`, `Elabrava ctl keys tab=1 keys=ctrl+c,up`, `Elabrava ctl wait tab=1 text=done timeout_ms=5000` and `Elabrava ctl search tab=1 text=error`. `search` gives each match's first and last cell as a row and a column, the newest first, and `history`, the rows above the screen: `row - history` is the line of `screen`. It folds the text as the find bar does; `regex=true` makes the text a regular expression (one that does not compile is a `bad_request`), and `complete` is false when it ran out of time. With `show=true` it also opens the tab's find bar with the text, without taking the keys. `secret` asks you in the password panel and waits for your answer, and `forget` removes a saved passphrase (see [Passwords](#passwords)). The exit code is 0 for an answer, 1 for an error answer and 2 when no Elabrava runs.
- **`Elabrava mcp`** is an MCP server over stdio with the tools `elabrava_open`, `elabrava_send`, `elabrava_keys`, `elabrava_screen`, `elabrava_wait`, `elabrava_search`, `elabrava_list`, `elabrava_close`, `elabrava_links`, `elabrava_output` (the output text first, its last 2000 lines unless the call gives `lines`, then the rest as JSON), `elabrava_history` (the history's text first, or the file it wrote), `elabrava_commands`, `elabrava_zoom`, `elabrava_reload`, `elabrava_quick`, `elabrava_session`, `elabrava_agents` and `elabrava_color`. It speaks MCP 2026-07-28 (`server/discover`) and the older versions with `initialize`. `elabrava_open` starts the app when it does not run.
- **The control socket.** `open` adds a tab to the window in front without selecting it, or with `window: true` opens it in a new window behind the window in front (`Elabrava ctl open window=true`), `list` lists the tabs (with each shell's folder, when the shell reports it, as `server:/path` with the server in `host` for a shell on another machine, the progress a program reports, whether the tab rang its bell behind, the program status of OSC 7501, whether it wants secure keyboard entry, its `color` as `#rrggbb` and, for an ssh tab of `[tmux] tabs`, its `connection`) and `close` closes one; a tab keeps its id while it is open. The running app listens on a Unix socket: `$ELABRAVA_SOCKET`, else `$XDG_STATE_HOME/elabrava/control.sock`, else `~/.local/state/elabrava/control.sock`. Its folder is `0700` and the socket is `0600`; the app refuses a folder of another user or one that others may write to, and answers only processes of the same user. Each shell in Elabrava gets `ELABRAVA_SOCKET` and `ELABRAVA_TAB`. `[agent] socket = false` in the config turns it off.

To add it to Claude Code, run this once, with the path of your copy of the app:

```bash
claude mcp add --scope user elabrava -- /Applications/Elabrava.app/Contents/MacOS/Elabrava mcp
```

WARNING: Any program that runs as your user can connect to the socket and type in your shells. That is the same trust as your own shell has. Set `[agent] socket = false` if you do not want it.

## Install

```bash
brew install --cask 1995parham/tap/elabrava
```

Elabrava needs macOS 27 on Apple silicon. A release is signed with Elabrava's own certificate and is not notarized, so the cask removes the quarantine flag after it installs the app.

## Building

You need the Xcode command line tools, [just](https://github.com/casey/just) and Zig 0.17 (`brew install just zig`).

```bash
just test   # build libghostty-vt once, then run the tests
just app    # build/Elabrava.app
just try    # start a second copy with a test config in build/try
```

`just app` signs with a code-signing identity named "Elabrava Firma 2026" when your keychain has one, and ad hoc when it does not. macOS keeps a folder permission for a signing identity, so with one the permissions stay from build to build; with an ad-hoc signature each build is a new app to macOS, which asks again.

## License

GPL-3.0. libghostty-vt is MIT. The fonts in [`Sources/ElabravaUI/Fonts`](Sources/ElabravaUI/Fonts/README.md) keep their own licenses: [JetBrains Mono](https://github.com/JetBrains/JetBrainsMono) and [Maple Mono](https://github.com/subframe7536/maple-font) are OFL-1.1, [Vazir Code](https://github.com/rastikerdar/vazir-code-font) is under the Bitstream Vera license with its changes in the public domain, and [Symbols Nerd Font](https://github.com/ryanoasis/nerd-fonts) is MIT.
