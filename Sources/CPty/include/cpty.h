#ifndef ELABRAVA_CPTY_H
#define ELABRAVA_CPTY_H

#include <sys/types.h>

/// Starts `path` with `argv` and `envp` on a new pseudo terminal of `columns`
/// by `rows` and `width` by `height` pixels, in `directory` when it is not NULL, as the leader of a new
/// session with the terminal as its controlling terminal, and with no
/// descriptor of the app's open but the terminal's three. Gives the parent's
/// end of the terminal in `parent_fd`, non-blocking and closed on exec.
/// Returns the child's process id, or -1 with errno set.
///
/// In C because the child may only call async-signal-safe functions between
/// fork and exec, and Swift gives no such promise.
pid_t elabrava_spawn(const char *path, char *const argv[], char *const envp[], const char *directory,
                     unsigned short columns, unsigned short rows, unsigned short width, unsigned short height,
                     int *parent_fd);

#endif
