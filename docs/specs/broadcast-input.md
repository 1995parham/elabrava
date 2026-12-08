# Broadcast input

## Who shares it and why

Both apps let a person type the same keys into several tabs at once, for example the same command to several ssh hosts. A person who moves between the two apps must find the same scope, the same rules for passwords and pastes, and the same mark. How the menu and the windows are made is each platform's own.

## The scope

A window broadcasts as a whole. While it broadcasts, what the person types or pastes in the tab with the keys also goes to every other tab of that window. The window is its group of tabs, so:

- A tab that joins the window (a new tab, a tab dragged in) joins the broadcast at once.
- A tab that moves to another window (Move Tab to New Window, a tab dragged out) leaves it at once.
- The broadcast ends when the person turns it off or the window's last tab closes. A new window never broadcasts.
- Merging windows keeps the broadcast of the window that the merge was run in: the tabs of the other windows join it, or leave theirs.
- The quick terminal is never part of a broadcast, and its keys go only to it.

There is no setting in the config file: a broadcast is a moment's choice, and no session or closed tab keeps it.

## What goes to the other tabs

- **Keys.** Each tab encodes each key itself, with its own terminal's modes: application cursor keys, the keypad mode, the kitty keyboard flags and Option as Alt. An arrow is `ESC [ A` in a shell and `ESC O A` in vim in the same broadcast. A key's release goes to each tab that got its press. A modifier key alone goes too (only the kitty protocol's "report all keys" sends something for it).
- **Composed text.** Text that an input method or a dead key commits goes as text. A key that ends a composition follows the same rule as in one tab: it goes as a key only when it also acts (Return after 한).
- **Pastes.** A paste and a drop go to every tab, each encoded with its own tab's bracketed paste mode. Paste protection asks once, on the tab with the keys, and the answer goes for every tab. It asks as for a program without bracketed paste (a line end, an editing control character, or the end of a bracketed paste), since any of the tabs may run each line as it arrives, and a tmux pane's own mode is not asked for each tab. The question names the number of tabs: "Paste 2 lines into 3 tabs?".
- **Never.** The mouse, the wheel, focus reports, the app's own keys (the menus, ⌘↑ and ⌘↓, Shift-Page Up and Page Down, an ssh tab's Return and Escape while it waits to connect again), and the control socket's `send` and `keys`, which always go to the one tab they name.

## Passwords

A tab at a password prompt (the local modes of [secure input](secure-input.md): `ECHO` off and `ICANON` on, also on a tmux pane's tty) gets no broadcast keys and no broadcast paste, so a password typed for one host is never typed into another. While the tab with the keys is at a password prompt, nothing goes to the other tabs. The app reads each tab's modes again before each key, so a prompt that started a moment ago counts. A tab at a prompt stays in the broadcast and keeps its mark; it gets the release of a key whose press it got before the prompt. The rule holds whatever `auto_secure_input` says.

## How it is shown

- **The menu.** Window › Broadcast Input, with a check mark while the window broadcasts; ⌥⌘I on macOS. The command palette lists it.
- **The mark.** Every tab of a broadcast, the tab with the keys too, has 📡 and a space in its title, after the lock and the tab colour's square and before the connection's mark, the program status's mark, the bell's mark and the progress: `🔒 🟥 📡 ✋ make`. A program cannot put 📡 in front of its own title (it is dropped as the lock is). A session and a closed tab keep the title without it.
- **The control socket.** `list` gives `broadcast: true` for each tab of a broadcast, else `false`.

## The tests every app must have

- The receivers: the other tabs of a broadcasting window; none when the window does not broadcast; none from another window's broadcast; never the quick terminal.
- Passwords: a tab at a prompt gets nothing but stays in the broadcast; the tab with the keys at a prompt sends nothing to the others; a real pty whose program ran `stty -echo` counts.
- Keys with different modes: an arrow in three tabs, one with application cursor keys, gives `ESC [ A`, `ESC O A`, `ESC [ A`; letters, Return and committed Persian text reach all three; each release goes to the tabs that got the press.
- The control socket's `send` reaches only its tab.
- Pastes: a safe text goes to every tab at once, framed in the tab with bracketed paste; lines ask once with the number of tabs, also when the tab with the keys has bracketed paste, and Cancel sends nothing anywhere; without paste protection nothing asks.
- Moves: a tab moved to a new window leaves (no mark, no keys), and a new tab opened in the window joins (the mark, the keys).
- The window's last tab closing ends the broadcast.
- The menu item: its key, no other item with that key, its check mark following the window, and disabled where there is nothing to broadcast to (the quick terminal).
- The mark: `📡 web1`, taken off for the session, and dropped from a program's own title.
- `list`'s `broadcast`.

## Where it stands

macOS has it (`Broadcast.swift`, `Broadcaster.swift`, `TerminalView+Broadcast.swift`), not yet tried with real keys in the built app. Linux is not started.
