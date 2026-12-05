# Program status (OSC 7501)

## Who shares it and why

A long-running program (a coding agent, a build, a deploy) tells the terminal what it is doing: working, done, or blocked on the person. Both apps must keep the same records from the same bytes, show the same mark in the tab's title, notify at the same moments and give agents the same answer through the control socket, so that an agent that drives Elabrava works the same on macOS and on Linux.

## The data

The report is `ESC ] 7501 ; key=value:key=value… ST` (ST is `ESC \` or BEL), from the program status protocol (`https://www.superlogical.com/rex/docs/build/program-status`). libghostty-vt parses and checks it in both apps and gives only valid reports. For example `ESC ] 7501 ; state=blocked:kind=permission:app=terraform:msg=QXBwbHk/ ST` is blocked, for permission, app `terraform`, message `Apply?`.

| Key | Value |
| --- | --- |
| `state` | `idle`, `working`, `done`, `blocked`, `error`, or `clear` (not a state: removes records) |
| `kind` | for `blocked` only: `permission` (approval), `question` (an answer to type), `auth` (a login, a password, a token); none when the program did not say or sent a kind the library does not know |
| `progress` | 0 to 100, for `working` and `blocked`; none otherwise or out of range |
| `id` | the record; empty for the program itself; `/` makes a child (`build/test` is under `build`) |
| `app` | a name for machines (`cargo`, `claude-code`) |
| `title` | base64; a short label for people |
| `msg` | base64; one line for people |

The support query `ESC ] 7501 ; ? ST` is answered by the library: `ESC ] 7501 ; ?:states=idle,working,done,blocked,error:kinds=permission,question,auth ST`. A full reset (RIS) gives a `clear` with no id.

## The settings

```toml
[agent_status]
enabled = true   # false: reports are dropped, the query gets no answer, the records go
notify = true    # a notification when a record becomes blocked or done behind
```

The notifications also need `[notifications] desktop`. A value that is not a boolean is refused and keeps the default.

## The records

Each tab keeps its own records, as the protocol says:

1. One record per id. A report replaces its record whole: a value the report leaves out is gone.
2. `clear` removes the record with its id and every record under it (`build` takes `build/test`, not `builder`); a `clear` with no id removes all.
3. A record with no app takes the app of its nearest ancestor that has one (`us-east/db` takes the root's `deploy`; `eu-west/db` takes `eu-west`'s `terraform`).
4. At most 256 records; a new one past that removes the one updated longest ago.
5. The text (`app`, `title`, `message`) loses control characters (each becomes a space), the Unicode format characters (direction overrides and isolates, zero-width characters) except the zero-width non-joiner (U+200C) that Persian needs, and white space at its ends.
6. **The tab's status** is its most urgent record: blocked, then error, then working, then done, then idle; the one updated last among equals.
7. **When records go:** the shell's prompt start (OSC 133 A) removes the idle, working and blocked records. A working or blocked report notes the pty's foreground process group at that moment; when that group holds no process but the shell (the program ended, also without a shell integration prompt, as after `ssh`, in a nested shell, in a shell without job control or without OSC 133, or before its report was read), the working and blocked records go. A stopped program (⌃Z) is still in its group and keeps them. The tab being shown (its window becomes focused) removes the done and error records, also when the tab was in front as they came. `[agent_status] enabled = false` removes all.

## What each app does

1. **The mark** goes at the front of the tab's title: `●` working, `✓` done, `✋` blocked for permission or with no kind, `❓` blocked with a question, `🔑` blocked for a login, `❗` error, none for idle. The title is the secure input's lock, then the status's mark, then the bell's mark, then the progress badge, then the program's title, joined by single spaces: `✋ 🔔 5% vim`, `🔒 🔑 ssh`.
2. **A notice** comes when a record becomes blocked or done, or says a new kind or a new message while it is, in a tab that is not in front, with `notify` on. In front means: the app is active, the tab's window is focused and not minimized, and the tab is the selected one of its group (the quick terminal's panel counts as in front while it has the keys).
3. **The 3-second limit.** A tab sends at most one notice in 3 seconds, but a blocked notice waits only for an earlier blocked one, so a done does not hide it. A notice the limit holds back is not lost: the tab keeps the last one held back, and at the end of the 3 seconds it goes once, with the record as it stands then, if that record is still blocked or done, still differs from what the last notice said, and the tab is still not in front. A later held-back notice in the same window replaces the earlier one.
4. **The notice's text.** The title names the program (its `title`, else its `app`, else "A program") in a first strong isolate (U+2068 … U+2069): "<name> asks for permission", "<name> asks a question", "<name> needs you to log in", "<name> needs you" (blocked, no kind), "<name> is done". The body is the message (cut to 199 characters and "…" when longer than 200), then a line that says the tab: `In the Elabrava tab “<tab title>”.`, with the tab's title isolated too, or `In an Elabrava tab.` when it has none. The isolates keep a right-to-left name from turning the whole line right to left, since the cleaning removed the program's own marks.
5. **The app icon's badge** is the number of tabs whose status is blocked, or none when no tab is. It is counted again on each change and after a tab or a window closes.
6. **The control socket.** `status` takes a report for a tab from a program that cannot write on its screen (an agent's hook): `state` and the keys of the data, as text (`title` and `msg` are not base64 here; the app encodes them), for `tab`, or for a tmux `pane` (`tmux-tabs.md`, 16); it answers the tab as `list` gives it. `list` gives each tab's `status`: null with no record, else the current record as `{"state", "kind", "percent", "id", "app", "title", "message"}` (text the program did not send is null) with `records`, every record sorted by id. `wait` with `status=<state>` (`idle`, `working`, `done`, `blocked`, `error`, or `none` for no record) returns when the tab's status has that state; `clear`, any other name, or `status` with `text` or `regex` is a `bad_request`. `wait` looks again on every change of the records, also one with no output (the tab shown, a reload).

## How it is shown on each platform

- **macOS.** The notice goes through `UNUserNotificationCenter`; the badge is `NSDockTile.badgeLabel`.
- **Linux.** The notice goes through `GNotification` (or `org.freedesktop.Notifications`); the badge is the `count` of the `com.canonical.Unity.LauncherEntry` D-Bus signal, which docks and panels that support it show; on a desktop without one there is no badge. The foreground process group is `tcgetpgrp` on the pty's master on both platforms; its members come from `proc_listpids` with `PROC_PGRP_ONLY` on macOS and from `/proc/*/stat` (field 5) on Linux.

## The tests every app must have

- Each state from bytes: `state=working:app=cargo:progress=40` is working, 40, `cargo`; `state=blocked:kind=permission:app=terraform:msg=QXBwbHk/` is blocked, permission, `Apply?`; `state=blocked:kind=question:id=a/b:title=UGxhbg==` has id `a/b`, title `Plan`; `kind=auth`; `done`; `error`; `idle`; `state=clear:id=a`; a Persian `msg` (`تمام شد` in base64) survives; `state=sleeping` gives nothing; `state=working` then `ESC c` ends with a clear with no id.
- The query: answered with `ESC ] 7501 ; ?` and `blocked` in it while enabled; nothing with `enabled = false`, and no reports.
- The cleaning: ` a\u{202E}b\u{200B}c\td ` is `abc d`; `می\u{200C}خواهم` keeps its ZWNJ; a kind goes only with blocked; a percent of 101 is none.
- A report replaces its record: working with app and message, then working with neither: the record has neither.
- `clear`: records `""`, `build`, `build/test`, `builder`, `deploy`; clear `build` leaves `""`, `builder`, `deploy`; again changes nothing; a clear with no id leaves none and `list` gives null.
- The app from the ancestor: root `deploy`, `us-east/db`, `eu-west` with `terraform`, `eu-west/db` give `deploy`, `terraform`, `terraform`, `deploy` (sorted by id).
- The most urgent: done `a`, then working `b` shows working; blocked `c` and error `d` show `c`; blocked `e` after it shows `e`; `records` has 5.
- What goes: idle, working, blocked, done, error; a prompt leaves done and error; a second prompt changes nothing; shown leaves none. The foreground group: a program in its own group reports working, then its group empties: the working record goes, a done record stays; in the shell's own group, the record goes when only the shell is left; while a process other than the shell is in the group, it stays.
- The limit: 257 records keep 256, without the first.
- Notices: in front, or with notify off, none; working never notifies; blocked behind at 10 notifies; the same report at 11 does not; a new message at 12 is held back and goes at 13 with that message if still blocked and behind; done at 30 notifies; error and idle never notify.
- The held-back notice is dropped when, by the end of the window, the record is no longer blocked or done, or the tab came to the front.
- A done does not hide a blocked: done at 0 notifies; blocked at 1 notifies; another blocked at 2 and a done at 3 are held back; a done at 4.5 notifies.
- The notice's text: `claude-code` blocked for permission with `Edit main.swift?` in tab `~/src` gives the title `⁨claude-code⁩ asks for permission` and the body `Edit main.swift?` then `In the Elabrava tab “⁨~/src⁩”.`; a question with title `Plan` and no tab gives `⁨Plan⁩ asks a question` and `In an Elabrava tab.`; auth with no name gives `A program needs you to log in`; blocked with no kind `A program needs you`; done `cargo` gives `⁨cargo⁩ is done`; a 300-letter message is cut to 199 and `…`; a Persian title `دستیار` stays in its isolate.
- The marks: `●`, `✓`, `❗`, none for idle, `✋` for blocked and for permission, `❓`, `🔑`; the title `✋ 🔔 5% vim` for blocked, the bell and 5 %; `vim` for idle and for none.
- The settings: the defaults are both true; `enabled = false` with `notify = 3` turns it off and refuses `agent_status.notify`.
- `wait`: `status=blocked` and `status=none` parse; `clear`, `busy`, and `status` with `text` are refused; `status=done` matches a done status and not the screen text `done` with no status; `none` matches no status.
- The badge: two tabs blocked show 2; closing one shows 1; none blocked shows no badge.

## Where it stands

macOS has the records, the mark, the notices with the 3-second limit, the badge and the control socket (`AgentStatus.swift`, `Terminal+AgentStatus.swift`, `TerminalView+AgentStatus.swift`, `ElabravaApp+AgentStatus.swift`, `Control.swift`). In 0.4.0 a notice the limit holds back is dropped, and only the prompt start removes working and blocked records; 0.4.1 adds the held-back notice and a first foreground rule (the shell taking the terminal back), and 0.4.2 the rule written here. Linux is not started.
