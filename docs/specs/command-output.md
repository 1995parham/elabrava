# Command output

## Who shares it and why

Both apps keep the commands a tab's shell ran, with their output, so a person can copy the last command's output and an agent can read a command's whole output and exit status through the control socket, also after it scrolled off the screen. Both read the same OSC 133 marks and must cut the output at the same cells and give the same text, so an agent gets the same answer from either app.

## The setting

`[command_output] marks` (a boolean, `true` by default): a thin mark in the left padding at each prompt row. With `false`, no mark shows; the commands are kept all the same.

## What a tab keeps

Each tab keeps its last 100 finished commands, from the shell's OSC 133 marks. A command has:

- **its prompt row:** the row of the cursor at B (input starts), else at A (a primary prompt starts). A `P` with `k=s` (the other lines of a prompt, or PS2) and a right prompt are not prompts. A prompt drawn again before its command starts moves the row.
- **its command line:** from C's `cmdline_url`, decoded; empty when the shell sent none.
- **its folder:** the shell's folder (OSC 7) when C arrives, as `host:path` when it is on another host ([shell integration on a server](remote-shell.md)).
- **where its output starts:** the cursor at C.
- **where its output ends:** the cursor at D, and whether it waits to wrap.
- **its exit status:** from D; none when D has none.
- **its time:** seconds from C to D, on a clock that only goes forward.

The three places are cells that move with their text as rows scroll, rewrap and leave the history. Rules for the steps:

1. A D with no command running (an empty line) ends nothing.
2. A second C while a command runs, when either command line is empty, is the same command (a prompt theme that writes marks of its own); the one with a command line names it. Two C with command lines and no D between them: the first ends with no exit status where the second starts.
3. An A while a command runs ends it with no exit status, at the cursor of the A.
4. Marks on the alternate screen are ignored.

## The output

The output runs from the cell at C to the cell before the cursor at D: the cell to its left, or the last column of the row above when the cursor is at a row's start, or the cursor's own cell when it waits to wrap. Nothing when that is before C. The text is read as Copy reads a selection: rows that only wrapped are joined, spaces at the ends of lines are dropped, and right-to-left text is in logical order (the order the program wrote it).

When the history dropped the rows of C, the output starts at the oldest row kept and is marked incomplete; when it dropped the rows of D too, the output is gone (null). A place that is no longer after its prompt row counts as dropped.

## How it is shown

- A mark in the left padding at each prompt row in view: red (the theme's palette colour 1) when the command's exit status is not 0, faint for one that ended with 0 or no status, a little stronger for the prompt the person types at now. None on the alternate screen. A prompt row that is not before its own output start and the next prompt left the screen and has no mark (with no history, its place moved to the top left).
- **Copy Output of Last Command** (macOS: Edit menu, ⌥⌘C) copies the last finished command's output; off when it has none.
- **Select Output of Last Command** selects it and scrolls to its first row when that is out of view.

## The control socket

- `output` with `tab`, `index` (0 by default: the last finished command, 1 the one before) and `lines` (all by default) gives `{"index", "command", "output", "complete", "skipped", "exit", "seconds", "folder"}`. With `lines`, `output` is only its last `lines` lines, and `skipped` is how many lines it left out before them (0 otherwise). An MCP tool that reads it asks for its last 2000 lines unless the call gives `lines`, so a long output does not fill a model's context. `exit` and `folder` may be null, `output` is null when it is gone, `seconds` is rounded to the millisecond. An index the tab does not keep gives the error `no_such_command`. While the alternate screen shows (a full-screen program such as `less` or `vim`), the output is on the primary screen and cannot be read: `output` gives the error `alternate_screen`, and Copy and Select Output of Last Command are off.
- `commands` with `tab` gives `{"commands": [...], "running": ...}`: each finished command, the last first, with `index`, `command`, `exit`, `seconds` and `folder`; `running` is `{"command", "seconds"}` for the command that runs now, else null.

## How each app does it

- **macOS:** `CommandLog` in `Sources/ElabravaCore/Terminal+Commands.swift` keeps the commands with libghostty-vt's tracked grid references; `CommandOutput.swift` cuts the output and writes the JSON; `TerminalView+CommandOutput.swift` draws the marks and serves the menu items.
- **Linux:** not started.

## The tests every app must have

1. `$ ` then `make test`, C, `one`, `two  `, D with 2 after 3.5 s, in the folder `/tmp/work`: command `make test`, output `one\ntwo`, exit 2, 3.5 seconds, folder `/tmp/work`.
2. Three commands `echo a` (`a`), `true` (nothing), `echo c` (`c`, D with no status): index 0 is `echo c` with output `c` and no exit, 1 is `true` with an empty output, 2 is `echo a`.
3. A C with no D: no finished command, and `running` names it; a D then ends it, a second D ends nothing.
4. A 10-column terminal and an output of 25 `x`: one line of 25 `x`.
5. `سلام دنیا 123` and `abc سلام دنیا` give those two lines in logical order: the first character of the output is `س`.
6. A 4-row terminal: `seq` printing three lines, then ten more commands: the output of `seq` is still `line 1\nline 2\nline 3` and complete.
7. A 3-row terminal with no history: a command that printed `a` to `e` gives `d\ne`, incomplete; after one more command, it gives null.
8. A 20-column, 4-row terminal with a history of 10 lines: a command before a `seq 1 6000` gives null; the `seq` gives an incomplete output that ends with `5999\n6000`.
9. A theme's C with no command line before the integration's C, and two D: one command, named by the integration's C; the same with the empty C after it.
10. A prompt of three lines with `P;k=s` before the last: the mark is on the last line; after the command fails, it is red there.
11. Two commands, the second failing, then a prompt: the marks are succeeded, failed and current on rows 0, 1 and 2; a prompt drawn again adds none; the alternate screen shows none.
12. `ls` printing three lines, then `less` that switches to the alternate screen: the output of `ls` cannot be read or selected, and `output` gives `alternate_screen` for it and `no_such_command` for index 1; after the alternate screen ends and `less` ends, `ls` (now index 1) gives its three lines again.
13. A 6-row terminal with no history: `false`, then a command that printed ten lines, then a prompt: only the current prompt has a mark (row 5). After a clear, the prompt on row 0 has one; after one more command, the marks are on rows 0 and 2.
14. An output `1\n2\n3\n4` with `lines` 2 gives `3\n4` and `skipped` 2; with `lines` 4 or none it is unchanged.
15. The control socket refuses an `index` below 0 or not an integer, a `lines` below 1, and `commands` without a tab.

## Where it stands

macOS has it, with the tests above in `Tests/ElabravaCoreTests/CommandLogTests.swift`, a zsh run in `ShellIntegrationTests.swift`, and the view's in `Tests/ElabravaUITests/TerminalViewCommandOutputTests.swift`. Linux: not started.
