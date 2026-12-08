# Terminfo

## Who shares it and why

Programs read the terminfo entry that `TERM` names to know what a terminal can do. With `TERM=xterm-256color`, tmux assumes only the 256 colours and the xterm basics and holds back what Elabrava does beyond them: curly and coloured underlines, OSC 8 links, synchronized output, the cursor's shape and colour. Both apps carry the same entry, `xterm-elabrava`, so a program behaves the same on macOS and on Linux, and an entry installed on a server serves both.

## The data

The source is `Support/xterm-elabrava.terminfo`: `use=xterm-256color`, and before it only what the engine parses and the app shows or answers.

| Capability | Text | What it is |
| --- | --- | --- |
| `Tc` | (boolean) | direct colour, SGR 38;2 and 48;2 (tmux's RGB) |
| `tsl`, `fsl` | `\E]2;`, `^G` | the window title, OSC 2 |
| `kbs` | `^?` | Backspace sends DEL (macOS's xterm-256color says `^H`) |
| `Smulx` | `\E[4:%p1%dm` | the underline styles: 0 none, 1 single, 2 double, 3 curly, 4 dotted, 5 dashed |
| `Setulc`, `Setulc1`, `ol` | `\E[58:2::r:g:bm`, `\E[58:5:%p1%dm`, `\E[59m` | the underline's colour: RGB, a palette colour, the default |
| `Smol`, `Rmol` | `\E[53m`, `\E[55m` | overline |
| `smxx`, `rmxx` | `\E[9m`, `\E[29m` | strikethrough |
| `Ss`, `Se` | `\E[%p1%d q`, `\E[0 q` | the cursor's shape (DECSCUSR); `Se` gives back the configured shape |
| `Cs`, `Cr` | `\E]12;%p1%s\007`, `\E]112\007` | the cursor's colour |
| `Ms` | `\E]52;%p1%s;%p2%s\007` | the clipboard, OSC 52, as far as `[clipboard] write` allows |
| `Sync` | `\E[?2026%?%p1%{1}%-%tl%eh%;` | synchronized output, mode 2026 |
| `fe`, `fd` | `\E[?1004h`, `\E[?1004l` | focus reports |
| `Eneks`, `Dseks` | `\E[>4;2m`, `\E[>4m` | extended keys (modifyOtherKeys 2) |
| `Hls` | `\E]8;%?%p1%l%tid=%p1%s%;;%p2%s\E\\` | OSC 8 links, with an optional id |
| `Enmg`, `Dsmg`, `Clmg`, `Cmg` | `\E[?69h`, `\E[?69l`, `\E[s`, `\E[%i%p1%d;%p2%ds` | left and right margins (DECSLRM) |
| `Spb` | `\E]9;4;%p1%d;%p2%d\E\\` | the progress bar, OSC 9;4 |
| `Swd` | `\E]7;` (ended by `fsl`) | the working directory, OSC 7 |
| `E3` | `\E[3J` | clear the history |
| `mc0@`, `mc4@`, `mc5@`, `mc5i@`, `meml@`, `memu@` | (cancelled) | no printer, no memory lock |

The names are `xterm-elabrava|elabrava|Elabrava terminal emulator`; `TERM` is the first, as tcell needs.

**The 4096-byte limit.** macOS's ncurses (6.0) reads no compiled entry over 4096 bytes in the legacy format, and xterm-256color alone takes 3462. So the entry leaves out what programs do without: `Su`, `setrgbf` and `setrgbb` (tmux and Neovim take `Tc`), `XM` and `xm`, `BD`, `BE`, `PS` and `PE` (programs set bracketed paste themselves), `kxIN` and `kxOUT`, `fullkbd`, `RV`, `XR`. It is compiled with macOS's own `/usr/bin/tic -x`, which writes the legacy format and fails above the limit, and it comes out at 3913 bytes. Ncurses 6.1 and later read it too.

## What each app does

1. **The build** compiles the source with `tic -x` into the app (`Contents/Resources/terminfo` on macOS), which holds it under `78/xterm-elabrava` (macOS) or `x/xterm-elabrava`.
2. **The pty** sets `TERM=xterm-elabrava` and `TERMINFO` to that folder when the compiled entry is there, else `TERM=xterm-256color` and leaves `TERMINFO` alone. ncurses still finds every other entry: it searches `TERMINFO`, `~/.terminfo`, `TERMINFO_DIRS` and the system's folder. A `TERMINFO` of the person's own goes to the front of `TERMINFO_DIRS` (with an empty item after it, which is the system's folder).
3. **XTGETTCAP `TN`** gives the same name as `TERM` (see the [identity spec](identity.md)).
4. **ssh, with the integration** (zsh, bash and fish, see [shell integration](shell-integration.md)). A host does not have the entry, and a program there with `TERM=xterm-elabrava` says "unknown terminal type". The integration defines an `ssh` function that runs ssh with `TERM=xterm-256color`. With `[shell_integration] ssh_terminfo = true` (false by default, since it writes to the host), the first connection to a host (user, host name and port, from `ssh -G`) that opens a terminal first sends `infocmp -0 -x xterm-elabrava` to `sh -c 'tic -x -o ~/.terminfo - && infocmp -x xterm-elabrava'` on the host, over a connection of its own (`-T`, `ControlMaster=yes`, `ControlPersist=no`, its own `ControlPath`, `ClearAllForwardings=yes`), and notes the host in `ssh-terminfo` in the state folder; that host then gets `TERM=xterm-elabrava`. A failed install prints one line and the session goes on with xterm-256color. When ssh itself failed (exit status 255: no connection, no login) or a signal ended it (above 128: ^C at the password prompt), the next connection tries again; when the host's command failed (no `tic` there), the state folder notes `user@host:port no`, and that host gets xterm-256color without another try until the person removes the line. With `-t` (or `-tt`), with or without a command, a host already noted gets `xterm-elabrava` and nothing is installed (the install would get a terminal, and tic would not see the end of its input). ssh opens no terminal, and nothing is installed, with a command after the host (without `-t`), `-N`, `-W`, `-G`, `-O`, `-Q`, `-V`, `-T`, `-f`, `RequestTTY no`, a `SessionType` other than default, `StdinNull`, `ForkAfterAuthentication` or a `RemoteCommand`, or when standard input or output is not a terminal. A `TERM` other than `xterm-elabrava` (a tmux pane) goes to ssh unchanged. Ghostty's `ssh-env` and `ssh-terminfo` are the model.
5. **Without the integration** (another shell, `[shell_integration] enabled = false`), ssh sends `xterm-elabrava`, and on a host without the entry curses programs (less, vim, htop) say "unknown terminal type" or work as a dumb terminal. The README says the two fixes: `SetEnv TERM=xterm-256color` in `~/.ssh/config`, or the entry on the host with `infocmp -x xterm-elabrava | ssh host -- tic -x -`.

## The tests every app must have

- The source compiles with the system's `tic -x`, under 4096 bytes, and the system's `infocmp -x xterm-elabrava` reads it with `TERMINFO` set; `infocmp xterm-256color` still works with the same `TERMINFO`.
- Each capability, as `tput -T xterm-elabrava` writes it, has its effect on a terminal: `Smulx 3` a curly underline, `Smulx 4` and `Setulc 16744448` a dotted one in `#ff8000`, `ol` the default colour, `Setulc1 1` a palette colour, `Smol`/`Rmol` and `smxx`/`rmxx` on and off, `Ss 6` a bar and `Se` the block again, `Cr` the cursor colour from before `OSC 12`, `Sync 1` a render hold and `Sync 2` its end, `fe` focus reports on and `fd` off, `Eneks` then ⌃C gives `CSI 27;5;99~` and `Dseks` then ^C, `Enmg` with `Cmg 2 4` keeps `abcdef` written at column 2 in columns 2 to 4 of two rows, `Spb 1 40` a report of 40%, `Swd` `file://localhost/tmp` `fsl` the folder `/tmp`, `tsl` `build` `fsl` the title, `E3` an empty history, and `kbs` the bytes of the Backspace key.
- The capabilities with text parameters read as written: `Cs`, `Hls` and `Ms`; and an OSC 8 link as tmux writes it with `Hls` (`\E]8;id=1;https://example.com/a\E\\here\E]8;;\E\\`) is a link to that URI on "here".
- The environment: with the entry, `TERM=xterm-elabrava` and `TERMINFO` its folder; a `TERMINFO` of the person's own as `/h/ti:` in `TERMINFO_DIRS` (or `/h/ti:/opt/ti` with `TERMINFO_DIRS=/opt/ti`); without the entry `TERM=xterm-256color` and `TERMINFO` as it was.
- ssh, with a fake ssh in the path: off, `ssh host` and `ssh -p 2222 host uname` run with `TERM=xterm-256color`; on, the first `ssh host` sends the entry once and both `ssh host` run with `xterm-elabrava`, `ssh host uname` and `ssh -N host` with `xterm-256color` and no install, and the state folder's `ssh-terminfo` holds `user@host:22`. `ELABRAVA_SSH_TERMINFO` is not in the shell's environment. A host where the install fails on the host (exit status 1) is tried once: two `ssh host` give one install, both with `xterm-256color`, and the cache holds `user@host:22 no`; a host ssh cannot reach (255) is tried at each connection. `ssh -t host` before the install gets `xterm-256color` and no install; after it, `ssh -t host top` and `ssh -tt host` get `xterm-elabrava`.
- The pty: a pipe of the app's without close-on-exec is not open in the program (the pipe's reader sees its end while the program runs).

## Where it stands

macOS has it (`Support/xterm-elabrava.terminfo`, `Terminfo.swift`, `Pty.swift`, `Support/shell-integration/zsh/elabrava-integration`, `Support/shell-integration/ssh-terminfo.sh` for bash and fish, `TerminfoTests`, `ZshIntegrationTests`, `BashFishIntegrationTests`). Linux is not started.
