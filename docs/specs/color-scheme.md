# Light and dark reports

## Who shares it and why

A program such as Neovim or a TUI picks light or dark colours to match the terminal. It asks with DSR 996 or sets mode 2031 to hear of each change. Both apps must give the same answer for the same theme, at the same moments, so that a program behaves the same on macOS and on Linux.

## The data

- **The query:** `CSI ? 996 n`. The answer is `CSI ? 997 ; 1 n` for dark and `CSI ? 997 ; 2 n` for light. libghostty-vt answers it in both apps from the scheme the app gives it (`GHOSTTY_TERMINAL_OPT_COLOR_SCHEME`).
- **The reports:** a program sets mode 2031 (`CSI ? 2031 h`) to get the same bytes, unasked, each time the scheme changes, and resets it (`CSI ? 2031 l`) to stop them. The library does not send them: the app encodes the report (`ghostty_color_scheme_report_encode`, the same bytes as the answer) and writes it to the program's input.
- **The scheme:** dark when the default background of the theme that shows is dark, else light. A colour is dark when its luma `0.2126 R + 0.7152 G + 0.0722 B` (each channel 0 to 255) is below 128. This is the same rule that gives the window its dark or light look (the title bar and the tab bar), so the program and the window always agree.

`[theme] mode` (`system`, `light` or `dark`) still picks which theme shows: the dark one (`[theme]` and `[theme.dark]` over Costa Brava Night) or the light one (`[theme.light]` over Costa Brava Day). The scheme then follows that theme's background, not the mode's name: a light theme whose background is set to `#101010` reports dark. A background a program sets with OSC 11 does not change the scheme.

## What each app does

1. **The first scheme** comes from the settings when the terminal is made, so a query before any change gets the right answer.
2. **A change** is any new settings that the tab applies: a change of the system's appearance with `mode = "system"`, or a reload of the config file. The app works out the scheme again; when it differs from the last one and mode 2031 is set, the report goes to the program's input. When the scheme is the same (a reload that changes only the font, or a new theme with a background of the same brightness), nothing goes.
3. **Only on a change, only with 2031 set.** Setting mode 2031 sends nothing by itself; a program that wants the scheme at once sends a query too. A change while 2031 is reset sends nothing, and is not sent later when the program sets 2031.
4. **The order of answers.** When a clipboard read waits for the person (see the clipboard spec), the report goes after that answer, in the order the program would get it.
5. **The colour queries** OSC 10 (`ESC ] 10 ; ? ST`) and OSC 11 (`ESC ] 11 ; ? ST`) answer the new theme's foreground and background as soon as the change is applied, so a program that gets a report and asks for the colours sees the new ones. Colours a program set itself stay.

## How it is shown on each platform

- **macOS.** `LiveConfig` follows `NSApp.effectiveAppearance` and the file; each tab applies the new settings. The window's appearance is `darkAqua` when the background is dark, else `aqua`, by the same rule.
- **Linux.** Follow `AdwStyleManager:dark` (or the `org.freedesktop.appearance color-scheme` setting of the portal) for `mode = "system"`, and the file. The window's look is the dark or light libadwaita style by the same background rule (`adw_style_manager_set_color_scheme` with `FORCE_DARK` or `FORCE_LIGHT`).

## The tests every app must have

- A query on a dark terminal answers `CSI ? 997 ; 1 n`; after a change to light, nothing goes without 2031, and the next query answers `CSI ? 997 ; 2 n`.
- Settings that start light answer a query with `CSI ? 997 ; 2 n`.
- With 2031 set: setting it sends nothing; a change to light sends `CSI ? 997 ; 2 n`; the same scheme again sends nothing; a change to dark sends `CSI ? 997 ; 1 n`.
- Without 2031: a change sends nothing; set then reset 2031, change again: nothing.
- The scheme from the background: Costa Brava Night (`#0b1a24`) is dark; Costa Brava Day (`#f4ead5`) is light; `#7f7f7f` (luma 127) is dark; `#808080` (luma 128) is light.
- The scheme follows the theme in effect, not the mode: `mode = "light"` with `[theme.light] background = "#101010"` reports dark (`997;1`); `mode = "dark"` with `[theme.dark] background = "#ffffff"` reports light (`997;2`); `mode = "system"` gives Night's dark with the system dark and Day's light with the system light.
- A reload: with 2031 set, a reload from `mode = "system"` (system dark) to `mode = "light"` sends `CSI ? 997 ; 2 n`; a second reload that changes only `[font] size` sends nothing.
- The colour queries: OSC 10 and 11 answer Night's foreground and background as `rgb:rrrr/gggg/bbbb`; after a change to Day, `CSI ? 996 n` then OSC 10 and 11 answer `CSI ? 997 ; 2 n` first, then Day's foreground and background.
- A held clipboard answer: while a read waits for the person, a change with 2031 set appends the report after the clipboard's answer.

## Where it stands

macOS has the query, the reports and the colour queries (`ColorScheme.swift`, `Terminal+ColorScheme.swift`, `TerminalView+Settings.swift`). In 0.4.0 the scheme follows `[theme] mode` against the appearance; the rule by the theme's background, as written here, is a change in progress on another branch. Linux is not started.
