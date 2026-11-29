// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

// The hash of "abc" and of nothing are the published MD5 test vectors.
const string HASH_OF_NOTHING = "d41d8cd98f00b204e9800998ecf8427e";
const string HASH_OF_ABC = "900150983cd24fb0d6963f7d28e17f72";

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

void hashes_a_file_larger_than_the_read_buffer() throws Error {
    // 200,000 bytes: three full 64 KB reads and a partial one
    uint8[] data = new uint8[200000];
    for (int i = 0; i < data.length; i++)
        data[i] = (uint8) (i * 31 + (i >> 8));
    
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

void hashing_a_missing_file_fails() {
    try {
        content_hash_file(File.new_for_path("/nonexistent/content-hash-test"));
        assert_not_reached();
    } catch (Error err) {
        assert(err is IOError.NOT_FOUND);
    }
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
    Test.run();
}
