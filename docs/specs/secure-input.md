# Secure input

## Who shares it and why

Both apps protect a password that a program in a tab asks for. The program sets the terminal the same way on macOS and on Linux, so both apps must see a password prompt the same way, read the same `[security]` keys and show the same mark. How the keys are kept from other programs is each platform's own.

## The data

A password prompt is a terminal whose local modes (`c_lflag` of the termios) have `ECHO` off and `ICANON` on: the program reads a line and does not show it. sudo, ssh, gopass and `read -s` in zsh and bash set it so. A shell's line editor, vim, less and other full-screen programs turn `ICANON` off too, so they are not a prompt. Each app reads the modes with `tcgetattr` on the master side of the pty, which shares the termios with the program's side. In a tab whose program in front is a tmux client, the pty is tmux's and always raw; the modes are then those of the pane the client shows, read on the pane's own tty (`tmux-tabs.md`, item 10).

## The settings

```toml
[security]
secure_input = false
auto_secure_input = true
```

`secure_input` is the person's choice at launch and again when the file changes its value; the app's menu item changes it until the app quits. `auto_secure_input` turns secure input on while the tab with the keys is at a password prompt. A tab wants secure input when `secure_input` is on and the tab has the keys (the tab in front, or the one that had them last while the app is behind, or, before any tab had them, the selected tab of the window in front), or when it is at a prompt and `auto_secure_input` is on, in front or behind. A tab behind gets no keys, so the person's choice alone does not make it want secure input.

## What each app does

- **The decision.** The app reads the modes of the tab with the keys after each output of that tab and at most every 0.25 seconds while a terminal has the keys, of any tab for the control socket's `list`, and of a tab at a prompt a moment after a line goes to it (10 ms and 100 ms on macOS), because the program turns echo back on just after it reads the line and may write nothing.
- **The mark.** A tab that wants secure input has 🔒 and a space at the front of its title, before the program status's mark, the bell's mark and the progress; no other tab has it. When the keys move to another tab, both titles change. `list` gives the same as `secure_input`.
- **macOS.** The app calls `EnableSecureEventInput` once while the tab with the keys wants it and the app is active, and `DisableSecureEventInput` once when that ends, when the app goes behind and when it quits; never two enables in a row. The menu item is Elabrava › Secure Keyboard Entry, with a check mark.
- **Linux.** Under Wayland no other client reads the keys, so the decision only shows the mark. Under X11 the app may grab the keyboard (`XGrabKeyboard`, as xterm's Secure Keyboard) while the tab with the keys wants it; to decide when Linux starts.

## The tests every app must have

- The modes: `ICANON | ECHONL` is a prompt; `ICANON | ECHO`, `ISIG` alone and 0 are not.
- The decision: the menu's choice in the tab with the keys (yes) and in a tab without them (no), a prompt with `auto_secure_input` with the keys and without them (yes), a prompt without it (no), no prompt (no).
- The mark with the menu's choice on: only the tab with the keys has it, it moves with the keys, and it stays on the tab that had them last while the app is behind; in an app that started behind, the selected tab of the window in front has it before any tab had the keys, with secure input itself off until the app is active.
- A pty whose program runs `stty -echo` then reads a line reads as a prompt; after `stty echo` it does not; after the program is gone there are no modes.
- The calls stay balanced: enable once, nothing on a repeat, disable when the app goes behind, enable when it comes back, disable on quit, nothing on quit when off.
- The config: the defaults, both keys set, a key that is not a boolean refused.
- The title: `🔒 sudo` and `sudo`.

## Where it stands

macOS has it (`SecureInput.swift`, `Pty.swift`, `SecureKeyboard.swift`, `TerminalView+SecureInput.swift`, `ElabravaApp+SecureInput.swift`). Linux is not started.
