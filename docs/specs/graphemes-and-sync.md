# Grapheme clusters and synchronized output

## Who shares it and why

Two terminal modes decide what a program's output looks like on screen. Mode 2027 decides how many cells an emoji or a letter with its marks takes; a program that counts cells (a shell's line editor, tmux, Neovim) must agree with the terminal, or the cursor ends up in the wrong place. Mode 2026 lets a program redraw a whole screen without the terminal showing half of it. Both apps must set the same defaults and keep the same rules, so a program lays out its screen the same on macOS and on Linux.

## The data

**Mode 2027, grapheme clustering.** libghostty-vt keeps the grid in both apps. With 2027 set, a grapheme cluster (UAX #29) takes one cell, or two for a wide one, instead of one cell per code point:

- a flag (two regional indicators, `🇮🇷`) is one wide cell (two columns);
- an emoji with a skin tone (`👍🏽`) is one wide cell;
- a ZWJ sequence (`👨‍👩‍👧`) is one wide cell;
- a letter with its combining marks is one cell.

Both apps turn 2027 on by default (`GHOSTTY_TERMINAL_OPT_MODE_DEFAULT`, as Ghostty does). A program may reset it (`CSI ? 2027 l`); a full reset (RIS) sets it again. A program asks for it with DECRQM (`CSI ? 2027 $ p`), which the library answers.

**Mode 2026, synchronized output.** A program sets it (`CSI ? 2026 h`) before it redraws and resets it (`CSI ? 2026 l`) after; while it is set, the terminal does not show what the program writes. The library tells the app when such a hold begins and ends (`GHOSTTY_TERMINAL_OPT_RENDER_HOLD`). A hold also ends on a full reset and on a resize, which the library does so that the new size shows at once. A program asks for it with DECRQM (`CSI ? 2026 $ p`), which the library answers.

Neither mode has a setting.

## What each app does

1. **The cells.** The app draws each cell's whole grapheme (the text the render state gives) in its cell, two cells wide when the cell is wide, and leaves the second cell of a wide one empty.
2. **A hold.** While a hold lasts, output marks nothing for drawing, and a drawing for another reason (a blink, an expose, a resize) draws the last whole frame again, not the screen as it is. At its end the app draws the whole screen once.
3. **At most 1 second.** A hold that lasts more than 1 second (a program that stopped half way, or one that crashed) is not obeyed any more, as in Ghostty: at 1 second the app draws the whole screen, and output after that draws as usual, though the library still says the hold lasts. A new hold (a reset, then a set) starts a new second.

## How it is shown on each platform

- **macOS.** The view does not mark rows from output while it holds (`holdsDrawing`) and calls `needsDisplay = true` at the hold's end and at the second; a one-shot `Timer` counts the second. `draw` keeps the screen and the images it drew last (`drawnScreen`) and draws them again while it holds.
- **Linux.** The widget does not queue a draw (`gtk_widget_queue_draw`) from output while it holds, queues one at the hold's end and at the second; a GLib timeout counts the second.

## The tests every app must have

- A flag: `🇮🇷🇪🇸x` gives `🇮🇷` in cell 0, wide, `🇪🇸` in cell 2 and `x` in cell 4.
- A skin tone and a ZWJ sequence: `👍🏽|👨‍👩‍👧|` gives `👍🏽` in cell 0, `|` in 2, `👨‍👩‍👧` in 3 and `|` in 5.
- A reset sets 2027 again: `CSI ? 2027 l`, `ESC c`, then `🇮🇷` gives `🇮🇷` in cell 0.
- A hold: `CSI ? 2026 h` begins one (the app is told `true`); `frame` then `CSI ? 2026 l` ends it (told `false`), in that order.
- The view: after `CSI ? 2026 h` it holds; after `half a frame` and `CSI ? 2026 l` it does not, and no timer is left.
- A drawing during a hold: after `the whole frame`, `CSI ? 2026 h` and `half of the next`, a drawing equals the one before the hold; after `CSI ? 2026 l` it differs.
- The second: after `CSI ? 2026 h` and 1.3 seconds with no reset, the view no longer holds, while the terminal still says the hold lasts.
- A resize during a hold ends it.

## Where it stands

macOS has it (`Terminal+Hold.swift`, `TerminalView+Redraw.swift`, `TerminalView.swift`). Linux is not started.
