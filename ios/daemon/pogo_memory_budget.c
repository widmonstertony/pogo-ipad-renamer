#include <errno.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

// Public libsystem exports; the private header is absent from the iOS SDK.
// ABI: apple-oss-distributions/xnu/bsd/sys/kern_memorystatus.h.
extern int proc_pidpath(int pid, void *buffer, uint32_t buffersize);
extern int memorystatus_control(uint32_t command, pid_t pid, uint32_t flags,
                               void *buffer, size_t buffersize);
typedef struct {
    int32_t active;
    uint32_t active_attributes;
    int32_t inactive;
    uint32_t inactive_attributes;
} PGOMemoryLimits;

int main(int argc, char *argv[]) {
    (void)argv;
    // No caller-supplied PID, path, limit, shell, or command. Only the genuine,
    // root-owned organizer parent may obtain a bounded 256-MB worker budget.
    if (argc != 1 || getuid() != 501 || geteuid() != 0) return 64;
    pid_t parent = getppid();
    char actual[4096], resolved[PATH_MAX], expected[PATH_MAX];
    const char *worker = "/var/jb/usr/libexec/pogo-organizerd";
    struct stat metadata;
    if (parent <= 1 || proc_pidpath(parent, actual, sizeof(actual)) <= 0 ||
        !realpath(actual, resolved) || !realpath(worker, expected) ||
        strcmp(resolved, expected) != 0 || stat(worker, &metadata) != 0 ||
        !S_ISREG(metadata.st_mode) || metadata.st_uid != 0 ||
        (metadata.st_mode & 0022)) return 65;

    PGOMemoryLimits requested = {256, 1, 256, 1};
    if (memorystatus_control(7, parent, 0, &requested, sizeof(requested)) != 0) {
        fprintf(stderr, "[pogo-memory-budget] set failed: %s\n", strerror(errno));
        return 66;
    }
    PGOMemoryLimits observed = {0};
    if (memorystatus_control(8, parent, 0, &observed, sizeof(observed)) != 0 ||
        observed.active != 256 || observed.inactive != 256) {
        fputs("[pogo-memory-budget] kernel memory-limit verification failed\n", stderr);
        return 67;
    }
    fprintf(stderr, "[pogo-memory-budget] verified pid=%d active=%dMB inactive=%dMB\n",
            parent, observed.active, observed.inactive);
    return 0;
}
