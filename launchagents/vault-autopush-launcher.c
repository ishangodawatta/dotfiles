/*
 * Launcher for the vault auto-push launchd job (local.vault-autopush).
 *
 * The vault lives in iCloud Drive, which macOS privacy controls (TCC) close
 * to background jobs. TCC attributes a launchd job's file access to the
 * program launchd started, and its children inherit that attribution. Giving
 * Full Disk Access to this one program, rather than to /bin/bash, lets the
 * job and what it runs (git, autopull, claude) read the vault while every
 * other bash script stays without it.
 *
 * It runs /bin/bash VAULT_AUTOPUSH_SCRIPT as a child process and returns the
 * child's exit status. It must not exec bash in its own place: TCC would then
 * check bash, not this program. The script path is fixed at compile time, so
 * the granted program cannot be pointed at another script.
 *
 * Built and installed by setup-vault-autopush.sh. Rebuilding with a different
 * script path or source changes the code signature, and macOS then needs the
 * Full Disk Access grant again.
 */

#include <errno.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <string.h>
#include <sys/wait.h>

#ifndef VAULT_AUTOPUSH_SCRIPT
#error "build with -DVAULT_AUTOPUSH_SCRIPT='\"/path/to/vault-autopush.sh\"'"
#endif

extern char **environ;

static volatile sig_atomic_t child_pid = 0;

/* Pass launchd's SIGTERM (job unload, logout) on to the script. */
static void forward(int sig)
{
    if (child_pid > 0)
        kill(child_pid, sig);
}

int main(void)
{
    char *argv[] = {"/bin/bash", VAULT_AUTOPUSH_SCRIPT, NULL};
    struct sigaction sa;
    pid_t pid;
    int status;
    int err;

    memset(&sa, 0, sizeof sa);
    sa.sa_handler = forward;
    sigemptyset(&sa.sa_mask);
    sigaction(SIGTERM, &sa, NULL);
    sigaction(SIGINT, &sa, NULL);
    sigaction(SIGHUP, &sa, NULL);

    err = posix_spawn(&pid, argv[0], NULL, NULL, argv, environ);
    if (err != 0) {
        fprintf(stderr, "vault-autopush-launcher: cannot start %s: %s\n",
                argv[0], strerror(err));
        return 1;
    }
    child_pid = pid;

    while (waitpid(pid, &status, 0) < 0) {
        if (errno != EINTR) {
            perror("vault-autopush-launcher: waitpid");
            return 1;
        }
    }
    if (WIFEXITED(status))
        return WEXITSTATUS(status);
    if (WIFSIGNALED(status))
        return 128 + WTERMSIG(status);
    return 1;
}
