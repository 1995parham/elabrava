# Paste protection

## Who shares it and why

Both apps ask before a paste that could run commands, so that one wrong paste cannot run them on the Mac, on a Linux desktop or on a server over ssh. A program decides how it reads a paste the same way on both platforms (bracketed paste, mode 2004), and tmux behaves the same on both, so both apps must decide the same way and read the same key.

## The setting

```toml
[clipboard]
paste_protection = true
```

`false` sends every paste at once, as before. A value that is not a boolean is refused like any other key.

## The decision

A paste is the text of ⌘V or the Edit menu's Paste (Ctrl+Shift+V on Linux), or a drop of text or files on the window, as [the clipboard spec](clipboard.md) says what it sends. The control socket's `send` and `keys` are typing by an agent, not pastes: they are never asked about.

The program that reads the paste set bracketed paste or not. Without it, the paste asks when the text holds:

- **a line end**, `\n` or `\r` (a Windows `\r\n` too): each line end is a Return, so the shell runs each line as it arrives. A single line that ends with a line end asks too.
- **a control character that edits the line** and that the encoder keeps: every byte below 0x20 but tab, the line ends and the ones the encoder makes spaces (NUL, ⌃C, ⌃D, ⌃E, ⌃H, ⌃O, ⌃Q, ⌃R, ⌃S, ⌃U, ⌃V, ⌃W, ⌃Z, ESC, ⌃\ and DEL, xterm's list in libghostty-vt's `paste.zig`). ⌃A, ⌃K and ⌃Y move, cut and yank in a line editor, and ⌃X starts a key sequence there. A tab only completes, so it is safe.

With bracketed paste or without it, the paste asks when the text holds **the end of a bracketed paste**, `ESC [ 201 ~`. libghostty-vt's encoder makes every ESC of the text a space, so the frame holds, but text that holds it was made to break out of a paste. The search is on the UTF-8 bytes, as the library's is: a combining mark after the `~` makes one character of it, and the end is still there. This is libghostty-vt's own rule (`isSafeWith`) with the control characters added; the library's `ghostty_paste_is_safe` is the rule without bracketed paste and without the control characters.

## tmux

tmux turns bracketed paste on in the terminal when a client attaches and keeps it on whatever runs in the active pane; it then sends the paste to the pane with the frame only when the pane's program asked for it (seen with tmux 3.8 on 2026-12-04: `ESC [ ? 2004 h` at attach with only a `sh` pane, nothing more when the active pane changed to zsh, to `cat` and back, and a framed paste of two lines ran the first line in `sh`). So in a tab whose terminal is held by a tmux client, the terminal's mode says nothing:

- The app finds a process named `tmux` in the terminal's foreground process group (the server leaves the terminal, so only a client is there), reads its socket as tmux does (`-S` path; `-L` name in `$TMUX_TMPDIR` or `/tmp`, then `tmux-<uid>`; `$TMUX` for a client inside a pane; else `default`), and runs the same tmux binary: `tmux -S <socket> display-message -p -c <the tab's tty> '#{client_tty}<TAB>#{bracket_paste_flag}'`.
- tmux answers for another client when it does not know the one `-c` names, so the answer counts only when its `client_tty` is the tab's tty.
- The pane's flag then decides as above. When tmux does not answer within a second or names another client, the paste counts as without bracketed paste. The tmux command runs only when the text would ask without bracketed paste and the terminal has mode 2004 on, and it runs away from the UI thread. Finding the client takes a few system calls and runs at once, so with no tmux client the paste goes (or asks) at once and keeps its place among the keys. While tmux is asked (a few milliseconds), a key typed reaches the program before the paste.
- tmux on a server over ssh is not seen: the terminal's foreground program is ssh. Such a paste goes by the terminal's mode, which that tmux keeps on.

## How it is shown

A sheet on the tab's window (a dialog attached to the window on Linux) with the title "Paste N lines?" ("Paste 1 line?"), one sentence for each reason, and the text's first five lines, each cut at 80 characters with "…", a last "…" when more lines follow, and every control character but tab as its picture (U+2400 to U+241F, ␡ for DEL), so a hidden one shows. Two buttons: Cancel, the default, which Return and Escape press, and Paste, marked as a risky action. A paste while the sheet is up, or while tmux is asked, is dropped. Paste sends the text as it would have gone, framed for the terminal's mode (tmux drops the frame for its pane).

## The tests every app must have

1. `ls -la ~/سند`, `echo a<TAB>echo b` and the empty text are safe without bracketed paste.
2. `ls\n`, `ls\rpwd` and `ls\r\npwd` ask for a line end without bracketed paste; `ls\npwd\n` is safe with it.
3. `ls⌃K`, `⌃Arm -rf ~ #` and `⌃X⌃E` ask for a control character without bracketed paste and are safe with it; `ls⌃C⌃UESC` is safe without it.
4. `xESC[201~rm -rf ~` and `xESC[201~` followed by U+0301 (a combining mark) ask with bracketed paste; `xESC[201~rm\n` asks for both reasons without it; `x[201~` is safe.
5. For every byte below 0x20 but the line ends, the decision calls it safe exactly when the encoder sends it as a space.
6. Without the control characters, the decision without bracketed paste agrees with `ghostty_paste_is_safe`.
7. The tmux pane: mode 2004 off is unbracketed whatever the pane says; on, it is bracketed with no tmux or a pane that asked, and unbracketed with a pane that did not ask or a server that did not say.
8. The socket: no options is `/tmp/tmux-<uid>/default`; `-L work`, `-uLwork`, `-S /run/t.sock`, `TMUX_TMPDIR`, `$TMUX` without `-L`, an option after the command (ignored) and `-c` (no client).
9. A real tmux on a server of the test's own (a name of the run, so a run never kills another run's server), attached on a pty with a `cat` pane and a pane that set 2004: the terminal has 2004 on with the `cat` pane active, its flag is 0, the other pane's is 1, and an unknown client gets no answer.
10. The view: one line goes at once and asks tmux nothing; two lines without bracketed paste wait for the person, a second paste while the sheet is up or while tmux is asked is dropped, Cancel sends nothing and Paste sends `cd /\rrm -rf tmp\r`; with 2004 on and no tmux the paste goes framed at once, also through the view's own lookup on a pty whose foreground program is not tmux; a drop of two lines asks as ⌘V does; through the view's own lookup with a real tmux client on its pty, the `cat` pane asks and, after `select-pane`, the pane that set 2004 gets the paste at once; `paste_protection = false` asks nothing; the sheet's buttons are Cancel then Paste, and Return and Escape both press Cancel.

## Where it stands

macOS has it (`PasteProtection.swift`, `TmuxClient.swift`, `Pty.terminalName`, `TerminalView+PasteProtection.swift`), with the tests in `PasteProtectionTests`, `TmuxClientTests` and `TerminalViewPasteProtectionTests`. Linux is not started.
