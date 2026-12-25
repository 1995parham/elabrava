# Command output

## Who shares it and why

Both apps keep the commands a tab's shell ran, with their output, so a person can copy the last command's output and an agent can read a command's whole output and exit status through the control socket, also after it scrolled off the screen. Both read the same OSC 133 marks and must cut the output at the same cells and give the same text, so an agent gets the same answer from either app.

## The settings

- `[command_output] marks` (a boolean, `true` by default): a thin mark in the left padding at each prompt row. With `false`, no mark shows; the commands are kept all the same.
- `[command_output] blocks` (a boolean, `true` by default): each finished command is a block (below). With `false`, no bar shows and no click opens a block's menu; the Edit menu's items stay.
- `[command_output] agent` (a string, empty by default): the command line of the agent that Ask Agent runs, such as `claude`. Empty hides Ask Agent.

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
- **Select All** (macOS: ⌘A) selects the last finished command's output as Select Output of Last Command does. When that output is already the selection, when the command printed nothing or its rows are gone, when no command finished, or while the alternate screen shows, it selects everything the screen keeps, the history included. So a first ⌘A takes the output and a second takes everything. In a tmux tab the alternate screen shows, so Select All takes the client's screen; tmux keeps the panes' history, and its copy mode selects in one pane.
- **Copy Last Command**, **Copy Last Command and Output**, **Copy Last Command as Markdown**, **Run Last Command Again** and **Ask Agent About Last Command** do what a block's items of the same names do (below), on the last finished command. The command palette lists them as it lists every menu item.

## Command blocks

A block is a finished command as rows of the screen: from its prompt row to the row of the last cell of its output. Only the drawing shows a block; the program's grid never changes.

- **Its rows:** the first is the prompt row, or, when the prompt row left the history, the row where the output starts, or the oldest row when that left too. The last is the row of the cell before the cursor at D (the cursor's own row when it waits to wrap, else the row above when it is at a row's start), at least the first, and before the next command's prompt row. A command that printed nothing is its prompt row and the rows of its command line. A block whose D left the history is gone. As for the output, a place that is no longer after the prompt row counts as gone.
- **Which block a row is in:** the last block whose rows hold it. The prompt the person types at now, and a command that runs, are not blocks. On the alternate screen there are none.
- **Under the pointer:** while the pointer is over a block's rows, a bar 3 points wide runs beside them in the left padding, over the prompt's mark: the theme's palette colour 2 (green) when the exit status is 0 or none, palette colour 1 (red) when it is not 0, each with a contrast of at least 3 to the background in both built-in themes. Only while the window is in front (the bell's rule), not over the find bar or the palette, and none once the pointer leaves the view or the window loses the keys. Output and scrolling move the bar with its rows. Showing and hiding the bar redraws only the strip of the left padding beside the rows, not their text.
- **The menu:** a left click on the left padding beside a block's rows, or a right click anywhere in a block, shows its menu. A program that asked for the mouse gets these clicks as before; with Option the click is the app's. The menu starts with two lines that cannot be picked: the command line (on one line, cleaned of control characters, cut to 60 characters) and "Exit status N · time" (or "No exit status"). Then: Copy Command, Copy Output, Copy Command and Output, Copy as Markdown, Select Output, Run Again, and Ask Agent while an agent is set. An item that cannot act now is off.
- **Copy Command** copies the command line; off when the shell sent none. **Copy Output** and **Select Output** are the Edit menu's items for this command. **Copy Command and Output** copies the command line, a line break and the output (only the command line when the output is empty).
- **Copy as Markdown:** "Command (in `folder`, exit status N, time):", the command line in a fenced block (`sh`), then "Output:" and the output in a fenced block (`text`). A fence is three backticks, or one more than the longest run of backticks inside; the folder is inline code with enough backticks. The time is in milliseconds below a second, in tenths of a second below a minute, then as the notification says it ("1 min 5 s"). With no folder the folder part is left out; with no exit status it says "no exit status". The output keeps its last 200 lines, then its last 16,000 characters from a line's start (or the end of its one line), and the heading says so: "Output (cut to its last 200 of 5000 lines):", "(cut to its last 16000 characters)", "(its start left the history)". An empty output is "Output: none.", a gone one "Output: no longer kept.". A command line longer than 2,000 characters is cut with "…". Right-to-left text stays in logical order.
- **Run Again** shows the whole command and asks, with Cancel the default, because a file or a server can print the marks of a command that never ran. After Run it types that command line as a paste (bracketed when the shell asked for it), then Return, if the prompt still waits. The question shows a hidden character as its code (`<U+202E>`) and says when a command is above 2000 characters, too long to show whole. Only when the shell waits at its prompt with nothing typed: no command runs, the alternate screen does not show, and the cursor is where the input started (B). A command line with a control character other than a line break or a tab is never typed: a program can send any command line in C. Only a pick from a menu runs it.
- **Ask Agent** opens a new tab beside the block's tab, in the command's folder when it is a folder of this computer that still exists, else in the folder a new tab would open in. The tab runs `env -u ELABRAVA_AGENT_PROMPT <agent> "$ELABRAVA_AGENT_PROMPT"` through the shell, with `ELABRAVA_AGENT_PROMPT` set to "Explain this command's result and what to do next:", a blank line, and the block as Markdown (with no NUL character). The shell expands the variable inside double quotes, so the question reaches the agent as one argument and the shell never reads it as code; `env -u` keeps it out of the agent's own environment. Markdown's limits keep it below 64 KiB, far below the argument limit. The tab ends when the agent ends, as any tab of a command.
- **In a tmux tab** the shell's OSC 133 marks do not reach the terminal (see [the remote shell](remote-shell.md)), so there are no blocks there.

## The control socket

- `output` with `tab`, `index` (0 by default: the last finished command, 1 the one before) and `lines` (all by default) gives `{"index", "command", "output", "complete", "skipped", "exit", "seconds", "folder"}`. With `lines`, `output` is only its last `lines` lines, and `skipped` is how many lines it left out before them (0 otherwise). An MCP tool that reads it asks for its last 2000 lines unless the call gives `lines`, so a long output does not fill a model's context. `exit` and `folder` may be null, `output` is null when it is gone, `seconds` is rounded to the millisecond. An index the tab does not keep gives the error `no_such_command`. While the alternate screen shows (a full-screen program such as `less` or `vim`), the output is on the primary screen and cannot be read: `output` gives the error `alternate_screen`, and Copy and Select Output of Last Command are off.
- `commands` with `tab` gives `{"commands": [...], "running": ...}`: each finished command, the last first, with `index`, `command`, `exit`, `seconds` and `folder`; `running` is `{"command", "seconds"}` for the command that runs now, else null.

## How each app does it

- **macOS:** `CommandLog` in `Sources/ElabravaCore/Terminal+Commands.swift` keeps the commands with libghostty-vt's tracked grid references; `CommandOutput.swift` cuts the output and writes the JSON; `CommandBlock.swift` holds the blocks' rows, the hit test, the prompt rule, Run Again's bytes, the Markdown and Ask Agent's tab; `TerminalView+CommandOutput.swift` draws the marks and serves the menu items; `TerminalView+CommandBlocks.swift` draws the bar and shows a block's menu.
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
16. Blocks' rows from their places (prompt, C, D, the next prompt): rows 2 to 5 for `$ ls` on row 2 with D at the start of row 6; row 2 only for no output; rows 2 to 3 for output with no newline that ends at column 4 of row 3; rows 2 to 4 when D waits to wrap on row 4; rows 2 to 3 when the next prompt is on row 4 with D at column 4 there; rows 3 to 5 when the prompt left the history; rows 0 to 5 when the output start left too; rows 0 to 2 for a prompt and C both moved to the top left; none when D left.
17. `ls` printing `a` and `سلام` (exit 0), then `false` (exit 1) and a prompt, in a 10-row terminal: blocks on rows 0 to 2 (not failed) and row 3 (failed); row 4 (the prompt) is in none; after one more command the first block's index is 2; on the alternate screen there are none.
18. A 3-row terminal with no history and a command that printed `a` to `e`: its output is incomplete and its block is rows 0 to 1.
19. The shell is at its prompt after `A`, `$ `, `B`; not after one more character; at it again after a backspace; not while a command runs; not after an A with no B.
20. Run Again of `make test` is the paste of `make test` then `\r`; a command of three lines is pasted whole; an empty line, or one with ESC or ^C, is not typed. The question holds the whole command; Cancel types nothing, and neither does Run when something was typed at the prompt meanwhile.
21. Markdown of `make test` (output `one\ntwo`, exit 2, 3.5 s, folder `/tmp/work`) is "Command (in `/tmp/work`, exit status 2, 3.5 s):", a blank line, the `sh` fence, a blank line, "Output:", a blank line and the `text` fence. An output of 5000 numbered lines, incomplete, keeps 4801 to 5000 under "Output (its start left the history; cut to its last 200 of 5000 lines):". An output with three backticks gets a fence of four.
22. Ask Agent with the agent ` claude --verbose `: the command line above with `claude --verbose`, one variable, the tab in the command's folder; no folder for one on a server or one that is gone; no tab for an empty agent. Run through `/bin/sh`, zsh and bash with the agent `printf %s`, a command line full of `$(...)`, backticks and quotes reaches the agent exactly as the variable holds it, and nothing in it runs.
23. The bar under the pointer is green beside the three rows of `ls`, red beside the row of `false`, gone below the last block and after the pointer leaves; none while the window is behind, with blocks off, on the alternate screen, or over the find bar. Drawing only the bar's strip gives the same picture as a full drawing.
24. A click on the left padding beside a block, or a right click in it, gives its menu with the items above; a left click in its text selects as before; a right click on the prompt row gives no menu. With mouse reporting on, the program gets both clicks and no menu shows; Option-right-click gives the menu.
25. Select All after `echo hola` (`hola`) and `echo adiós` (`adiós`) at a new prompt selects `adiós`; Select All again selects everything from the first prompt; after the selection is cleared, Select All selects `adiós` again.
26. Select All with no finished command, and after `true` (no output), selects everything; on the alternate screen (`ESC [ ? 1049 h` then `the pager`) it selects `the pager`.

## Where it stands

macOS has it, with the tests above in `Tests/ElabravaCoreTests/CommandLogTests.swift` and `CommandBlockTests.swift`, a zsh run in `ShellIntegrationTests.swift`, bash 3.2, bash 5 and fish runs in `BashFishIntegrationTests.swift` (see [shell integration](shell-integration.md)), and the view's in `Tests/ElabravaUITests/TerminalViewCommandOutputTests.swift` and `TerminalViewCommandBlocksTests.swift`. Linux: not started.
