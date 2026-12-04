/// Real output of `tmux -CC` (tmux 3.8), recorded on a pseudo terminal from
/// a private server (`tmux -L <name> -f <config>`) whose panes run `/bin/sh`
/// with `env -i` and the prompt `$ `, so nothing of the machine is in them.
/// The lines end with `\r\n` because the pseudo terminal turns tmux's `\n`
/// into them, as a tab's does. Each recording is named for what it did:
///
/// - `attach`: `attach -t t` to a session of two windows, the second split
///   left and right; then `refresh-client -C 100x30`, `list-windows`,
///   `list-panes`, `send-keys -H` of a line with Persian (which this `sh`
///   echoes as it can), `capture-pane`;
///   from a second client: `new-window`, `rename-window`, `kill-window`,
///   `split-window -v`, a second session made, renamed and killed; then a
///   command that does not exist, `display-message`, `refresh-client -f
///   new-layouts` with a split (the JSON layout), `pause-after` with a line
///   typed (`%extended-output`), and `detach-client`.
/// - `killed`: `attach` to a 40 by 10 session with `seq 1 12` run, a
///   `printf` of Persian and red typed, the pane's cursor and modes
///   (`TmuxCommand.paneInfo`), its history and screen
///   (`TmuxCommand.history`, `TmuxCommand.screen`), then `kill-session`
///   from outside.
/// - `nosuch`: `attach -t nosuch`.
/// - `newsess`: `new-session -s fresh`, then `kill-session` from inside.
/// - `cmdlist`: `attach -t t ';' set -g @z 1` to a session of two windows,
///   then `refresh-client -C 80x24` and `detach-client`: the second command
///   of the list gets a block with flags 0 too.
/// - `hook`: `attach -t t`, then `set-hook -g after-select-window 'set -g
///   @x 1'`, `select-window -t @0` (its block, then the hook's with flags
///   0), `list-windows -F '#{window_id}'`, `set-hook -gu
///   after-select-window` and `detach-client`.
enum TmuxRecordings {
    /// `attach`
    static let attach = [
        "\u{1b}P1000p%begin 1796385159 322 0",
        "%end 1796385159 322 0",
        "%session-changed $0 t",
        "%begin 1796385160 324 1",
        "%end 1796385160 324 1",
        "%layout-change @0 a87d,100x30,0,0,0 a87d,100x30,0,0,0 -",
        "%layout-change @1 eb8f,100x30,0,0{50x30,0,0,1,49x30,51,0,2} eb8f,100x30,0,0{50x30,0,0,1,49x30,51,0,2} *",
        "%output %1 \\015\\033[K$ ",
        "%output %0 \\015\\033[K$ ",
        "%output %2 \\015\\033[K$ ",
        "%begin 1796385161 325 1",
        "@0 0 0 a87d,100x30,0,0,0 bash",
        "@1 1 1 eb8f,100x30,0,0{50x30,0,0,1,49x30,51,0,2} bash",
        "%end 1796385161 325 1",
        "%begin 1796385161 326 1",
        "%0 @0 1 2 0 0",
        "%1 @1 0 2 0 0",
        "%2 @1 1 2 0 0",
        "%end 1796385161 326 1",
        "%begin 1796385162 327 1",
        "%end 1796385162 327 1",
        "%output %0 ec",
        "%output %0 ho \\007\\015\\033[",
        "%output %0 7@(arg: 1) echo \\015(arg: 3) echo \\015\\033[7P$ echo \\007\\007\\007\\007\\007 'a\\134b'\\015\\012a\\010\\015\\012",
        "%output %0 $ ",
        "%begin 1796385163 328 1",
        "$ echo  'a\\b'                                                                                       ",
        "a",
        "$ ",
        "",
        "",
        "",
        "",
        "",
        "",
        "",
        "",
        "",
        "",
        "",
        "",
        "",
        "",
        "",
        "",
        "",
        "",
        "",
        "",
        "",
        "",
        "",
        "",
        "",
        "",
        "",
        "%end 1796385163 328 1",
        "%session-window-changed $0 @2",
        "%window-add @2",
        "%output %3 $ ",
        "%window-renamed @2 renamed",
        "%session-window-changed $0 @1",
        "%window-close @2",
        "%window-pane-changed @0 %4",
        "%layout-change @0 408c,100x30,0,0[100x15,0,0,0,100x14,0,16,4] 408c,100x30,0,0[100x15,0,0,0,100x14,0,16,4] !-",
        "%window-renamed @0 tmux",
        "%output %0 \\015\\033[K$ ",
        "%output %4 $ ",
        "%window-renamed @0 bash",
        "%unlinked-window-add @3",
        "%sessions-changed",
        "%unlinked-window-renamed @3 tmux",
        "%unlinked-window-renamed @3 bash",
        "%unlinked-window-renamed @3 lonely",
        "%sessions-changed",
        "%unlinked-window-close @3",
        "%begin 1796385168 343 1",
        "parse error: unknown command: bogus-command",
        "%error 1796385168 343 1",
        "%begin 1796385169 344 1",
        "a\\b",
        "%end 1796385169 344 1",
        "%begin 1796385169 345 1",
        "%end 1796385169 345 1",
        "%window-pane-changed @0 %6",
        "%layout-change @0 {\"V\":2,\"L\":{\"t\":\"v\",\"w\":100,\"h\":30,\"x\":0,\"y\":0,\"c\":[{\"t\":\"h\",\"w\":100,\"h\":15,\"x\":0,\"y\":0,\"c\":[{\"t\":\"p\",\"w\":50,\"h\":15,\"x\":0,\"y\":0,\"l\":1,\"i\":0,\"I\":\"%0\"},{\"t\":\"p\",\"w\":49,\"h\":15,\"x\":51,\"y\":0,\"a\":true,\"i\":1,\"I\":\"%6\"}]},{\"t\":\"p\",\"w\":100,\"h\":14,\"x\":0,\"y\":16,\"l\":0,\"i\":2,\"I\":\"%4\"}]}} {\"V\":2,\"L\":{\"t\":\"v\",\"w\":100,\"h\":30,\"x\":0,\"y\":0,\"c\":[{\"t\":\"h\",\"w\":100,\"h\":15,\"x\":0,\"y\":0,\"c\":[{\"t\":\"p\",\"w\":50,\"h\":15,\"x\":0,\"y\":0,\"l\":1,\"i\":0,\"I\":\"%0\"},{\"t\":\"p\",\"w\":49,\"h\":15,\"x\":51,\"y\":0,\"a\":true,\"i\":1,\"I\":\"%6\"}]},{\"t\":\"p\",\"w\":100,\"h\":14,\"x\":0,\"y\":16,\"l\":0,\"i\":2,\"I\":\"%4\"}]}} !-",
        "%window-renamed @0 tmux",
        "%output %0 \\015\\033[K$ ",
        "%output %6 $ ",
        "%window-renamed @0 bash",
        "%begin 1796385170 348 1",
        "%end 1796385170 348 1",
        "%begin 1796385171 349 1",
        "%end 1796385171 349 1",
        "%extended-output %0 0 : ec",
        "%extended-output %0 0 : ho x\\015\\012",
        "%extended-output %0 0 : x\\015\\012",
        "%extended-output %0 0 : $ ",
        "%begin 1796385172 350 1",
        "%end 1796385172 350 1",
        "%exit",
        "\u{1b}\\",
    ].joined(separator: "\r\n")

    /// `killed`
    static let killed = [
        "\u{1b}P1000p%begin 1796385840 388 0",
        "%end 1796385840 388 0",
        "%session-changed $6 doomed",
        "%begin 1796385841 390 1",
        "%end 1796385841 390 1",
        "%output %11 printf '\\134330\\134263\\134331\\134",
        "%output %11 204\\13433",
        "%output %11 0\\134247",
        "%output %11 \\134331\\134",
        "%output %11 2 \\015",
        "%output %11 05 \\1340",
        "%output %11 33[31",
        "%output %11 mred\\134",
        "%output %11 033[0",
        "%output %11 m\\134n'\\015\\012",
        "%output %11 سلام \\033[31mred\\033[0m\\015\\012",
        "%output %11 $ ",
        "%begin 1796385842 391 1",
        "%11 2 9 0 1 0 0 0 0 0 0 0 10 7",
        "%end 1796385842 391 1",
        "%begin 1796385843 392 1",
        "$ seq 1 12",
        "1",
        "2",
        "3",
        "4",
        "5",
        "6",
        "%end 1796385843 392 1",
        "%begin 1796385843 393 1",
        "7         ",
        "8         ",
        "9         ",
        "10        ",
        "11        ",
        "12        ",
        "$ printf '\\330\\263\\331\\204\\330\\247\\331\\2",
        "05 \\033[31mred\\033[0m\\n'                ",
        "سلام \u{1b}[31mred\u{1b}[39m  ",
        "$         ",
        "%end 1796385843 393 1",
        "%exit",
        "\u{1b}\\",
    ].joined(separator: "\r\n")

    /// `nosuch`
    static let nosuch = [
        "\u{1b}P1000p%begin 1796385607 360 0",
        "can't find session: nosuch",
        "%error 1796385607 360 0",
        "%exit",
        "\u{1b}\\",
    ].joined(separator: "\r\n")

    /// `newsess`
    static let newsess = [
        "\u{1b}P1000p%begin 1796385607 362 0",
        "%end 1796385607 362 0",
        "%sessions-changed",
        "%session-changed $3 fresh",
        "%window-renamed @5 tmux",
        "%output %8 $ ",
        "%window-renamed @5 bash",
        "%begin 1796385608 364 1",
        "%end 1796385608 364 1",
        "%exit",
        "\u{1b}\\",
    ].joined(separator: "\r\n")

    /// `cmdlist`
    static let cmdlist = [
        "\u{1b}P1000p%begin 1796387402 328 0",
        "%end 1796387402 328 0",
        "%session-changed $0 t",
        "%begin 1796387402 329 0",
        "%end 1796387402 329 0",
        "%output %1 $ ",
        "%window-renamed @1 bash",
        "%begin 1796387403 331 1",
        "%end 1796387403 331 1",
        "%layout-change @0 b25d,80x24,0,0,0 b25d,80x24,0,0,0 -",
        "%layout-change @1 b25e,80x24,0,0,1 b25e,80x24,0,0,1 *",
        "%begin 1796387404 332 1",
        "%end 1796387404 332 1",
        "%exit",
        "\u{1b}\\",
    ].joined(separator: "\r\n")

    /// `hook`
    static let hook = [
        "\u{1b}P1000p%begin 1796387395 318 0",
        "%end 1796387395 318 0",
        "%session-changed $0 t",
        "%window-renamed @0 bash",
        "%begin 1796387396 320 1",
        "%end 1796387396 320 1",
        "%begin 1796387397 321 1",
        "%end 1796387397 321 1",
        "%begin 1796387397 322 0",
        "%end 1796387397 322 0",
        "%begin 1796387398 323 1",
        "@0",
        "%end 1796387398 323 1",
        "%begin 1796387399 324 1",
        "%end 1796387399 324 1",
        "%begin 1796387400 325 1",
        "%end 1796387400 325 1",
        "%exit",
        "\u{1b}\\",
    ].joined(separator: "\r\n")
}
