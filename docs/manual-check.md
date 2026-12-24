# Manual check

The steps that prove by hand what no test can: real keys, real clicks, the Dock, notifications, a real screen. Agents may not bring a window to the front, type or click, so a person does these, in one sitting before a release. Each group names the lines of [`not-proven.md`](not-proven.md) it proves; when a step passes, move its line out of that file (into [`history.md`](history.md), with the date) in the same commit as the result.

## Before you start

1. Run `just app`, then `just try`: a second copy of the app with the test config in `build/try`. It has a control socket and a tmux server of its own. `just try` ends with a line of exports: run it in the shell where you type the checks, or `Elabrava ctl` and `tmux` reach your own app and your own server. Never use your own config, and never copy a test build into `/Applications` (the launch agent's checks are the exception, with the release build).
2. Save your pasteboard first, and put it back at the end.
3. Keep a tmux server of its own for the checks: in that shell, `tmux new-session -d -s check`.
4. Write down the version (`plutil -extract CFBundleShortVersionString raw build/Elabrava.app/Contents/Info.plist` gives it) and the date for the results.

## Keys and the window

- [ ] **Find:** ⌘F, type a word that is in the history, Return, ⇧⌘G, Escape. The bar takes the keys, the match moves, Escape gives the keys back to the terminal.
- [ ] **Find with Persian and regex:** `printf 'كتاب\n'` (Arabic ك), then ⌘F and type `کتاب` with a Persian input source: the line is found. Click `.*` (or ⌥⌘R), type `\d+`: numbers are found; type `(`: the field turns red and says "Not valid".
- [ ] **Cursor:** `printf '\e[2 q'`, `'\e[6 q'`, `'\e[4 q'`, then `'\e[1 q'`. Block, bar, underline, then a blinking block; the blink stops in a window behind.
- [ ] **Folders and prompts:** `cd /tmp`, ⌘T opens in `/tmp`; print some commands, then ⌘↑ and ⌘↓ move between the prompts.
- [ ] **Closed tabs:** close a tab, then ⇧⌘T opens it again in its folder.
- [ ] **Command palette:** ⇧⌘P, type, the arrows, ⌃P, ⌃N, Page Up, Page Down, Return, Escape, a click on a line and the wheel over the list.
- [ ] **Help:** ⌘/ opens Help › Keyboard Shortcuts with the bindings of the test config first; ⌘A selects the last command's output, then everything.
- [ ] **Key bindings:** a `[keybindings]` line on a ⌘-key that the menu also has runs the binding, not the menu item.
- [ ] **Hints:** ⇧⌘H, type a label, a label with Shift, and a label with a Persian input source.
- [ ] **Input methods:** Japanese or Chinese input composes in the window; Option-E then E gives é.
- [ ] **Secure keyboard entry:** turn it on from the menu with the app active; `ioreg -l -w 0 | grep kCGSSessionSecureInputPID` shows the app's pid, and it goes when another app is active.
- [ ] **Broadcast input:** ⌥⌘I in a window of two tabs; typing reaches both, the 📡 shows in the tab bar, a tab at a password prompt gets nothing.

## The pointer

- [ ] **Mouse and wheel:** `htop` or Neovim with `mouse=a`: clicks, drags and the wheel reach the program; `printf '\e[?1003h'` reports moves with no button.
- [ ] **Links:** hold ⌘ over a URL: the pointing hand and the tooltip; ⌘-click opens it; ⌘-click on `file.swift:12` opens the editor.
- [ ] **Pointer shapes:** `printf '\e]22;text\a'` changes the pointer; typing hides it.
- [ ] **Command blocks:** the bar follows the pointer over a block and goes when the pointer leaves; the block's menu copies, runs again and asks an agent.
- [ ] **A click on the prompt:** type `echo hello world` at a zsh prompt, click on `w`: the cursor moves there; type `echo سلام`, click on a Persian letter: the cursor goes to that letter; with `[shell_integration] click_moves_cursor = false`, a click does nothing.
- [ ] **Right-to-left text:** click, drag and double-click on Persian words; the selection covers the letters the pointer crossed.
- [ ] **Scroll indicator:** `seq 1 500` in a tab, then scroll up with the trackpad: the bar shows at the right edge and stays while you read the history; back at the bottom it fades after a second. Move the pointer to the right edge: the bar shows and its knob widens. Drag the knob to the top and to the middle; click above and below it (a screen each). After `printf '\e[?1000h\e[?1003h'` at the shell's prompt, clicks and moves on the bar type nothing at the prompt; `printf '\e[?1000l\e[?1003l'` ends it. Check it in the light and the dark theme and with `[window] opacity = 0.8`; `scrollbar = "always"` and `"never"` apply when you save the config.
- [ ] **Touch screen** (when one is at hand): a drag scrolls, a tap clicks only for a program with the mouse, a double tap selects a word, a long press then a drag selects.

## Paste and the clipboard

- [ ] **Paste protection:** copy two lines, ⌘V at a shell with no bracketed paste: the sheet shows; Return pastes, Escape does not. Drop a file on the window: its quoted path.
- [ ] **Clipboard ask:** with `[clipboard] read = "ask"`, `printf '\e]52;c;?\a'` shows the sheet; Allow answers, Deny does not.
- [ ] **Copy with Colours:** select coloured output (`ls -G`, `git log --graph --color`) and a Persian line, ⌥⇧⌘C, then paste into Mail, Notes, Pages and TextEdit: the colours, bold and the Persian line from the right show.
- [ ] **Save History As…:** ⇧⌘S, pick HTML, save, open the file in Safari: the colours show; save as Plain Text too. `Elabrava ctl history tab=1 format=plain` gives the same text.
- [ ] **Copy output:** ⌥⌘C after a command copies only its output.

## Notices, the Dock and the menu bar

- [ ] **Notifications:** allow them for the test copy in System Settings; `sleep 12` in a tab behind gives a notice; a click on it shows the tab. With them off, the banner shows and Open Settings lands on Elabrava's page.
- [ ] **Program status:** `printf '\e]7501;state=blocked:kind=permission:app=check\a'` in a tab behind: the notice, the Dock's badge, the tab icon's red hand. With `remind_after` set, "Still waiting: …" comes after the time.
- [ ] **Allow and Deny:** an ask (`Elabrava ctl ask …` from a pane) shows Allow and Deny on the notice and in the tab icon's popover; each click answers.
- [ ] **Progress and the bell:** `printf '\e]9;4;1;50\a'` shows the bar on the Dock icon; `printf '\a'` in a tab behind flashes, bounces the Dock once and marks the tab.
- [ ] **Agents view:** ⌥⌘A lists the records of every tab and pane; the menu bar's item counts them; Tab replies to a pane; ⌘⌫ dismisses a line.

## tmux, ssh and agents

- [ ] **⌘T's list:** the icons and the colours on the glass in the light and the dark theme, the preview of a running session, a layout and a host.
- [ ] **A session from a script:** `Elabrava ctl session name=check` shows the session's own tab, never a second one.
- [ ] **ssh agent:** an ssh tab to a host with `ForwardAgent yes`: on the host `ls -l ~/.ssh/elabrava` points at the forwarded socket, and `ssh-add -l` works in a pane. Sleep and wake (the tab connects again): `ssh-add -l` works in the old pane at its next prompt. An `ssh` login into the Mac with no agent attaches to `Main`: a new pane in a tab still has the agent (`ssh-add -l`).
- [ ] **Reconnect:** an ssh tab of `[tmux] tabs`; turn Wi-Fi off and on, sleep and wake: the tab connects again.
- [ ] **A pane's notice:** an agent blocked in a tmux window behind the one shown notifies; one in the window shown does not.
- [ ] **On a host:** an agent in a tmux pane over ssh reports through OSC 7502; Window › Agents… names and selects its pane.
- [ ] **Agents' hooks:** run Codex, Gemini CLI, Copilot CLI, Grok Build and Amp with their sample configs; each reports working, blocked and done.
- [ ] **Server script:** source `remote/elabrava.sh` on a real server in bash and zsh; the marks, OSC 7 and `elabrava_status` reach the app through tmux.
- [ ] **Launch agent** (release build in `/Applications` only): the item in Login Items, `ps -o ppid= -p $(pgrep -x tmux)` gives launchd's agent, a pane reads `~/Documents`.
- [ ] **Folder access:** Elabrava › Ask for Folder Access Again after `tccutil reset SystemPolicyDocumentsFolder me.parham1995.elabrava` asks once, and a pane reads `~/Documents` again. Reset it a second time in the same launch and run `ls ~/Documents` in a pane: the dialog comes back by itself, with no alert first. Click "Don't Allow": the alert shows, and a third `ls` brings no dialog.

## Look

- [ ] **Themes:** a Ghostty theme by `name`; an edit of the theme file applies at once; the theme follows the macOS appearance while the app runs.
- [ ] **Tab colours and icons:** the square or the icon in a real tab bar, also in full screen; the badge, the tooltip, the dimmed tab behind, the pictures in the Window menu.
- [ ] **Quick terminal:** with `enabled = true` in the test config, the hotkey slides the panel on a real screen, on another Space and over a full-screen app; `hide_on_blur` hides it.
- [ ] **Images and sizes:** `chafa` or `timg` in a tab; the wheel scrolls the image with its text; a move to a display of another scale keeps the size right.
- [ ] **Shells:** bash and fish in a tab: the marks, ⌘T's folder, the blocks and the notice after `notify_after`.
