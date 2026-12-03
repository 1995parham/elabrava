# Elabrava

**Elabrava** is a terminal for macOS that shows Persian and other right-to-left text correctly. Its name joins *Ela*, from Elaheh, with *brava*, from the Costa Brava: in Spanish and Catalan, *brava* means wild and brave.

The terminal engine is [libghostty-vt](https://github.com/ghostty-org/ghostty), Ghostty's parser and screen grid as a library. The app around it is native AppKit, and Core Text draws the text, so Persian letters join and right-to-left words read from the right.

## Status

Version 0.1.0 is a first working window: one shell, the Costa Brava colours, a config file, desktop notifications from programs, and right-to-left runs. It is not ready for daily use yet.

## The plan

- **Tabs only.** Elabrava is for use with tmux, so it has tabs and no splits.
- **Persian first.** An embedded monospaced font with Persian letters, Vazir Code, so the letters join at the width of the grid (done).
- **Notifications.** OSC 9 and OSC 777 as macOS notifications (done), and a notification when a long command finishes in a tab that is not in front.
- **Permissions that come back.** When a program in a tab cannot read a protected folder (`ls ~/Documents` gives "Operation not permitted"), Elabrava says so and asks macOS again, instead of failing without a word. A stable signing identity keeps a permission across updates.
- **Agent friendly.** A local control socket and an MCP server, so an agent such as Claude can open a tab, type in it and read the screen.
- **Fast and colourful.** A glyph cache and a Metal renderer, with a frame budget of 8.3 ms at 120 Hz.

## Configuration

One TOML file, `~/.config/elabrava/config.toml` (or under `$XDG_CONFIG_HOME`). Start one with every setting at its default:

```bash
mkdir -p ~/.config/elabrava
build/Elabrava.app/Contents/MacOS/Elabrava --print-config > ~/.config/elabrava/config.toml
```

A key that is missing takes its default. A key with a value that is not valid also takes its default, and the app names it in an alert.

The app carries its fonts and uses them for its own process only, so nothing needs to be installed. `font.family` is JetBrains Mono by default; an empty value, or a family that is not installed, is also JetBrains Mono. A character the family has no glyph for goes to Vazir Code (Persian and Arabic letters), then to Symbols Nerd Font Mono (the icons of shell prompts), then to macOS's own fallback.

## Building

You need the Xcode command line tools, [just](https://github.com/casey/just) and Zig 0.17 (`brew install just zig`).

```bash
just test   # build libghostty-vt once, then run the tests
just app    # build/Elabrava.app, signed ad hoc
just try    # start a second copy with a test config in build/try
```

## License

GPL-3.0. libghostty-vt is MIT. The fonts in [`Sources/ElabravaUI/Fonts`](Sources/ElabravaUI/Fonts/README.md) keep their own licenses: [JetBrains Mono](https://github.com/JetBrains/JetBrainsMono) is OFL-1.1, [Vazir Code](https://github.com/rastikerdar/vazir-code-font) is under the Bitstream Vera license with its changes in the public domain, and [Symbols Nerd Font](https://github.com/ryanoasis/nerd-fonts) is MIT.
