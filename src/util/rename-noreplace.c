/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

/* rename() that fails with EEXIST instead of replacing the file at `to`: renameat2(RENAME_NOREPLACE) where the C
 * library has it, and otherwise -1 with errno ENOSYS (the caller then claims the name another way). */

#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>

int shotwell_rename_noreplace(const char *from, const char *to) {
#if defined(__linux__) && defined(RENAME_NOREPLACE)
    return renameat2(AT_FDCWD, from, AT_FDCWD, to, RENAME_NOREPLACE);
#else
    (void) from;
    (void) to;
    errno = ENOSYS;
    return -1;
#endif
}
