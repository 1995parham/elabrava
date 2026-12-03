#include "cpty.h"

#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <sys/ioctl.h>
#include <unistd.h>
#include <util.h>

pid_t elabrava_spawn(const char *path, char *const argv[], char *const envp[], const char *directory,
                     unsigned short columns, unsigned short rows, unsigned short width, unsigned short height,
                     int *parent_fd) {
    struct winsize size = {.ws_row = rows, .ws_col = columns, .ws_xpixel = width, .ws_ypixel = height};
    int fd = -1;
    pid_t pid = forkpty(&fd, NULL, NULL, &size);
    if (pid < 0) return -1;
    if (pid == 0) {
        // The child: forkpty made the session and the controlling terminal.
        // Signals the app ignores or blocks must not reach the shell so.
        sigset_t none;
        sigemptyset(&none);
        sigprocmask(SIG_SETMASK, &none, NULL);
        signal(SIGPIPE, SIG_DFL);
        signal(SIGCHLD, SIG_DFL);
        // The app ignores these to take them through a dispatch source (a
        // quit that saves the session, the snapshot); an ignored signal
        // stays ignored across execve.
        signal(SIGTERM, SIG_DFL);
        signal(SIGUSR1, SIG_DFL);
        if (directory != NULL) (void)chdir(directory);
        execve(path, argv, envp);
        _exit(127);
    }
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
    *parent_fd = fd;
    return pid;
}
