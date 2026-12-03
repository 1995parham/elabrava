# Pointer shapes

## Who shares it and why

A program can ask for the mouse pointer's shape over the terminal with OSC 22, such as a hand over a button or a resize arrow over a split. Both apps must read the same names, keep the same shape until the program asks again, show the I-beam over text before any request, the hand over a link, and hide the pointer while the person types, so a program looks the same on macOS and on Linux.

## The data

OSC 22 is `ESC ] 22 ; <name> ST`, with a CSS cursor name. libghostty-vt parses it in both apps and keeps the shape (`GHOSTTY_TERMINAL_DATA_MOUSE_SHAPE`); before any request it is `text`, the I-beam. A name the library does not know changes nothing: the shape before stays. A full reset (RIS) keeps the shape, as in Ghostty: the program that asked gives the I-beam back by its name (`text`).

Each name and the pointer each app shows. GTK 4 takes CSS names (`gdk_cursor_new_from_name`), so the Linux app uses the name itself; macOS uses the closest `NSCursor`, or the arrow when it has none.

| OSC 22 name | macOS (`NSCursor`) | GTK (CSS name) |
| --- | --- | --- |
| `default` | `arrow` | `default` |
| `context-menu` | `contextualMenu` | `context-menu` |
| `help` | `arrow` | `help` |
| `pointer` | `pointingHand` | `pointer` |
| `progress` | `arrow` | `progress` |
| `wait` | `arrow` | `wait` |
| `cell` | `crosshair` | `cell` |
| `crosshair` | `crosshair` | `crosshair` |
| `text` | `iBeam` | `text` |
| `vertical-text` | `iBeamCursorForVerticalLayout` | `vertical-text` |
| `alias` | `dragLink` | `alias` |
| `copy` | `dragCopy` | `copy` |
| `move` | `openHand` | `move` |
| `no-drop` | `operationNotAllowed` | `no-drop` |
| `not-allowed` | `operationNotAllowed` | `not-allowed` |
| `grab` | `openHand` | `grab` |
| `grabbing` | `closedHand` | `grabbing` |
| `all-scroll` | `arrow` | `all-scroll` |
| `col-resize` | `columnResize` | `col-resize` |
| `row-resize` | `rowResize` | `row-resize` |
| `n-resize` | `frameResize(.top, .outward)` | `n-resize` |
| `e-resize` | `frameResize(.right, .outward)` | `e-resize` |
| `s-resize` | `frameResize(.bottom, .outward)` | `s-resize` |
| `w-resize` | `frameResize(.left, .outward)` | `w-resize` |
| `ne-resize` | `frameResize(.topRight, .outward)` | `ne-resize` |
| `nw-resize` | `frameResize(.topLeft, .outward)` | `nw-resize` |
| `se-resize` | `frameResize(.bottomRight, .outward)` | `se-resize` |
| `sw-resize` | `frameResize(.bottomLeft, .outward)` | `sw-resize` |
| `ew-resize` | `frameResize(.right, .all)` | `ew-resize` |
| `ns-resize` | `frameResize(.top, .all)` | `ns-resize` |
| `nesw-resize` | `frameResize(.topRight, .all)` | `nesw-resize` |
| `nwse-resize` | `frameResize(.topLeft, .all)` | `nwse-resize` |
| `zoom-in` | `zoomIn` | `zoom-in` |
| `zoom-out` | `zoomOut` | `zoom-out` |

When a GTK theme lacks a name, GTK falls back to its default pointer itself; the app does not add a fallback of its own.

## The settings

```toml
[mouse]
hide_while_typing = true
```

A value that is not a boolean is refused and keeps the default.

## What each app does

1. **The shape that shows** is the hand (`pointer`) while the link modifier is held over a link (⌘ on macOS; the Linux key is the one the links spec names), else the program's shape. A program that asks for another shape while the hand shows does not take the hand away; the program's shape comes back when the pointer leaves the link.
2. **When it is set.** The app sets the pointer when the shape changes, and always when the pointer comes into the terminal (or out of a find bar or a palette over it). It sets it only while the tab's window is in front (the app active, the window focused and not minimized; the quick terminal's panel while it has the keys) and the pointer is over the terminal and over none of its overlays. A tab behind, a window under another and a window of an app that is not active leave the pointer alone, also while their programs write OSC 22.
3. **Hide while typing.** With `hide_while_typing`, a key that goes to the program hides the pointer until the mouse moves, only while the window is in front. A key for the menus (with ⌘ on macOS; the app's own shortcuts on Linux) is not typing and does not hide it.

## How it is shown on each platform

- **macOS.** `NSCursor.set()` in `cursorUpdate(with:)` and on each change; `NSCursor.setHiddenUntilMouseMoves(true)` to hide.
- **Linux.** `gtk_widget_set_cursor_from_name` on the terminal widget. GTK has no "hidden until the mouse moves": the app sets the `none` cursor on a key and sets the shape again on the next motion event (`GtkEventControllerMotion`).

## The tests every app must have

- A new terminal's shape is `text` (the I-beam), and the view shows the I-beam when the pointer comes in.
- Each name of the table gives its shape (on macOS the `NSCursor` in the table; on Linux the CSS name); `help`, `wait`, `progress` and `all-scroll` are the arrow on macOS.
- An unknown name: `pointer` then `no-such-shape` leaves `pointer`.
- RIS: `crosshair` then `ESC c` leaves `crosshair`; then `text` gives the I-beam.
- The view sets a shape once when it changes: in, `pointer`, two updates, `not-allowed` show `text`, `pointer`, `not-allowed`; coming in again shows it again.
- The link: with `crosshair` and `go https://example.com/a now`, the modifier held over column 8 shows the hand; at column 30 `crosshair`; over the link again, `grab` from the program keeps the hand.
- Typing: `a` hides the pointer once; ⌘C (a menu key) does not; with `hide_while_typing = false`, `a` does not.
- A window behind: OSC 22 and a key set and hide nothing. A view with no window is not in front.

## Where it stands

macOS has it (`PointerShape.swift`, `TerminalView+PointerShape.swift`, `TerminalView+Keys.swift`). Linux is not started.
