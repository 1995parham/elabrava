# Links

## Who shares it and why

Both apps find the links on the screen, underline the one under the pointer while the modifier is held, and open it on a click with the modifier (⌘ on macOS; the Linux key is chosen when that app is built). Which text is a link and what a click may do is a security gate: a program's output decides the text, so both apps must find the same links and allow the same targets.

## The setting

`[links] enabled` (a boolean, `true` by default). With `false`, no link is underlined or opened. The control socket's `links` lists the links all the same: an agent reads them, nothing opens.

`[links] editor` (a string, empty by default): the editor that a file with a line opens in, such as `nvim +{line} {file}` or `code --goto {file}:{line}:{column}`. The line is split into words first, as a shell splits them but with nothing expanded: white space parts the words; inside `'…'` every character is itself; inside `"…"` a backslash keeps a following `"` or `\` (and is kept before any other character); outside quotes a backslash keeps the next character; `''` and `""` are an empty word. `$`, a backquote, `;`, `|`, `&`, `*` and `~` are plain characters. Then `{file}`, `{line}` and `{column}` (1 when the text gives none) are filled in each word, in one pass, so a file's name is always inside one word and a `{line}` in the name stays as it is. The first word is the program and may hold no placeholder, and a later word must hold `{file}`; an open quote is refused too, with the reason. Empty: a file with a line shows in the file manager, as any file does.

`[links] rules` (a list of strings, empty by default): text that names something on the web without its URL, such as an issue `infrastructure #49` or a ticket `OPS-12`, becomes a link. Each rule is a regular expression, white space, then a URL template, which is the last word; the template starts with `https://` or `http://`, and `$0` in it is the whole match, `$1` to `$9` its groups (a group that took no part is empty) and `$$` a `$`. A group's text is percent-encoded except letters, digits and `-._~/`, so it cannot change what the URL names past its place. A rule with no space, another scheme, a pattern that does not compile or one that matches empty text refuses the whole list, with the rule's number and why. The config file's literal strings (`'…'`) keep a pattern's backslashes.

## Which text is a link

1. **An OSC 8 hyperlink** (`ESC ] 8 ; params ; URI ST`) that a program writes. Every cell written while it is set belongs to it; its target is the URI, which can differ from the text. A run of cells with the same URI is one link. The text of such cells is not searched for URLs.
2. **A URL in the text** that starts with one of `https://`, `http://`, `file://` or `mailto:`, in any case. Text with no scheme (`example.com/x`, `www.example.com`) is not a link, nor is any other scheme (`ssh:`, `ftp:`, `javascript:`).
   - The scheme must not follow a letter or a digit: `xhttps://a` is not a link.
   - The URL goes on until a whitespace, a control character or one of `<`, `>`, `"`, `` ` ``, `«`, `»`, or the first cell of an OSC 8 link.
   - At its end, these are taken off one by one: `.` `,` `:` `;` `!` `?` `'` `"` `*` `…` and the Persian `،` `؛` `؟`, and a `)`, `]` or `}` when the URL has more of it than of its opening bracket. Then the URL must have at least one character after the scheme.
   - A cell holds one grapheme; a wide character's second cell adds nothing, and its link covers both cells.
3. **A match of a rule** of `[links] rules` in the rest of the text, the first rule first; a match that would take a character an earlier rule or a URL took is not a link. Its target is its rule's URL, and Hints label it as a URL, whose copy is that URL.
4. **A file with a line** in the rest of the text, as compilers, `rg -n`, Swift, Go and Rust print it: a path, then `:12`, `:12:5`, `(12)` or `(12,5)`; and Python's `File "x.py", line 12`, whose link is the path. The path has a letter, and a dot or a slash, and the rules of [Hints](hints.md) ("Which text is a match", 2 and 3) decide where it starts and ends. A path with no line is not a link: only hints label it.

## Lines that wrap

The rows of one logical line (each row but the last has the wrap flag) are searched as one text, so a URL that wraps is one link with a span on each row.

A link is read on the rows it shows on, and the app reads past the top and the bottom edge of what shows (the viewport or the bottom of the screen) while the line wraps, up to 32 rows each way, so a URL that wraps off a scrolled viewport is whole. A URL in the text whose start or end is still not read (the line goes on past those 32 rows) is dropped, never cut: a cut URL can name another host. An OSC 8 link keeps its URI whole, so it stays. Only the spans on the rows that show are kept.

## What a click may do

The target of a link is checked on each click; a link with no target is not underlined and a click does nothing.

- `http` and `https` with a host, and `mailto` with an address, open in the browser or the mail app.
- `file` with no host, `localhost`, or this machine's own host name (`gethostname`, whole and without its domain, in any case; GNU `ls --hyperlink` writes it) shows the file in the file manager, selected. The file does not open, so an app or a script in it does not run. The path is percent-decoded.
- Every other scheme, a `file` link with another host, and a URL that does not parse do nothing.

## Files with a line

A file with a line is a link only when it is a file or a folder of this machine that is there: a relative path resolves against the shell's folder on this machine (OSC 7), `~` is the home folder, and `.` and `..` are taken out, so the path that the editor gets is absolute and never starts with `-`. Nothing is a file of this machine while the shell reports a folder on another host, in a tab opened for an ssh host, or while an ssh command runs. A click (or a hint's pick with Shift) with `[links] editor` set runs the editor's words, the placeholders filled, in the shell's folder (else the file's folder):

- **in a tmux tab** (a tmux client is in the terminal's foreground group): as a new window of the session that the client shows, made by the client's own server (its socket), with the words as separate arguments after `--`, so tmux runs them with no shell; the folder is a tmux format, so each `#` in it is written `##`, and an argument that ends in `;` is written with `\;`. The server is asked off the main thread, and only after it names the client's terminal.
- **in any other tab**: as a new tab beside it, in that folder, whose shell runs only variables, one per word (`env -u ELABRAVA_EDIT_0 … "$ELABRAVA_EDIT_0" "$ELABRAVA_EDIT_1" …`), which sh, bash, zsh and fish each expand to one word, as Ask Agent passes its question.

Without an editor, the file manager shows the file. A program's output never opens anything by itself: only the person's click or pick does.

When an OSC 8 link's text, trimmed of spaces, is not its target, the target shows as a tooltip before the click.

## How each app does it

- **macOS:** `Links.find` and `Links.target` in `Sources/ElabravaCore/Links.swift`; files with a line in `FileLocations.swift`, the editor's words in `EditorCommand.swift` (`EditorCommand`, `TmuxEditor`); `Terminal+Links.swift` reads the cells, their OSC 8 URI and the wrap flags from libghostty-vt; `TerminalView+Links.swift` underlines and opens.
- **Linux:** not started.

## The tests every app must have

1. `open https://example.com/a?b=1#c now` gives `https://example.com/a?b=1#c`; `HTTPS://Example.com/X` gives itself; `example.com/x and www.example.com` gives nothing; `ssh://host and ftp://host and javascript:alert(1)` gives nothing; `http:// and xhttps://example.com` gives nothing.
2. `see https://example.com/a.` gives `https://example.com/a`; `is it https://example.com/a?!` gives `https://example.com/a`; `(see https://example.com/a)` gives `https://example.com/a`; `(see https://en.wikipedia.org/wiki/Rust_(language)).` gives `https://en.wikipedia.org/wiki/Rust_(language)`; `"https://example.com/q"` and `<https://example.com/a>` give the URL without the quotes or brackets.
3. Persian around a URL: `این را ببین: https://example.com/x، و بعد` gives `https://example.com/x`; `«https://example.com/x»` gives `https://example.com/x`; `https://fa.wikipedia.org/wiki/ایران است` gives `https://fa.wikipedia.org/wiki/ایران`.
4. Rows `see https://ex` (wraps) and `ample.com/a b` give one link `https://example.com/a` with spans on rows 0 and 1; without the wrap flag they give `https://ex`.
5. A 20-column, 3-row terminal that prints `zero`, `top`, `https://good.example.com/some/long/path`, `a`, `b`, `c` and scrolls up 4 rows gives `https://good.example.com/some/long/path` with one span on row 2, columns 0 to 19; 3 rows down, it gives the same URL with one span on row 0, columns 0 to 18.
6. A URL whose line goes on past the rows read, below or above, is not given; an OSC 8 link in the same place is.
7. An OSC 8 link with the text `click here` and the target `https://example.com/real` has that target and shows it as a tooltip; one whose text is its target shows none.
8. `see https://example.com/a.rs:3 and src/a.rs:12:5 or /etc/hosts` gives the URL and `src/a.rs:12:5` (path `src/a.rs`, line 12, column 5, columns 35 to 47), not `/etc/hosts`; `a.c:1` inside an OSC 8 link is that link.
9. The editor's words: `  code\t--goto   {file}:{line}:{column} ` gives `code`, `--goto`, `{file}:{line}:{column}`; `a "b \"c\" \\ \d" e\ f` gives `a`, `b "c" \ \d`, `e f`; ``e $(x) `y` a;b ~ * $HOME`` gives each as written; an open quote, `{file} x`, `ed{line} {file}`, `nvim +{line}` and `nvim` are refused. `nvim +{line} {file}` with the file `/tmp/{line} x` at line 3 gives `nvim`, `+3`, `/tmp/{line} x`.
10. A new tab's command, run with `-c` by sh, bash and zsh, gives the editor the file ``/tmp/a b;$(touch pwned)`touch pwned2`'"{line}.txt`` as one argument, runs nothing else, and leaves no `ELABRAVA_EDIT_` variable in its environment.
11. In a tmux tab, a fake tmux that names the client's terminal gets `-u -S <socket> display-message -p -c <tty> '#{client_tty}<tab>#{session_id}'`, then `new-window -t $7: -c /w##x -- nvim +12 '/tmp/a;b $(x)'`; when it names another terminal, no window.
12. A ⌘-click on `a.rs:12:5` with the shell's folder holding `a.rs` and the editor `nvim +{line} {file}` opens a tab with `nvim +12 <folder>/a.rs`; with no editor the file manager shows it; `b.rs:1`, which is not there, does nothing.
13. Targets: `https://example.com/a` opens; `mailto:someone@example.com` opens; `file:///tmp/a%20b.txt` shows `/tmp/a b.txt`; `file://localhost/Applications/Calculator.app` and `file://<this machine's name>/tmp` show the path; `file://server.example/share/x`, `https://`, `mailto:`, `ssh://host`, `javascript:alert(1)`, `x-man-page://ls`, `vscode://file/x`, `smb://server/x` and `tel:123` do nothing.
14. Rules: `(?i)infrastructure #(\d+) https://github.com/acme/infrastructure/issues/$1` makes `see Infrastructure #49 now` a link to `…/issues/49` on columns 4 to 21; `ask:(.+) https://example.com/q/$1?all=1` makes `ask:a b?c#d` `https://example.com/q/a%20b%3Fc%23d?all=1`; `T-(\d+)(x)? https://t.example/$0/$$/$2/$x` makes `T-7` `https://t.example/T-7/$//$x`; `#(\d+) https://n.example/$1` gives only the URL in `https://example.com/#12`; rows `see infrastr` (wraps) and `ucture #49 x` give one link; `https://example.com/$1`, `x(\d+) ftp://example.com/$1`, `x(\d+ https://…` and `x* https://…` are refused.

## Where it stands

macOS has it, with the tests above in `Tests/ElabravaCoreTests/LinksTests.swift`, `EditorCommandTests.swift` and `Tests/ElabravaUITests/TerminalViewHintsTests.swift`. Linux: not started.
