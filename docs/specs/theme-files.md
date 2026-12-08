# Theme files

## Who shares it and why

A person who comes from Ghostty has a Ghostty theme, of their own or one of the hundreds that Ghostty carries. Both apps read the same theme files with the same keys, look a name up in the same folders in the same order, and refuse the same broken files, so one config file gives the same colours on macOS and on Linux.

## The setting

Each theme table of `config.toml` may name one theme file:

- `name = "Nord"` looks the name up as a file name in these folders, in this order, and takes the first file found: `$XDG_CONFIG_HOME/elabrava/themes` (else `~/.config/elabrava/themes`), then Ghostty's user themes `$XDG_CONFIG_HOME/ghostty/themes` (else `~/.config/ghostty/themes`), then the themes Ghostty's app carries. On macOS that is `/Applications/Ghostty.app/Contents/Resources/ghostty/themes`; on Linux it is `/usr/share/ghostty/themes`. A name with a `/`, or `.` or `..`, is refused: a path goes in `file`.
- `file = "~/dotfiles/naz.theme"` names the file by its path. `~` and `~/` are the home folder; a relative path is in the config file's folder.
- An empty `name` or `file` is no theme file. A table that sets both takes the file and refuses the name (`theme.dark.name (theme.dark.file is set too)`).

`[theme.dark]` names the dark theme's file and `[theme.light]` the light theme's. `[theme]` names the dark theme's too, as its colour keys do; `[theme.dark]`'s file or name is over `[theme]`'s.

The colours of a theme come in this order, each over the one before: the base theme (Costa Brava Night for dark, Costa Brava Day for light), then the theme file, then the colour keys of the config (`[theme]` then `[theme.dark]`, or `[theme.light]`). The template writes every colour key, so a person removes those the file should set.

## The theme file

Ghostty's format, read as Ghostty reads it:

- One entry a line. White space around a line is dropped (also a `\r`). An empty line and a line that starts with `#` are skipped. A `#` later in a line is part of the value.
- `key = value`, split at the first `=`, white space around both dropped. A value in double quotes loses them.
- An empty value (`background =`) puts Ghostty's key back to its default: here the colour stays the base theme's. A line with no `=` is a key with an empty value.
- A colour is `#rrggbb`, `rrggbb`, `#rgb` or `rgb`, case ignored (`#abc` is `#aabbcc`). Ghostty also takes `#rrrgggbbb`, `rgb:` forms and X11 names; the apps do not, and refuse such a colour. Ghostty's themes use only `#rrggbb`.

The keys the apps take:

| Key | Theme field |
| --- | --- |
| `background` | background |
| `foreground` | foreground |
| `cursor-color` | cursor (`cell-foreground` and `cell-background` keep the base colour) |
| `selection-background` | selection, covering all (alpha `ff`), as Ghostty draws it (`cell-foreground` and `cell-background` keep the base colour) |
| `palette = N=#rrggbb` | palette colour N for N from 0 to 15; N is read as Zig's `parseInt` with base 0 reads it (`15`, `0x0f`, `0o17`, `0b1111`); N from 16 to 255 is left alone |

Every other key is left alone, whatever its value: `cursor-text`, `selection-foreground` and every key of Ghostty that is not a colour. A known key with a value the apps cannot read is a problem, `line N: <the line>`, so a theme half saved by an editor is not taken.

## How each app reads it

1. Every read of the config file reads the theme files again: at launch, at each change of the config, at each change of a theme file and at a reload asked for.
2. A theme file that is missing, that cannot be read, that is not UTF-8 text, or that has a problem refuses its key, as a key with a value that is not valid: `theme.dark.file (/path/naz.theme is not there)`, `theme.name (no theme "Nord" in <the folders, in order>)`, `theme.light.file (/path/x.theme, line 3: background = #12345)`. At launch the theme then has the base theme's colours with the colour keys over them, and the problem is said. A later change with such a problem is refused whole: the windows keep the settings they have.
3. The apps watch each theme file as they watch the config file: its folder, its link target's folder and the file, a folder not there yet through the nearest one above. For a name they watch every place in the list, also one with no file yet, so a theme added later to an earlier folder is taken. Only a change of a file's bytes counts.
4. A change that names another file watches the new one and stops watching the old one, also when the change is refused (so a file named before it is written is taken when it comes).

## How it is shown on each platform

- **macOS.** `ThemeFile` and `ThemeFiles` (core) read and find the files; `Settings` applies them; `LiveConfig` passes `ConfigState.themePaths` to `ConfigWatch.follow` after every read.
- **Linux.** The same rules with `GFileMonitor` on the folders; Ghostty's carried themes are in `/usr/share/ghostty/themes` (or under the prefix Ghostty was installed with).

## The tests every app must have

All with synthetic theme files in temporary folders; a test never reads the person's own folders or Ghostty's app.

- A Ghostty theme (`palette = 0=#101010`, `palette = 1 = #aa0000`, `palette = 0x0f=#ffffff`, `palette = 200=#123456`, `background = 202020`, `foreground = "#E0E0E0"`, `cursor-color = #fa0`, `cursor-text`, `selection-background = #334455`, `selection-foreground`, `window-theme = dark`) gives background `#202020`, foreground `#e0e0e0`, cursor `#ffaa00`, selection `#334455ff`, palette 0, 1 and 15 set, the rest of the palette the base theme's.
- `background = #12345` is a problem on its line; so are `palette = 256=#000000` and `palette = #000000`. `cursor-color = cell-foreground`, `background =`, `font-size = x` and `bold-is-bright` are not.
- The order: a file with background `#202020`, `[theme] cursor = "#00ff00"` and `[theme.dark] foreground = "#111111"` gives the file's background, the keys' cursor and foreground, and Night's palette 2. `[theme]`'s file leaves the light theme Day.
- The folders: a name only in the third folder is found there; the same name in the second wins; in the first it wins again. `[theme.dark] name` is over `[theme] name`.
- A path: `~/mine.theme` is in the home folder, an absolute path is itself, `near.theme` is in the config file's folder; an empty `file` and `name` are no file.
- The problems: a missing file names its path; an unknown name names the folders in order; `../x` as a name is refused; a bad colour names the path and the line; bytes that are not UTF-8 say so; a table with both a file and a name takes the file and refuses the name.
- Live: a change of the theme file's colour is applied; a half-saved theme file and a removed one are refused with the settings kept; a refused change that names another theme watches that theme's places; at launch a missing theme is the base theme with the problem said.
- The watch: a followed theme file in a folder not there yet is seen when the folder and the file come, and after an editor's save by rename; following another list stops the watch of the old file.

## Where it stands

macOS has it (`ThemeFile.swift`, `Settings.swift`, `ConfigState.swift`, `ConfigWatch.swift`, `LiveConfig.swift`). Linux is not started.
