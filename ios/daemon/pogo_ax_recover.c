#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

/*
 * Deliberately tiny setuid helper for one recovery action only.  It accepts
 * no arguments and cannot be repurposed as a root shell or command runner.
 */
int main(int argc, char *argv[]) {
    (void)argv;
    if (argc != 1) {
        fputs("pogo-ax-recover accepts no arguments\n", stderr);
        return 64;
    }
    if (setgid(0) != 0) {
        fprintf(stderr, "setgid(0) failed: %s\n", strerror(errno));
        return 111;
    }
    if (setuid(0) != 0) {
        fprintf(stderr, "setuid(0) failed: %s\n", strerror(errno));
        return 112;
    }

    // AccessibilityUIServer is a non-launching LaunchAngel. `kickstart -k`
    // is rejected with launchctl status 102 on iPadOS 17; privileged `start`
    // is the supported demand activation for this already-loaded job.
    execl("/var/jb/usr/bin/launchctl", "launchctl", "start",
          "user/501/com.apple.AccessibilityUIServer", (char *)NULL);
    fprintf(stderr, "launchctl exec failed: %s\n", strerror(errno));
    return 127;
}
