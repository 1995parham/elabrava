# Identity queries

## Who shares it and why

Programs ask the terminal what it is and what it can do, and change what they send by the answer: Neovim turns on its OSC 52 clipboard when DA1 lists 52, vim reads DA2's version as an xterm patch level, and tmux and Neovim ask XTVERSION and XTGETTCAP. Both apps must give the same answers, so a program behaves the same on macOS and on Linux, and the same `TERM`, so a program over ssh finds its terminfo entry.

## The data

libghostty-vt parses each query and writes the reply in both apps; the app gives the answers through the library's callbacks.

| Query | Reply | Notes |
| --- | --- | --- |
| DA1 `CSI c` or `CSI 0 c` | `CSI ? 62 ; 6 ; 22 ; 52 c` | VT220 (62), then the features |
| DA2 `CSI > c` | `CSI > 1 ; 0 ; 0 c` | VT220 (1), firmware version 0, ROM 0 |
| DA3 `CSI = c` | `DCS ! \| 00000000 ST` | unit id 0 |
| XTVERSION `CSI > q` | `DCS > \| Elabrava <version> ST` | the app's version, such as `Elabrava 0.4.0` |
| XTGETTCAP `DCS + q 544E ST` (`TN`) | `DCS 1 + r 544E = <hex of xterm-elabrava> ST` | the terminfo name, as `TERM` |

**DA1's features** list only what the engine does:

- `6`: selective erase (DECSCA with DECSED and DECSEL). A test proves it.
- `22`: ANSI colour.
- `52`: the clipboard (OSC 52), only while `[clipboard] write = "allow"`, read at each query. With `write = "deny"` the reply is `CSI ? 62 ; 6 ; 22 c`.
- No `4` (sixel): images come with the kitty graphics protocol. No `1` (132 columns).

**DA2 keeps version 0,** as the library's default does: vim reads the version as an xterm patch level and changes what it sends. The app's version goes only in XTVERSION.

**XTGETTCAP:** `TN` answers the terminfo name. Every other key is answered by the library from Ghostty's own `xterm-ghostty` capabilities (for example `Ms`, which Neovim also tries for OSC 52).

**TERM** is `xterm-elabrava`, Elabrava's own terminfo entry, in the environment of every tab's program, with `TERMINFO` naming the folder the app carries it in; a build without the compiled entry (the tests) gives `xterm-256color` and no `TERMINFO`. `TN` reports the same name, so the two cannot disagree. A full reset (RIS) keeps it. The apps also set `COLORTERM=truecolor` and `TERM_PROGRAM=Elabrava`. The entry, and what a host reached with ssh gets, are in the [terminfo spec](terminfo.md).

**The clipboard read stays denied by default.** DA1 52 advertises the write only. With `[clipboard] read = "deny"` (the default) an OSC 52 read gets the library's empty answer at once (`ESC ] 52 ; c ; ST`), so Neovim's paste through OSC 52 gets nothing at once and does not wait for its time-out. See the clipboard spec.

## What each app does

1. Each app answers with the table's replies, through the library's callbacks (device attributes, XTVERSION, the terminfo name).
2. **The version** is the app's own release (`CFBundleShortVersionString` on macOS; the package's version on Linux). A build that is not the released app (the tests) reports `0.0.0`, so a test is the same on every machine. The library reads the XTVERSION text after the callback returns, so the text must stay alive for the whole process.
3. The pty's environment sets `TERM` from the same constant that `TN` reports.

## The tests every app must have

- DA1: `CSI c` and `CSI 0 c` answer `CSI ? 62 ; 6 ; 22 ; 52 c`; with `write = "deny"`, `CSI ? 62 ; 6 ; 22 c`.
- The read stays denied: the default read is `deny`; DA1 has 52; `ESC ] 52 ; c ; ? ESC \` answers `ESC ] 52 ; c ; ESC \`.
- DA2 answers `CSI > 1 ; 0 ; 0 c`; DA3 answers `ESC P ! | 00000000 ESC \`.
- XTVERSION in a test answers `ESC P > | Elabrava 0.0.0 ESC \`.
- XTGETTCAP `ESC P + q 544E ESC \` answers `ESC P 1 + r 544E = 787465726D2D656C616272617661 ESC \` in the app (`787465726D2D323536636F6C6F72`, xterm-256color, without the compiled entry); after `ESC c` the same.
- Selective erase: `CSI 1 " q` `ab` `CSI 0 " q` `cd` `CSI ? 2 K` leaves `ab`.
- The pty: a program's environment has `TERM=xterm-elabrava` with `TERMINFO` (`TERM=xterm-256color` without the entry), `COLORTERM=truecolor` and `TERM_PROGRAM=Elabrava`.

## Where it stands

macOS has it (`Terminal+Identity.swift`, `Terminfo.swift`, `Pty.swift`). Linux is not started.
