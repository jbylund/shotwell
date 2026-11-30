// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

const size_t SMALL_BLOCK = 4096;

string temp_dir;

uint8[] make_content(size_t size) {
    var content = new uint8[size];
    for (size_t i = 0; i < size; i++)
        content[i] = (uint8) ((i * 31 + 7) % 251);

    return content;
}

string write_file(string name, uint8[] content) throws Error {
    string path = Path.build_filename(temp_dir, name);
    FileUtils.set_data(path, content);

    return path;
}

int open_file_count() {
    int count = 0;
    try {
        var dir = Dir.open("/proc/self/fd");
        while (dir.read_name() != null)
            count++;
    } catch (FileError err) {
        return -1;
    }

    return count;
}

// The file is read once: every byte reaches the function exactly once and in order, in blocks
// that are full except for the last, and the hash of them is the hash of the file.
void check_read(string name, size_t size, size_t block_size) throws Error {
    uint8[] content = make_content(size);
    string path = write_file(name, content);

    var checksum = new Checksum(ChecksumType.MD5);
    int blocks = 0;
    int64 seen = 0;
    bool in_order = true;
    int64 total = BlockReader.read_file(path, (buffer, length) => {
        if (length == 0 || length > block_size)
            in_order = false;
        // every block but the last is full
        if (seen + (int64) length < (int64) size && length != block_size)
            in_order = false;
        for (size_t i = 0; i < length; i += 997) {
            if (buffer[i] != content[seen + i])
                in_order = false;
        }

        checksum.update(buffer, length);
        seen += length;
        blocks++;
    }, null, block_size);

    assert(in_order);
    assert(total == (int64) size);
    assert(seen == (int64) size);
    assert(blocks == (int) ((size + block_size - 1) / block_size));
    assert(checksum.get_string() == Checksum.compute_for_data(ChecksumType.MD5, content));
}

void reads_every_size_once_and_the_hash_is_the_hash_of_the_file() throws Error {
    size_t[] sizes = { 0, 1, SMALL_BLOCK - 1, SMALL_BLOCK, SMALL_BLOCK + 1, 10000,
        3 * SMALL_BLOCK + 17, 8 * SMALL_BLOCK };
    foreach (size_t size in sizes)
        check_read("size-%s".printf(size.to_string()), size, SMALL_BLOCK);
}

void reads_in_blocks_of_a_megabyte_by_default() throws Error {
    size_t size = 2 * BlockReader.BLOCK_SIZE + 512 * 1024;
    uint8[] content = make_content(size);
    string path = write_file("default-block", content);

    var checksum = new Checksum(ChecksumType.MD5);
    var lengths = new Gee.ArrayList<size_t?>();
    int64 total = BlockReader.read_file(path, (buffer, length) => {
        checksum.update(buffer, length);
        lengths.add(length);
    });

    assert(total == (int64) size);
    assert(lengths.size == 3);
    assert(lengths[0] == BlockReader.BLOCK_SIZE);
    assert(lengths[1] == BlockReader.BLOCK_SIZE);
    assert(lengths[2] == 512 * 1024);
    assert(checksum.get_string() == Checksum.compute_for_data(ChecksumType.MD5, content));
}

void an_empty_file_gives_no_call() throws Error {
    string path = write_file("empty", new uint8[0]);

    int calls = 0;
    int64 total = BlockReader.read_file(path, (buffer, length) => { calls++; });
    assert(total == 0);
    assert(calls == 0);
}

void a_missing_file_throws_not_found_with_the_path() throws Error {
    string path = Path.build_filename(temp_dir, "does-not-exist");

    try {
        BlockReader.read_file(path, (buffer, length) => { assert_not_reached(); });
        assert_not_reached();
    } catch (Error err) {
        assert(err.matches(IOError.quark(), IOError.NOT_FOUND));
        assert(path in err.message);
    }
}

void a_directory_throws() throws Error {
    try {
        BlockReader.read_file(temp_dir, (buffer, length) => { assert_not_reached(); });
        assert_not_reached();
    } catch (Error err) {
        assert(err.matches(IOError.quark(), IOError.IS_DIRECTORY));
    }
}

void a_cancellable_that_is_cancelled_stops_the_read() throws Error {
    string path = write_file("cancel", make_content(10 * SMALL_BLOCK));

    var cancellable = new Cancellable();
    int blocks = 0;
    try {
        BlockReader.read_file(path, (buffer, length) => {
            blocks++;
            if (blocks == 2)
                cancellable.cancel();
        }, cancellable, SMALL_BLOCK);
        assert_not_reached();
    } catch (Error err) {
        assert(err.matches(IOError.quark(), IOError.CANCELLED));
    }
    // checked before every block: the block after the cancel is not read
    assert(blocks == 2);

    // already cancelled: nothing is read
    blocks = 0;
    try {
        BlockReader.read_file(path, (buffer, length) => { blocks++; }, cancellable, SMALL_BLOCK);
        assert_not_reached();
    } catch (Error err) {
        assert(err.matches(IOError.quark(), IOError.CANCELLED));
    }
    assert(blocks == 0);
}

void an_error_of_the_function_stops_the_read_and_is_thrown() throws Error {
    string path = write_file("function-error", make_content(10 * SMALL_BLOCK));

    int blocks = 0;
    try {
        BlockReader.read_file(path, (buffer, length) => {
            blocks++;
            if (blocks == 3)
                throw new IOError.NO_SPACE("disk is full");
        }, null, SMALL_BLOCK);
        assert_not_reached();
    } catch (Error err) {
        assert(err.matches(IOError.quark(), IOError.NO_SPACE));
        assert(err.message == "disk is full");
    }
    assert(blocks == 3);
}

void no_file_is_left_open_after_a_read_or_an_error() throws Error {
    string path = write_file("leak", make_content(3 * SMALL_BLOCK));
    int before = open_file_count();
    assert(before > 0);

    for (int i = 0; i < 50; i++) {
        BlockReader.read_file(path, (buffer, length) => {}, null, SMALL_BLOCK);

        try {
            BlockReader.read_file(path, (buffer, length) => {
                throw new IOError.FAILED("stop");
            }, null, SMALL_BLOCK);
        } catch (Error err) {
        }

        var cancellable = new Cancellable();
        cancellable.cancel();
        try {
            BlockReader.read_file(path, (buffer, length) => {}, cancellable, SMALL_BLOCK);
        } catch (Error err) {
        }
    }

    assert(open_file_count() == before);
}

void several_threads_read_the_same_file_at_the_same_time() throws Error {
    size_t size = 5 * BlockReader.BLOCK_SIZE + 123;
    uint8[] content = make_content(size);
    string path = write_file("threads", content);
    string expected = Checksum.compute_for_data(ChecksumType.MD5, content);

    var threads = new Thread<bool>[6];
    for (int t = 0; t < threads.length; t++) {
        threads[t] = new Thread<bool>("reader", () => {
            try {
                var checksum = new Checksum(ChecksumType.MD5);
                int64 total = BlockReader.read_file(path, (buffer, length) => {
                    checksum.update(buffer, length);
                });

                return total == (int64) size && checksum.get_string() == expected;
            } catch (Error err) {
                return false;
            }
        });
    }

    foreach (Thread<bool> thread in threads)
        assert(thread.join());
}

delegate void TestFunc() throws Error;

void run(TestFunc test_func) {
    try {
        test_func();
    } catch (Error err) {
        error("Unexpected error: %s", err.message);
    }
}

int main(string[] args) {
    Test.init(ref args);

    try {
        temp_dir = DirUtils.make_tmp("shotwell-block-reader-XXXXXX");
    } catch (FileError err) {
        error("Unable to make a temporary directory: %s", err.message);
    }

    Test.add_func("/every-size-once", () => { run(reads_every_size_once_and_the_hash_is_the_hash_of_the_file); });
    Test.add_func("/default-block", () => { run(reads_in_blocks_of_a_megabyte_by_default); });
    Test.add_func("/empty", () => { run(an_empty_file_gives_no_call); });
    Test.add_func("/missing", () => { run(a_missing_file_throws_not_found_with_the_path); });
    Test.add_func("/directory", () => { run(a_directory_throws); });
    Test.add_func("/cancel", () => { run(a_cancellable_that_is_cancelled_stops_the_read); });
    Test.add_func("/function-error", () => { run(an_error_of_the_function_stops_the_read_and_is_thrown); });
    Test.add_func("/no-leak", () => { run(no_file_is_left_open_after_a_read_or_an_error); });
    Test.add_func("/threads", () => { run(several_threads_read_the_same_file_at_the_same_time); });

    int result = Test.run();

    try {
        var dir = Dir.open(temp_dir);
        string? name;
        while ((name = dir.read_name()) != null)
            FileUtils.unlink(Path.build_filename(temp_dir, name));
        DirUtils.remove(temp_dir);
    } catch (FileError err) {
    }

    return result;
}
