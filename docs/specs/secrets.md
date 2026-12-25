# Passwords: pinentry, askpass and Fill Password

## Who shares it and why

A person types passwords and passphrases into a terminal all day: gpg's passphrase for `gopass` and a signed commit, sudo's password, the passphrase of an ssh key, the password of a server. Both apps can ask for them in the tab that needs them, keep them in the platform's secret store with the person's consent, and give them back after the person proves who they are (Touch ID or the login password on macOS; the Secret Service and polkit on Linux, to decide when Linux starts). Both apps take the same requests, from the same programs, with the same rules about where a secret may go, so a person's setup (`pinentry-program`, `SUDO_ASKPASS`) works with either app.

Three ways in, one panel:

1. **pinentry.** gpg-agent starts `pinentry-elabrava`, which speaks the pinentry protocol (Assuan) on its standard input and output and asks the running app over the control socket.
2. **askpass.** `elabrava-askpass` is a program for `SUDO_ASKPASS` and `SSH_ASKPASS`: its first argument is the prompt, and it writes the secret to its standard output.
3. **Fill Password.** The person picks a saved password and the app types it into the tab, as if the person typed it. This is the only way that reaches a program on an ssh host or in a tmux pane on one.

## The settings

```toml
[secrets]
keychain = true
askpass = true
```

- `keychain`: the panel offers "Save in Keychain", a saved secret is used, and Fill Password works. Off: no secret is read from or written to the store, and Fill Password is turned off in the menu.
- `askpass`: each tab's environment gets `SUDO_ASKPASS` and, when it has none, `SSH_ASKPASS`, both naming `elabrava-askpass`. A variable the person set already keeps its value.

## The store

Each secret is one item of the platform's store: on macOS a generic password of the login keychain (the file-based keychain: the data protection keychain needs an entitlement that a self-signed app cannot have), with the service `Elabrava`, the account below, and the label `Elabrava: ` and the item's name. On Linux a Secret Service item with the attributes `application=elabrava` and `account`.

| Account | Saved by | Read by |
| --- | --- | --- |
| `pin:gpg:<keyinfo>` | the pinentry's panel | the pinentry, for the same `SETKEYINFO` |
| `pin:askpass:<prompt>` | the askpass's panel | the askpass, for the same prompt |
| `fill:<name>` | Fill Password's panel | Fill Password only |

- **A secret leaves the store only after the person proves who they are**, each time: Touch ID or the login password on macOS (`LAPolicy.deviceOwnerAuthentication`). Any process of the person can reach the control socket, so the socket's consent is not enough; a failed or canceled check opens the panel instead.
- **The check's reason is the app's own text** with the item's label, which was fixed when it was saved, and the programs that ask ([Who asks](#who-asks)): "Elabrava wants to use the saved passphrase for “Parham <…>”, asked by git › gpg". Text from the request never goes into it.
- **The socket never reaches a `fill:` item.** A request names only its key (`gpg:` and its keyinfo, or `askpass:` and its prompt); the app adds `pin:`. Fill Password reads `fill:` items only.
- **A secret is saved only when the person ticks "Save in Keychain"** in the panel. The box is off each time the panel opens. The pinentry offers it only when gpg-agent allows an external cache (`OPTION allow-external-password-cache`) and gave a `SETKEYINFO`; never for a new passphrase (`SETREPEAT`).
- **A wrong saved passphrase is forgotten:** gpg-agent sends `CLEARPASSPHRASE <keyinfo>` when the passphrase it got from the cache does not unlock the key, and the app deletes `pin:gpg:<keyinfo>`. A request with an error text (`SETERROR`, a second try) never reads the store.

## The control socket's `secret` and `forget`

`secret` asks for a secret, a confirmation or a message, and the answer waits for the person:

```json
{"id":1,"method":"secret","params":{"kind":"pin","tty":"/dev/ttys004","title":"gpg","description":"Please enter the passphrase…","prompt":"Passphrase:","key":"gpg:n/0123ABCD","save":true,"timeout_ms":300000}}
```

| Key | What it is |
| --- | --- |
| `kind` | `pin` (a secret), `confirm` (OK, Cancel and, with `not_ok`, a third button) or `message` (OK only). Default `pin`. |
| `tty` | The terminal of the program that asks (`/dev/ttys004`), to find its tab. |
| `tab` | A tab id, when `tty` names none. |
| `pid` | The program that asks, as gpg-agent named it; see [Who asks](#who-asks). |
| `title`, `description`, `prompt`, `error` | The panel's text. `error` is the reason for a second try. Each is at most 2048 characters, with its control characters but the line feed removed. |
| `repeat` | The label of a second field for a new secret; the two must be the same. |
| `ok`, `cancel`, `not_ok` | The buttons' labels. |
| `key` | `gpg:<keyinfo>` or `askpass:<prompt>`, at most 512 characters, printable: the item to read and save. |
| `save` | The panel may offer "Save in Keychain" (default false). |
| `timeout_ms` | 1000 to 600000, default 300000. The panel closes after it, and the answer is the error `timeout`. |

The tab: the tab whose pty is `tty`; else the tmux tab whose client shows the session of the pane whose tty is `tty`; else the tab `tab`; else the selected tab of the window in front; else a new window. The app shows the tab, comes in front and opens the panel over it. When the app is still not active a moment later (macOS lets the app in front keep its place), the Dock icon bounces until the app comes forward and, with desktop notifications on, a notification names the request; a click on it shows the tab. Both go when the panel ends. One panel at a time per tab: a second request for the same tab waits. The panel can open while the person types, so it takes the keys but drops them, with its field and OK off, until half a second passed without a key: a Return meant for the shell never answers it.

The answer of a `pin`: `{"secret":"…","from_store":true|false}`, or `{"canceled":true}`. Of a `confirm`: `{"confirmed":true|false}` (false for `not_ok`), or `{"canceled":true}`. Of a `message`: `{}`. A request that the person closes with Escape is canceled.

`forget` takes `key` as above and deletes its item: `{"forgotten":true|false}`.

## Who asks

The panel, the person's check and the notification name the programs behind a request: "Asked by claude › git › gpg", the program that asks last. The panel's tooltip gives every one with its process id and path.

- **The names come from the operating system,** never from the request's texts: the process at the other end of the socket, and its parents up to the app or the system's first process. A name is the binary's file name, without control and format characters and at most 32 characters; a binary named as a version (`claude/versions/2.1.0`) has the name of the folder above it.
- **The app's own pinentry and askpass speak for the program that started them:** the askpass for its parent (sudo, ssh), the pinentry for `pid`, which gpg-agent gives it as `OPTION owner=<pid>/<uid> <host>`, else for its parent. Any other program speaks for itself, and its `pid` is ignored.
- **The line leaves out** tmux and the shell that the tab started with, unless nothing else is left, and shows at most the last four, with `… ›` before them.
- **It is a help, not a proof:** a program can have any file name, and one that runs the app's pinentry itself can name another program. When nothing is known, the line is not there.

## The pinentry

`pinentry-elabrava` (macOS: `Elabrava.app/Contents/Resources/bin/pinentry-elabrava`; it runs the app's binary as `Elabrava pinentry`):

- **Without a running app,** before it answers anything, it runs `$ELABRAVA_PINENTRY_FALLBACK`, else the first of `pinentry-mac`, `pinentry-curses`, `pinentry-tty` and `pinentry` in Homebrew's and the system's folders, with the same arguments, standard input and output. So gpg never fails because the app is closed.
- **The greeting** is `OK Pleased to meet you, process <pid>`. Each command line ends with a line feed, is at most 1000 bytes, and its text is percent-escaped (`%0A`, `%25`, any `%XX`; a `+` stays a `+`).
- **The commands:** `OPTION`, `SETDESC`, `SETPROMPT`, `SETTITLE`, `SETOK`, `SETCANCEL`, `SETNOTOK`, `SETERROR`, `SETREPEAT`, `SETREPEATERROR`, `SETREPEATOK`, `SETKEYINFO`, `SETTIMEOUT`, `SETQUALITYBAR`, `SETQUALITYBAR_TT`, `SETGENPIN`, `SETGENPIN_TT` answer `OK`. `RESET` clears them all (not the options) and answers `OK`. `NOP` answers `OK`, `BYE` answers `OK closing connection` and ends.
- **`OPTION ttyname=…`** names the tab; `default-ok`, `default-cancel` and `default-prompt` are labels when no `SET` command gave one, with gpg's `_` accelerator marks removed. `owner=<pid>/<uid> <host>` gives the request's `pid`.
- **`GETPIN`** sends `secret` with `kind` `pin`. A secret: `S PASSWORD_FROM_CACHE` first when it came from the store, `S PIN_REPEATED` first when `SETREPEAT` was given, then `D ` and the secret with `%`, CR, LF and every byte below 0x20 as `%XX`, in lines of at most 1000 bytes, then `OK`. A cancel: `ERR 83886179 Operation cancelled <Pinentry>`. A timeout: `ERR 83886142 Timeout <Pinentry>`. No app any more: `ERR 83886179 Operation cancelled <Pinentry>`.
- **`CONFIRM`** sends `confirm` (with `--one-button`: `message`): `OK`; `not_ok` gives `ERR 83886194 Not confirmed <Pinentry>`, a cancel `ERR 83886179 Operation cancelled <Pinentry>`. **`MESSAGE`** sends `message` and answers `OK`.
- **`GETINFO`** `version` (`D` and the app's version), `pid`, `flavor` (`D elabrava`) and `ttyinfo` (`D <ttyname or -> <ttytype or -> - - <uid>/<gid> -`), each then `OK`; another argument: `ERR 83886360 IPC parameter error <Pinentry>`.
- **`CLEARPASSPHRASE <keyinfo>`** sends `forget` with `gpg:<keyinfo>` and answers `OK`.
- **Any other command** answers `ERR 536871187 Unknown IPC command <User defined source 1>`, as pinentry-curses does. An `OPTION` that the app does not know answers `OK`.

## The askpass

`elabrava-askpass PROMPT` (macOS: `Contents/Resources/bin/elabrava-askpass`; the app's binary as `Elabrava askpass`) sends `secret` with the prompt as the description, `tab` from `$ELABRAVA_TAB` and `tty` from its controlling terminal when it has one:

- **`SSH_ASKPASS_PROMPT=confirm`:** `confirm` (ssh's question about a host key or a key's use); exit 0 for OK, 1 otherwise. **`none`:** `message`, exit 0.
- **Otherwise** `pin`, with `key` `askpass:` and the prompt with its trailing spaces removed, and `save` true. The secret and a line feed go to standard output, exit 0; a cancel or a timeout exits 1.
- **Without a running app** it exits 1 with a message on standard error: sudo and ssh then say that no password was given.

## Fill Password

Edit › Fill Password… (⌥⌘F) opens the panel over the tab in front with the names of the saved `fill:` items, newest first. Picking one and Fill (Return) checks who the person is, then writes the password and a carriage return to that tab's pty only: never to the other tabs of a broadcast, never in a bracketed paste, never into the scrollback (the program decides whether it echoes). The panel also saves a new item (a name and the password, twice) and removes the picked one. A name that is saved already is replaced only after the person presses Replace, and Remove asks first; Return presses neither. A save or a removal that the store refuses is said in the panel. When the tab is not at a password prompt as the app sees it (see [secure input](secure-input.md)), the panel says so before Fill: over ssh and in a tmux pane on a host the app cannot see the prompt.

**The target is checked again after the person's check,** which takes seconds, so the password never reaches a shell that came back meanwhile. The panel notes at its start whether the tab was at a prompt and the terminal's foreground process group. With a prompt then, a prompt of the same group must still be there; with none, the same group must be in front, or a prompt show now. Else, or with the panel closed, nothing is typed; an open panel says that the program changed. Another pane or program inside the same tmux client or ssh is not seen.

## Over ssh

- **gpg.** Forward the gpg-agent of this computer to the server (`RemoteForward <remote agent-socket> <local agent-extra-socket>`, with `StreamLocalBindUnlink yes` in the server's sshd): gpg on the server then uses the local agent, whose pinentry is the app's. The agent's extra socket does not pass the server's tty, so the panel opens over the tab in front.
- **sudo and any other password on a server:** Fill Password.
- **No request comes from a server's terminal.** A program on the server could ask on the screen with an escape sequence, but the answer would go back as typed input, and the app cannot see whether the server's program or its shell reads it (ssh's pty is raw); a `cat` of a hostile file could then put a secret into the server's shell. So the app takes no such sequence.

## What each app must never do

- Write a secret to a log, the scrollback, the session, the clipboard, a notification or another tab.
- Keep a secret in memory after its answer is sent, beyond the string the platform's API returns.
- Save a secret without the box ticked, or read one without the person's check.
- Show the panel's field as plain text: on macOS it is an `NSSecureTextField`, which also turns on secure input while it has the keys.

## The tests every app must have

1. The pinentry: the greeting; `SETDESC Please%0Aenter%25+` then `GETPIN` asks with `Please\nenter%+`; the answer `a%b\nc` gives `D a%25b%0Ac` and `OK`; a cancel gives `ERR 83886179 Operation cancelled <Pinentry>`.
2. `OPTION allow-external-password-cache`, `SETKEYINFO n/ABC` and `GETPIN`: the request has `key` `gpg:n/ABC` and `save` true; without the option, or with `SETREPEAT`, `save` is false; `SETKEYINFO --clear` gives no key. With `SETERROR` the request has the error.
3. An answer from the store gives `S PASSWORD_FROM_CACHE` before the `D` line; one with `SETREPEAT` gives `S PIN_REPEATED`.
4. `CONFIRM` gives `OK`, `ERR 83886194 Not confirmed <Pinentry>` or the cancel; `CONFIRM --one-button` and `MESSAGE` ask a `message`.
5. `CLEARPASSPHRASE n/ABC` asks `forget` with `gpg:n/ABC`; `GETINFO flavor` gives `D elabrava`; `FOO` gives `ERR 536871187 Unknown IPC command <User defined source 1>`; `BYE` ends.
6. A secret of 1500 bytes goes in two `D` lines of at most 1000 bytes each.
7. The askpass: `[sudo] password for p: ` asks `pin` with `key` `askpass:[sudo] password for p:`; `SSH_ASKPASS_PROMPT=confirm` asks `confirm`; a secret goes out with a line feed and exit 0; a cancel exits 1.
8. `secret`: a `kind` that is not one of the three, a `key` that is not `gpg:` or `askpass:`, a `timeout_ms` outside its range and a text longer than 2048 characters are bad requests.
9. The store: a saved `pin:` item is read only after the check succeeds; a failed check opens the panel; the socket's `key` `fill:x` is refused; `forget` deletes; the box is off when the panel opens.
10. The tab: the pty's tty, else a tmux pane's tty, else `tab`, else the front tab.
11. Fill Password writes the secret and `\r` to its tab's pty, and nothing to another tab of a broadcast window. With a prompt at group 7 when the panel opened: no prompt, or a prompt of group 8, types nothing; with none seen at group 7: group 7 types, group 8 only at a prompt. A closed panel types nothing. A saved name needs Replace, Remove asks first, and Return twice replaces nothing.
12. The environment: `SUDO_ASKPASS` and `SSH_ASKPASS` with `askpass` on; a person's own `SSH_ASKPASS` kept; neither with it off.
13. Who asks: `tmux`, `zsh`, `git`, `gpg` shows `git › gpg`; more than four show the last four after `… ›`; `OPTION owner=4711/501 host` gives `pid` 4711; a program that is not the app's own binary is named itself, whatever its `pid` says; the check's reason ends with `, asked by git › gpg`.
14. A panel that just opened: Return, Escape and a letter do nothing and go nowhere; after the pause Return answers and the field takes text.

## Where it stands

macOS has it (`Pinentry.swift`, `Askpass.swift`, `SecretRequest.swift`, `SecretAsker.swift`, `SecretStore.swift`, `SecretPanel.swift`, `ElabravaApp+Secrets.swift`), not proven with a real gpg-agent and Touch ID; Linux not started.
