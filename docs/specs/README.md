# Specs

The rules that Elabrava for macOS (this repository) and Elabrava for Linux (`1995parham/elabrava-linux`, not started) share. The apps share no code. Each rule is written here first, with the test cases that both apps must have, and then built in each app against this text. A change gets one branch name and one pull request in each repository.

The shape of a spec: who shares it and why; the data format or the setting; how each app reads it; how each app writes it; how it is shown on each platform; the tests every app must have; and where it stands.

| Spec | State |
| --- | --- |
| The config file (`config.toml`: keys, defaults, refused values) | not written yet; macOS 0.1.0 has `Settings.swift` |
| [Right-to-left runs](right-to-left.md) (which cells form a run, how a run is drawn, the cells' edges from the line's carets, a place to a column, the highlights and the cursor in a run) | written; macOS has it, Linux not started |
| [Notifications](notifications.md) (the kinds of notice, the permission and `ctl list`'s `notifications`, the banner and the menu item when they are off, the Dock's bounce for a refused program status, `[notifications] command` and its environment, timeout and queue) | written; macOS has it, not proven in a signed build; Linux not started |
| Scrolling and selection (wheel deltas into rows, when the wheel goes to the program, Shift-click, copy in logical order) | not written yet; macOS has `Scroll.swift`, `Selection.swift`, `Terminal+Scroll.swift` and `Terminal+Selection.swift` |
| [The scroll indicator](scroll-indicator.md) (`[window] scrollbar`: when the bar at the right edge shows and fades, the knob from the library's scrollbar, a drag to a row, a click on the track, no click to the program) | written; macOS has it, Linux not started |
| [Find](find.md) (the text searched, Persian and Arabic folding, smart case, regular expressions and their time limit, matches newest first across wrapped rows, the cells of a match, the count, the control socket's `search`) | written; macOS has it, not proven with real keys; Linux not started |
| [Links](links.md) (which text is a URL, where it ends, lines that wrap, which schemes and file hosts may open, files with a line and `[links] editor`) | written; macOS has it, Linux not started |
| [Hints](hints.md) (Edit › Hints: which text is a match, the labels, the keys, what a pick copies, opens or pastes, `[hints]`, the control socket's `hints`) | written; macOS has it, Linux not started |
| [Clipboard](clipboard.md) (OSC 52 writes and reads, `[clipboard]`, the 1 MiB limit, the answer that waits for the person, what a paste and a drop send) | written; macOS has it, Linux not started |
| [Copy with colours and the saved history](export.md) (Copy with Colours as HTML, rich text and text, the colours that show, Persian's direction, Save History As…, the atomic `0600` file, the control socket's `history` and its 8 MiB answer) | written; macOS has it, Linux not started |
| [Paste protection](paste-protection.md) (which pastes ask first, the end of a bracketed paste, the tmux pane's own mode, the sheet, `[clipboard] paste_protection`) | written; macOS has it, Linux not started |
| [Shell integration](shell-integration.md) (how zsh, bash and fish get the hooks with no change to the person's files, the marks each writes, `[shell_integration]`, ssh's function, a click on the prompt) | written; macOS has it, fish not run on a real fish yet; Linux not started |
| [Shell integration on a server](remote-shell.md) (a folder report's host, `host:path`, what a new tab and the session take, `list`'s `host`, the script for bash and zsh, what reaches the app through tmux) | written; macOS has it, Linux not started |
| [Progress and the bell](progress-and-bell.md) (OSC 9;4, when a report goes, the icon's report, the bell's rate limit and mark, the title) | written; macOS has it, Linux not started |
| [Command output](command-output.md) (what a tab keeps of each command, where its output starts and ends, the marks, the control socket's `output` and `commands`) | written; macOS has it, Linux not started |
| [Secure input](secure-input.md) (a password prompt from the termios, `[security]`, the lock in the title of the tab that wants it, balanced calls on macOS) | written; macOS has it but the lock only in the tab that wants it, which is in progress; Linux not started |
| [The cursor](cursor.md) (DECSCUSR, `[cursor]`, the blink, the hollow block, the letter under a block, the Persian place, OSC 12 and 112) | written; macOS has it but the OSC 12 colour, which is in progress; Linux not started |
| [Light and dark reports](color-scheme.md) (DSR 996, mode 2031, the scheme from the theme's background, OSC 10 and 11 after a change) | written; macOS has it with the scheme from `[theme] mode`, the background rule is in progress; Linux not started |
| [Theme files](theme-files.md) (`[theme.dark]` and `[theme.light]` `name` and `file`, Ghostty's format and folders, the order of the colours, refused files, the watch) | written; macOS has it, Linux not started |
| [Size reports](size-reports.md) (`CSI 14 t`, `16 t`, `18 t`, mode 2048, device pixels, the pty's pixels from the start) | written; macOS has it, Linux not started |
| [Program status](program-status.md) (OSC 7501, the records, the title's mark, the notices and their 3-second limit, the badge, `ctl list` and `ctl wait status=`) | written; macOS has it, Linux not started |
| [Program status from a tmux pane on an ssh host](remote-program-status.md) (OSC 7502, the pane of the next report, a host's tab's shared ssh connection, a host's panes in the agents view and Return on them) | written; macOS has it, not proven on a real host; Linux not started |
| [Tab colours](tab-colors.md) (`[tab_colors]`: rules by host, tmux session, folder or title, their patterns, the first that matches, theme names, the strip and the title's square, OSC 6, the control socket's `color`) | written; macOS has it, Linux not started |
| [Identity queries](identity.md) (DA1, DA2, DA3, XTVERSION, XTGETTCAP `TN`, `TERM=xterm-elabrava`) | written; macOS has it, Linux not started |
| [Terminfo](terminfo.md) (the `xterm-elabrava` entry and its capabilities, `TERMINFO`, the 4096-byte limit, ssh's `TERM` and `[shell_integration] ssh_terminfo`) | written; macOS has it, Linux not started |
| [Pointer shapes](pointer-shapes.md) (OSC 22 names to each platform's pointer, the I-beam, the link hand, `[mouse] hide_while_typing`) | written; macOS has it, Linux not started |
| [Font options](font-options.md) (`[font] style`, `line_height` and `features`, the cell's height and inset, ligatures that keep the grid, the cursor's cell) | written; macOS has it, Linux not started |
| [Grapheme clusters and synchronized output](graphemes-and-sync.md) (mode 2027 on by default, mode 2026 and its 1-second limit) | written; macOS has it, Linux not started |
| [tmux tabs](tmux-tabs.md) (`[tmux] tabs`: a plain tmux client for each session, which tmux and which server, the tab's command, tmuxp's layouts, ssh's hosts, launch and `[tmux] layout`, ⌘T's list, `ctl session`, a closed tab, an ssh tab that connects again) | written; macOS has it, Linux not started |
| [Broadcast input](broadcast-input.md) (a window's keys and pastes to all its tabs, each tab's own encoding, no password to another tab, the paste question once, the 📡 mark, `list`'s `broadcast`) | written; macOS has it, Linux not started |
| tmux control mode (`tmux -CC`) | removed on 2026-12-05: nobody used it, and [tmux tabs](tmux-tabs.md) replace it |
| [Passwords](secrets.md) (gpg's pinentry, sudo's and ssh's askpass and Fill Password in one panel over the tab that asks, `[secrets]`, the keychain items and their check, the control socket's `secret` and `forget`, gpg over ssh) | written; macOS has it, not proven with a real gpg-agent and Touch ID; Linux not started |
| [Key bindings](keybindings.md) (`[keybindings]`: chords by key code, quoted keys and the escapes, `text:`, `keys:`, `menu:`, `tmux:` and `none`, the refusals, before the menus, `source-file` at the tab's tmux client) | written; macOS has it, Linux not started |
