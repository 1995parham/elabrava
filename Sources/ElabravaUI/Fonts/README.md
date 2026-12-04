# The fonts in the app

Elabrava carries these fonts and registers them for its own process only, at launch. Each file is copied unchanged from its project's release archive, with the license text beside it.

| File | Family | Version | License | Source |
| --- | --- | --- | --- | --- |
| `JetBrainsMono-Regular.ttf`, `-Bold`, `-Italic`, `-BoldItalic` | JetBrains Mono | 2.304 | SIL OFL 1.1, `OFL-JetBrainsMono.txt` | [JetBrainsMono-2.304.zip](https://github.com/JetBrains/JetBrainsMono/releases/tag/v2.304), `fonts/ttf/` |
| `MapleMono-Regular.ttf`, `-Bold`, `-Italic`, `-BoldItalic`, `-Medium`, `-MediumItalic` | Maple Mono | 7.9 | SIL OFL 1.1, `OFL-MapleMono.txt` | [MapleMono-TTF.zip](https://github.com/subframe7536/maple-font/releases/tag/v7.9), six faces of the archive's top folder |
| `Vazir-Code-WOL.ttf` | Vazir Code WOL | 1.1.2 | Bitstream Vera license, changes in the public domain, `LICENSE-VazirCode.txt` | [vazir-code-font-v1.1.2.zip](https://github.com/rastikerdar/vazir-code-font/releases/tag/v1.1.2), `Without-Latin/` |
| `SymbolsNerdFontMono-Regular.ttf` | Symbols Nerd Font Mono | Nerd Fonts 3.5.1 | MIT, `LICENSE-SymbolsNerdFont.txt` | [NerdFontsSymbolsOnly.zip](https://github.com/ryanoasis/nerd-fonts/releases/tag/v3.5.1) |

JetBrains Mono is the default font. Maple Mono is the other main font that `font.family` can name with nothing installed, with its Medium for `font.style = "Medium"`; the plain build is enough, without the Nerd Font build (`Maple Mono NF`), because Symbols Nerd Font Mono draws the icons. Maple Mono declares no Reserved Font Name. Vazir Code draws the Persian and Arabic letters, and Symbols Nerd Font Mono draws the icons of shell prompts (powerline, devicons). The Vazir Code file is the one "without Latin": JetBrains Mono draws the Latin letters, so the Inconsolata glyphs of the full file are not needed.

To update a font, download its newest release archive, copy the same files, and change this table.
