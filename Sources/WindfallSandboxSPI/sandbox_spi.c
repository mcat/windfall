#include "WindfallSandboxSPI.h"

#include <dlfcn.h>
#include <stddef.h>

// sandbox_check is variadic: the path goes in the variadic part. Calling it
// through a variadic function pointer keeps the calling convention right on
// arm64, where variadic arguments travel on the stack.
typedef int (*sandbox_check_fn)(pid_t pid, const char *operation, int type, ...);

enum {
    filter_none = 0,
    filter_path = 1,
    check_no_report = 0x40000000,
};

static sandbox_check_fn lookup(void) {
    return (sandbox_check_fn)dlsym(RTLD_DEFAULT, "sandbox_check");
}

int windfall_sandbox_is_sandboxed(pid_t pid) {
    sandbox_check_fn check = lookup();
    if (check == NULL) return -2;
    int result = check(pid, NULL, filter_none);
    return result < 0 ? -1 : (result > 0 ? 1 : 0);
}

int windfall_sandbox_check_path(pid_t pid, const char *operation, const char *path) {
    sandbox_check_fn check = lookup();
    if (check == NULL) return -2;
    int result = check(pid, operation, filter_path | check_no_report, path);
    return result < 0 ? -1 : (result > 0 ? 1 : 0);
}
