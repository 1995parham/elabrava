# Size reports

## Who shares it and why

Programs that show images (chafa, timg, yazi, kitty's icat) or lay out text by pixels ask the terminal for its size in cells and in pixels. Both apps must give the same numbers in the same unit, and the same numbers the images are placed with, so that an image a program sizes for one cell covers exactly that cell on both platforms.

## The data

libghostty-vt parses the queries and writes the answers in both apps; the app gives it the grid and the cell (`GHOSTTY_TERMINAL_OPT_SIZE`, and `ghostty_terminal_resize`).

| Query | Answer | What it gives |
| --- | --- | --- |
| `CSI 14 t` | `CSI 4 ; height ; width t` | the text area in pixels: rows × cell height, columns × cell width |
| `CSI 16 t` | `CSI 6 ; cell height ; cell width t` | one cell in pixels |
| `CSI 18 t` | `CSI 8 ; rows ; columns t` | the grid in cells |
| `CSI 19 t` | `CSI 9 ; rows ; columns t` | the screen in cells; the same as 18 |
| mode 2048 | `CSI 48 ; rows ; columns ; height ; width t` | the in-band report: cells, then the text area in pixels |

Mode 2048 (`CSI ? 2048 h`) sends one report at once when it is set, and one after each resize that changes the grid or the cell, until it is reset. A resize to the same grid and cell sends nothing.

**The unit is device pixels.** The cell in pixels is the cell's size in points (macOS) or logical pixels (GTK) times the display's scale, rounded to the nearest whole pixel, and at least 1. The text area is the whole number of cells times that cell, not the widget's size: the padding and a fraction of a cell left over are not in it.

## What each app does

1. **One size for everything.** The app gives the library the grid and the whole-pixel cell on every resize. The size reports, the image placements (kitty graphics) and the pty's pixel size all use those numbers. The view's own cell may be fractional; it scales an image's pixels by the ratio of the two cells, so an image covers the same cells it was sized for.
2. **The pty from the start.** The pty gets the grid and the pixels (`ws_col`, `ws_row`, `ws_xpixel` = columns × cell width, `ws_ypixel` = rows × cell height) when it is made, before the program starts, so a program that reads `TIOCGWINSZ` at once gets the pixels; each resize sets them again (`TIOCSWINSZ`).
3. **What resizes.** A change of the window's size, a font size change (⌘+, ⌘−, ⌘0 on macOS) that keeps the grid but changes the cell, a move to a display of another scale, and the tab bar coming or going. Each gives the library and the pty the new size, which sends a mode 2048 report when it changed.
4. **A resize ends a render hold** (mode 2026), as the library does, so the new size shows at once.

## How it is shown on each platform

- **macOS.** The scale is the window's `backingScaleFactor` (2 on a Retina display; 2 when the view has no window, as in the tests). `viewDidChangeBackingProperties` makes the cell again (see [font options](font-options.md)) and resizes on a move to a display of another scale.
- **Linux.** The scale is `gtk_widget_get_scale_factor`, or the fractional scale of the surface (`gdk_surface_get_scale`) when the app draws at fractional scale; the cell is rounded to whole device pixels the same way. A change of scale (the `notify::scale-factor` signal) resizes.

## The tests every app must have

On a terminal of 30 columns by 5 rows with a cell of 16 by 32 pixels:

- `CSI 16 t` answers `CSI 6 ; 32 ; 16 t`.
- `CSI 14 t` answers `CSI 4 ; 160 ; 480 t`.
- `CSI 18 t` answers `CSI 8 ; 5 ; 30 t`; `CSI 19 t` answers `CSI 9 ; 5 ; 30 t`.
- After a resize to 40 by 6 with a cell of 18 by 36, `CSI 18 t CSI 16 t` answers `CSI 8 ; 6 ; 40 t CSI 6 ; 36 ; 18 t`.
- Mode 2048: setting it answers `CSI 48 ; 5 ; 30 ; 160 ; 480 t`; a resize to 40 by 6 (cell 16 by 32) sends `CSI 48 ; 6 ; 40 ; 192 ; 640 t`; a cell of 20 by 40 on the same grid sends `CSI 48 ; 6 ; 40 ; 240 ; 800 t`; the same size again sends nothing.
- Without 2048: a resize sends nothing; set then reset 2048, resize again: nothing.
- The whole device pixels: 8.4 points at scale 2 is 17; at scale 1 it is 8; 17 points at scale 2 is 34; 0 points is 1; a scale of 0 is 1.
- The view: the terminal's cell is the view's cell in device pixels, and `CSI 16 t CSI 18 t` answers those numbers and the view's grid.
- An image as wide as two cells in pixels (`2 × cell width`, sent with kitty graphics) covers two cells of the view: its frame is two view cells wide.
- The pty: made for 40 by 5 cells and 720 by 190 pixels, `TIOCGWINSZ` gives 40, 5, 720 and 190 before any resize; after a resize to 50 by 6 and 900 by 228 it gives those.

## Where it stands

macOS has it (`Terminal+Size.swift`, `Pty.swift`, `TerminalView+Size.swift`, `TerminalView.swift`, `Images.swift`). Linux is not started.
