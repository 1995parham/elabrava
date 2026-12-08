# Notifications

## Who shares it and why

Both apps turn the same events into notices: what a program asks for with OSC 9 or OSC 777, a long command that ends behind, a program status that becomes blocked, done or failed (OSC 7501, [program status](program-status.md)), and a tmux window that rings, has output or goes silent ([tmux tabs](tmux-tabs.md)). When to give a notice is decided in those specs. This spec says where a notice goes: the desktop's notification, the person's own command, and what happens when the desktop refuses it. A notice that silently goes nowhere is the failure both apps must avoid: on 2026-12-03 macOS refused every notification of Elabrava, and only the log said so.

## The data

A notice has a kind, a title, a body, the tab it came from (when it came from one tab) and the tmux pane of a program status record (when it is a pane's). The kinds are:

| Kind | From |
| --- | --- |
| `command` | a command that ran longer than `[shell_integration] notify_after` and ended behind |
| `program` | OSC 9 or OSC 777 |
| `blocked`, `done`, `error` | a program status notice, by the record's state; a reminder keeps its record's kind |
| `bell`, `activity`, `silence` | a tmux window behind (`[tmux] notify`) |

The permission is what the desktop lets the app's notifications do, reported as one of four words: `allowed` (macOS's provisional delivery counts as allowed), `denied`, `not_determined` (the desktop has not asked the person yet) and `unavailable` (no notification service: on macOS a binary outside an app bundle).

## The settings

`[notifications]`:

- `desktop` (`true`): show notices as desktop notifications.
- `command` (`""`, off): a command line, run through `/bin/sh -c` for every notice the app would show, whether `desktop` is on or off and also when the desktop refuses the notification.
- `command_when` (`"away"`): `"away"` runs the command only while the screen is locked or after `away_after` seconds with no keyboard, mouse or trackpad input; `"always"` runs it for every notice.
- `away_after` (`300`): seconds, 10 to 86400.

A value that is not valid is refused as any other key is: at launch it takes its default and the app names it; on a reload the whole change is refused.

## What each app does

1. **Every notice goes through one place.** It runs the command when the rule says so, then shows the desktop notification when `desktop` is on.
2. **The command gets the notice only in its environment**, never in its command line: `ELABRAVA_NOTICE_TITLE`, `ELABRAVA_NOTICE_BODY`, `ELABRAVA_NOTICE_KIND`, `ELABRAVA_NOTICE_TAB` (when known) and `ELABRAVA_NOTICE_PANE` (when known). Each line of the title and the body is cleaned as program text is (control and format characters go, ZWNJ stays, so the isolates around a name go too); the body keeps its line breaks. The environment is the app's own, without `TMUX` and `TMUX_PANE`, and a variable of these names that the app's environment has goes. The command's text comes from the config file only.
3. **The command runs off the main thread**, in the home folder, with no input and its output thrown away. It runs in a process group of its own, with SIGTERM at its default action and no signal blocked. It may run 10 seconds; then its whole group gets SIGTERM, and SIGKILL one second later, so a pipeline or a child it started ends too. At most one runs for each kind at a time; a notice of a kind whose command runs waits, and a newer notice of that kind takes the place of the one that waits (the dropped one is logged). Its exit status, a timeout or a start that failed is logged, never shown as an error.
4. **A refused program status notice gets attention another way.** When a `blocked`, `done` or `error` notice cannot go as a desktop notification (refused, failed, or no notification service) while `desktop` is on, the app asks for attention once (one Dock bounce on macOS, the urgency hint on Linux). Other kinds do not.
5. **The person hears once that notifications are off.** Once a launch, when a notice is refused, or when the permission is `denied` at launch, the front tab shows a small banner that does not take the keys: "Notifications are off for Elabrava", a button that opens the desktop's notification settings for the app (on macOS `x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=<bundle id>`), and a close button. Never with `desktop = false`, never with `unavailable`, never a modal dialog.
6. **A menu item opens the same settings**: Elabrava › Turn On Notifications…, shown only while the permission is `denied` or `not_determined`, so the command palette lists it only then. The app reads the permission at launch, when it becomes active again (the person may come back from the settings) and after a refusal.
7. **The control socket's `list`** gives the permission as `notifications`, beside `tabs`.

## The tests every app must have

- The three settings read, a wrong value of each refused by name, and the defaults: no command, `away`, 300.
- `away`: 299 seconds of no input does not run, 300 does, a locked screen does at once; `always` always runs; an empty or blank command never runs.
- The environment: a title with `$(touch x)`, backticks, `'` and `;`, run through a command that writes its environment to a file in a temporary folder: the variables hold the text as it was, and no file other than the environment's is made. The isolates and an escape sequence are cleaned out; the tab and the pane are missing when unknown; `TMUX` is gone.
- A command that ignores SIGTERM is killed after the limit and logged as timed out.
- A child that the command started in the background ends at the limit too.
- A command started by an app that ignores SIGTERM can still trap SIGTERM.
- One kind: a second notice waits while the first runs, a third drops the second; another kind runs at once.
- A refused `blocked` notice asks for attention once; a refused `command` notice does not; with `desktop = false` nothing asks.
- The banner's rule: denied at launch tells once, a later refusal does not tell again; not asked yet tells only on a refusal; `desktop = false` and `unavailable` never tell. Its button opens the settings (recorded) and closes it; its close button closes it.
- The menu item hidden for `allowed` and shown for `denied` and `not_determined`; `list` gives `notifications`.

## Where it stands

macOS has it (`DesktopNotice.swift`, `NoticeCommand.swift`, `Notices.swift`, `Notifier.swift`, `NotificationsBanner.swift`, `ElabravaApp+Notifications.swift`), not proven in a signed build. Linux is not started.
