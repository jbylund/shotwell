/* SPDX-FileCopyrightText: 2026 Software Freedom Conservancy Inc.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

#ifndef SHOTWELL_XXH3_SHIM_H
#define SHOTWELL_XXH3_SHIM_H

/* xxhash.h is compiled into every file that includes this header: nothing to build or link. */
#define XXH_INLINE_ALL
#include "xxhash.h"

#include <glib.h>

/* The 128-bit XXH3 hash of the data fed in, written as the 32 hex characters of the
 * canonical form (the same text that "xxhsum -H2" prints). */

typedef XXH3_state_t ShotwellXxh3;

static inline ShotwellXxh3 *shotwell_xxh3_new(void) {
    ShotwellXxh3 *state = XXH3_createState();
    if (state != NULL && XXH3_128bits_reset(state) != XXH_OK) {
        XXH3_freeState(state);
        return NULL;
    }

    return state;
}

static inline void shotwell_xxh3_update(ShotwellXxh3 *state, const unsigned char *data, size_t length) {
    XXH3_128bits_update(state, data, length);
}

/* Returns a newly allocated string; free it with g_free(). */
static inline char *shotwell_xxh3_hex(ShotwellXxh3 *state) {
    XXH128_hash_t hash = XXH3_128bits_digest(state);
    XXH128_canonical_t canonical;
    XXH128_canonicalFromHash(&canonical, hash);

    static const char digits[] = "0123456789abcdef";
    char *hex = g_malloc(2 * sizeof(canonical.digest) + 1);
    for (size_t i = 0; i < sizeof(canonical.digest); i++) {
        hex[2 * i] = digits[canonical.digest[i] >> 4];
        hex[2 * i + 1] = digits[canonical.digest[i] & 0xf];
    }
    hex[2 * sizeof(canonical.digest)] = '\0';

    return hex;
}

static inline void shotwell_xxh3_free(ShotwellXxh3 *state) {
    XXH3_freeState(state);
}

#endif /* SHOTWELL_XXH3_SHIM_H */
