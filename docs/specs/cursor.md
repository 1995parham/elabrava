# The cursor

## Who shares it and why

Both apps draw the cursor that a program and the person ask for. A program sets its shape with the same bytes on macOS and on Linux (Neovim's insert mode, zsh's vi mode), and the person sets the default in the same `[cursor]` section, so both apps must give the same shape, blink the same way and put the cursor on the same cell, also inside Persian text.

## The data

DECSCUSR is `CSI Ps SP q`. libghostty-vt parses it in both apps and keeps the shape and the blink; the app reads both from the render state.

| Ps | Shape | Blink |
| --- | --- | --- |
| 0 | `[cursor] style` | `[cursor] blink` |
| 1 | block | yes |
| 2 | block | no |
| 3 | underline | yes |
| 4 | underline | no |
| 5 | bar | yes |
| 6 | bar | no |

A full reset (RIS) goes back to `[cursor]`, as `CSI 0 SP q` does. DECTCEM off (`CSI ? 25 l`) hides the cursor; a hidden cursor does not blink.

The cursor's colour: the colour a program set with OSC 12 (`ESC ] 12 ; <colour> ST`), else the cursor colour of the theme that shows (`cursor` in `[theme]`, `[theme.dark]` or `[theme.light]`). OSC 112 (`ESC ] 112 ST`) removes the program's colour. A change of theme changes only the default: a colour the program set stays until OSC 112. An OSC 12 query (`ESC ] 12 ; ? ST`) answers the colour in effect as `rgb:rrrr/gggg/bbbb`.

## The settings

```toml
[cursor]
style = "block"   # "block", "bar" or "underline"
blink = true
```

Any other `style` (also `block_hollow`, which is only the shape of a window that is not focused, and `beam`) is refused and keeps the default; a `blink` that is not a boolean is refused the same way.

## What each app does

1. **`[cursor]` applies at once** while no program has set a shape, at launch and on each reload. A shape a program set stays after a reload. The library writes the default only into the screen that shows, and leaving the alternate screen (1049 or 47) does not bring a shape back, so the app applies `[cursor]` again whenever the other screen comes to show: a reload while `less` runs reaches the shell's prompt after `less` quits. A shape a program set on the alternate screen is gone when the primary screen shows (the primary screen's own shape shows).
2. **The shape on screen.** In the focused window (macOS: the key window; Linux: the window that has the keyboard focus) the cursor has its shape. In a window that is not focused it is a hollow block (four edges), steady, whatever the shape. A view with no window draws no cursor.
3. **The blink.** The cursor blinks only when the shape asks for it, the window is focused and the platform's "reduce motion" is off; otherwise it is steady and shows. Each half is 0.6 seconds: on for 0.6, off for 0.6. A key the person types shows the cursor at once and starts the blink again from on, so the cursor stays solid for at least 0.6 seconds after each key and does not blink while the person types. A blink redraws only the cursor's row.
4. **The pieces,** in whole device pixels of one cell, from the cell's top left: a block fills the cell; a bar is `max(2, round(t))` pixels wide (`t` is the font's underline thickness), at most half the cell, at the cell's left edge, or at its right edge when the cursor's cell is in a right-to-left run (text goes in on the right there); an underline is as thick as the bar, its top at `round(baseline + underline position)`, kept inside the cell; a hollow block is four edges `max(1, round(t))` pixels thick.
5. **The colours.** A bar, an underline and the hollow block are the cursor colour, opaque. A block is the cursor colour at 75 % opacity; on a translucent window (`[window] opacity`) the block's rectangle first gets the background at full opacity, so it looks as on an opaque window. The letter under a block is drawn again in the cell's background colour as shown (inverse applied; the screen's background when the cell has none), clipped to the block, so a wide letter or an icon keeps the part outside the cell. A box-drawing character under the block is drawn the same way. A bar, an underline and the hollow block leave the letter as it is.
6. **The Persian cursor place.** Inside a right-to-left run (see [right-to-left runs](right-to-left.md)) the cursor shows on the letter of its cell, between that cell's edges in the run's line. With one cell per letter that is the mirror: a cursor at column `c` of a run that holds columns `a..<b` shows at column `a + b - 1 - c`. A bar or an underline takes the width of the cell's edges. Outside a run it shows at its own column. Under a block in a run, the app draws the whole run's line again in the cell's background colour and clips it to the block, so the letter keeps its joined shape. The composed text of an input method and the input method's window go to the same place.

## How it is shown on each platform

- **macOS.** `NSWindow.isKeyWindow` decides focused; `NSWorkspace.accessibilityDisplayShouldReduceMotion` decides reduce motion. The blink runs on a one-shot timer only in the key window.
- **Linux.** `gtk_window_is_active` (or the `:focus-within` state of the terminal widget) decides focused; `gtk-enable-animations` false counts as reduce motion. The blink runs on a GLib timeout, only while focused; the input method's window comes from `gtk_im_context_set_cursor_location` with the mirrored place.

## The tests every app must have

- The default is a blinking block: a new terminal's shape is block and blinks.
- The config: `style = "bar"` with `blink = false` gives a steady bar and refuses nothing; `style = "block_hollow"` with `blink = "yes"` refuses `cursor.style` and `cursor.blink` and keeps the default; `style = "beam"` refuses `cursor.style`.
- DECSCUSR 1 to 6: `CSI 1 SP q` blinking block, `2` steady block, `3` blinking underline, `4` steady underline, `5` blinking bar, `6` steady bar.
- With `style = "underline"`, `blink = false`: `CSI 5 SP q` gives a bar; then `CSI 0 SP q` gives a steady underline.
- A reload keeps the program's shape: apply bar, write `CSI 4 SP q`, apply block: the shape is underline.
- A reload during a full-screen program: write `CSI ? 1049 h`, apply a steady bar, write `CSI ? 1049 l`: a steady bar. Write `CSI ? 47 h`, apply a blinking underline, write `CSI ? 47 l`: an underline.
- Leaving the alternate screen: write `CSI ? 1049 h CSI 6 SP q`, apply an underline, write `CSI ? 1049 l`: the primary screen's shape (block).
- `CSI ? 25 l`: the cursor does not blink.
- A window that is not focused shows a hollow block for block, bar and underline, with the blink on or off; a focused window shows the shape in the on half and nothing in the off half. It blinks only when asked, focused and with reduce motion off (the four cases).
- The blink from `start = 10` with halves of 0.6: on at 10 and at 10.54, off at 10.66, on at 11.26; the next change after 10 is 10.6, after 10.9 is 11.2. A key at 10.9 shows it at once, on until 11.5.
- The pieces in a cell of 16 by 34 device pixels, baseline 26, underline position 3, thickness 2: block `(0, 0, 16, 34)`; bar `(0, 0, 2, 34)`, in a right-to-left run `(14, 0, 2, 34)`; underline `(0, 29, 16, 2)`; the hollow block four rectangles that leave the middle `(8, 17)` empty. With thickness 0.5 and underline position 20: the bar is 2 wide and the underline `(0, 32, 16, 2)`.
- The Persian place: in `سلام دنیا` (columns 0 to 8) the cursor at column 6 (`ن`, after `CSI 3 D`) shows on its letter, at column 2 and a fifteenth (the space before it is 8.4 points in a cell of 9), and its bar is on the right; at column 9 it shows at column 9. After `\r\necho` the cursor is not in a run.
- The letter under a block: a Latin letter is drawn in the cell's background colour in its own column; a Persian letter under a block keeps its joined shape (compare the pixels with the run drawn without the cursor).
- OSC 12 and 112: after `ESC ] 12 ; #ff0000 ESC \` the cursor is drawn `#ff0000` and `ESC ] 12 ; ? ESC \` answers `rgb:ffff/0000/0000`; a theme change keeps `#ff0000`; after `ESC ] 112 ESC \` the cursor is the theme's (`#f2a65a` on Costa Brava Night).

## Where it stands

macOS has the shapes, the blink, the hollow block, the letter under a block and the Persian place (`Cursor.swift`, `Terminal+Cursor.swift`, `TerminalView+Cursor.swift`, `TerminalView+Decorations.swift`, `Bidi.swift`); 0.4.0 draws the theme's cursor colour always, and the OSC 12 and OSC 112 colour is a change in progress on another branch. Linux is not started.
