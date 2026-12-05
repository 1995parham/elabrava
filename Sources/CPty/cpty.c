#include "cpty.h"

#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <signal.h>
#include <stdlib.h>
#include <sys/ioctl.h>
#include <termios.h>
#include <unistd.h>
#include <util.h>

pid_t elabrava_spawn(const char *path, char *const argv[], char *const envp[], const char *directory,
                     unsigned short columns, unsigned short rows, unsigned short width, unsigned short height,
                     int *parent_fd) {
    struct winsize size = {.ws_row = rows, .ws_col = columns, .ws_xpixel = width, .ws_ypixel = height};
    // Room for the list of open descriptors, made before fork: the child
    // may not allocate. Some to spare for those other threads open meanwhile.
    int listed = proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, NULL, 0);
    int room = (listed > 0 ? listed : 0) + 64 * (int)sizeof(struct proc_fdinfo);
    struct proc_fdinfo *open_fds = malloc((size_t)room);
    int limit = getdtablesize();
    int fd = -1;
    pid_t pid = forkpty(&fd, NULL, NULL, &size);
    if (pid < 0) {
        free(open_fds);
        return -1;
    }
    if (pid == 0) {
        // The app's descriptors that are not closed on exec (a pipe to a
        // program it runs, a socket) must not stay open in the shell: a
        // reader of that pipe would wait for the shell to end. A full list,
        // or none, closes every number instead.
        int bytes = open_fds == NULL ? 0 : proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, open_fds, room);
        if (bytes > 0 && bytes < room) {
            for (int i = 0; i < bytes / (int)sizeof(struct proc_fdinfo); i++)
                if (open_fds[i].proc_fd > STDERR_FILENO) close(open_fds[i].proc_fd);
        } else {
            for (int i = STDERR_FILENO + 1; i < limit; i++) close(i);
        }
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
        // Say why on the terminal before the end; only write(2), which is
        // async-signal-safe, and no strlen.
        static const char failed[] = "elabrava: cannot run ";
        size_t length = 0;
        while (path[length] != '\0') length++;
        (void)write(STDERR_FILENO, failed, sizeof failed - 1);
        (void)write(STDERR_FILENO, path, length);
        (void)write(STDERR_FILENO, "\r\n", 2);
        // Wait until the app has read it: macOS drops what is still in the
        // terminal's queue when its last holder closes it.
        (void)tcdrain(STDERR_FILENO);
        _exit(127);
    }
    free(open_fds);
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
    *parent_fd = fd;
    return pid;
}
