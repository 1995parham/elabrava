# Secure input

## Who shares it and why

Both apps protect a password that a program in a tab asks for. The program sets the terminal the same way on macOS and on Linux, so both apps must see a password prompt the same way, read the same `[security]` keys and show the same mark. How the keys are kept from other programs is each platform's own.

## The data

A password prompt is a terminal whose local modes (`c_lflag` of the termios) have `ECHO` off and `ICANON` on: the program reads a line and does not show it. sudo, ssh, gopass and `read -s` in zsh and bash set it so. A shell's line editor, vim, less and other full-screen programs turn `ICANON` off too, so they are not a prompt. Each app reads the modes with `tcgetattr` on the master side of the pty, which shares the termios with the program's side.

## The settings

```toml
[security]
secure_input = false
auto_secure_input = true
```

`secure_input` is the person's choice at launch and again when the file changes its value; the app's menu item changes it until the app quits. `auto_secure_input` turns secure input on while the tab with the keys is at a password prompt. A tab wants secure input when it is the tab with the keys (the tab in front) and `secure_input` is on, or when it is at a prompt and `auto_secure_input` is on. So with `secure_input` on, only the tab in front wants it; with `auto_secure_input`, any tab at a password prompt wants it, also one behind.

## What each app does

- **The decision.** The app reads the modes of the tab with the keys after each output of that tab and at most every 0.25 seconds while a terminal has the keys, and of any tab for the control socket's `list`.
- **The mark.** Only a tab that itself wants secure input has 🔒 and a space at the front of its title, before the program status's mark, the bell's mark and the progress. With the menu's choice on, the lock moves with the tab in front; a tab behind shows it only while it is at a password prompt with `auto_secure_input`. `list` gives each tab's `secure_input` with the same meaning: true only for a tab that itself wants secure input.
- **macOS.** The app calls `EnableSecureEventInput` once while the tab with the keys wants it and the app is active, and `DisableSecureEventInput` once when that ends, when the app goes behind and when it quits; never two enables in a row. The menu item is Elabrava › Secure Keyboard Entry, with a check mark.
- **Linux.** Under Wayland no other client reads the keys, so the decision only shows the mark. Under X11 the app may grab the keyboard (`XGrabKeyboard`, as xterm's Secure Keyboard) while the tab with the keys wants it; to decide when Linux starts.

## The tests every app must have

- The modes: `ICANON | ECHONL` is a prompt; `ICANON | ECHO`, `ISIG` alone and 0 are not.
- The decision: the menu's choice in the tab in front (yes), the menu's choice in a tab behind with no prompt (no), a prompt with `auto_secure_input` in front and behind (yes), a prompt without it (no), no prompt (no).
- A pty whose program runs `stty -echo` then reads a line reads as a prompt; after `stty echo` it does not; after the program is gone there are no modes.
- The calls stay balanced: enable once, nothing on a repeat, disable when the app goes behind, enable when it comes back, disable on quit, nothing on quit when off.
- The config: the defaults, both keys set, a key that is not a boolean refused.
- The title: `🔒 sudo` and `sudo`. With the menu's choice on and two tabs, the tab in front is `🔒 zsh` and the one behind `zsh`; after the other tab comes to the front, the lock moves to it. With `auto_secure_input` and a tab behind at `sudo`'s prompt, that tab is `🔒 sudo` and `list` gives it `secure_input: true`, and the tab in front without a prompt gives false.

## Where it stands

macOS has it (`SecureInput.swift`, `Pty.swift`, `SecureKeyboard.swift`, `TerminalView+SecureInput.swift`, `ElabravaApp+SecureInput.swift`). In 0.4.0 the menu's choice puts the lock in every tab's title and makes every tab's `secure_input` true; the lock only in a tab that itself wants secure input, as written here, is a change in progress on another branch. Linux is not started.
