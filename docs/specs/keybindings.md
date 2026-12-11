# Key bindings

## Who shares it and why

Both apps let a person bind a key to an action in the config file: type text, press other keys, run a menu item or run a tmux command in the tab's tmux client. The person keeps one config file in their dotfiles for both apps, so both apps must read the same lines, refuse the same mistakes and act the same way. The person who asked for it uses one tab per tmux session (`[tmux] tabs`), so ⌘D for `split-window -h` matters most.

## The setting

`[keybindings]` has one line for each binding: the chord is the key, the action is the value.

```toml
[keybindings]
"cmd+d" = "tmux:split-window -h -c '#{pane_current_path}'"
"cmd+shift+d" = "tmux:split-window -v -c '#{pane_current_path}'"
"cmd+e" = "text:\e[A\r"
"ctrl+alt+p" = "keys:ctrl+a p"
"cmd+shift+m" = "menu:Window > Move Tab to New Window"
"cmd+k" = "none"
```

The section has no binding by default.

### The reader

The key may be in double quotes, as TOML writes a key that holds `+`, `=`, `#`, `[` or a space. A quoted key ends at its closing quote, and `=` must follow it. A bare key runs to the first `=`, so `cmd+=` needs the quotes. A quoted string, a key or a value, takes TOML's escapes and one more:

| Escape | Character |
| --- | --- |
| `\n`, `\r`, `\t`, `\b`, `\f` | line feed, carriage return, tab, backspace, form feed |
| `\e` | ESC (U+001B) |
| `\"`, `\\` | a quote, a backslash |
| `\xHH` | the character U+00HH (two hex digits) |
| `\uHHHH`, `\UHHHHHHHH` | the character with that code (four or eight hex digits) |
| `\u{H…}` | the character with that code (one to six hex digits) |

An escape with too few digits, digits that are not hex, or a code that is no Unicode scalar (a surrogate, above U+10FFFF) makes the line unreadable. A backslash before any other character keeps that character. These escapes hold in every section, not only here.

A key set twice reads as missing, as in every section, and the file says which line sets it again.

### The chord

A chord is modifiers, then one key, joined with `+`, case ignored: the same names as `[quick_terminal] hotkey`.

- The modifiers are `ctrl` (or `control`), `alt` (or `option`, `opt`), `shift` and `cmd` (or `command`). A modifier may be given once.
- The key is a name: `enter` (or `return`), `tab`, `escape` (or `esc`), `backspace`, `insert`, `delete`, `up`, `down`, `left`, `right`, `home`, `end`, `pageup`, `pagedown`, `space`, `f1` to `f12`; or one character of a US keyboard: a letter, a digit, or one of `` ` - = [ ] \ ; ' , . / ``. A shifted character is the key and `shift`: `cmd+shift+]`, not `cmd+}`.
- Any key may stand alone, unlike the hotkey: a binding takes the key from this app only.

The chord is a key by its place on the keyboard, not by the character the layout types. `cmd+d` is the key of D on a US keyboard, and it acts the same with a Persian input source, where that key types "ی". Only Control, Option, Shift and Command count: the left or the right key, Caps Lock and Num Lock do not.

Two chords with the same key and modifiers in another order (`cmd+shift+d`, `shift+cmd+d`) are the same chord: the second is refused.

### The actions

The value is a string. Its kind runs to the first `:`, case ignored.

| Action | What it does |
| --- | --- |
| `text:<text>` | Writes the text to the program as it is, after the reader's escapes. The text may be all spaces; it may not be empty. |
| `keys:<chord> <chord> …` | Presses each key in order through the tab's key encoder, so the program's modes apply (application cursor keys, the kitty protocol). A key's names are those of the control socket's `keys`: modifiers `ctrl`, `alt` (also `opt`, `meta`), `shift`, `cmd`, and the key names above; Alt is Meta. |
| `menu:<Menu > Item>` | Runs a menu item of the app's main menu. The steps are parted by `>` or `›`: the menu's title, a submenu's title for each submenu, then the item's title. A title matches with case ignored and without a closing `…` or `...`. The app's own menu is `Elabrava`. |
| `menu:<selector>` | Runs the action of that name (macOS: an Objective-C selector, one word that ends in `:`, such as `selectNextTab:`). Each app may have its own names; a path is the portable form. |
| `tmux:<command>` | Runs the tmux command in the tab's tmux client (below). |
| `none` | Takes the chord from the menus: the key goes to the program as a key with no binding and no menu would. `cmd+k = "none"` gives ⌘K to the program. |

### Refusals

A binding that cannot be read binds nothing; the other bindings still bind. Each refusal is said with its chord and why, as `keybindings "<chord>": <why>`:

| Case | Why |
| --- | --- |
| the value is not a quoted string | `the action is a quoted string` |
| an unknown modifier | `"<name>" is not a modifier: ctrl, alt, option, shift, cmd.` |
| a modifier twice | `"<name>" is given twice.` |
| no key after the modifiers | `The hotkey has no key after its modifiers.` |
| an unknown key | `"<name>" is not a key name or a character of a US layout.` |
| the same chord again | `the same keys as an earlier binding` |
| no `:` and not `none` | `an action is text:, keys:, menu:, tmux: or none` |
| an unknown kind | `"<kind>" is not an action: text:, keys:, menu:, tmux: or none` |
| `text:` with nothing | `text: has no text` |
| `keys:` with nothing | `keys: names no key` |
| `keys:` with a name that is not a key | `keys: "<name>" is not a key` |
| `menu:` with one step, an empty step, or a selector that is not one word of letters, digits, `_` and `:` ending in `:` | `menu: is "Menu > Item" or a selector such as selectNextTab:` |
| `tmux:` with only spaces | `tmux: has no command` |

At launch a refused binding is left out. A later change of the file with a refused binding is refused whole, as a change with any key that is not valid. A change that the app takes replaces every binding at once, in every tab.

A menu path that names no item, or a selector that nothing takes, is not refused when the file is read: another version of the app may have the item. Pressing the chord then does nothing, and the app logs it once for the tab.

## When a binding acts

- A binding acts while a terminal has the keys: a tab, and the quick terminal. It does not act while a field of the app has the keys (the find bar, the command palette).
- A binding comes before the app's menu key equivalents and before the program. Any key may be bound, ⌘Q, ⌘W, ⌘T and ⌘V too: the binding then does what it says, and the menu item keeps its own place in the menu.
- An ssh tab that waits to connect again takes Return and Escape first (`tmux-tabs.md`); the binding acts after that.
- Holding a key repeats `text:` and `keys:`, and the program gets `none`'s repeats; `menu:` and `tmux:` act once per press.
- The control socket's `keys` sends keys straight to the program, never through the bindings: an agent that sends `cmd+k` gets what ⌘K encodes, whatever the file binds.

## tmux

`tmux:` runs the command against the tmux client that the tab's program is (`[tmux] tabs` makes the shell `exec` tmux, so the client's pid is the tab's):

1. Ask tmux's default server for its clients and their active panes (`list-clients -F '#{client_pid} #{pane_id}'`). With no client of the tab's pid, run nothing (log once): the tab is not a tmux client.
2. Run `tmux -u source-file -t <pane> -` with the command and a line end on its standard input. tmux's own parser reads it, so quotes, `\;`, a `;` alone, `{ }` and formats act as in tmux's config file, and the commands find their pane, window, session and client from the active pane of the tab's client. `-u`: an app the Dock starts has no UTF-8 locale.
3. Never type keys into the client, and never block the keys: run tmux off the main thread, with 2 seconds for each step. A tmux that fails is logged with its error.

A host's tab of `[tmux] tabs` (ssh to a host, tmux there) runs the same `source-file` on the host over the tab's shared ssh connection (`remote-program-status.md`), at the current pane of the session the tab attached to (`-t '=<session>:'`), with 5 seconds.

tmux runs without `TMUX` and `TMUX_PANE`, as for every tmux command of the app.

## The keyboard shortcuts view

Help › Keyboard Shortcuts (macOS: ⌘/; Linux: Ctrl+Shift+/) shows the command palette's view over the tab that has the keys, with the placeholder "Find a key or what it does", and only lines that have a key:

1. Each binding of `[keybindings]`, in the file's order: the action as the file writes it (`none` is "Give the Key to the Program"), "Your Keys" as the detail, and the chord as a menu shows a key (`cmd+shift+d` is ⇧⌘D, `ctrl+left` is ⌃←, `f5` is F5).
2. Each enabled item of the main menu that has a key, as the palette lists it, and also the hidden items whose keys work (⌘1 to ⌘9, ⌘=, ⌘← and ⌘→) and the palette's own item. An item whose key a binding takes is left out: the key no longer runs it.
3. Over a tmux client, tmux's prefix bindings, as the palette lists them (their notes and keys, such as ⌃Space c), when tmux answers. The view does not wait for tmux.

The tabs, the tmux windows and the palette's own actions have no key and are not listed. Typing filters as in the palette; a pick runs the line as its key would (a binding through the same code as its key). The same key again, or Escape, closes the view; an open palette gives way to it.

The control socket's `help` opens the view over a tab: by `tab`, or by `client`, the pid of the tmux client the tab runs (tmux's `#{client_pid}`), so a tmux binding can open it over the tab that pressed it. With no tab of that pid it gives `no_such_tab`. A person's tmux config can then bind `prefix + ?` to it in this app and keep `list-keys -N` in another terminal:

```tmux
bind-key -N "List the keys" ? if-shell -F '#{m/r:^xterm-elabrava$,#{client_termname}}' {
  run-shell '/Applications/Elabrava.app/Contents/MacOS/Elabrava ctl help client=#{client_pid} >/dev/null 2>&1 || tmux list-keys -N'
} {
  list-keys -N
}
```

## Tests every app must have

1. The reader: a quoted key with `=` and `#`; a quoted key with no closing quote or no `=` after it, and an empty quoted key, are unreadable; every escape of the table, and each bad escape (`\x1`, `\xzz`, `\u12`, `\u{}`, seven digits, `\u{110000}`, `\uD800`, an unclosed `\u{`) makes the line unreadable; `\q` is `q`.
2. Chords: `Cmd+Shift+]` is key code 0x1E with Command and Shift, the same as `shift+cmd+]`; `f5`, `enter` and `a` stand alone; the side bits and Caps Lock do not count.
3. The match by key code: `cmd+d` acts for the key of D whose event types "ی" (a Persian input source), and not with Shift added or with no modifier.
4. Every action is read, with case ignored in the kind and `none`, and `text:` from the file keeps its escapes.
5. Every refusal of the table, with the others still bound and the refusals in the file's order (a value that is not a string first).
6. With no section nothing is bound and nothing refused; a chord set twice in the file binds nothing.
7. `text:` and `keys:` write their bytes; `keys:` follows application cursor keys; `text:` repeats while held.
8. `menu:` by path (case and `…` ignored, through submenus, the app menu as `Elabrava`) sends the item's action to its target once per press; a disabled item, a missing item and an action with no taker run nothing; a selector goes to the object of the responder chain that takes it.
9. A binding comes before the menus: in a window that is never shown, with the terminal first responder, a bound ⌘-chord is taken, `none` sends the key to the encoder, an unbound chord is left to the menus, and nothing is taken while another view has the keys.
10. `tmux:` against a fake tmux: the arguments (`-u`, the server, `source-file -t <pane> -`) and the command on standard input; a tab that is no client runs nothing; tmux's error is kept; a host's tab runs over ssh with the shared connection and `=<session>:`.
11. `tmux:` against a real tmux on a server of the test's own, with a client on the tab's pty: `split-window … ; rename-window bound` splits the client's window and renames it, and another session is untouched.
12. The keys' view: with `cmd+shift+w` bound to `text:adiós` and `ctrl+left` to `none`, the first two lines are those bindings with ⇧⌘W and ⌃←; Close Window (⇧⌘W) is not listed; Select Tab 9 (⌘9), both Bigger lines (⌘+ and ⌘=) and Select All are; no tab is; every line has a key. Typing `adiós` and Return writes `adiós` to the program and closes the view.
13. The view's key opens and closes it, and an open palette gives way to it; it is the only menu item on that key.
14. `help` with `tab`, and with `client` (the tab is not taken from `ELABRAVA_TAB` then); a `client` that is not a positive integer is refused.

## Where it stands

macOS has it (2026-12-08): `KeyBindings` (core) reads and matches, `TerminalView+KeyBindings` acts. The keys' view (2026-12-11): `KeyHelp` (core) makes the lines, `CommandPaletteController.showHelp` (UI) shows them. Linux not started.
