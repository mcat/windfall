#include "WindfallSandboxSPI.h"

#include <errno.h>
#include <stdint.h>
#include <string.h>
#include <sys/acl.h>
#include <sys/attr.h>
#include <sys/kauth.h>
#include <unistd.h>

// setattrlistat(2) with FSOPT_NOFOLLOW acts on the entry itself, never on what
// a link points to, and needs no descriptor for the entry, only one for its
// folder. A command cannot redirect it by swapping a folder for a link.

int windfall_remove_acl_at(int dirfd, const char *name) {
    struct attrlist list;
    memset(&list, 0, sizeof list);
    list.bitmapcount = ATTR_BIT_MAP_COUNT;
    list.commonattr = ATTR_CMN_EXTENDED_SECURITY;
    // An attribute reference followed by a filesec whose ACL count is
    // KAUTH_FILESEC_NOACL: "no ACL", which removes the one there.
    struct {
        attrreference_t reference;
        struct kauth_filesec security;
    } __attribute__((packed)) buffer;
    memset(&buffer, 0, sizeof buffer);
    buffer.reference.attr_dataoffset = sizeof(attrreference_t);
    buffer.reference.attr_length = (uint32_t)KAUTH_FILESEC_SIZE(0);
    buffer.security.fsec_magic = KAUTH_FILESEC_MAGIC;
    buffer.security.fsec_acl.acl_entrycount = KAUTH_FILESEC_NOACL;
    size_t size = sizeof(attrreference_t) + KAUTH_FILESEC_SIZE(0);
    return setattrlistat(dirfd, name, &list, &buffer, size, FSOPT_NOFOLLOW) == 0 ? 0 : errno;
}

int windfall_clear_flags_at(int dirfd, const char *name) {
    struct attrlist list;
    memset(&list, 0, sizeof list);
    list.bitmapcount = ATTR_BIT_MAP_COUNT;
    list.commonattr = ATTR_CMN_FLAGS;
    uint32_t flags = 0;
    return setattrlistat(dirfd, name, &list, &flags, sizeof flags, FSOPT_NOFOLLOW) == 0 ? 0 : errno;
}
