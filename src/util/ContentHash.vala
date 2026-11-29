/* SPDX-FileCopyrightText: 2026 Software Freedom Conservancy Inc.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The hash that identifies the content of a file or of a block of bytes: the full hash of a
// photo or video, the hash of an EXIF thumbnail, the hash of a camera preview. Every place
// that computes one goes through here, so the algorithm is chosen in a single place.

// Hashes data that arrives in pieces, for callers that already read the file themselves.
public class ContentHasher {
    private Checksum checksum = new Checksum(ChecksumType.MD5);
    
    public void update(uint8[] data, size_t length) {
        checksum.update((uchar[]) data, length);
    }
    
    // Valid once; the hasher cannot be updated afterwards.
    public string get_string() {
        return checksum.get_string();
    }
}

public string content_hash_file(File file) throws Error {
#if BENCHMARK
    var bench_scope = new BenchCounters.Scope.md5(file); bench_scope.start();
#endif
    ContentHasher hasher = new ContentHasher();
    uint8[] buffer = new uint8[64 * 1024];
    
    FileInputStream fins = file.read(null);
    for (;;) {
        size_t bytes_read = fins.read(buffer, null);
        if (bytes_read <= 0)
            break;
        
        hasher.update(buffer, bytes_read);
    }
    
    try {
        fins.close(null);
    } catch (Error err) {
        warning("Unable to close the input stream of %s after hashing it: %s", file.get_path(),
            err.message);
    }
    
    return hasher.get_string();
}

public string content_hash_data(uint8[] data, size_t length) {
    ContentHasher hasher = new ContentHasher();
    hasher.update(data, length);
    
    return hasher.get_string();
}

public string content_hash_bytes(Bytes bytes) {
    return content_hash_data(bytes.get_data(), bytes.get_size());
}
