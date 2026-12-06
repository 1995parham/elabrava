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
menu_bar = false # an item in the menu bar (a tray icon on Linux) with the counts and a menu of the agents
```

The notifications also need `[notifications] desktop`. A value that is not a boolean is refused and keeps the default.

## The records

Each tab keeps its own records, as the protocol says:

1. One record per id. A report replaces its record whole: a value the report leaves out is gone.
2. `clear` removes the record with its id and every record under it (`build` takes `build/test`, not `builder`); a `clear` with no id removes all.
3. A record with no app takes the app of its nearest ancestor that has one (`us-east/db` takes the root's `deploy`; `eu-west/db` takes `eu-west`'s `terraform`).
4. At most 256 records; a new one past that removes the one updated longest ago.
5. The text (`app`, `title`, `message`) loses control characters (each becomes a space), the Unicode format characters (direction overrides and isolates, zero-width characters) except the zero-width non-joiner (U+200C) that Persian needs, and white space at its ends.
6. **The tab's status** is its most urgent record that was not seen (8): blocked, then error, then working, then done, then idle; the one updated last among equals.
7. **A pane's records.** A report through the control socket's `status` with `pane` (`tmux-tabs.md`, 16), or one an OSC 7502 names a pane for ([remote-program-status.md](remote-program-status.md)), keeps the pane with its record. One record per pane and id: a pane's records are apart from the tab's own and from each other pane's, so two agents in two windows of one tmux session are two records; a `clear` reaches only its own pane's records (or the tab's own, for a report with no pane), and a record takes the app of an ancestor in its own pane only. Each record also keeps the time it took its state: a report in the same state (a new percent, a new message) keeps that time.
8. **When records go:** the shell's prompt start (OSC 133 A) removes the idle, working and blocked records. A working or blocked report notes the pty's foreground process group at that moment; when that group holds no process but the shell (the program ended, also without a shell integration prompt, as after `ssh`, in a nested shell, in a shell without job control or without OSC 133, or before its report was read), the working and blocked records go, but not a pane's: its program is not in the tab's group, and a report for a pane notes no group. A stopped program (⌃Z) is still in its group and keeps them. When the app asks tmux for its panes (What each app does, 7 to 9), the records of a pane tmux no longer lists go. The tab being shown (its window becomes focused) removes the tab's own done and error records, also when the tab was in front as they came. A pane's done and error records stay, marked seen: they leave the tab's status (6), its mark and the menu bar's count, but the agents view (What each app does, 7) and `agents` still list them, so a finished agent in a tmux pane stays there until its pane reports again (which makes the record not seen), clears it, or closes. `[agent_status] enabled = false` removes all.

## What each app does

1. **The mark** goes at the front of the tab's title: `●` working, `✓` done, `✋` blocked for permission or with no kind, `❓` blocked with a question, `🔑` blocked for a login, `❗` error, none for idle. The title is the secure input's lock, then the status's mark, then the bell's mark, then the progress badge, then the program's title, joined by single spaces: `✋ 🔔 5% vim`, `🔒 🔑 ssh`.
2. **A notice** comes when a record becomes blocked or done, or says a new kind or a new message while it is, in a tab that is not in front, with `notify` on. In front means: the app is active, the tab's window is focused and not minimized, and the tab is the selected one of its group (the quick terminal's panel counts as in front while it has the keys).
3. **The 3-second limit.** A tab sends at most one notice in 3 seconds, but a blocked notice waits only for an earlier blocked one, so a done does not hide it. A notice the limit holds back is not lost: the tab keeps the last one held back, and at the end of the 3 seconds it goes once, with the record as it stands then, if that record is still blocked or done, still differs from what the last notice said, and the tab is still not in front. A later held-back notice in the same window replaces the earlier one.
4. **The notice's text.** The title names the program (its `title`, else its `app`, else "A program") in a first strong isolate (U+2068 … U+2069): "<name> asks for permission", "<name> asks a question", "<name> needs you to log in", "<name> needs you" (blocked, no kind), "<name> is done". The body is the message (cut to 199 characters and "…" when longer than 200), then a line that says the tab: `In the Elabrava tab “<tab title>”.`, with the tab's title isolated too, or `In an Elabrava tab.` when it has none. The isolates keep a right-to-left name from turning the whole line right to left, since the cleaning removed the program's own marks.
5. **The app icon's badge** is the number of tabs whose status is blocked, or none when no tab is. It is counted again on each change and after a tab or a window closes.
6. **The control socket.** `status` takes a report for a tab from a program that cannot write on its screen (an agent's hook): `state` and the keys of the data, as text (`title` and `msg` are not base64 here; the app encodes them), for `tab`, or for a tmux `pane` (`tmux-tabs.md`, 16); it answers the tab as `list` gives it. `list` gives each tab's `status`: null with no record, else the current record as `{"state", "kind", "percent", "id", "app", "title", "message"}` (text the program did not send is null) with `records`, every record sorted by id. `wait` with `status=<state>` (`idle`, `working`, `done`, `blocked`, `error`, or `none` for no record) returns when the tab's status has that state; `clear`, any other name, or `status` with `text` or `regex` is a `bad_request`. `wait` looks again on every change of the records, also one with no output (the tab shown, a reload).
7. **The agents view.** Window › Agents… (⌥⌘A on macOS, Ctrl+Alt+A on Linux), and its line in the command palette, opens the command palette's view over the tab that has the keys, with the placeholder "Find an agent by its place, name, state or message", and a line for each record of every tab that is not idle:
   - **The order:** blocked, then error, then working, then done; among equals the latest change of state first; then by tab, pane and id.
   - **The title:** the mark (1), a space, then the place: for a pane's record the pane's window as the palette's tmux windows name it, "session: index name" (`Main: 2 claude`), or the tab's title and the pane (`Main %3`) while tmux has not named it; for the tab's own record the tab's title (without its marks).
   - **The detail:** the state as words, "asks for permission", "asks a question", "needs a login", "needs you" (blocked with no kind), "working" or "working 40%", "done", "error"; then the name (`title`, else `app`); then the message; parted by " · ", the empty ones left out.
   - **The right side:** how long ago the record took its state: "now" under 5 seconds, then "12 s ago", "3 min ago", "2 h ago", "4 d ago", each in the largest whole unit.
   - **The query** ranks the lines as the command palette does; the keywords are the app, the title, the message, the state's name, the tab's title and the pane.
   - **Return or a click** shows the record's tab (its window comes to the front with the keys, the app active) and, for a pane's record, runs `select-window -t <window> ; select-pane -t <pane>` on the default server, the window as `=session:index`, else the pane itself; for a pane of a host's tab, on the host ([remote-program-status.md](remote-program-status.md)).
   - **No record** gives one line, "No agents report a status", which does nothing.
   - **tmux is asked** for its panes (`list-panes -a -F` with `#{pane_id}`, `#{session_name}`, `#{window_index}` and `#{window_name}` parted by U+001F) off the main thread only when a record has a pane; the view opens when tmux has answered, at once otherwise. A window's name is cleaned as program text.
8. **The menu bar's item** (`menu_bar = true`, and `enabled`): its text counts the records that are not idle and not seen by state, with the state's mark, the most urgent first, the ones at 0 left out: `✋ 2 ● 1` (every blocked kind counts under ✋, then ❗, ●, ✓). There is no item while no record is active. Its menu, built each time it opens, has a line for each record as in 7: the title, the detail cut to 59 characters and "…" when longer than 60, and the time, parted by " — "; a pick does what Return does in 7. A record of a pane tmux has not named yet makes the app ask tmux once for that pane.
9. **`agents`.** The control socket's `agents` (no `tab`; `ctl agents`, the MCP tool `elabrava_agents`) gives `{"agents": [...]}`: every record of every tab, idle ones too, in the order of 7, each as `list` gives a record with `tab`, `tab_title`, `pane` (null for the tab's own), `window` ("session: index name", null when there is no pane or tmux did not name it), `place` (as in 7), `seconds`, the whole seconds since it took its state, and `seen` (records 8). It answers when tmux has named the panes, as 7 asks.
10. **A click on a notice** (2) shows its tab and pane as Return does in 7. A notice keeps the tab's id and the pane; a tab that closed since then shows nothing.

## How it is shown on each platform

- **macOS.** The notice goes through `UNUserNotificationCenter`, with the tab and the pane in its `userInfo`, and its click comes to the delegate's `didReceive`; the badge is `NSDockTile.badgeLabel`; the menu bar's item is an `NSStatusItem` as wide as its text.
- **Linux.** The menu bar's item is a StatusNotifierItem (`org.kde.StatusNotifierItem`, as AppIndicator) with the counts as its label, on desktops that show one; a notice's click is the notification's default action. The notice goes through `GNotification` (or `org.freedesktop.Notifications`); the badge is the `count` of the `com.canonical.Unity.LauncherEntry` D-Bus signal, which docks and panels that support it show; on a desktop without one there is no badge. The foreground process group is `tcgetpgrp` on the pty's master on both platforms; its members come from `proc_listpids` with `PROC_PGRP_ONLY` on macOS and from `/proc/*/stat` (field 5) on Linux.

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
- A pane's records: working for `%1`, blocked for `%2` and done for the tab are three records, the tab's first, then by pane; a clear for `%1` leaves the tab's and `%2`'s; a clear with no pane then leaves `%2`'s. An ancestor's app is taken in the same pane only: the tab's `deploy`, `%1`'s `db`, `%1`'s `terraform` and the tab's `db` give `deploy`, `deploy`, `terraform`, `terraform`. A blocked notice for `%7` names `%7`.
- The time of a state: working at 5, working with a new percent at 9 keeps 5; blocked at 12 gives 12; the same blocked report at 20 is no change and keeps 12.
- Records that go: a working tab record, a done record and a blocked `%4` record; the end of the tab's program leaves blocked `%4` and done; the prompt leaves done; showing the tab leaves none. A pane's finished agent stays: done for `%3`, error for `%5` and the tab's own done; showing the tab leaves `%3` and `%5`, both seen, the tab's status none, the menu bar's count none, and `agents` gives `seen` true; showing it again changes nothing; a new done for `%3` is not seen and is the tab's status; a clear for `%3` and tmux listing only `%3` leave none. tmux listing `%2` and `%9` takes away `%1`'s record and keeps `%2`'s and the tab's.
- The view's order: done at 9, working at 1, idle at 10, working at 5, error at 0 and blocked at 0 give blocked, error, the working at 5, the working at 1, done; idle is not listed but `agents` gives it last.
- The view's lines at 300: `claude-code` blocked for permission with `Edit main.swift?` since 100 in pane `%3` of window `Main: 2 claude` gives `✋ Main: 2 claude`, `asks for permission · claude-code · Edit main.swift?`, `3 min ago`; the same before tmux named it `✋ Main %3`; working 40 % titled `Build` since 290 in tab `~/src` gives `● ~/src`, `working 40% · Build`, `10 s ago`. The query `build` finds only the last. The states' words for each state and kind; the times 0, -3 and 4.9 (`now`), 12, 185, 7300 and 4 days and 10 seconds.
- Persian: a window `کار` + ZWSP with the name `نو` ZWNJ `شتن` and a done record titled `دستیار` + RLO with the message `می` ZWNJ `خواهم` gives `✓ کار: 1 نو‌شتن` and `done · دستیار · می‌خواهم`, the ZWNJs kept; the query `میخواهم` finds it.
- No record: one line, `No agents report a status`, that picks nothing.
- The menu bar: blocked with a question, blocked, working and done give `✋ 2 ● 1 ✓ 1`; error alone `❗ 1`; none, no item; a detail of 80 letters is cut to 59 and `…`; the item goes when the last record goes, and with `menu_bar` or `enabled` false.
- Showing a pane: `%3` of `Main: 2` runs `select-window -t =Main:2 ; select-pane -t %3`, before tmux named it `select-window -t %3 ; select-pane -t %3`; a tab's own record runs nothing.
- `agents`: blocked auth `ssh` since 10 in `%3` of tab 2 `Main`, and an idle `zsh` since 50, at 72.6, give the blocked first with `tab` 2, `pane` `%3`, `window` and `place` `Main: 2 claude`, `message` null and `seconds` 62, then the idle with `pane` and `window` null; no record gives `{"agents": []}`. `agents` takes no tab, and `ctl agents` adds none from the environment.
- A notice's place: tab 4 and pane `%2` come back from the notification; tab 1 with no pane too; another notification gives none.
- `list-panes`: the lines with too few fields, a pane that does not start with `%` or an index that is no number are left out.

## Where it stands

macOS has the records, the mark, the notices with the 3-second limit, the badge and the control socket (`AgentStatus.swift`, `Terminal+AgentStatus.swift`, `TerminalView+AgentStatus.swift`, `ElabravaApp+AgentStatus.swift`, `Control.swift`). In 0.4.0 a notice the limit holds back is dropped, and only the prompt start removes working and blocked records; 0.4.1 adds the held-back notice and a first foreground rule (the shell taking the terminal back), and 0.4.2 the rule written here. The agents view, the menu bar's item, `agents` and the click on a notice came on 2026-12-05 (`Agents.swift`, `AgentsController.swift`), with the pane kept in each record; they are tested with views in windows that are never ordered in, a recorded menu bar item and no tmux, and not yet in a real run (`docs/not-proven.md`). Linux is not started.
