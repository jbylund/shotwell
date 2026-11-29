/* SPDX-FileCopyrightText: 2026 Software Freedom Conservancy Inc.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The hash that identifies the content of a file or of a block of bytes: the full hash of a
// photo or video, the hash of an EXIF thumbnail, the hash of a camera preview. Every place
// that computes one goes through here, so the algorithm is chosen in a single place.

public enum HashAlgorithm {
    // The hash that is stored in the database today.
    MD5,
    // 128-bit XXH3, written as the 32 hex characters of its canonical form.
    XXH3_128
}

// Hashes data that arrives in pieces, for callers that already read the file themselves.
public class ContentHasher {
    private Checksum? md5 = null;
    private Xxh3.Hasher? xxh3 = null;
    
    public ContentHasher(HashAlgorithm algorithm = HashAlgorithm.MD5) {
        switch (algorithm) {
            case HashAlgorithm.XXH3_128:
                xxh3 = new Xxh3.Hasher();
            break;
            
            default:
                md5 = new Checksum(ChecksumType.MD5);
            break;
        }
    }
    
    public void update(uint8[] data, size_t length) {
        if (xxh3 != null)
            xxh3.update(data[0:length]);
        else
            md5.update((uchar[]) data, length);
    }
    
    // Valid once; the hasher cannot be updated afterwards.
    public string get_string() {
        return (xxh3 != null) ? xxh3.get_hex() : md5.get_string();
    }
}

public string content_hash_file(File file, HashAlgorithm algorithm = HashAlgorithm.MD5) throws Error {
#if BENCHMARK
    var bench_scope = new BenchCounters.Scope.md5(file); bench_scope.start();
#endif
    ContentHasher hasher = new ContentHasher(algorithm);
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

public string content_hash_data(uint8[] data, size_t length,
    HashAlgorithm algorithm = HashAlgorithm.MD5) {
    ContentHasher hasher = new ContentHasher(algorithm);
    hasher.update(data, length);
    
    return hasher.get_string();
}

public string content_hash_bytes(Bytes bytes, HashAlgorithm algorithm = HashAlgorithm.MD5) {
    return content_hash_data(bytes.get_data(), bytes.get_size(), algorithm);
}
