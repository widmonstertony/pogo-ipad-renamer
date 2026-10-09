#include <errno.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

static int scenario, changes;
static uid_t TestUID(void) { return scenario == 1 ? 502 : 501; }
static uid_t TestEUID(void) { return scenario == 2 ? 501 : 0; }
static pid_t TestParent(void) { return 123; }
static int TestPath(int pid, void *buffer, uint32_t size) {
    if (pid != 123 || size < 64) abort();
    strcpy(buffer, scenario == 3 ? "/other/program" : "/var/jb/usr/libexec/pogo-organizerd");
    return (int)strlen(buffer);
}
static char *TestRealpath(const char *path, char *resolved) { strcpy(resolved, path); return resolved; }
static int TestStat(const char *path, struct stat *metadata) {
    (void)path;
    memset(metadata, 0, sizeof(*metadata));
    metadata->st_mode = S_IFREG | (scenario == 4 ? 0777 : 0755);
    metadata->st_uid = scenario == 5 ? 501 : 0;
    return 0;
}
static int TestMemory(uint32_t command, pid_t pid, uint32_t flags, void *buffer, size_t size) {
    if (pid != 123 || flags != 0 || size != 16) abort();
    int32_t *limits = buffer;
    if (command == 7) {
        changes++;
        if (limits[0] != 256 || limits[1] != 1 || limits[2] != 256 || limits[3] != 1) abort();
        if (scenario == 6) { errno = EPERM; return -1; }
        return 0;
    }
    if (command != 8) abort();
    limits[0] = limits[2] = scenario == 7 ? 6 : 256;
    return 0;
}

#define getuid TestUID
#define geteuid TestEUID
#define getppid TestParent
#define proc_pidpath TestPath
#define realpath TestRealpath
#define stat(path, metadata) TestStat(path, metadata)
#define memorystatus_control TestMemory
#define main MemoryBudgetMain
#include "../daemon/pogo_memory_budget.c"
#undef main

int main(void) {
    char *args[] = {"pogo-memory-budget", NULL};
    if (MemoryBudgetMain(2, args) != 64 || changes != 0) return 1;
    for (scenario = 1; scenario <= 7; scenario++) {
        changes = 0;
        if (MemoryBudgetMain(1, args) == 0 || (scenario <= 5 && changes != 0)) return 2;
    }
    scenario = 0; changes = 0;
    if (MemoryBudgetMain(1, args) != 0 || changes != 1) return 3;
    puts("bounded parent-only memory budget verified");
    return 0;
}
