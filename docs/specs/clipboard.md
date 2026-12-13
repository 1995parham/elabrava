# Clipboard

## Who shares it and why

Both apps let a program in a tab write the system clipboard with OSC 52, and read it only as the person allows. A program's output decides what it asks for, and a program can run on another machine over ssh, so a read is a security gate: both apps must refuse, ask and serve the same requests, and send the same bytes back.

## The settings

`[clipboard]`, its own section:

- `write`: `"allow"` (the default) or `"deny"`. Any other value, `"ask"` included, is refused.
- `read`: `"deny"` (the default), `"ask"` or `"allow"`.
- `copy_on_select`: a boolean, `false` by default. With `true`, a mouse selection is copied when the button goes up.
- `notice`: a boolean, `false` by default. With `true`, "Copied N characters" shows in the tab for a moment after each copy; N counts grapheme clusters ("Copied 1 character" for one).

## What a write may do

OSC 52 is `ESC ] 52 ; <letter> ; <base64> BEL` (or ST). An empty letter is `c`.

- Only the standard clipboard (`c`) is written. A write to the selection (`s`) or the primary selection (`p`) is ignored on both platforms, so a program that copies every selection cannot replace what the person copied.
- The data is base64; text that is not valid base64 is ignored whole. The decoded text must be valid UTF-8 of at most 1 MiB (1,048,576 bytes); else it is ignored.
- An empty payload (`ESC ] 52 ; c ; BEL`) empties the clipboard.
- Of a write with many MIME types (kitty's OSC 5522), the first text one is taken: `text/plain`, `text/plain;charset=utf-8`, `UTF8_STRING`, `TEXT` or `STRING`. A write with none is refused.

## What a read may do

A read is `ESC ] 52 ; <letter> ; ? BEL` (or ST). The answer is `ESC ] 52 ; <letter> ; <base64 of the text>` with the request's terminator. The empty answer has no base64.

- `deny`: the empty answer at once.
- `allow`: the text at once; the empty answer when the clipboard has no text or more than 1 MiB.
- `ask`: no answer until the person decides, in a prompt that names the tab and does not block the app or the other tabs. Allow sends the text, Don't Allow the empty answer. Every other read while the prompt is up gets the empty answer at once, and the prompt stays up until the person answers it: one prompt at a time.
- A read of the selection or the primary selection gets the empty answer.

## What a paste sends

A paste (⌘V on macOS, Ctrl+Shift+V on Linux) and a drop of text or files on the window send the same bytes:

- **Files** (copied in the file manager, or dropped) are their full paths, apart by a space, with a backslash before each space and each character a shell reads in a special way (`\ " ' ` $ ! & | ; < > ( ) [ ] { } * ? # ~ = % ^` and tab). Only when there are no files is the text pasted.
- **The text** has each `\r\n` made one `\n`, and every control byte but tab and the line end (ESC, NUL, DEL and the rest) made a space, so the text cannot end the frame below early.
- **With bracketed paste** (mode 2004, which zsh, Neovim and most line editors set), the text is sent between `ESC [ 200 ~` and `ESC [ 201 ~`, with its line ends as they are. Without it, each line end is a Return (`\r`). The library's `ghostty_paste_encode` does both.

A paste that could run commands asks first: [paste protection](paste-protection.md).

Copy with Colours and Save History As… are in [their own spec](export.md).

## How each app does it

- **macOS:** libghostty-vt parses and decodes; `Clipboard` in `Sources/ElabravaCore/Clipboard.swift` decides; `Terminal+Clipboard.swift` holds the library's empty answer back for `ask`; `TerminalView+Clipboard.swift` uses the pasteboard and shows the prompt as a sheet. A paste is `Terminal.pasteData` and `PastedFiles` in `Terminal+Paste.swift`; `TerminalView+Drop.swift` reads files or text from the pasteboard and takes drops.
- **Linux:** not started.

## The tests every app must have

1. `ESC ] 52 ; c ; aG9sYSDYs9mE2KfZhQ== BEL` puts `hola سلام` on the clipboard; `ESC ] 52 ; ; dG11eA== BEL` puts `tmux`; `ESC ] 52 ; c ; ESC \` empties it; `ESC ] 52 ; p ; eA== BEL` changes nothing.
2. With `write = "deny"`, no write changes the clipboard. A write of 1,048,576 bytes of `a` is taken; one of 1,048,577 is not. Bytes `ff fe` are not taken.
3. With `read = "allow"` and `hi` on the clipboard, `ESC ] 52 ; c ; ? BEL` is answered `ESC ] 52 ; c ; aGk= BEL`. With `read = "deny"`, `ESC ] 52 ; c ; ? ESC \` is answered `ESC ] 52 ; c ; ESC \`.
4. With `read = "ask"`, nothing is answered until the person decides; then `aGk=` for allow, the empty answer for don't allow. A second and a third read while the prompt is up each get the empty answer at once, and no second prompt opens.
5. With `copy_on_select = true`, a drag over `hola` copies `hola` when the button goes up, and the notice (with `notice = true`) says "Copied 4 characters"; with `false`, the clipboard does not change.
6. `write = "ask"` and `read = "maybe"` are refused and take their defaults.
7. A paste of `ls\nسلام\r\npwd` sends `ls\rسلام\rpwd`. After `ESC [ ? 2004 h`, a paste of `echo a\techo b\nls` sends `ESC [ 200 ~ echo a\techo b\nls ESC [ 201 ~` (no spaces), and a paste of `x ESC [ 201 ~ rm` has exactly two ESC: the frame's. An empty paste sends nothing.
8. The files `/tmp/a b.txt` and `/tmp/c.txt` paste as `/tmp/a\ b.txt /tmp/c.txt`.

## Where it stands

macOS has it, with the tests above in `Tests/ElabravaCoreTests/ClipboardTests.swift` and `Tests/ElabravaUITests/TerminalViewClipboardTests.swift`, and the paste tests in `Tests/ElabravaCoreTests/PasteTests.swift`. Linux: not started.
