# Proposal: a `pane` key for the program status protocol (OSC 7501)

A draft for the authors of the program status protocol (`https://www.superlogical.com/rex/docs/build/program-status`). Not sent yet.

## Summary

Add an optional key, `pane`, that names the terminal multiplexer pane a report comes from. A terminal that shows a multiplexer's client (tmux, GNU screen, zellij) can then keep one record per pane, list the agents of every pane, and take the person to the pane that needs them.

```
ESC ] 7501 ; state=blocked:kind=permission:app=claude-code:pane=tmux.3 ESC \
```

## Motivation

Coding agents often run several at once, each in its own multiplexer pane, and often on a server reached over ssh. Through a multiplexer every pane's reports reach the terminal on one connection, through the multiplexer's passthrough, so the terminal sees them as reports of one tab:

- Two agents in two panes that both report with no `id` replace each other's record.
- A program can give each report an `id` of its own, but the `id` names a task, not a place: the terminal cannot show the pane or go to it.
- On this computer a terminal can ask the multiplexer which pane a program is in through a side channel (Elabrava's control socket takes `pane=%3`). Over ssh there is no side channel: the report is the only thing that arrives.

Elabrava meets this today with a sequence of its own, `OSC 7502 ; pane=%3`, sent right before the report in the same write. A key in the report itself is simpler for programs, atomic, and open to every terminal.

## The key

| Key | Value |
| --- | --- |
| `pane` | the pane the report comes from: the multiplexer's name, `.`, and its own id for the pane, in the value alphabet: `tmux.3` for tmux's `%3`, `screen.2` for GNU screen's window 2, `zellij.5` |

- **Optional.** With no `pane`, a report is the program's, as today.
- **Records:** a terminal that reads `pane` keeps one record per pane and `id`, so two panes' reports with the same `id` (or none) are two records. A `clear` with a `pane` reaches only that pane's records; with none, only the records with no pane.
- **A terminal that does not read it** ignores it as any unknown key, and keeps one record per `id`, as today.
- **The query** (`OSC 7501 ; ?`) lists it: `?:states=…:kinds=…:keys=pane`, so a program knows whether to send it. A program may send it anyway.
- **What a terminal does with it** (show the pane, select it, ask the multiplexer for its window's name) is the terminal's choice and not part of the protocol. A pane is only a name: a terminal must check it and must never run it as a command.

### Why `tmux.3` and not `%3`

`%` is outside the value alphabet (`A–Z a–z 0–9 _ . + - , / =`), and the multiplexer's name tells the terminal which program to ask. The terminal maps `tmux.3` back to tmux's `%3`.

## Alternatives

- **An `id` convention** (`id=pane-3`): no new key, but it mixes a task's name with a place, and it breaks programs that already use `id` for their tasks.
- **A companion sequence** (Elabrava's OSC 7502): works today with no change to the protocol, but needs two sequences in one write and a time limit to join them.
- **The multiplexer adds it:** tmux could tag what passes through its passthrough with the pane. That needs a change to every multiplexer, and a multiplexer on a server cannot know what the terminal wants.

## Compatibility

Nothing changes for programs and terminals that do not use the key. The limits stay: `pane` is at most 32 bytes.

## Reference implementation

Elabrava (`https://github.com/1995parham/elabrava`) keeps per-pane records, lists every pane's agents and goes to a pane over ssh with its OSC 7502 (`docs/specs/remote-program-status.md`). It would read `pane` from the report as soon as libghostty-vt gives it.
