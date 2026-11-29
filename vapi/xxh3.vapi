/* SPDX-FileCopyrightText: 2026 Software Freedom Conservancy Inc.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

[CCode (cheader_filename = "xxh3-shim.h")]
namespace Xxh3 {
    // Streaming 128-bit XXH3. get_hex() returns the 32 hex characters of the canonical form.
    [Compact, CCode (cname = "ShotwellXxh3", free_function = "shotwell_xxh3_free",
        cprefix = "shotwell_xxh3_", has_type_id = false)]
    public class Hasher {
        [CCode (cname = "shotwell_xxh3_new")]
        public Hasher();
        
        public void update ([CCode (array_length_type = "size_t")] uint8[] data);
        
        [CCode (cname = "shotwell_xxh3_hex")]
        public string get_hex();
    }
}
