/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// A multiset of 128-bit hashes (XXH3 and MD5, as Shotwell writes them: 32 lowercase hex digits), each with a tag
// that says whose it is: an open-addressing table with linear probing, kept at most 70% full. A slot is 24 bytes,
// its hash's two halves and its tag side by side, so that a probe reads one place in memory. Two entries can have
// the same hash, with the same tag or not.
public class Hash128Table {
    private const int64 EMPTY = int64.MIN;

    public delegate bool TagFunc(int64 tag);

    // slot i is slots[3 * i] (the high half), slots[3 * i + 1] (the low half) and slots[3 * i + 2] (the tag)
    private uint64[] slots;
    private int mask;
    private int count = 0;

    public int size { get { return count; } }

    public Hash128Table(int expected = 0) {
        int n = 16;
        while (n * 7 < expected * 10)
            n *= 2;
        allocate(n);
    }

    // The hash that `hex` writes, if it is 32 lowercase hex digits: no other text is ever a hash that Shotwell
    // made, so no other text can be found by one
    public static bool parse(string? hex, out uint64 hi, out uint64 lo) {
        hi = 0;
        lo = 0;
        if (hex == null || hex.length != 32)
            return false;

        for (int ctr = 0; ctr < 32; ctr++) {
            char c = hex[ctr];
            uint64 digit;
            if (c >= '0' && c <= '9')
                digit = c - '0';
            else if (c >= 'a' && c <= 'f')
                digit = c - 'a' + 10;
            else
                return false;

            if (ctr < 16)
                hi = (hi << 4) | digit;
            else
                lo = (lo << 4) | digit;
        }

        return true;
    }

    // `tag` is any value but int64.MIN
    public void add(uint64 hi, uint64 lo, int64 tag) {
        assert(tag != EMPTY);
        if ((count + 1) * 10 > (mask + 1) * 7)
            grow();

        insert(hi, lo, tag);
        count++;
    }

    // Removes one entry of the hash with the tag; false if there is none
    public bool remove(uint64 hi, uint64 lo, int64 tag) {
        int i = (int) (lo & mask);
        while (tag_at(i) != EMPTY) {
            if (slots[3 * i] == hi && slots[3 * i + 1] == lo && tag_at(i) == tag) {
                close_gap(i);
                count--;

                return true;
            }
            i = (i + 1) & mask;
        }

        return false;
    }

    public bool contains(uint64 hi, uint64 lo) {
        int i = (int) (lo & mask);
        while (tag_at(i) != EMPTY) {
            if (slots[3 * i] == hi && slots[3 * i + 1] == lo)
                return true;
            i = (i + 1) & mask;
        }

        return false;
    }

    // Calls `func` with the tag of each entry of the hash, until it returns false
    public void foreach_tag(uint64 hi, uint64 lo, TagFunc func) {
        int i = (int) (lo & mask);
        while (tag_at(i) != EMPTY) {
            if (slots[3 * i] == hi && slots[3 * i + 1] == lo && !func(tag_at(i)))
                return;
            i = (i + 1) & mask;
        }
    }

    // The hashes of the table as they are now, without their tags (LibraryContentsSnapshot)
    public LibraryContentsSnapshot snapshot() {
        int n = mask + 1;
        uint64[] pairs = new uint64[2 * n];
        uint32[] used = new uint32[(n + 31) / 32];
        for (int i = 0; i < n; i++) {
            if (tag_at(i) == EMPTY)
                continue;
            pairs[2 * i] = slots[3 * i];
            pairs[2 * i + 1] = slots[3 * i + 1];
            used[i >> 5] |= 1U << (i & 31);
        }

        return new LibraryContentsSnapshot((owned) pairs, (owned) used, mask, count);
    }

    private inline int64 tag_at(int i) {
        return (int64) slots[3 * i + 2];
    }

    private void allocate(int n) {
        slots = new uint64[3 * n];
        for (int i = 0; i < n; i++)
            slots[3 * i + 2] = (uint64) EMPTY;
        mask = n - 1;
    }

    private void insert(uint64 hi, uint64 lo, int64 tag) {
        int i = (int) (lo & mask);
        while (tag_at(i) != EMPTY)
            i = (i + 1) & mask;
        slots[3 * i] = hi;
        slots[3 * i + 1] = lo;
        slots[3 * i + 2] = (uint64) tag;
    }

    private void grow() {
        uint64[] old = (owned) slots;
        int old_n = mask + 1;
        allocate(old_n * 2);
        for (int i = 0; i < old_n; i++) {
            if ((int64) old[3 * i + 2] != EMPTY)
                insert(old[3 * i], old[3 * i + 1], (int64) old[3 * i + 2]);
        }
    }

    // Empties slot `i` and moves back the entries after it that its entry kept from their place, so that every
    // entry can still be found from its place without a gap in between
    private void close_gap(int i) {
        int j = i;
        while (true) {
            j = (j + 1) & mask;
            if (tag_at(j) == EMPTY)
                break;

            int home = (int) (slots[3 * j + 1] & mask);
            // the entry at j stays if its place is after i and up to j, in the order of the probe
            bool stays = (i <= j) ? (i < home && home <= j) : (i < home || home <= j);
            if (stays)
                continue;

            slots[3 * i] = slots[3 * j];
            slots[3 * i + 1] = slots[3 * j + 1];
            slots[3 * i + 2] = slots[3 * j + 2];
            i = j;
        }
        slots[3 * i + 2] = (uint64) EMPTY;
    }
}

// The contents that the library had when an import started, for its workers (ImportIndex): a copy of the hashes of
// LibraryIndex's table, in the same places, with a bit for each place that is used (16 bytes a place, and the table
// is at most 70% full). It does not change, so it is safe to read from every thread.
public class LibraryContentsSnapshot {
    private uint64[] pairs;
    private uint32[] used;
    private int mask;

    // the entries: a hash once for each photo or video that has it
    public int size { get; private set; }

    public LibraryContentsSnapshot(owned uint64[] pairs, owned uint32[] used, int mask, int size) {
        this.pairs = (owned) pairs;
        this.used = (owned) used;
        this.mask = mask;
        this.size = size;
    }

    // The snapshot of these hashes, each once (for the tests)
    public static LibraryContentsSnapshot of(string[] hexes) {
        Hash128Table table = new Hash128Table(hexes.length);
        foreach (string hex in hexes) {
            uint64 hi, lo;
            if (Hash128Table.parse(hex, out hi, out lo) && !table.contains(hi, lo))
                table.add(hi, lo, 0);
        }

        return table.snapshot();
    }

    public bool contains(string? hex) {
        uint64 hi, lo;
        if (!Hash128Table.parse(hex, out hi, out lo))
            return false;

        int i = (int) (lo & mask);
        while ((used[i >> 5] & (1U << (i & 31))) != 0) {
            if (pairs[2 * i] == hi && pairs[2 * i + 1] == lo)
                return true;
            i = (i + 1) & mask;
        }

        return false;
    }
}

// What the library has, as the import and the camera page ask it, in memory: one index for the two, which
// LibraryContents keeps current from the collections' signals.
//
// - The contents (the XXH3 of the file) of every photo and video, whatever its state: what the workers of an import
//   leave alone (ImportIndex reads a snapshot of it). Each entry is tagged with its source's key (photo_key(),
//   video_key()), so that a photo and a video with the same contents are two entries.
// - The thumbnail hash and the format of every photo that is neither in the trash nor offline: what the camera
//   page compares the previews of a camera with. A photo from before XXH3 that has only the MD5 of its thumbnail
//   is in a table of its own (`legacy_thumbnails`), so that a match by MD5 is only ever one of those rows: a row
//   is matched by the hash of the algorithm that it has, as PhotoTable.get_duplicate_ids() matches the contents.
//
// A hash that is not 32 lowercase hex digits is not kept, since no hash that Shotwell makes can be equal to it.
// Main thread only.
public class LibraryIndex {
    private const int64 VIDEO = (int64) 1 << 62;
    private const int FORMAT_BITS = 8;

    private Hash128Table contents;
    private Hash128Table thumbnails;
    private Hash128Table legacy_thumbnails = new Hash128Table();

    public int contents_size { get { return contents.size; } }
    public int thumbnails_size { get { return thumbnails.size + legacy_thumbnails.size; } }

    public LibraryIndex(int expected = 0) {
        contents = new Hash128Table(expected);
        thumbnails = new Hash128Table(expected);
    }

    public static int64 photo_key(int64 photo_id) {
        return photo_id;
    }

    public static int64 video_key(int64 video_id) {
        return video_id | VIDEO;
    }

    public void add_contents(string? xxh3, int64 key) {
        uint64 hi, lo;
        if (Hash128Table.parse(xxh3, out hi, out lo))
            contents.add(hi, lo, key);
    }

    public void remove_contents(string? xxh3, int64 key) {
        uint64 hi, lo;
        if (Hash128Table.parse(xxh3, out hi, out lo))
            contents.remove(hi, lo, key);
    }

    public bool has_contents(string? xxh3) {
        uint64 hi, lo;

        return Hash128Table.parse(xxh3, out hi, out lo) && contents.contains(hi, lo);
    }

    public LibraryContentsSnapshot snapshot_contents() {
        return contents.snapshot();
    }

    // A photo in the library (not in the trash, not offline) with the hashes of its row: its thumbnail XXH3, or,
    // without one, the MD5 of its thumbnail. `format` is the serialized PhotoFileFormat of its master.
    public void add_thumbnail(string? thumbnail_xxh3, string? thumbnail_md5, int format, int64 photo_id) {
        uint64 hi, lo;
        if (thumbnail_xxh3 != null) {
            if (Hash128Table.parse(thumbnail_xxh3, out hi, out lo))
                thumbnails.add(hi, lo, thumbnail_tag(photo_id, format));
        } else if (Hash128Table.parse(thumbnail_md5, out hi, out lo)) {
            legacy_thumbnails.add(hi, lo, thumbnail_tag(photo_id, format));
        }
    }

    // The same arguments as add_thumbnail() gave
    public void remove_thumbnail(string? thumbnail_xxh3, string? thumbnail_md5, int format, int64 photo_id) {
        uint64 hi, lo;
        if (thumbnail_xxh3 != null) {
            if (Hash128Table.parse(thumbnail_xxh3, out hi, out lo))
                thumbnails.remove(hi, lo, thumbnail_tag(photo_id, format));
        } else if (Hash128Table.parse(thumbnail_md5, out hi, out lo)) {
            legacy_thumbnails.remove(hi, lo, thumbnail_tag(photo_id, format));
        }
    }

    // The photo of the smallest id, among those that are neither in the trash nor offline, whose thumbnail XXH3 is
    // `xxh3`, or that has no thumbnail XXH3 and whose thumbnail MD5 is `md5`, and whose format is `format` (any, if
    // it is negative). -1 if there is none.
    public int64 photo_of_thumbnail(string? xxh3, string? md5, int format) {
        int64 found = -1;
        Hash128Table.TagFunc take = (tag) => {
            if (format < 0 || (int) (tag & ((1 << FORMAT_BITS) - 1)) == format) {
                int64 id = tag >> FORMAT_BITS;
                if (found < 0 || id < found)
                    found = id;
            }

            return true;
        };

        uint64 hi, lo;
        if (Hash128Table.parse(xxh3, out hi, out lo))
            thumbnails.foreach_tag(hi, lo, take);
        if (Hash128Table.parse(md5, out hi, out lo))
            legacy_thumbnails.foreach_tag(hi, lo, take);

        return found;
    }

    private static int64 thumbnail_tag(int64 photo_id, int format) {
        assert(format >= 0 && format < (1 << FORMAT_BITS));

        return (photo_id << FORMAT_BITS) | format;
    }
}
