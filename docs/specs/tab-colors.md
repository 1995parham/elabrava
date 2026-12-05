# Tab colours

## Who shares it and why

Both apps give each tab a colour by rules, so a person tells tabs apart at a glance: the tabs of production hosts red, the `Main` tmux session orange, a work folder blue. The rules live in the config file, which a person keeps in their dotfiles for both apps, so both apps must read them, match them and pick a colour the same way. A program's OSC 6 and the control socket's `color` are the same bytes and the same request on both platforms.

## The settings

`[tab_colors]` has three keys.

| Key | Value | Default |
| --- | --- | --- |
| `rules` | a list of strings on one line, each `"kind:pattern colour"` | `[]` |
| `style` | `"strip"`, `"title"` or `"both"` | `"both"` |
| `from_programs` | a boolean: a program may colour its own tab with OSC 6 | `true` |

```toml
[tab_colors]
rules = ["host:prod-* #e5484d", "session:Main #fd9720", "folder:~/work/** blue", "title:*vim* magenta"]
```

A rule is read so:

1. The colour is the last word (after the last space or tab). It is `#rgb`, `#rrggbb` (case ignored), or a name of the theme's 16 colours: `black`, `red`, `green`, `yellow`, `blue`, `magenta`, `cyan`, `white` (palette 0 to 7) and the same with `bright-` (`bright-red` is palette 9). A name is the colour of the theme that shows, so it changes with light and dark.
2. The kind runs from the start to the first `:`, case ignored: `host`, `session`, `folder` or `title`.
3. The pattern is what is between, trimmed; it may hold spaces and colons. It must not be empty.

A rule that cannot be read makes the key not valid, as any key with a value that is not valid: the problem names the rule's place, its text and what is wrong, for example `tab_colors.rules (rule 2, "hots:prod red": the kind is host, session, folder or title)`. The messages are "a rule is "kind:pattern colour"", "the kind is host, session, folder or title", "the pattern is empty" and "the colour is #rgb, #rrggbb or a name such as red or bright-blue". A `rules` that is not a list of strings is not valid either.

## The patterns

- `*` is any run of characters, `?` one character. Every other character is itself. Case is ignored (Unicode lower case on both sides).
- A character is a Unicode scalar, not a grapheme cluster: the zero-width non-joiner of a Persian name joins the letter before it into one grapheme, and `session:کار*` must still match `کار‌ها`.
- The whole text must match: `vim` does not match `nvim`; `*vim*` does.
- In a `folder` pattern, `*` and `?` do not match `/`, `**` matches any run with `/`, a `~` alone or before `/` at the start is the home folder, a `/` at the end of the pattern or of the folder is dropped (but `/` itself stays), and a pattern that ends in `/**` also matches the folder before it: `~/work/**` is `~/work` and every folder in it.

## What a tab has

| Kind | What the rule matches | Where it comes from |
| --- | --- | --- |
| `host` | each host the tab is on; a match of any is a match | the host of an ssh tab that ⌘T's tmux list opened; the host of the shell's last folder report (OSC 7) when it is not this computer; the destination of the ssh command that runs now, from the command line the shell integration reports (OSC 133 C), without the user, and without the port of an `ssh://` URL |
| `session` | the tmux session the tab's client shows | `[tmux] tabs`: the session the app opened the tab for, then the session tmux names for the tab's client pid, looked at every 2 seconds while a `session` rule is there |
| `folder` | the shell's folder on this computer | OSC 7; a folder on another host is none |
| `title` | the tab's title before any mark | the program's title (OSC 0 or 2), else the title the app gave the tab (a tmux session's name); an empty title is none |

A rule of a kind the tab has none of does not match. The ssh command line is read as a shell splits it (single and double quotes, backslashes); words before `ssh` that set a variable are skipped, the program is `ssh` or a path that ends in `/ssh`, and OpenSSH's options that take a value (`BbcDEeFIiJLlmOoPpQRSWw`) take the rest of their word or the next word.

## The colour of a tab

1. The colour the control socket's `color` chose, when one is chosen.
2. Else the colour of the first rule that matches.
3. Else, with `from_programs`, the colour the program set with OSC 6.
4. Else none.

The colour is picked again when the title, the folder report, a command's start or end, the tmux session, the program's OSC 6, the chosen colour or the settings change (a reload, and light and dark, for a theme name).

## OSC 6

iTerm2's tab colour: `ESC ] 6 ; 1 ; bg ; red ; brightness ; N ST`, and the same with `green` and `blue`, N from 0 to 255, sets one part of the program's colour; the parts it has not set are 0. `ESC ] 6 ; 1 ; bg ; * ; default ST` takes the colour away. Both BEL and ST end it. Anything else that starts with `6;` is ignored. A full reset (RIS) leaves the colour. libghostty-vt does not implement OSC 6, so each app reads it from the library's callback for sequences it does not implement.

## What each app shows

- **The strip** (`strip` and `both`): a line 3 points high across the top of the terminal, right under the title bar and the tab bar, over the padding. It takes no clicks. A program's progress bar goes right below it while both show, so neither hides the other.
- **The title's square** (`title` and `both`): a tab's title is plain text on both platforms, so the colour shows as the emoji square nearest to it, 🟥 🟧 🟨 🟩 🟦 🟪 🟫 ⬛ or ⬜, before the title and its marks, after the lock of secure input: `🔒 🟥 ● 42% make`. The nearest is by the "redmean" distance to the squares' colours #e0393e, #f4900c, #fdcb58, #78b159, #55acee, #aa8ed6, #c1694f, #31373d and #e6e7e8. A saved session and a closed tab keep the title without the square.
- The tab bar's own colours are not changed: macOS gives no way to colour a native tab (see the macOS app's history), so neither app paints its tab bar.

## The control socket

- `color` with `tab` and `color`: `#rgb`, `#rrggbb` or a theme name sets the tab's chosen colour; an empty string, null or no `color` takes it away, and the rules decide again. Anything else is `bad_request`. It answers the tab as `list` gives it.
- `list` gives each tab's `color` as `#rrggbb`, or null.
- `Elabrava ctl color tab=1 color=#e5484d`; `color=` clears. The MCP server has `elabrava_color`.

## Tests every app must have

1. Rules read: `host:prod-* #e5484d`, a kind in upper case, a title pattern with spaces, a pattern with a colon, `#f80` as `#ff8800`, `bright-blue` as palette 12.
2. Each problem message above, and the problem of the second of two rules with its place and text; the key refused at launch and a change refused after launch with that message.
3. Case: `host:PROD-*` matches `prod-db`; `title:vim` does not match `nvim`.
4. Persian: `session:کار*` matches `کار‌ها` (with a ZWNJ), `session:کار` does not, `title:?ردا` matches `فردا`, `folder:~/پروژه/**` matches a folder in it.
5. Folders: `~/work` matches `~/work` and `~/work/` but not `~/work/app`; `~/work/*` matches `~/work/app` but not `~/work/app/src` or `~/work`; `~/work/**` matches `~/work`, `~/work/app/src`, not `~/workshop`; `**/node_modules/**`; `/tmp/??`; `~`; `/`.
6. Outside folders `*` crosses `/`.
7. A tab with no session, folder or title matches no rule of that kind; an empty title is none.
8. The first rule that matches wins, whatever comes after it.
9. A theme name gives the light theme's colour in light and the dark one's in dark, and changes when the theme does.
10. The chosen colour goes over the rules, the rules over the program's, and the program's only with `from_programs`.
11. OSC 6: the three parts make `#e5484d`; a repeat changes nothing; `6;1;bg;*;default` clears; a value above 255, another part name, `fg` and a missing value are ignored; text around the reports is still text.
12. ssh command lines: `ssh deploy@prod-1 uptime`, `-p 2222`, `-p2222 -tt`, `-tp 2222`, a quoted `-o` value, `--`, `ssh://me@prod-7:2222`, `TERM=… /usr/bin/ssh`; none for `ssh`, `ssh -p 22`, `sshfs …` and `echo ssh prod`. The host goes when the command ends.
13. The square: the nearest square of a set of colours (red, orange, yellow, green, blue, purple, brown, near black, near white); the order with the lock and the progress; a session's title without the square.
14. The strip: shown with `strip` and `both`, not with `title`; the progress bar below it while both show and at the top when it goes; drawn in the window's picture in its colour, with the terminal's background below it.

## State

macOS has it (`TabColors.swift` and `Terminal+TabColor.swift` in the core, `TerminalView+TabColor.swift` in the app). Linux not started.
