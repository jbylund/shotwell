// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

// The hash of "abc" and of nothing are the published MD5 test vectors.
const string HASH_OF_NOTHING = "d41d8cd98f00b204e9800998ecf8427e";
const string HASH_OF_ABC = "900150983cd24fb0d6963f7d28e17f72";

// Made with xxhsum 0.8.4 ("xxhsum -H2"), not with this code: the empty input, "abc", and the
// 200,000-byte pattern that pattern() makes.
const string XXH3_OF_NOTHING = "99aa06d3014798d86001c324468d497f";
const string XXH3_OF_ABC = "06b05ab6733a618578af5f94892f3950";
const string XXH3_OF_PATTERN = "7f2d18d9763912c0a33e3a3486b3aa1e";

uint8[] bytes_of(string text) {
    uint8[] data = new uint8[text.length];
    for (int i = 0; i < text.length; i++)
        data[i] = (uint8) text[i];
    
    return data;
}

void hashes_known_values() {
    assert(content_hash_data(bytes_of(""), 0) == HASH_OF_NOTHING);
    assert(content_hash_data(bytes_of("abc"), 3) == HASH_OF_ABC);
    assert(content_hash_bytes(new Bytes(bytes_of("abc"))) == HASH_OF_ABC);
}

void hashes_a_prefix_of_the_data() {
    assert(content_hash_data(bytes_of("abcdef"), 3) == HASH_OF_ABC);
}

void hashes_in_pieces_like_in_one_piece() {
    var hasher = new ContentHasher();
    hasher.update(bytes_of("a"), 1);
    hasher.update(bytes_of("bc"), 2);
    assert(hasher.get_string() == HASH_OF_ABC);
}

// 200,000 bytes: three full 64 KB reads and a partial one
uint8[] pattern() {
    uint8[] data = new uint8[200000];
    for (int i = 0; i < data.length; i++)
        data[i] = (uint8) (i * 31 + (i >> 8));
    
    return data;
}

void hashes_a_file_larger_than_the_read_buffer() throws Error {
    uint8[] data = pattern();
    
    FileIOStream ios;
    File file = File.new_tmp("content-hash-XXXXXX", out ios);
    size_t written;
    ios.output_stream.write_all(data, out written, null);
    ios.close();
    assert(written == data.length);
    
    string from_file = content_hash_file(file);
    file.delete();
    
    assert(from_file == content_hash_data(data, data.length));
}

void xxh3_matches_the_reference_values() {
    assert(content_hash_data(bytes_of(""), 0, HashAlgorithm.XXH3_128) == XXH3_OF_NOTHING);
    assert(content_hash_data(bytes_of("abc"), 3, HashAlgorithm.XXH3_128) == XXH3_OF_ABC);
    assert(content_hash_bytes(new Bytes(bytes_of("abc")), HashAlgorithm.XXH3_128) == XXH3_OF_ABC);
    assert(content_hash_data(bytes_of("abcdef"), 3, HashAlgorithm.XXH3_128) == XXH3_OF_ABC);
    
    uint8[] data = pattern();
    assert(content_hash_data(data, data.length, HashAlgorithm.XXH3_128) == XXH3_OF_PATTERN);
}

void xxh3_in_pieces_is_the_same_as_in_one_piece() {
    uint8[] data = pattern();
    
    // pieces of 1 byte, 7 bytes, then 4093 bytes at a time, across the internal block sizes
    var hasher = new ContentHasher(HashAlgorithm.XXH3_128);
    hasher.update(data[0:1], 1);
    hasher.update(data[1:8], 7);
    for (int offset = 8; offset < data.length; offset += 4093) {
        int length = int.min(4093, data.length - offset);
        hasher.update(data[offset:offset + length], length);
    }
    
    assert(hasher.get_string() == XXH3_OF_PATTERN);
}

void xxh3_of_a_file_is_the_same_as_of_its_bytes() throws Error {
    uint8[] data = pattern();
    
    FileIOStream ios;
    File file = File.new_tmp("content-hash-XXXXXX", out ios);
    size_t written;
    ios.output_stream.write_all(data, out written, null);
    ios.close();
    
    string from_file = content_hash_file(file, HashAlgorithm.XXH3_128);
    file.delete();
    
    assert(from_file == XXH3_OF_PATTERN);
}

void the_default_algorithm_is_md5() {
    assert(content_hash_data(bytes_of("abc"), 3) == HASH_OF_ABC);
    assert(content_hash_data(bytes_of("abc"), 3, HashAlgorithm.MD5) == HASH_OF_ABC);
    assert(HASH_OF_ABC != XXH3_OF_ABC);
}

void hashing_a_missing_file_fails() {
    try {
        content_hash_file(File.new_for_path("/nonexistent/content-hash-test"));
        assert_not_reached();
    } catch (Error err) {
        assert(err is IOError.NOT_FOUND);
    }
}

void hashes_in_one_pass_are_the_two_hashes() {
    uint8[] data = pattern();
    
    ContentHashes both = content_hashes_data(data, data.length, true);
    assert(both.xxh3 == XXH3_OF_PATTERN);
    assert(both.md5 == content_hash_data(data, data.length));
    
    ContentHashes only_xxh3 = content_hashes_data(data, data.length, false);
    assert(only_xxh3.xxh3 == XXH3_OF_PATTERN);
    assert(only_xxh3.md5 == null);
    
    assert(content_hashes_bytes(new Bytes(bytes_of("abc")), true).md5 == HASH_OF_ABC);
}

void hashes_in_one_pass_of_a_file() throws Error {
    uint8[] data = pattern();
    
    FileIOStream ios;
    File file = File.new_tmp("content-hash-XXXXXX", out ios);
    size_t written;
    ios.output_stream.write_all(data, out written, null);
    ios.close();
    
    ContentHashes both = content_hashes_file(file, true);
    ContentHashes only_xxh3 = content_hashes_file(file, false);
    file.delete();
    
    assert(both.xxh3 == XXH3_OF_PATTERN && only_xxh3.xxh3 == XXH3_OF_PATTERN);
    assert(both.md5 == content_hash_data(data, data.length));
    assert(only_xxh3.md5 == null);
}

void hashes_match_by_the_algorithm_they_share() {
    var a = new ContentHashes("x1", "m1");
    
    // same XXH3 matches, even if the MD5 of one is not known
    assert(a.matches(new ContentHashes("x1", null)));
    assert(!a.matches(new ContentHashes("x2", "m1")));
    
    // no XXH3 on one side: the MD5 decides
    assert(a.matches(new ContentHashes(null, "m1")));
    assert(!a.matches(new ContentHashes(null, "m2")));
    
    // nothing in common cannot be compared, so it is no match
    assert(!new ContentHashes("x1", null).matches(new ContentHashes(null, "m1")));
    assert(!a.matches(null));
    assert(!new ContentHashes(null, null).matches(new ContentHashes(null, null)));
    
    // same_as(): two empty hashes are the same
    assert(new ContentHashes(null, null).same_as(new ContentHashes("", "")));
    assert(new ContentHashes(null, null).same_as(null));
    assert(!a.same_as(new ContentHashes(null, null)));
    assert(a.same_as(new ContentHashes("x1", null)));
}

void main(string[] args) {
    Test.init(ref args);
    Test.add_func("/content-hash/known-values", hashes_known_values);
    Test.add_func("/content-hash/prefix", hashes_a_prefix_of_the_data);
    Test.add_func("/content-hash/pieces", hashes_in_pieces_like_in_one_piece);
    Test.add_func("/content-hash/file", () => {
        try {
            hashes_a_file_larger_than_the_read_buffer();
        } catch (Error err) {
            error("%s", err.message);
        }
    });
    Test.add_func("/content-hash/missing-file", hashing_a_missing_file_fails);
    Test.add_func("/content-hash/xxh3/reference-values", xxh3_matches_the_reference_values);
    Test.add_func("/content-hash/xxh3/pieces", xxh3_in_pieces_is_the_same_as_in_one_piece);
    Test.add_func("/content-hash/xxh3/file", () => {
        try {
            xxh3_of_a_file_is_the_same_as_of_its_bytes();
        } catch (Error err) {
            error("%s", err.message);
        }
    });
    Test.add_func("/content-hash/default-algorithm", the_default_algorithm_is_md5);
    Test.add_func("/content-hash/one-pass", hashes_in_one_pass_are_the_two_hashes);
    Test.add_func("/content-hash/one-pass-file", () => {
        try {
            hashes_in_one_pass_of_a_file();
        } catch (Error err) {
            error("%s", err.message);
        }
    });
    Test.add_func("/content-hash/matching", hashes_match_by_the_algorithm_they_share);
    Test.run();
}
