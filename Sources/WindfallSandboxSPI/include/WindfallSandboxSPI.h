#ifndef WINDFALL_SANDBOX_SPI_H
#define WINDFALL_SANDBOX_SPI_H

#include <sys/types.h>

// Thin wrappers around sandbox_check(3), which libsystem_sandbox exports but no
// public header declares. The runner uses them to find every process that runs
// under one run's profile, including a process that left the run's session.
// The symbol is looked up at run time, so a macOS without it still loads
// windfall: the wrappers then return -2 and the runner falls back to the
// process group.

/// 1 when `pid` runs under a sandbox, 0 when it does not, -1 when the check
/// failed (for example, the process is gone), -2 when sandbox_check is missing.
int windfall_sandbox_is_sandboxed(pid_t pid);

/// 0 when the sandbox of `pid` allows `operation` on `path`, 1 when it denies
/// it, -1 when the check failed, -2 when sandbox_check is missing. `path` must
/// exist. The check is not written to the system log.
int windfall_sandbox_check_path(pid_t pid, const char *operation, const char *path);

// Helpers for removing a tree a command wrote, in C because they fill packed
// attribute buffers that Swift cannot describe.

/// Removes the access control list of the entry `name` in the folder `dirfd`,
/// without following a symbolic link and without opening the entry, so it
/// works on a file the list denies reading. The owner may always do this.
/// Returns 0, or an errno value.
int windfall_remove_acl_at(int dirfd, const char *name);

/// Clears the file flags (uchg, uappnd and the other user flags) of the entry
/// `name` in the folder `dirfd`, without following a symbolic link and
/// without opening the entry. Returns 0, or an errno value.
int windfall_clear_flags_at(int dirfd, const char *name);

#endif
