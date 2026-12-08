# History

The stories behind the rules in [`CLAUDE.md`](../CLAUDE.md): what broke, what a real run saw, and how fast things were. The rules themselves stay in `CLAUDE.md`; this file says why they are there. What is still not proven is in [`not-proven.md`](not-proven.md).

## Fonts

- The app does not use `Bundle.module` because 0.2.1 crashed at launch on every Mac but the CI runner: the accessor that SwiftPM generated on the runner looked only at the top of the app folder and at the runner's build folder, and stopped the app with `fatalError` when neither had the bundle. A check on CI did not see it, because the build folder was still there.
- Before 0.4.2 italic Persian was upright on macOS 26, because macOS 26 ignores the cascade's matrix; 0.4.2 made a slanted Vazir Code of its own (`TerminalFonts.font(for:bold:italic:)`). For the same reason `TerminalView.drawGlyph` scaled an icon that was still wider than its cells.
- 0.6.0 requires macOS 27, which applies the cascade's matrix, and dropped both workarounds. On 2026-12-05 on macOS 27.2.1, at 9 to 30 points in JetBrains Mono and Maple Mono, the italic faces' Persian drew the same pixels as the face of its own at the same baseline (through `draw(at:)` the face of its own sat one pixel lower from 17 points, because its ascender is larger than the main family's, which every other cell uses), and no icon of Symbols Nerd Font Mono was wider than its cell in any of the four faces.

## Drawing the cells

- 0.4.7: a font's Powerline half circle is as tall as its em, so with `font.line_height` above 1 the cell's background showed above and below it. The app now draws half an ellipse as tall as the cell.

## Find bar and command palette

- 0.6.0 put the find bar and the command palette on interactive glass (`GlassPanel`) with corners concentric with the window. The snapshot cannot show glass; on 2026-12-05 Parham opened both in the built app on macOS 27.2.1 and saw them on glass.

## Drawing speed

- On 2026-12-03 a full frame of `TerminalViewSpeedTests` took 60 ms with one `NSAttributedString` for each cell. After drawing letters by row (`GlyphRow`), shaping each right-to-left run once (`ShapedLines`) and redrawing only the changed rows, a full frame took 12 ms and a row 3 ms.

## Sessions

- The child closes every descriptor above 2 because Foundation's `Pipe` is not close-on-exec: a shell started while the app or a test read a pipe to its end kept the write end, and the reader waited for the shell. This was a `just test` hang in TerminfoTests.

## tmux tabs

- On 2026-12-04 a test copy started from a shell inside tmux attached to the person's own `Main` session: `TMUX_TMPDIR` alone does not move a command off the pane's server. A check from inside tmux now runs tmux with `env -u TMUX`.
- On 2026-12-05 a real run found that a replay of a tmux tab's images before tmux's `smcup` lands on the primary screen, where nothing shows.
- On 2026-12-05 an ssh tab that lost its connection began to stay open (`[tmux] reconnect`), since tmux on the host keeps the session. A first try wrote `CSI ? 1049 l` before every attempt; on the primary screen it put the cursor back to the top left, and the next line wrote over the history. It is now written only from the alternate screen.
- On 2026-12-06 the scratch pad got a tmux session for each project (`[quick_terminal] per_project`), because one `scratch` session mixed the notes and commands of every project. The panel's client moves with `switch-client` rather than a new terminal for each project, so the panel never starts again and a hidden project's work stays in its own session; the control socket's `quick` does not follow the tab in front, so its answer stays synchronous.
- On 2026-12-08 a check on a private tmux 3.8 server showed that `new-window -c` reads its folder as a format: a folder named `d#{session_name}x` became `dhzx`, and `#(…)` would run a command. `TmuxEditor` writes each `#` of the folder as `##`, and gives the editor's words as separate arguments after `--`, so tmux runs them with no shell.

## tmux control mode

- On 2026-12-04 the app got tmux control mode (`tmux -CC`): each tmux window a native tab, each pane a view of its own, as in iTerm2. Two real runs found commands that reached zsh after a detach and replies that reached the wrong command, and both were fixed.
- On 2026-12-05 Parham removed it. Nobody used it, `[tmux] tabs` gives a tab for each session with tmux's own prefix, status bar and copy mode, which control mode cannot give, and its rules in `docs/specs/` would have been a burden for the Linux app with no gain. It was about 2,600 lines of code, tests and recorded tmux output.

## Tab colours

- On 2026-12-05 tab colours came back as rules (`[tab_colors]`), but not on the tab bar: 0.4.6 had dropped `tab_accent` and `tab_selected_title` because AppKit gives no way to colour a native tab and in full screen the tab bar is in another window. The colour shows as a strip under the tab bar and as an emoji square in the title, which is plain text and shows wherever the title does.
- The same day the first Persian test failed: `کار*` did not match `کار‌ها`, because the ZWNJ after `ر` makes one grapheme of the two, and the pattern compared graphemes. Patterns now compare Unicode scalars.
- Before this change a tmux tab lost its session's name at the first bell or progress report: the app set `window.title` to the name, and `showTitle` wrote the program's title over it ("Elabrava" when tmux sets none). The name is now the tab's `givenTitle`.

## Program status

- Before 0.4.2 a program's end was seen only when the shell took the terminal back, which missed a program in a nested shell, a shell without job control and a program that reported and quit before the chunk was read. `ForegroundWatch` now looks at the foreground group's members.
- On 2026-12-05 the agents view (Window › Agents…, the menu bar's item, `ctl agents`) came because Parham runs many coding agents in many tabs and tmux windows and had no one place to see which one needs him. Until then a `status` with `pane` gave its report to the session's tab with no pane kept, so two agents in two windows of one session wrote one record (both with id ""), and the second hid the first. A record now keeps its pane, and its records are apart from the tab's own. The first test of it also showed that a pane's report fell under the tab's foreground rule: in a tab whose shell had the terminal (not a tmux client), the record of a working agent in the pane went at once, so a pane's records now never follow the tab's group.
- On 2026-12-06 a pane's done and error records began to stay, seen, after the tab is shown. Parham's coding agents run in tmux panes of one session, so their tab is nearly always in front, and a finished agent left Window › Agents… the moment it reported done; he wants every agent listed, finished ones too, to go to its pane from there.
- On 2026-12-06 the agents view began to show the selected pane's last lines below its list, so Parham can see what an agent asks or did without leaving the tab he is in. The capture runs off the main thread, one at a time with the latest selection winning (`AgentPreview.Turn`), because a capture over ssh can take a second and moving through the list must never wait for it.
- On 2026-12-06 a permission notice got Allow and Deny, answered through the plugin's PermissionRequest hook, which waits on `ctl ask`. The hook waits only when a notice went, and gives up at 25 seconds, because Claude Code waits for the hook: a hook that waited while the person looked at the terminal would hold Claude's own prompt back. Only the notification's click decides; there is no socket method to decide, since Claude itself can run `ctl`. The done notice also shows the start of Claude's last answer, from the Stop hook's `last_assistant_message`, so the transcript is not read.
- On 2026-12-06 OSC 7502 and the shared ssh connection of a host's tab came, so an agent in a tmux pane on a server is listed and found as one here is. OSC 7501 has no key for a pane and libghostty-vt gives the app only the protocol's keys, so a key in the report could not reach the app; a companion sequence through the unknown sequence callback could. The app reaches the host's tmux over ssh's ControlMaster rather than by typing into the tab's tmux client. A proposal for a `pane` key in the protocol itself is in `docs/proposals/program-status-pane.md`.
- On 2026-12-06 a pane's status notice began to follow the pane, not only its tab: with `[tmux] tabs` every pane of a session is in one tab, so an agent that became blocked or done in a window the client did not show got no notice while its tab was in front. The app asks tmux (`list-panes` with the window and pane flags) only then, off the main thread, and uses an answer for a second; the record never waits, only its notice.
- On 2026-12-06 the agents' hook began to keep each agent's main record in its tmux pane's options (`@agent_*`), and Elabrava to read them with the panes it already lists, because the records lived only in the app: after a restart, or on a second computer attached to the same tmux, no agent showed until it reported again. Idle agents are now listed too, last and dimmed, so an agent at rest in a pane can still be found from Window › Agents….
- On 2026-12-06 the agents view began to take a reply to a pane's agent (Tab, the text, Return), so Parham can answer "yes" or "continue" to several agents in a row without going to each pane. It sends with `send-keys -t <pane> -l --` and never through the tab's tmux client, so the keys reach only that pane whatever the client shows; a real private tmux server proved that a trailing `;` must be written `\;` and that `--` keeps a reply such as `-l` from being taken for a flag. The control socket got no `reply`, because any program that can reach it, another agent too, could then answer an agent's permission prompt.

## Scrolling and selection

- On 2026-12-03 `CGEvent.postToPid` reached the app with keys but not with the mouse or the wheel, with and without the app active, and a menu key equivalent (⌘A, ⌘C) needed the app active. So the mouse path is tested with made `NSEvent`s.

## Clipboard and paste

- A real run on 2026-12-03 checked a write with `printf '\e]52;c;%s\a'`, a read with `allow`, `deny` and `ask` (no answer while the sheet is up, the empty answer at once to a second read), and the notice.
- Before 0.4.2 a paste was sent raw, with no bracketed paste.
- A real run on 2026-12-04 in a test copy logged one `ESC [?2004h` from tmux 3.8 at attach, with only a `sh` pane, and nothing when panes or programs changed. tmux then dropped the frame for a pane that did not ask, so `sh` ran the first line of a paste. This is why paste protection asks tmux for the pane's `bracket_paste_flag`.

## Identity queries

- On 2026-12-04 ncurses was tried with `TERMINFO` set to the bundle's folder: it still found `~/.terminfo` and the system's entries.
- A real run on 2026-12-04 in a test copy read `TERM`, `infocmp -x` and `tput` of the new capabilities, a private tmux 3.8 server's `#{client_termfeatures}` with and without a `terminal-features` line, an OSC 8 link and OSC 9;4 through tmux, and the ssh wrapper with a fake ssh in the path. No host with sshd was there, so the terminfo install on a real host was only tried with the remote command run locally.
- A real run on 2026-12-03 (neovim 0.12.7, `g:clipboard = 'osc52'`, `read = "deny"`) saw `getreg('+')` return an empty string, once after 2.5 s on a machine under heavy load (neovim shows "Waiting for OSC 52 response" after 1 s), then in 0.1 s. It never hit neovim's 10 s time-out.

## Shell integration

- On 2026-12-04 a test copy with a private tmux 3.8 showed what tmux passes from the server script: OSC 7 of the active pane, host included, only with `set-titles on` and the `osc7` terminal feature, and never OSC 133, 9, 777 or 7501.
- On 2026-12-05 command blocks came (`CommandBlock`). The bar beside a block that fills a 200 by 60 screen took 8.1 ms to draw while `drawsRow` still counted the left padding, because every row's text was drawn again under the clip; with the padding left out it takes 2.4 ms, almost all of it the screen read that starts every drawing. Ask Agent puts its question in an environment variable that the shell expands inside double quotes, because quoting it into the `-c` string differs between shells (fish reads `\'` inside single quotes) and a program's output can hold anything; a file in the state folder would need its own clean-up. Run Again refuses a command line with control characters, because any program can send OSC 133 C with a command line of its own.
- On 2026-12-06 `elabrava_status` came to the server script. Its first run in zsh lost the start of the report: `$body:title=…` is zsh's `:t` modifier, which kept only what came after the id's last `/`. The script now writes `${body}:`, and the plain report's test has an id with a slash.
- On 2026-12-08 bash and fish got the local integration. Apple's `/bin/bash` 3.2 read the person's `~/.bashrc` and never `$ENV` when started with `--posix`, so it gets `--rcfile` and is not a login shell; Homebrew's bash 5.3 keeps Ghostty's POSIX way. In bash 3.2 `HISTCMD` was 1 inside the DEBUG trap and `PROMPT_COMMAND` (12 at the prompt), so its C compares `history 1`'s number with the prompt's `\!`. In bash 5.3 the first `ssh` function ran ssh as `TERM=$term builtin command ssh`; after two such calls `head < ~/bin/ssh` opened `/Users/<person>/bin/ssh` while `$HOME` and `echo ~` still named the test's home, and a test wrote into the real home. It now runs `command env TERM=… ssh`.

## Folder access

- On 2026-12-03 the `tccd` log showed that the read after `tccutil reset` waits until the person answers the dialog.
- During a run with a test config in the repository's `build/`, each new ad-hoc build made macOS ask for Documents again, with the app's main thread waiting on the read. The terminal that ran the session lost its own Documents access too, and `tccutil reset SystemPolicyDocumentsFolder <bundle id>` with one more read brought the dialog back.

## Toolchain

- On 2026-12-03 a stale `PackageDescription.swiftmodule/*.private.swiftinterface` from Command Line Tools 15.3 made every manifest fail with "reference to member 'v26' cannot be resolved" and then a link error for `Package.__allocating_init`. The two stale files were removed from `/Library/Developer/CommandLineTools/usr/lib/swift/pm/ManifestAPI/PackageDescription.swiftmodule/` on Parham's Mac.
- On 2026-12-04 the pty tests failed on the shared CI runner while they passed on a Mac, and 0.4.2 was left unpublished: a login `sh` read `/etc/profile` for seconds there, its `path_helper` was in the program's process group, and waits of 100 ms or 5 s ran out. Other suites on the main actor also kept the group test from looking during the whole second of a `sleep 1`. The tests now start no login shell and wait for a mark with a 30 s deadline.
- On 2026-12-05 `PtyTests.aFailedStartSaysWhy` failed about once in five full runs with no output at all. The child wrote `elabrava: cannot run <path>` and called `_exit` at once, and when the app had not read the message yet, macOS dropped it with the terminal's last close; a tab whose program could not start closed with no word. The child now waits with `tcdrain` first. The same day two new tests failed under load: the command blocks' bar had a fixed 6 ms limit (it is now measured against a frame of the same view), and the reconnect test polled for a 2-second wait that a busy main actor let pass (the test now gives `auto` a first wait of a minute).
- On 2026-12-06 `TerminalViewReconnectTests.returnRunsTheSameCommandAgainInTheSameTab` failed once on the CI runner (commit b703f86) and passed on the rerun; under `yes` on twice as many processes as cores the reconnect and pty tests failed about once in twenty runs. Two causes. On the runner the fake ssh's first run ended 10 seconds or more after the tab's start by the clock, so the app rightly called it a lost connection ("Connection to web1 lost") and not "Could not connect", which the test wanted: the test now takes either wording, and `ReconnectTests` pin the 10-second rule with given times. Under load `Pty.exitStatus` sometimes never answered, so the tab never left "connected" or never closed: macOS posts a process's exit event while the process still ends, once, and `waitpid` with `WNOHANG` found nothing yet. After the event it now looks again every 5 ms until it collects the program, as `terminate`'s reaping does; 80 runs under load then passed.
- On 2026-12-06, checking ⌘T's preview on a private tmux 3.8 server: `capture-pane -t '=Main'` is refused with "can't find pane" (a pane's target needs the window part), so the preview captures `'=Main:'`, the session's current window and its active pane. tmux 3.8 also makes a session named `x:1`, which no target can name (`=x:1:` is window 1 of `x`), so such a name gets no preview.
- On 2026-12-06 the Claude Code hook moved from Parham's own settings repository into this one, as the plugin `elabrava-status`: the hook and the app speak the same protocol, so they change together, and anyone with Elabrava can install it with one `/plugin install` instead of copying a script and seven hook entries.
- On 2026-12-06 status hooks came for Codex, Gemini CLI and GitHub Copilot CLI, from each agent's official hook docs, sharing `integrations/lib/elabrava-report.sh`; the Claude Code plugin keeps its own copy because a plugin is installed by copying its folder alone. Codex's `notify` and aider's `--notifications-command` give only the end of a turn, so they report only done; opencode's plugin docs listed no events, and Cursor's hooks page redirected away from cursor.com, so neither is covered.
- On 2026-12-06 status reports came for xAI's Grok Build TUI (hooks, `integrations/grok-build`) and Amp (a plugin, `integrations/amp`), from their official docs. Grok Build is the successor of Cursor's `cursor-agent` CLI, whose hooks forum reports called unreliable, so the old CLI gets nothing of its own. opencode is still not covered: the plugin docs of its new version name no events and no way to start a process. Grok Build's Notification and Amp's events offer no permission prompt, so neither reports blocked. Amp's `$` template does not say how it quotes what it puts in, so the plugin starts the script with `Bun.spawn` and an argument list.
- On 2026-12-06 CI got tmux, so the tests with a real tmux server run there too. Two of them failed at once: the runner has no `TERM`, and `tmux attach` refuses a terminal that cannot clear ("open terminal failed: terminal does not support clear"), so a test's tmux client sets `TERM` itself.
- On 2026-12-06 the control socket got `reply`, which the agents view's reply had left out on purpose: Parham wanted scripts to answer agents, and accepted that any program reaching the socket can then answer an agent's own prompt. It adds little, because `send` and `keys` already type into a tab that shows a tmux client. It sends only to a pane with an agent's record and never answers an `ask`, and the MCP server got no tool for it.
- On 2026-12-03 `mlugg/setup-zig` still ran on Node.js 20, so CI installs Zig with `scripts/zig.sh`.
- Releases 0.5.4 to 0.5.6 only fixed builds that broke on the runner's older Swift (type inference and `strdup` in tests). CI now pins Xcode 27.2, whose Swift is the one the code is written with.
