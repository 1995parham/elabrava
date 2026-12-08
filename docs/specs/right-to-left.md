# Right-to-left runs

## Who shares it and why

Both apps show Persian and other right-to-left text in a grid that the program fills from left to right. The program's columns never change; only the drawing does. So both apps must split a row into the same runs, draw a run as one line so the letters join, and map every place on the screen to the same column of the program: a click, a drag, a mouse report, a link under the pointer, the selection's highlight, the find highlights and the cursor. A person who uses both apps must see the cursor and the selection on the same letters.

## The data

A row is a list of cells, each with its grapheme (empty for a blank cell or the second half of a wide character).

1. **The runs.** A cell's direction is its first character's: a right-to-left letter (Hebrew, Arabic and Persian, Syriac, Thaana, NKo and their presentation forms) is right to left; a letter of another script is left to right; digits (also Persian and Arabic-Indic digits), spaces and punctuation are neutral. A character the app draws itself (box drawing, blocks, the Powerline triangles and half circles) and an image placeholder cell are left to right. A right-to-left run starts and ends with a right-to-left letter; the neutral cells between two such letters belong to it. Every other cell is in a left-to-right run.
2. **The line.** A right-to-left run is drawn as one line of text: each cell gives its grapheme, a space for a blank cell, and a space for an icon of the symbols font, which is drawn on its own over that space. The line's base direction is right to left, so neutral cells follow the letters and digits show left to right, as the Unicode bidirectional algorithm says.
3. **The placement.** A line within 1% of its run's width (`columns × cell width`) is drawn at its natural width, its right edge on the run's right edge. A line further off is scaled across to fill the run exactly, from the run's left edge.
4. **The cells' edges.** Each cell of a run has a leading edge (where its text starts in logical order) and a trailing edge, in cells from the grid's left edge, read from the line's carets after the placement: a cell takes the leading caret of its first character and the trailing caret of its last character that has one, so a letter with a mark or a ZWNJ is one cell. A right-to-left letter's leading edge is its right edge; a digit's is its left edge. Neighbouring cells that sit on one place (a ligature whose font gives no caret inside it, or a cell with no caret) share that place evenly, in their order. With no caret at all, the cells are the mirror: the cell at column `c` of a run `a..<b` has the edges `a + b - c` (leading) and `a + b - 1 - c` (trailing).
5. **A place to a column.** A place `x` (in cells, with the fraction) in a right-to-left run goes to the cell whose edges hold it (the nearest one in a sliver the line leaves), and to `c + (x - leading) / (trailing - leading)`, kept below the run's end. A place outside every right-to-left run is its own column. The app maps the place through the cells' edges of the row as it last drew it; for a row it has not drawn with that text, it uses the mirror.
6. **Highlights.** The selection and the find highlights cover each selected cell between its edges; pieces that touch are joined.
7. **The cursor.** The cursor of a cell in a run covers that cell's edges. A block, the composed text of an input method and the input method's window go there; a bar is at the right edge of that span (text goes in on the right), and an underline is as wide as the span.
8. **Icons.** An icon of the symbols font in a run is drawn after the line, fitted to its cells, from the leftmost edge of its cells.

## The settings

None. The fonts decide the carets: Vazir Code is fitted to the cell, so most runs are one cell per letter; the main family's space and Latin digits (0.6 em in JetBrains Mono, 8.4 points in a cell of 9 at 14 points) are not.

## The tests every app must have

- The runs: `echo سلام دنیا!` has the runs `0..<5` (left to right), `5..<14` (right to left) and `14..<15`; `سلام   │دنیا` has three runs, the border's left to right; an image placeholder cell ends a run; Persian digits are neutral.
- The mirror: a line of one cell per letter gives the mirror's edges; in `echo سلام دنیا!` column 5 shows at `13..<14`, a place 12.75 goes to 6.25, and the selection `3...6` shows as `3..<5` and `12..<14`.
- A narrow space: `سلام دنیا` at 14 points is 80.4 points in 81 and drawn right-aligned, so `ن` (column 6) shows from `2 + 0.6/9` to `3 + 0.6/9`, and the cursor and its bar go there.
- A scaled line: a line of five cells that is 44.4 points in 45 fills the run from its left edge, and each place of each cell goes to its column and back.
- Lam-alef: `لا`, `لأ`, `لإ`, `لآ` and `کلاس` keep one cell for each letter with Vazir Code; with a ligature that gives no caret inside, its two cells share the glyph evenly; a selection of both is one piece; the cursor on each half has its own place.
- Digits: in `سال 1403 است` the digits show left to right (`1` left of `3`), a drag from the shown `1` to the shown `4` selects `14`, and a click on the shown `1` reports column 5 (`CSI < 0 ; 5 ; 1 M` with mode 1006).
- A ZWNJ: `می‌روم` has the ZWNJ in the cell of `ی`, and the run's cells tile it with no gap.
- An icon in a run starts at the left edge of its space.
- A row written after the last drawing goes back to the mirror.

## Where it stands

macOS has the runs (`Bidi.swift`), the cells' edges and every mapping above (`BidiLayout.swift`, `TerminalView+Glyphs.swift`, `Terminal+Selection.swift`, `Terminal+Scroll.swift`), since 2026-12-08. The link underline and the text lines (underline, strikethrough) in a run still use the mirrored column. Linux is not started.
