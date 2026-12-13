# Copy with colours and the saved history

## Who shares it and why

Both apps let the person copy text with its colours and save the whole history of a tab to a file, and both give the history to an agent through the control socket. A person pastes the copy into a mail or a document, and an agent reads the saved file, so both apps must give the same text, the same HTML rules and the same limits. The text comes from a program's output, so the HTML must keep it as text and never as markup.

## What the text is

libghostty-vt's formatter makes all of it, with these options in both apps:

- **Unwrap and trim on.** A line that only wrapped is one line, and the spaces at the end of a line are dropped, as Copy gives the text. Right-to-left text stays in logical order, the order the program wrote it.
- **No extras.** VT output has no OSC 4 palette, so a `cat` of the file takes the colours of the terminal that reads it; HTML output has no `<style>` block.
- **Copy with Colours** formats the selection, or a command block's output cells. **The history** formats the screen that shows with all the rows above it, with no selection. On the alternate screen (vim, less, a tmux client) that is the alternate screen only, which has no history.

## The formats

- **Plain text** (`plain`): the text with `\n` between the lines and one `\n` after the last line. An empty screen gives an empty file.
- **VT** (`vt`): the text with SGR sequences for the colours and styles, `\r\n` between the lines and after the last line. Only the control socket gives it.
- **HTML** (`html`): the library's HTML, changed in three ways:
  - Each palette colour, which the library writes as `var(--vt-palette-N)`, is the `#rrggbb` of the palette that shows now, OSC 4 changes included. A number outside the palette stays as it is.
  - Each `<div style="font-family: monospace; white-space: pre;">` that the library writes for a page of rows becomes `<div style="white-space: pre; unicode-bidi: plaintext;">`, so each line takes its direction from its first strong letter and a Persian line reads right to left.
  - All of it goes in `<div dir="auto" style="font-family: '<family>', ui-monospace, 'SF Mono', Menlo, Consolas, monospace; background-color: <bg>; color: <fg>; padding: 8px;">`, with the default colours that show now (OSC 10 and 11 included) and `[font] family` first. Of the family only letters, digits, spaces, `-`, `_` and `.` stay; with nothing left, the stack starts at `ui-monospace`.
- The library writes `<`, `>`, `&`, `"` and `'` of the text as entities, and every character above ASCII as a numeric entity (`&#1587;` for س), so the HTML needs no charset to show the text.
- **The saved page** is `<!DOCTYPE html>`, a `<meta charset="utf-8">`, a `<title>` with the tab's title (cleaned as program text, then `<`, `>`, `&` and `"` as entities), and a `<body>` with no margin in the background's colour that holds the `<div>` above.

## Copy with Colours

Edit › Copy with Colours copies the selection; it is off when nothing is selected. A command block's menu has Copy with Colours after Copy Output, for that command's output; it is off when the output is gone or empty. The clipboard gets three representations, the richest first: the HTML fragment (no `<!DOCTYPE>` and no `<body>`), rich text made from that HTML, and the plain text as Copy gives it. Rich text is made only when an app asks for it, and only from at most 2 MiB (2,097,152 bytes) of HTML: a larger copy has HTML and plain text only. With `[clipboard] notice`, the notice counts the plain text.

## Save History As…

The menu item opens the platform's save dialog on the tab's window, never one that blocks the app. The suggested name is the tab's title with `/`, `:` and `\` made `-`, dots at its start removed, at most 100 characters, and the format's extension (`.txt`, `.html`); "History" when nothing is left. A choice of format (Plain Text or HTML) under the name changes the extension. The app formats on the thread that owns the terminal and writes the file on another thread. The file is written to a temporary file in the same folder, made readable and writable by the person only (`0600`), and renamed over the name, so the file is whole or not there. A failed write shows the reason on the tab's window.

## The control socket's `history`

`{"method":"history","params":{"tab":1,"format":"plain","path":"/abs/file"}}`

- `format` is `plain` (the default), `html` or `vt`; anything else is `bad_request`.
- Without `path` the answer is `{"format":…,"bytes":…,"text":…}`. A history above 8 MiB (8,388,608 bytes) is refused with `too_large`, so the answer stays below the socket's 64 MiB limit even when JSON writes each control byte of VT output as six bytes.
- With `path` the file is written as Save History As… writes it, and the answer is `{"format":…,"bytes":…,"path":…}`. A `path` that does not start with `/` or ends with `/` is `bad_request`; a write that fails is `not_written` with the reason.
- The MCP tool `elabrava_history` takes the same arguments and gives the text first, then the rest as JSON.

## How each app does it

- **macOS:** `Export` and `Control.history` in `Sources/ElabravaCore/Export.swift`, the formatter in `Terminal+Export.swift`; `TerminalView+Export.swift` puts the copy on the pasteboard (RTF from `NSAttributedString`'s HTML reader, through a data provider), shows `NSSavePanel` with `beginSheetModal` and a format menu; the keys are ⌥⇧⌘C and ⇧⌘S, and the item is in the Shell menu, which is the app's File menu.
- **Linux:** not started.

## The tests every app must have

1. Ten lines in a terminal of three rows save as the ten lines, each ended by `\n`. `abcdefghijklmnopqrstuvwxy` on 20 columns, then `end` and three spaces, save as `abcdefghijklmnopqrstuvwxy\nend\n`.
2. After `ESC ] 4 ; 1 ; rgb:12/34/56 ESC \`, `ESC [ 1 ; 31 m red ESC [ 0 m x` gives VT with `ESC [ 1 m ESC [ 38 ; 5 ; 1 m red ESC [ 0 m x`, no `ESC ] 4 ;`, and `\r\n` at the end; the HTML has `color: #123456;`, no `var(--vt-palette` and no `<style`.
3. After OSC 10 `rgb:aa/bb/cc` and OSC 11 `rgb:01/02/03`, the HTML's outer `<div>` has `background-color: #010203; color: #aabbcc;`, and bold, italic, underline and `ESC [ 38 ; 2 ; 1 ; 2 ; 3 m` give `font-weight: bold;`, `font-style: italic;`, `text-decoration-line: underline;` and `color: rgb(1, 2, 3);`.
4. `<script>alert("x")</script> & <b>` gives `&lt;script&gt;alert(&quot;x&quot;)&lt;/script&gt; &amp; &lt;b&gt;` and no `<script>`; a title `</title><script>` gives `<title>&lt;/title&gt;&lt;script&gt;</title>`.
5. `سلام دنیا` then `hola` gives `&#1587;&#1604;&#1575;&#1605; &#1583;&#1606;&#1740;&#1575;\nhola`, the outer `dir="auto"` and `unicode-bidi: plaintext;`; the plain text is `سلام دنیا\nhola\n`.
6. 3000 coloured rows give more than one page `<div>`, each one replaced, and no palette variable left.
7. A selection of `green and` over `ESC [ 32 m green ESC [ 0 m and more` copies the plain text `green and` and an HTML fragment that ends with `</div>`, has no `<!DOCTYPE` and no `more`. With no selection there is no copy. The clipboard's first types are HTML, then rich text, then text; the rich text has the text, bold, and the theme's red within 2 of 255.
8. A copy whose HTML is above 2 MiB has HTML and text and no rich text.
9. A block's Copy with Colours copies only its output (`dir\nfile`, the palette's blue as `#rrggbb`), not its command line.
10. The font family `x'; color: red; "<b>` becomes `x color red b`.
11. The title `~/src: zsh` suggests `~-src- zsh.txt`; an empty title `History.html`; `..hidden` `hidden.txt`.
12. A save over an old file leaves the new text, mode `0600`, and no other file in the folder; a save into a folder that is not there fails and says so.
13. `history` with `format=pdf`, `path=h.txt`, `path=~/h.txt` or `path=/tmp/` is `bad_request`; 8 MiB and one byte with no `path` is `too_large`; with a `path` in a folder that is not there it is `not_written`.

## Where it stands

macOS has it, with the tests above in `Tests/ElabravaCoreTests/ExportTests.swift`, `Tests/ElabravaUITests/TerminalViewExportTests.swift` and `Tests/ElabravaCoreTests/MCPServerTests.swift`. A paste into a real Mail, Notes or Pages and the real save panel are not proven ([not proven](../not-proven.md)). Linux: not started.
