# Tab colours

## Who shares it and why

Both apps give each tab a colour by rules, so a person tells tabs apart at a glance: the tabs of production hosts red, the `Main` tmux session orange, a work folder blue. The rules live in the config file, which a person keeps in their dotfiles for both apps, so both apps must read them, match them and pick a colour the same way. A program's OSC 6 and the control socket's `color` are the same bytes and the same request on both platforms.

## The settings

`[tab_colors]` has four keys.

| Key | Value | Default |
| --- | --- | --- |
| `rules` | a list of strings on one line, each `"kind:pattern colour"` | `[]` |
| `style` | `"strip"`, `"title"` or `"both"` | `"both"` |
| `from_programs` | a boolean: a program may colour its own tab with OSC 6 | `true` |
| `icons` | a boolean: an icon in each tab of the tab bar (see "The tab's icon") | `true` |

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
- **The tab's icon** (`icons`): see the next section; while it shows, the title has no square.
- The tab bar's own colours are not changed: macOS gives no way to colour a native tab (see the macOS app's history), so neither app paints its tab bar. The icon is the app's own view, which the tab bar only places.

## The tab's icon

With `icons`, each tab shows an icon in the tab bar, as ⌘T's list of `[tmux] tabs` shows the line of the same thing. macOS puts it at the right end of the tab (`NSWindowTab.accessoryView`), also in full screen; GTK 4's `AdwTabPage` has an icon of its own.

1. **What the tab is:** a host when it is on one (the host ⌘T opened the tab for, else the first host of the `host` kind above), else the tmux session its client shows, else a shell.
2. **The look:** the first rule of `[tmux] picker` that matches: a host by `host:` rules, a session by `session:` rules and then by `layout:` rules (a layout's rule matches its session's name), a shell by `shell:` rules with the name `shell`. Without one, the kind's own: `network` in blue (palette 4) for a host, `terminal.fill` in green (palette 2) for a session, `apple.terminal` in cyan (palette 6) for a shell.
3. **The tint:** the rule's colour, else the tab's colour (above), else the kind's own. A symbol is drawn in two tones of the tint: its main layer in the tint, its other layers (the disk of `questionmark.circle.fill`) at 35% (on macOS with palette colours, since its tab bar draws a hierarchical symbol grey), 11 points, medium weight, in a box of 14 points; text (an emoji) in the system font at 11 points; an image file scaled down into the box; a symbol or a file that is not there shows `?`.
4. **The state over the look**, the most urgent first:
   - a program blocked (OSC 7501, the record the title's mark shows): `hand.raised.fill` (permission, or no kind), `questionmark.circle.fill` (question) or `key.fill` (auth), in red (palette 1), bouncing once;
   - a program that failed: `exclamationmark.triangle.fill` in red, bouncing once;
   - the progress (OSC 9;4): a ring that fills clockwise from the top, a line of 2 points over a track of the same colour at 30%; the tint for a percent, yellow (palette 3) paused, red for an error, full when the report has no percent; with no end (`indeterminate`) the look pulses;
   - a program that is done: `checkmark.circle.fill` in green, bouncing once;
   - a program at work: the look, pulsing while it works.
   A bounce plays when the icon comes, not again while it stays.
5. **A tab behind** the selected tab of its window shows its icon at 55% opacity, as the tab bar dims those titles.
6. **The connection** of an ssh tab that connects again (`[tmux] reconnect`) goes over everything above, since the tab's records are old while it waits: `network.slash` in red, bouncing once, while the connection is lost; `arrow.triangle.2.circlepath` in yellow, turning, while it connects again.
7. **The badge** at the icon's top right, the first that holds:
   - when more than one of the tab's records waits for the person (blocked, failed or done, not seen; the tab's own and its tmux panes'), their count in a disk of 9 points, red when one is blocked or failed, else green, and `9+` above 9;
   - when the shell's last command failed (OSC 133 D with an exit status that is not 0), a red dot of 5 points, until the next command starts (OSC 133 C);
   - when output came while the tab was behind the selected tab, a dot in the theme's text colour, until the tab is selected. Output counts when it changed a row other than the screen's first and last, so a status bar's clock (tmux's) does not mark a tab.
8. **The tooltip** of the tab says what the icon shows, one line each, in this order: the connection ("Connection lost: press Return to connect again", "Connecting again"); the record the icon shows (its app or title, its state as the agents view says it, "since" the clock's time it took the state, then its message on a line of its own); "N agents wait for you"; the progress ("Progress 40%", "Paused", "Failed", "In progress"); "The last command failed (exit N)"; "New output"; "Host: name" or "tmux session: name". A shell's tab with nothing to say has no tooltip.
9. **A click on the icon** while it shows a permission request that waits for a click on its notice (`ctl ask`) opens a popover below the icon: the agent and its state, its message, the rule Always Allow keeps when the ask offers it, and Deny, Always Allow (only then) and Allow (the default button). A click answers the ask as the same button of the notice does, the notice goes, and the popover closes; it closes with no answer when the person clicks elsewhere. While no such ask waits, a click on the icon goes to the tab.
10. **Menus:** the Window menu's item of each tab and each line of the agents' menu in the menu bar show the icon's picture, still, with its badge; an agent's line shows its own record's state over its tab's look.
11. **The title beside it:** while the tab bar shows (a window with more than one tab, or the tab bar shown by the person), the title has no colour square, no program status mark and no progress, since the icon shows them; the connection's mark, the bell, the broadcast's mark and the lock stay. With one tab the tab bar is hidden, and the title has all its marks again. A saved session and a closed tab keep the title as before.
12. With `icons = false` there is no icon, no badge, no tooltip and no picture in the menus, and the title has its marks as without a tab bar.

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
15. The icon's look: each kind's own; `[tmux] picker`'s host, session, layout (by the session's name) and shell rules; the rule's colour over the tab's, the tab's over the kind's.
16. The icon's state: each blocked kind, an error, a ring for a percent, paused and an error, a pulse for no end, done and at work; blocked and error over the progress, the progress over done and at work.
17. The tab: an icon in each tab of a window, the one behind dimmed and the dimming following the selection; the title without the marks while the tab bar shows and with them when the tab is alone again; no icon with `icons = false`, also after a reload.
18. The marks: a lost connection and one that connects again over a working agent; the count only from two waiting records, red with a blocked one; a failed command's red dot, gone at the next command; new output in a tab behind as a dot, not for a change of only the first or last row, gone when the tab is selected, and none in the tab in front.
19. The tooltip: every line in its order; none for a shell with nothing to say.
20. The ask: the icon takes a click only while an ask waits; the popover's buttons (Always Allow only when offered) answer once, the notice goes, and the icon gives clicks to the tab again.

## State

macOS has it (`TabColors.swift` and `Terminal+TabColor.swift` in the core, `TerminalView+TabColor.swift` in the app). Linux not started.
