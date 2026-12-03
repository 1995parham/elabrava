# Progress and the bell

## Who shares it and why

Both apps show what a program says about its work: the progress it reports with OSC 9;4 and its bell (BEL). A program writes the same bytes on macOS and on Linux, so both apps must read them the same way, clear a report at the same moments and act on the same bells.

## The data

OSC 9;4 is `ESC ] 9 ; 4 ; state [; percent] ST` (ConEmu's form; Ghostty, Windows Terminal and systemd use it). libghostty-vt parses it in both apps.

| State | Meaning | Percent |
| --- | --- | --- |
| 0 | remove the progress | ignored |
| 1 | set | 0 to 100; 0 when missing |
| 2 | error | optional |
| 3 | indeterminate | ignored |
| 4 | pause | optional |

A percent above 100 is 100. Each report replaces the last one; a pause or an error with no percent does not keep the percent before it. A full reset (RIS) removes the progress.

## The settings

`[bell]`, three booleans, all `true` by default: `visual` (a short flash of the terminal), `sound` (the system's alert sound) and `attention` (for a tab that is not in front: ask for the person's attention once and mark the tab). The progress has no setting.

## What each app does

1. **A report shows** as a bar along the top of the terminal and as a badge before the tab's title: `42%` for set, `⏸ 42%` or `⏸` for pause, `⚠ 42%` or `⚠` for error, `⋯` for indeterminate. Error is red and pause orange. Error and pause with no percent fill the bar; set with no percent is empty; indeterminate moves, and stays still when the platform's "reduce motion" is on.
2. **A report goes** on state 0, when the shell's command ends (OSC 133 D), and 15 seconds after the last report, as in Ghostty. Every report, also one that repeats the last, starts the 15 seconds again.
3. **The app icon** (the Dock on macOS; the launcher's progress on Linux, where the desktop has one) shows the report of the tab in front, or else the report that came last from any tab.
4. **A bell** acts at most once in 0.5 seconds; a bell sooner does nothing. With `sound` it plays the alert sound. In front (the app active, the tab's window focused) with `visual` it flashes the terminal; with "reduce motion" the flash is a frame that does not fade. Behind, with `attention`, the first bell puts 🔔 before the tab's title and asks for attention once (one Dock bounce on macOS, the urgency hint on Linux); further bells do not ask again until the tab is shown, which takes the mark away.
5. **The title** is the bell's mark, then the badge, then the program's title (or the app's name while there is none), joined by single spaces: `🔔 ⚠ 42% make`.
6. **The control socket's `list`** gives each tab's `progress` as `{"state": "set", "percent": 42}` (`percent` null when none; the state names are `set`, `error`, `indeterminate` and `pause`), or null, and `bell`, true while the mark shows.

## The tests every app must have

- Each state of OSC 9;4 with and without a percent, a percent of 250 read as 100, and RIS reported as a remove.
- An OSC 9;4 is not a desktop notification (OSC 9).
- A report that repeats the last changes nothing that shows but moves the 15 seconds; the report goes at 15 seconds after the last one, not before; OSC 133 D clears it.
- The icon's report: the front tab's; a front tab with none gives the last report of another tab; no reports give none.
- The bell: a bell in front flashes and sounds; behind, it marks and asks once, the next bell only sounds, the mark goes when the tab is shown; bells 0.1 and 0.49 seconds after one that acted do nothing, at 0.5 seconds one acts.
- The title: `vim`, `Elabrava` for none, `42% make`, `🔔 ⚠ make`, `🔔 Elabrava`.

## Where it stands

macOS has it (`ProgressReport.swift`, `Bell.swift`, `Terminal+Progress.swift`, `TerminalView+Progress.swift`, `TerminalView+Bell.swift`, `DockProgress.swift`). Linux is not started.
