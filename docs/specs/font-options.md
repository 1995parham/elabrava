# Font options

## Who shares it and why

Parham's terminals (Ghostty, Alacritty, Elabrava) use one font with one weight, one line spacing and one set of OpenType features, so that they look the same. Both Elabrava apps must read the same three keys and draw the same grid from them: a program lays out text by cells, so a font option may change how a letter looks, never which cell it is in.

## The settings

Three keys of `[font]`, beside `family` and `size`:

| Key | Value | Default | Refused |
| --- | --- | --- | --- |
| `style` | a style name of the family, such as `"Medium"` or `"Light"` | `""`, the Regular | never: a style the family lacks is its Regular |
| `line_height` | a number from 1.0 to 2.0 | `1.0` | a value outside the range, or not a number |
| `features` | a list of features, each `tag`, `+tag`, `-tag` or `tag=value`, where the tag has four ASCII letters or digits and the value is 0 or more | `[]` | a list with one entry that is not a feature |

The syntax of a feature is Ghostty's `font-feature`: `calt` and `+calt` set the feature to 1, `-calt` sets it to 0, and `cv04=2` sets it to 2.

## What each app does

1. **The style** is matched on the family's name and the face's style name. It applies to the regular face; the italic, bold and bold italic faces are the family's faces nearest to it with those traits (Maple Mono Medium gives Medium Italic, Bold and Bold Italic). The fallback fonts (Vazir Code, Symbols Nerd Font Mono) keep their own faces.
2. **The line height.** The font's own height is its ascent, descent and leading, rounded up to a whole device pixel. The cell's height is that times `line_height`, rounded up to a whole device pixel, and never less than it. The cell's width is the advance of the letter `M`, rounded up to a whole device pixel too. A whole point or logical pixel is too coarse for small text: at size 12 the letter is 7.2 points wide, and a cell of 8 loses a tenth of the width, where 7.5 fits on a Retina display. A move to a display of another scale makes the cell again. The text moves down by the inset: half of the added height, rounded down, so an odd extra unit goes below the text. Every letter, icon and text decoration of a cell moves by the inset; box drawing, block elements, the cursor, the selection, the find highlights and images fill the whole cell. The size reports give the taller cell.
3. **The features** go to the four faces of the main family. When the list names any feature, the app turns `calt`, `liga` and `clig` off unless the list names them, so the list says all that changes. The letters of neighbouring cells with the same face and colour are shaped together with the features, and each glyph is drawn at the left edge of the cell of the letter it came from. With the list empty, nothing is shaped: each cell's letter is the face's plain glyph, as before these settings.
4. **The cursor's cell** is shaped on its own, without its neighbours, so a ligature never crosses the cursor and the letter under a block cursor matches the letter drawn there.
5. **Right-to-left runs** are drawn as before; the features apply only where the main family draws a letter.

## How it is shown on each platform

- **macOS.** Core Text: the style through `kCTFontStyleNameAttribute`, the features through `kCTFontFeatureSettingsAttribute` (`kCTFontOpenTypeFeatureTag` and `kCTFontOpenTypeFeatureValue`), the shaping through a `CTLine` and `CTRunGetStringIndices`.
- **Linux.** Pango and HarfBuzz: the style through the face's style in fontconfig, the features through `pango_attr_font_features_new` (or HarfBuzz's `hb_feature_from_string`, which reads the same syntax), the shaping through `hb_shape` and each glyph's cluster.

## The tests every app must have

- `calt`, `+liga`, `-calt` and `cv04=2` read as (calt, 1), (liga, 1), (calt, 0) and (cv04, 2); `cal`, `calts`, `cv04=`, `cv04=-1` and `-cv04=1` are not features, and a list with one of them is refused.
- `features = ["cv04"]` gives cv04 on and calt, liga and clig off; `features = ["calt"]` gives calt on and liga and clig off; `features = []` gives no shaping.
- At a scale of 2, JetBrains Mono and Maple Mono give a cell of 5.5 by 12 points at size 9, 6 by 13.5 at 10, 7.5 by 16 at 12 and 8.5 by 18.5 at 14; at a scale of 1 the cells are 6 by 12, 6 by 14, 8 by 16 and 9 by 19.
- In device pixels, a font height of 19 gives a cell of 19 with an inset of 0 at 1.0, 21 and 1 at 1.1, 22 and 1 at 1.15, and 38 and 9 at 2.0; `line_height = 0.9` is refused.
- With Maple Mono, `features = ["calt", "cv04"]`: `a->b` gives four glyphs at the cells of its four letters, and the glyphs of `->` differ from the plain ones; `l` has another glyph than the plain `l`. With `features = ["cv04"]`, `->` keeps its plain glyphs.
- `style = "Medium"` with Maple Mono gives the faces MapleMono-Medium, MapleMono-MediumItalic, MapleMono-Bold and MapleMono-BoldItalic; `style = "Nope"` gives MapleMono-Regular.
- With `line_height = 1.5` a letter's ink is as tall as at 1.0 and lower by the inset.

## Where it stands

macOS has it since the version after 0.4.6, and the cell in whole device pixels since the version after 0.17.2 (whole points before). Linux has not started.
