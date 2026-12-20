/*
 * AFTERMATH stopctl - native stop-request helper (owner approval 2026-12-20, workstream 3).
 *
 * Scope, exactly:
 *   - ONE canonical, server-owned stop entry per world: "<world>.stop", in the world's
 *     parent directory. The caller gives only the world directory; the entry name is
 *     derived here and can never be chosen by the caller.
 *   - Every path component is opened with openat(O_NOFOLLOW|O_DIRECTORY), starting at "/".
 *     A symlink anywhere in the path is refused (Symlink), never followed.
 *   - All entry operations are relative to the pinned parent directory fd
 *     (mkdirat / fstatat(AT_SYMLINK_NOFOLLOW) / unlinkat), so a swap of a path component
 *     after the walk cannot redirect them.
 *   - request: create-only (mkdirat; an existing entry of any kind is refused: Exists).
 *   - consume: removes ONLY an empty directory or a regular file owned by this uid, or a
 *     symlink itself (never its target). Anything else is refused.
 *   - Parent replacement (the parent path renamed/replaced after it was pinned) is DETECTED
 *     by re-walking and comparing dev/inode after the operation (ParentChanged); the
 *     operation itself happened in the pinned original directory. It is not prevented.
 *   - Platforms without openat/mkdirat/unlinkat/O_NOFOLLOW/O_DIRECTORY: this file does not
 *     compile there (no fallback). Callers must treat "helper unavailable" as unsupported.
 *
 * Usage: stopctl probe | request <world> | consume <world> | check <world>
 * Exit codes: 0 ok/present, 1 absent (check) or nothing to consume, 2 usage, 3 Symlink /
 *   NoWorld / WorldNotDir / NotAWorld (world dir must hold world.json or world.lock),
 *   4 Exists, 5 NotOwned/WrongType, 6 ParentChanged, 7 other OS error, 8 NotEmpty.
 * Output: one line "STOPCTL <op> <code-name>". No path text is printed.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

#if !defined(O_NOFOLLOW) || !defined(O_DIRECTORY) || !defined(AT_SYMLINK_NOFOLLOW) || !defined(AT_REMOVEDIR)
#error "stopctl needs O_NOFOLLOW, O_DIRECTORY, AT_SYMLINK_NOFOLLOW and AT_REMOVEDIR (fail closed: no fallback)"
#endif

#define NAME_MAX_LEN 200

static int out(const char *op, const char *what, int code) {
    printf("STOPCTL %s %s\n", op, what);
    return code;
}

/* Walks an absolute directory path from "/" with O_NOFOLLOW on every component. */
static int walk_dir(const char *path, int *fd_out) {
    if (path[0] != '/') return -EINVAL;
    char buf[4096];
    if (strlen(path) >= sizeof buf) return -ENAMETOOLONG;
    strcpy(buf, path);
    int fd = open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (fd < 0) return -errno;
    char *save = NULL;
    for (char *c = strtok_r(buf, "/", &save); c; c = strtok_r(NULL, "/", &save)) {
        if (strcmp(c, ".") == 0) continue;
        if (strcmp(c, "..") == 0) { close(fd); return -EINVAL; }   /* no climbing */
        int nfd = openat(fd, c, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
        int e = errno;
        if (nfd < 0) {
            struct stat st;
            if (fstatat(fd, c, &st, AT_SYMLINK_NOFOLLOW) == 0 && S_ISLNK(st.st_mode)) { close(fd); return -ELOOP; }
            close(fd);
            return -(e == ELOOP ? ELOOP : e);
        }
        close(fd);
        fd = nfd;
    }
    *fd_out = fd;
    return 0;
}

/* Splits "<world>" (absolute, no trailing slash) into parent dir and "<base>.stop". */
static int split(const char *world, char *parent, size_t psz, char *name, size_t nsz) {
    size_t n = strlen(world);
    while (n > 1 && world[n - 1] == '/') n--;
    if (n < 2 || world[0] != '/') return -1;
    const char *slash = NULL;
    for (size_t i = 0; i < n; i++) if (world[i] == '/') slash = world + i;
    size_t blen = n - (size_t)(slash - world) - 1;
    if (blen == 0 || blen > NAME_MAX_LEN) return -1;
    if (blen == 1 && slash[1] == '.') return -1;
    if (blen == 2 && slash[1] == '.' && slash[2] == '.') return -1;
    size_t plen = (size_t)(slash - world);
    if (plen == 0) plen = 1; /* parent is "/" */
    if (plen >= psz || blen + 6 > nsz) return -1;
    memcpy(parent, world, plen); parent[plen] = 0;
    memcpy(name, slash + 1, blen); memcpy(name + blen, ".stop", 6);
    return 0;
}

static int same_dir(const char *parent, int pinned) {
    int fd2;
    if (walk_dir(parent, &fd2) != 0) return 0;
    struct stat a, b;
    int ok = fstat(pinned, &a) == 0 && fstat(fd2, &b) == 0 && a.st_dev == b.st_dev && a.st_ino == b.st_ino;
    close(fd2);
    return ok;
}

int main(int argc, char **argv) {
    setvbuf(stdout, NULL, _IONBF, 0);
    if (argc == 2 && strcmp(argv[1], "probe") == 0) return out("probe", "supported", 0);
    if (argc != 3) return out("usage", "BadArgs", 2);
    const char *op = argv[1];
    if (strcmp(op, "request") && strcmp(op, "consume") && strcmp(op, "check")) return out("usage", "BadOp", 2);
    char parent[4096], name[NAME_MAX_LEN + 8];
    if (split(argv[2], parent, sizeof parent, name, sizeof name) != 0) return out(op, "BadWorld", 2);

    int pfd;
    int w = walk_dir(parent, &pfd);
    if (w == -ELOOP) return out(op, "Symlink", 3);
    if (w != 0) return out(op, "ParentMissing", 7);

    /* the world itself must be a real directory (not a link) holding a world marker, so
       the helper only ever acts next to an actual AFTERMATH world */
    {
        size_t bl = strlen(name) - 5;
        char base[NAME_MAX_LEN + 1];
        memcpy(base, name, bl); base[bl] = 0;
        int wfd = openat(pfd, base, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
        if (wfd < 0) { int e = errno; close(pfd); return out(op, e == ELOOP || e == ENOTDIR ? "WorldNotDir" : "NoWorld", 3); }
        struct stat m;
        int marked = fstatat(wfd, "world.json", &m, AT_SYMLINK_NOFOLLOW) == 0 || fstatat(wfd, "world.lock", &m, AT_SYMLINK_NOFOLLOW) == 0;
        close(wfd);
        if (!marked) { close(pfd); return out(op, "NotAWorld", 3); }
    }

#ifdef STOPCTL_TEST_HOOKS
    /* TEST BUILD ONLY (build/stopctl_testhooks): widens the gap between pinning the
       parent and acting, so tests can swap paths deterministically. Never in build/stopctl. */
    {
        const char *w = getenv("STOPCTL_TEST_WINDOW_MS");
        if (w && atoi(w) > 0) { printf("STOPCTL window %s\n", op); usleep((useconds_t)atoi(w) * 1000); }
    }
#endif
    struct stat st;
    int have = fstatat(pfd, name, &st, AT_SYMLINK_NOFOLLOW) == 0;
    if (!have && errno != ENOENT) { close(pfd); return out(op, "StatFailed", 7); }

    if (strcmp(op, "check") == 0) { close(pfd); return have ? out(op, "Present", 0) : out(op, "Absent", 1); }

    if (strcmp(op, "request") == 0) {
        if (mkdirat(pfd, name, 0700) != 0) {
            int e = errno; close(pfd);
            return e == EEXIST ? out(op, "Exists", 4) : out(op, "CreateFailed", 7);
        }
        /* verify what we created, without following anything */
        if (fstatat(pfd, name, &st, AT_SYMLINK_NOFOLLOW) != 0 || !S_ISDIR(st.st_mode) || st.st_uid != geteuid()) {
            close(pfd); return out(op, "WrongType", 5);
        }
        int same = same_dir(parent, pfd);
        close(pfd);
        return same ? out(op, "Created", 0) : out(op, "ParentChanged", 6);
    }

    /* consume */
    if (!have) { close(pfd); return out(op, "Absent", 1); }
    int rc;
    if (S_ISLNK(st.st_mode)) {
        rc = unlinkat(pfd, name, 0);                 /* the link itself; target untouched */
    } else if (S_ISDIR(st.st_mode)) {
        if (st.st_uid != geteuid()) { close(pfd); return out(op, "NotOwned", 5); }
        rc = unlinkat(pfd, name, AT_REMOVEDIR);       /* only an EMPTY dir */
        if (rc != 0 && (errno == ENOTEMPTY || errno == EEXIST)) { close(pfd); return out(op, "NotEmpty", 8); }
    } else if (S_ISREG(st.st_mode)) {
        if (st.st_uid != geteuid()) { close(pfd); return out(op, "NotOwned", 5); }
        rc = unlinkat(pfd, name, 0);
    } else {
        close(pfd); return out(op, "WrongType", 5);   /* fifo, socket, device: refused */
    }
    if (rc != 0) { close(pfd); return out(op, "RemoveFailed", 7); }
    int same = same_dir(parent, pfd);
    close(pfd);
    return same ? out(op, "Consumed", 0) : out(op, "ParentChanged", 6);
}
