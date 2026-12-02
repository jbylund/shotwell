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

// The hashes of one file, thumbnail or preview. A hash that is stored now is XXH3. MD5 is only
// there when a row of the library that has no XXH3 yet could be the same content (see
// LegacyHashes), because such a row can only be matched by its MD5.
public class ContentHashes {
    public string? xxh3;
    public string? md5;
    
    public ContentHashes(string? xxh3, string? md5) {
        this.xxh3 = (xxh3 == null || xxh3 == "") ? null : xxh3;
        this.md5 = (md5 == null || md5 == "") ? null : md5;
    }
    
    public bool is_empty() {
        return xxh3 == null && md5 == null;
    }
    
    // True if both are the hash of the same content. Hashes made with different algorithms
    // cannot be compared, so that is not a match; neither is a missing hash.
    public bool matches(ContentHashes? other) {
        if (other == null)
            return false;
        
        if (xxh3 != null && other.xxh3 != null)
            return xxh3 == other.xxh3;
        
        if (md5 != null && other.md5 != null)
            return md5 == other.md5;
        
        return false;
    }
    
    // The same as matches(), except that two empty hashes are the same too
    public bool same_as(ContentHashes? other) {
        if (other == null)
            return is_empty();
        
        return (is_empty() && other.is_empty()) || matches(other);
    }
    
    public string to_string() {
        return "xxh3=%s md5=%s".printf(xxh3 ?? "-", md5 ?? "-");
    }
}

// Hashes the data in one pass: XXH3, and the MD5 as well when with_md5 is set.
public class ContentHashesBuilder {
    private ContentHasher xxh3 = new ContentHasher(HashAlgorithm.XXH3_128);
    private ContentHasher? md5 = null;
    
    public ContentHashesBuilder(bool with_md5) {
        if (with_md5)
            md5 = new ContentHasher(HashAlgorithm.MD5);
    }
    
    public void update(uint8[] data, size_t length) {
        xxh3.update(data, length);
        if (md5 != null)
            md5.update(data, length);
    }
    
    // Valid once
    public ContentHashes get_hashes() {
        return new ContentHashes(xxh3.get_string(), (md5 != null) ? md5.get_string() : null);
    }
}

public ContentHashes content_hashes_file(File file, bool with_md5) throws Error {
#if BENCHMARK
    var bench_scope = new BenchCounters.Scope.md5(file); bench_scope.start();
#endif
    ContentHashesBuilder builder = new ContentHashesBuilder(with_md5);
    uint8[] buffer = new uint8[64 * 1024];
    
    FileInputStream fins = file.read(null);
    for (;;) {
        size_t bytes_read = fins.read(buffer, null);
        if (bytes_read <= 0)
            break;
        
        builder.update(buffer, bytes_read);
    }
    
    try {
        fins.close(null);
    } catch (Error err) {
        warning("Unable to close the input stream of %s after hashing it: %s", file.get_path(),
            err.message);
    }
    
    return builder.get_hashes();
}

public ContentHashes content_hashes_data(uint8[] data, size_t length, bool with_md5) {
    ContentHashesBuilder builder = new ContentHashesBuilder(with_md5);
    builder.update(data, length);
    
    return builder.get_hashes();
}

public ContentHashes content_hashes_bytes(Bytes bytes, bool with_md5) {
    return content_hashes_data(bytes.get_data(), bytes.get_size(), with_md5);
}
