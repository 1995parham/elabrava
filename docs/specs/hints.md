# Hints

## Who shares it and why

Both apps put short labels over the matches on the screen, so a person copies, opens or pastes a URL, a file, a git hash or an address with a few keys and no mouse. Which text is a match, which label it gets and what a pick does must be the same in both apps: a program's output decides the text, and a pick can open a file or a URL.

## The settings

- `[hints] alphabet` (a string, `"asdfghjkl"` by default): the keys of the labels. Two letters or more from `a` to `z`, each once, so that Shift makes each one upper case. Anything else is refused.
- `[hints] patterns` (a list of strings, `[]` by default, on one line): more regular expressions whose matches are hints. A pattern with a group gives the group's text. A pattern that does not compile, that matches an empty text, or that is longer than 1000 characters refuses the whole key. The config reader takes `\` as an escape, so a backslash of the expression is written twice: `patterns = ["[A-Z]+-\\d+"]`.
- `[links] editor` (see [Links](links.md)): the editor that a file with a line opens in.

## The way in

macOS: Edit › Hints, ⇧⌘H (no other menu item and no macOS default has it). The command palette lists it as a menu item. Linux: chosen when that app is built.

## Which text is a match

The rows of the viewport, what the person sees, on the primary or the alternate screen, read as [Links](links.md) reads them: the rows of one logical line (joined by the wrap flag) are one text, the app reads past the top and the bottom edge while the line wraps, and a match that may go on past the rows read is dropped (an OSC 8 link stays). The kinds claim text in this order, and a later kind never takes a character an earlier one took:

1. **URLs and OSC 8 links**, exactly as [Links](links.md) finds them.
2. **A Python traceback's file**: `File "x.py", line 12`. The match is the path; a pick copies `x.py:12`.
3. **A file with a line**: a path, then `:12`, `:12:5`, `(12)` or `(12,5)`. The path has a letter, and a dot or a slash; it is not after another path character. Path characters are all but white space, quotes, brackets, `:` `;` `,` `|` `\` `«` `»` and Persian's `،` `؛` `؟`. Line and column 0 are no line or column.
4. **A path alone**: path characters with a slash, a letter, and not starting with `//`. `.` `!` `?` `…` at its end are taken off.
5. **An IPv6 address**: hex digits and colons with at least two colons and one hex digit, an IPv4 tail allowed, that `inet_pton` takes; not glued to a letter, a digit, `_`, `:` or `.`.
6. **An IPv4 address**: four numbers from 0 to 255; not part of a longer dotted number.
7. **A git hash**: 7 to 40 lower-case hex digits with at least one letter and one digit, not glued to a letter, a digit or `_`.
8. **A pattern** of `[hints] patterns`, in their order.

## The labels

Equal matches (the same kind, the same value and, for a URL, the same URL) share one label: two OSC 8 links that show one text and open two URLs have a label each. The labels are prefix-free: none is the start of another. They come from the alphabet, the shortest first: start with the alphabet's letters; while there are fewer than needed, replace the first label left by itself followed by each letter. The match nearest the cursor's row (by its nearest row) gets the first label; on the same distance, the lower row, then the later column, comes first, since the newest output is below. With no match, no hints show.

## The keys

While hints show, every key is theirs and none reaches the program. A key is read by its place on the US layout, so a Persian input source types the same labels.

- A letter that, with the letters typed before it, starts a label: only the labels that start with them show, without the typed letters.
- A label typed in full: hints leave, and the match is picked. With Shift on any of its letters, the pick opens; without Shift, it copies.
- Escape, a letter that starts no label, any key with Command, Control or Option, or any other key: hints leave.

## What a pick does

- Without Shift: the value goes to the clipboard (the same pasteboard as ⌘C).
- With Shift:
  - a URL with a target that may open ([Links](links.md), "What a click may do") opens it;
  - a file of this Mac that is there: with a line and `[links] editor`, the editor opens it at the line ([Links](links.md), "Files with a line"); else the file manager shows it, selected;
  - anything else, also a URL or a file that cannot open: the value goes to the program as a paste (bracketed when the program asked for it).

A relative path resolves against the shell's folder on this machine (OSC 7). Nothing on the screen is taken for a file of this machine while the shell reports a folder on another host, in a tab opened for an ssh host, or while an ssh command runs.

## While hints show

The labels and a highlight of each match that shows are drawn in the terminal's own drawing, over the cells, at the columns where the text shows (mirrored inside a right-to-left run). The label sits on the leftmost cell of its match's first row, in the cursor's colour with the background's letters; the highlight is the find bar's match colour.

Output that reaches the screen keeps hints while every labelled match is still there with the same text in the same cells; else hints leave. A tmux status bar's clock or a prompt that redraws therefore keeps them. A scroll, a click and the terminal losing the keys leave too.

## The control socket

`hints` with `tab` gives `{"hints": [...]}`: each match of the viewport with its `label`, `kind` (`url`, `file`, `hash`, `ip` or `pattern`), `text`, `value` (what a pick copies), `spans` (as `links` gives them), a URL's `url`, and a file's `path`, `line` and `column`. It shows nothing and changes nothing.

## How each app does it

- **macOS:** `Hints` in `Sources/ElabravaCore/Hints.swift` (the matches, the labels, the keys, what a pick does); `FileLocations.swift` (files with a line, paths); `Terminal.hints` in `Terminal+Links.swift` reads the viewport; `TerminalView+Hints.swift` shows the labels and does the pick.
- **Linux:** not started.

## The tests every app must have

1. `Sources/A.swift:12:5: error`, `  --> src/main.rs:4:20`, `./main.go:12:5: undefined`, `src/lib.rs:12:fn main() {`, `Program.cs(12,5): error`, `main_test.go:31: got 1` and `at run (/srv/app/index.js:10:15)` give one file each, as written (the last without the brackets); `  File "/srv/x.py", line 12, in main` gives `/srv/x.py` on columns 8 to 16 with the value `/srv/x.py:12`.
2. `at 12:30:45 the error:3 came` and `on 2026/12/08 it ran` give nothing; `see ~/notes/todo.md and /etc/hosts.` gives the two paths without the dot.
3. Persian: `فایل /tmp/a.txt را ببین` gives `/tmp/a.txt`; `خطا در src/a.rs:3:1، دوباره` gives `src/a.rs:3:1`; `«/tmp/x/y.md»؟` gives `/tmp/x/y.md`.
4. `see (https://example.com/a/b:12).` gives only the URL; an OSC 8 link gives its URI.
5. `commit 3f2a9c1` gives the hash; `1234567 deadbeef abc12 3F2A9C1` gives nothing; `ping 10.0.0.1, then 192.168.1.255.` gives two addresses; `version 1.2.3.4.5 and 300.1.1.1` nothing; `fe80::1`, `2001:db8::8a2e:370:7334` and `::ffff:192.0.2.1` are addresses; `12:30 std::io Vec::new ::` gives nothing.
6. The pattern `[A-Z]+-\d+` gives `ABC-123` in `fixes ABC-123`, but not in `/tmp/ABC-1`, which is a path; `sha256:([a-z]+)` gives the group.
7. Rows `see /tmp/long/pa` (wraps) and `th/file.txt ok` give one path with spans on both rows; a match on a last row that wraps is dropped.
8. Labels of `asd`: 3 give `a s d`, 4 give `s d aa as`; for counts 1, 9, 10, 81, 82 and 200 of the default alphabet they are unique, prefix-free and the shortest first. Two OSC 8 links `docs` with two URLs have two labels, with one URL one. With the cursor on row 3 of `/tmp/a`, `/tmp/b`, `/tmp/a`, `/tmp/c`, the labels are `s d s a`.
9. Keys: `a` then Shift-`s` picks `as` to open; `s` picks to copy; `f` leaves.
10. Picks with Shift, the editor `nvim +{line} {file}` and the folder `/w` where only `/w/src/a.rs` and `/etc/hosts` are there: `src/a.rs:3:2` edits `/w/src/a.rs` at 3; with no editor the file manager shows it; with no local folder, or for `src/b.rs:3`, it pastes; `/etc/hosts` shows; a URL opens; a hash pastes; without Shift each copies.
11. The socket's `hints` on the alternate screen lists only that screen's matches.

## Where it stands

macOS has it, with the tests above in `Tests/ElabravaCoreTests/HintsTests.swift` and the keys, the drawing and the picks in `Tests/ElabravaUITests/TerminalViewHintsTests.swift`. Linux: not started.
