/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// A multiset of 128-bit hashes (XXH3 and MD5, as Shotwell writes them: 32 lowercase hex digits), each with a tag
// that says whose it is: an open-addressing table with linear probing, of 24 bytes a slot, kept at most 70% full.
// Two entries can have the same hash, with the same tag or not.
public class Hash128Table {
    private const int64 EMPTY = int64.MIN;

    public delegate bool TagFunc(int64 tag);

    private uint64[] his;
    private uint64[] los;
    private int64[] tags;
    private int mask;
    private int count = 0;

    public int size { get { return count; } }

    public Hash128Table(int expected = 0) {
        int slots = 16;
        while (slots * 7 < expected * 10)
            slots *= 2;
        allocate(slots);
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
        if ((count + 1) * 10 > tags.length * 7)
            grow();

        insert(hi, lo, tag);
        count++;
    }

    // Removes one entry of the hash with the tag; false if there is none
    public bool remove(uint64 hi, uint64 lo, int64 tag) {
        int i = (int) (lo & mask);
        while (tags[i] != EMPTY) {
            if (his[i] == hi && los[i] == lo && tags[i] == tag) {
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
        while (tags[i] != EMPTY) {
            if (his[i] == hi && los[i] == lo)
                return true;
            i = (i + 1) & mask;
        }

        return false;
    }

    // Calls `func` with the tag of each entry of the hash, until it returns false
    public void foreach_tag(uint64 hi, uint64 lo, TagFunc func) {
        int i = (int) (lo & mask);
        while (tags[i] != EMPTY) {
            if (his[i] == hi && los[i] == lo && !func(tags[i]))
                return;
            i = (i + 1) & mask;
        }
    }

    // Each hash of the table once, as `hi` then `lo`, sorted
    public uint64[] sorted_hashes() {
        uint64[] all = new uint64[count * 2];
        int n = 0;
        for (int ctr = 0; ctr < tags.length; ctr++) {
            if (tags[ctr] == EMPTY)
                continue;
            all[n++] = his[ctr];
            all[n++] = los[ctr];
        }

        sort_pairs(all, count);

        // without the repeats
        int kept = 0;
        for (int ctr = 0; ctr < count; ctr++) {
            if (kept > 0 && all[2 * kept - 2] == all[2 * ctr] && all[2 * kept - 1] == all[2 * ctr + 1])
                continue;
            all[2 * kept] = all[2 * ctr];
            all[2 * kept + 1] = all[2 * ctr + 1];
            kept++;
        }
        all.resize(kept * 2);

        return all;
    }

    // Heapsort of the `n` pairs of `a` (hi then lo), by hi and then lo
    private static void sort_pairs(uint64[] a, int n) {
        for (int start = n / 2 - 1; start >= 0; start--)
            sift_down(a, start, n);
        for (int end = n - 1; end > 0; end--) {
            swap_pairs(a, 0, end);
            sift_down(a, 0, end);
        }
    }
    
    private static void sift_down(uint64[] a, int root, int n) {
        while (true) {
            int child = 2 * root + 1;
            if (child >= n)
                return;
            if (child + 1 < n && pair_less(a, child, child + 1))
                child++;
            if (!pair_less(a, root, child))
                return;
            swap_pairs(a, root, child);
            root = child;
        }
    }
    
    private static bool pair_less(uint64[] a, int x, int y) {
        return a[2 * x] < a[2 * y] || (a[2 * x] == a[2 * y] && a[2 * x + 1] < a[2 * y + 1]);
    }
    
    private static void swap_pairs(uint64[] a, int x, int y) {
        uint64 hi = a[2 * x];
        uint64 lo = a[2 * x + 1];
        a[2 * x] = a[2 * y];
        a[2 * x + 1] = a[2 * y + 1];
        a[2 * y] = hi;
        a[2 * y + 1] = lo;
    }
    
    private void allocate(int slots) {
        his = new uint64[slots];
        los = new uint64[slots];
        tags = new int64[slots];
        for (int ctr = 0; ctr < slots; ctr++)
            tags[ctr] = EMPTY;
        mask = slots - 1;
    }

    private void insert(uint64 hi, uint64 lo, int64 tag) {
        int i = (int) (lo & mask);
        while (tags[i] != EMPTY)
            i = (i + 1) & mask;
        his[i] = hi;
        los[i] = lo;
        tags[i] = tag;
    }

    private void grow() {
        uint64[] old_his = his;
        uint64[] old_los = los;
        int64[] old_tags = tags;
        allocate(old_tags.length * 2);
        for (int ctr = 0; ctr < old_tags.length; ctr++) {
            if (old_tags[ctr] != EMPTY)
                insert(old_his[ctr], old_los[ctr], old_tags[ctr]);
        }
    }

    // Empties slot `i` and moves back the entries after it that its entry kept from their place, so that every
    // entry can still be found from its place without a gap in between
    private void close_gap(int i) {
        int j = i;
        while (true) {
            j = (j + 1) & mask;
            if (tags[j] == EMPTY)
                break;

            int home = (int) (los[j] & mask);
            // the entry at j stays if its place is after i and up to j, in the order of the probe
            bool stays = (i <= j) ? (i < home && home <= j) : (i < home || home <= j);
            if (stays)
                continue;

            his[i] = his[j];
            los[i] = los[j];
            tags[i] = tags[j];
            i = j;
        }
        tags[i] = EMPTY;
    }
}

// The contents that the library had when an import started, for its workers (ImportIndex): each hash once, in a
// sorted array of 16 bytes a hash. It does not change, so it is safe to read from every thread.
public class LibraryContentsSnapshot {
    private uint64[] hashes;

    public int size { get { return hashes.length / 2; } }

    public LibraryContentsSnapshot(owned uint64[] sorted_hashes) {
        hashes = (owned) sorted_hashes;
    }

    // The snapshot of these hashes (for the tests)
    public static LibraryContentsSnapshot of(string[] hexes) {
        Hash128Table table = new Hash128Table(hexes.length);
        foreach (string hex in hexes) {
            uint64 hi, lo;
            if (Hash128Table.parse(hex, out hi, out lo))
                table.add(hi, lo, 0);
        }

        return new LibraryContentsSnapshot(table.sorted_hashes());
    }

    public bool contains(string? hex) {
        uint64 hi, lo;
        if (!Hash128Table.parse(hex, out hi, out lo))
            return false;

        int low = 0;
        int high = size - 1;
        while (low <= high) {
            int mid = low + (high - low) / 2;
            uint64 mid_hi = hashes[2 * mid];
            uint64 mid_lo = hashes[2 * mid + 1];
            if (mid_hi == hi && mid_lo == lo)
                return true;
            if (mid_hi < hi || (mid_hi == hi && mid_lo < lo))
                low = mid + 1;
            else
                high = mid - 1;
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
        return new LibraryContentsSnapshot(contents.sorted_hashes());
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
