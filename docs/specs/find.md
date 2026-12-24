# Find

## Who shares it and why

Both apps find a text, or a regular expression, in the history and on the screen of a tab. A person types Persian with a Persian or an Arabic keyboard, and a program writes Arabic letters, harakat and zero-width joiners. The same query must find the same text, in the same order and on the same cells, in both apps. The control socket's `search` gives the same answer in both apps.

## The settings

- `[search] match` and `[search] current` (`#rrggbb` or `#rrggbbaa`): the colours over every match and over the current match.

## The way in

macOS: Edit › Find (⌘F) opens the find bar at the top right of the terminal. Edit › Find Next (⌘G) and Find Previous (⇧⌘G) move. In the bar, Return goes to the next match, Shift-Return to the previous match, and Escape closes the bar. The `.*` button turns regular expressions on and off. ⌥⌘R does the same while the bar's field has the keys; no menu item has ⌥⌘R. The key is read by its place on the US layout, so a Persian input source works too. `.*` is off each time the bar opens. Linux: chosen when that app is built.

## Which text is searched

All the rows of the history and of the screen that shows (the primary or the alternate screen), as the program wrote them: a blank cell is a space, nothing comes after the last cell written on a row, and the second cell of a wide character adds nothing. The rows of one logical line (joined by the wrap flag) are one text. A match never goes past the end of its logical line: a regular expression with `\s` or `\n` does not join two lines, and a try that runs over the end of a line does not hide a match inside one.

## Folding

The query and the text are compared folded, always, one grapheme at a time, with the command palette's folding:

- diacritics go (`é` is `e`), and so do the Arabic harakat and every other nonspacing mark;
- full-width forms are their narrow forms;
- the zero-width non-joiner (U+200C), the zero-width joiner (U+200D) and the tatweel (U+0640) go;
- the Arabic yeh `ي` (U+064A) and alef maksura `ى` (U+0649) are the Persian yeh `ی` (U+06CC), and the Arabic kaf `ك` (U+0643) is the Persian kaf `ک` (U+06A9);
- case goes, unless the query has an upper-case letter (smart case). For a regular expression, a letter right after a backslash does not count, so `\d` and `\S` keep case ignored.

A match covers whole graphemes of the text: a mark or a zero-width joiner that goes with a matched letter is part of the match.

## Regular expressions

With `.*` on, the query is a regular expression over the folded text. The pattern is folded too, with its case kept, so `ك.اب` finds `کتاب` and `\d` stays `\d`. `^` and `$` match at the start and the end of each logical line. A match of no characters is no match.

A pattern of more than 1000 characters, or one that does not compile, finds nothing: the field shows its text in red, the count says "Not valid", and the field's tooltip says why. Nothing else changes; the app does not stop.

A regular expression runs for at most 50 ms on each search. The app reads the lines in pieces, the newest piece first, and a piece that the time cuts is left out, so the matches are all the matches of the newest lines, with no gap. The count then ends in `+` ("3 of 120+"), or says "No matches yet".

## The order and the count

The matches come newest first: from the last row up through the history, and from the end of a line to its start. They do not overlap: after a match, the search goes on after its end. The first match is the current one. Next moves to the older match, and after the oldest goes round to the newest. The count says "3 of 12", "No matches", or nothing when the field is empty.

## The cells of a match

A match goes from its first cell to its last, in the program's columns; a match that wraps covers the end of one row and the start of the next. A wide character covers both of its cells. A mark, a harakat or a zero-width joiner shares the cell of the letter before it. In a right-to-left run, the highlight is drawn where the letters show (see [Right-to-left runs](right-to-left.md)).

## While the bar is open

Output, a resize and a full history that drops rows do not close the bar. The bar searches again a moment after output: 100 ms, or four times as long as the last search took, whichever is longer. The current match stays current while its text is there, also after the rows rewrap or the history drops rows. A new width hides the highlights until that search. A match that is out of view, or under the bar, scrolls to the middle of the screen.

## The control socket

`search` with `tab` and `text` gives `{"text", "regex", "complete", "total", "history", "matches"}`: each match's `start` and `end` cell as `row` and `column`, the newest first. A row counts from the oldest row of the history, so `row - history` is the line of `screen`, negative in the history. `regex: true` makes `text` a regular expression; a pattern that does not compile, or that is too long, answers `bad_request`. `complete` is false when a regular expression ran out of time. `show: true` also opens the tab's find bar with the text (and `.*` on for `regex`), without taking the keys. The MCP tool `elabrava_search` takes the same `regex`.

## How each app does it

- **macOS:** `SearchQuery` and `SearchText` in `Sources/ElabravaCore/SearchText.swift` (folding, the plain search, regular expressions, the time limit); `Fuzzy.fold` in `Fuzzy.swift` (the folding); `TerminalSearch` and `Terminal.find` in `Terminal+Search.swift` (the rows from the library's formatter, the wrap flags, the cells of a match, the tracked cells); `Search.swift` (the count, the highlights, the scroll); `FindBar.swift` and `TerminalView+Find.swift` (the bar, `.*`, ⌥⌘R). The library's own search (`search.h`) is not used: it compares bytes. NSRegularExpression is the engine (ICU syntax).
- **Linux:** not started.

## The tests every app must have

1. `كتاب` finds `یک کتاب` on scalars 3 to 6, and `کتاب` finds `كتاب`; `ايران` finds `ایران`; `موسی` finds `موسى`.
2. `محمد` finds `نام مُحَمَّد` on scalars 4 to 11 (the harakat are in the match); `مُحَمَّد` finds `محمد`.
3. `میخواهم` finds `می‌خواهم` (with a ZWNJ) on scalars 0 to 7, and the query with the ZWNJ finds the text without it; `سلام` finds `سـلام` (with a tatweel).
4. `cafe` finds `un Café` and a decomposed `cafe` + U+0301 with the mark; `ab` finds `ＡＢ`.
5. Smart case: `Café` finds only the second word of `café Café CAFE`; `café` finds `CAFÉ`.
6. Order: `ab` in rows `ab ab` and `ab` gives row 1, then row 0 at 3, then row 0 at 0; `aa` in `aaaa` gives two matches.
7. Rows `costa bra` (wraps) and `va`: `brava` is one match from row 0 to row 1; with no wrap it finds nothing, and `a.v` and `a\s*v` find nothing either.
8. Regular expressions: `err(or)?\b` in `err error errors` gives `error`, then `err`; `\d+` in `a 12 b 345` gives `345`, then `12`; `ك.اب` finds `کِتاب`; `^ok$` finds rows 0 and 2 of `ok`, `not ok`, `ok`; `x*` finds nothing; `a\s*b|b` in the rows `a`, `b` finds the `b`.
9. `(error` as a regular expression has a problem and finds nothing; as text it finds `(error`; a pattern of 1001 characters has a problem.
10. A regular expression with no time left gives no matches and `complete` false.
11. Cells (20 columns): `کتاب` in `hola كتاب` is columns 5 to 8; `محمد` in `نام مُحَمَّد x` is columns 4 to 7; `میخواهم` in `می‌خواهم بروم` is columns 0 to 6; `テスト` in `日本語 テスト ok` is columns 7 to 12, and the regular expression `本.` is columns 2 to 5.
12. Ten columns: `کتاب` in `abcdefgh كتاب` goes from column 9 of row 0 to column 2 of row 1.
13. The socket: `regex: true` with `(` answers `bad_request`; with text `(` it searches.
