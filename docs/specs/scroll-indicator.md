# The scroll indicator

## Who shares it and why

Both apps show where the viewport is in the history with a thin bar at the right edge of the terminal, as an overlay scroller does. The person reads the same history on macOS and on Linux, so both apps must show the bar at the same moments, put the knob at the same place and move the viewport to the same row for a drag or a click.

## The data

libghostty-vt gives the scrollbar in both apps (`GHOSTTY_TERMINAL_DATA_SCROLLBAR`): `total` (the rows of the history and the screen), `offset` (the first row the viewport shows, 0 is the oldest row) and `len` (the rows the viewport shows). The history is `total - len`; the viewport is at the bottom when `offset >= total - len`. The library sends no notice when the viewport moves, so an app reads the scrollbar before each drawing and around each write of output, and compares it with the last one. A drag moves the viewport with `GHOSTTY_TERMINAL_SCROLL_VIEWPORT_ROW`, in the same row space as `offset`.

## The settings

`[window] scrollbar`: `"auto"` (the default), `"always"` or `"never"`. Another value is refused by name, as every key is. A change applies to the open tabs at once.

## What each app does

1. **Nothing shows** with `never`, on the alternate screen, and when the screen has no history (`total <= len`), whatever the mode.
2. **With `always`** the bar shows whenever the screen has history.
3. **With `auto`** the bar shows while the viewport is not at the bottom, while the pointer is near the right edge (16 points or pixels from it) or drags the knob, and for 1 second after the viewport moves, the pointer leaves the edge or the drag ends. Then it fades out (about 0.25 seconds).
4. **A move is a change of `offset` that output did not make.** Output at the bottom moves the viewport with it; output while the person reads the history moves the knob (the history grows) but does not count. A change that stays at the bottom is no move. The first read of a tab is no move. A move comes from the wheel, the trackpad, a finger, Shift-Page Up and Down, the prompt jumps, the find bar's reveal, a selection's autoscroll, a key that brings the screen back to the bottom, and the bar itself.
5. **The knob** is as tall as the viewport's share of the rows (`track × len / total`), at least 24 points, at most the track, and as far down as the viewport: `top = (track − height) × offset / (total − len)`. The track is the bar's height less 3 points above and below.
6. **A drag of the knob** keeps the pointer's distance below the knob's top and moves the viewport to `round(top / (track − height) × (total − len))`, clamped to the history. A knob that fills the track does not move the viewport.
7. **A click on the track** above the knob moves the viewport one screen up, below it one screen down; a press on the knob starts a drag.
8. **While the bar shows it takes every click on it**, of any button: none reaches the program (no mouse report) or the selection. A move of the pointer over it is not reported to a program in any-event tracking (mode 1003). While it is hidden or fades, it takes nothing, so the right edge belongs to the terminal again.
9. **The look:** the knob is the theme's foreground at 40% (50% while the pointer is near, 65% while it drags) and rounded; while the pointer is near or drags, the knob is wider and the track shows in the foreground at 10%. It is 12 points wide at the right edge, over the right padding (12 points by default), so it covers the text only with a smaller padding. It follows the light and the dark theme and stays opaque over a translucent background (`[window] opacity`).
10. **A change of the bar draws only the bar,** never the terminal's rows.

## The tests every app must have

- The knob: 20 of 120 rows in a track of 600 is 100 tall, at 500 at the bottom, 0 at the top, 250 half way; no history gives no knob.
- A long history (24 of 100,024 rows) keeps the knob at 24; a track of 10 gives a knob of 10.
- The drag: a knob top of 0, 250, 252, 253 and 500 in that track gives rows 0, 50, 50, 51 and 100; −40 gives 0 and 900 gives 100; each knob place maps back to its row.
- The track click: above the knob −1 page, on it (its edges included) 0, below it 1.
- `auto`: the first read shows nothing; a scroll back shows the bar, which stays after 60 seconds; back at the bottom it shows for 1 second more, then hides.
- Output: at the bottom it shows nothing; output written while scrolled back moves the knob and starts no time.
- The pointer: 16 points from the edge shows the bar, 17 does not; its leave keeps it 1 second; a drag keeps it, and its end gives 1 second.
- `always` shows at the bottom with history; `never` shows nothing after a scroll and with the pointer near; no history and the alternate screen show nothing in `auto` and `always`.
- A drag of the knob with a program that asked for the mouse sends nothing to it and selects nothing; a right click on the bar sends nothing.
- The view: the wheel, Shift-Page Up, the find bar's reveal and output while scrolled back move the knob; a reload to another mode applies at once; the knob takes the light theme's foreground after a change of theme; a change of the knob draws no row of the terminal.

## Where it stands

macOS has it (`ScrollIndicator.swift`, `Terminal+Scroll.swift`, `ScrollIndicatorView.swift`, `TerminalView+ScrollIndicator.swift`). Linux is not started.
