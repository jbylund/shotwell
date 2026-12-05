// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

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

string hash_of(uint8[] content) {
    ContentHashesBuilder builder = new ContentHashesBuilder(false);
    builder.update(content, content.length);

    return builder.get_hashes().xxh3;
}

// the file is read once, whole: the bytes, the size, the hash of the bytes, and what the budget holds
void check_read(string name, size_t size) throws Error {
    uint8[] content = make_content(size);
    string path = write_file(name, content);
    ByteBudget budget = new ByteBudget(1 << 30);

    FileFacts facts = BufferedFileReader.read(path, false, budget);

    assert(facts.size == (int64) size);
    assert(facts.contents.get_size() == size);
    assert(Memory.cmp(facts.contents.get_data(), content, size) == 0 || size == 0);
    assert(facts.hashes.xxh3 == hash_of(content));
    assert(budget.get_held() == (int64) size);
    assert(facts.mtime > 0);

    facts.release();
    assert(facts.contents == null);
    assert(budget.get_held() == 0);

    // releasing twice does not give back twice
    facts.release();
    assert(budget.get_held() == 0);
}

void reads_files_of_every_size_around_a_block() throws Error {
    size_t block = BlockReader.BLOCK_SIZE;
    size_t[] sizes = { 0, 1, 4095, 4096, block - 1, block, block + 1, 3 * block + 7 };
    foreach (size_t size in sizes)
        check_read("size-%zu".printf(size), size);
}

void the_md5_is_made_when_asked() throws Error {
    string path = write_file("md5", make_content(100000));
    FileFacts without = BufferedFileReader.read(path, false);
    FileFacts with = BufferedFileReader.read(path, true);

    assert(without.hashes.md5 == null);
    assert(with.hashes.md5 != null);
    assert(with.hashes.xxh3 == without.hashes.xxh3);
}

void a_file_that_cannot_be_read_holds_nothing() throws Error {
    ByteBudget budget = new ByteBudget(1 << 30);

    try {
        BufferedFileReader.read(Path.build_filename(temp_dir, "does-not-exist"), false, budget);
        assert_not_reached();
    } catch (Error err) {
        assert(err is IOError);
    }

    try {
        BufferedFileReader.read(temp_dir, false, budget);
        assert_not_reached();
    } catch (Error err) {
        assert(err is IOError.NOT_REGULAR_FILE);
    }

    assert(budget.get_held() == 0);
}

void a_cancelled_read_holds_nothing() throws Error {
    string path = write_file("cancelled", make_content(3 * BlockReader.BLOCK_SIZE));
    ByteBudget budget = new ByteBudget(1 << 30);
    Cancellable cancellable = new Cancellable();
    cancellable.cancel();

    try {
        BufferedFileReader.read(path, false, budget, cancellable);
        assert_not_reached();
    } catch (Error err) {
        assert(err is IOError.CANCELLED);
    }

    assert(budget.get_held() == 0);
}

// a reader that is ahead of what is done with the files waits for room, and goes on when a file is released
void waits_for_room_in_the_budget() throws Error {
    string path = write_file("waits", make_content(1000));
    ByteBudget budget = new ByteBudget(1500);
    FileFacts first = BufferedFileReader.read(path, false, budget);
    assert(budget.get_held() == 1000);

    bool second_done = false;
    Thread<bool> reader = new Thread<bool>("second", () => {
        try {
            FileFacts second = BufferedFileReader.read(path, false, budget);
            AtomicInt.set(ref second_done_flag, 1);
            second.release();
        } catch (Error err) {
            assert_not_reached();
        }
        return true;
    });

    Thread.usleep(300000);
    assert(AtomicInt.get(ref second_done_flag) == 0);
    first.release();
    reader.join();
    assert(AtomicInt.get(ref second_done_flag) == 1);
    assert(budget.get_held() == 0);
}

int second_done_flag = 0;

// A file that changes after the reader has looked at it (here: while the reader waits for room in the budget) is a
// failure of that file (FILE_ERROR), not a failure of the disk, which would stop the import; and nothing is left
// held in the budget. `new_size` is the size the file has when it is read.
void check_changed_while_waiting(string name, size_t new_size) throws Error {
    string other = write_file(name + "-first", make_content(1000));
    string path = write_file(name, make_content(1000));
    ByteBudget budget = new ByteBudget(1500);
    FileFacts first = BufferedFileReader.read(other, false, budget);

    Error? failure = null;
    Thread<bool> reader = new Thread<bool>(name, () => {
        try {
            FileFacts facts = BufferedFileReader.read(path, false, budget);
            facts.release();
        } catch (Error err) {
            failure = err;
        }
        return true;
    });

    // the reader has looked at the file, and waits for room
    Thread.usleep(300000);
    FileUtils.set_data(path, make_content(new_size));
    first.release();
    reader.join();

    if (failure == null)
        error("%s: a file of 1000 bytes that is %s bytes when it is read was read", name, new_size.to_string());
    ImportResult result = ImportResult.convert_error(failure, ImportResult.FILE_ERROR);
    if (result != ImportResult.FILE_ERROR)
        error("%s: %s is %s, not FILE_ERROR", name, failure.message, result.to_string());
    assert(budget.get_held() == 0);
}

void a_file_that_shrinks_is_a_failure_of_the_file() throws Error {
    check_changed_while_waiting("shrinks", 400);
}

void a_file_that_grows_is_a_failure_of_the_file() throws Error {
    check_changed_while_waiting("grows", 1400);
}


// a file streamed into a claimed file: the same size, mtime and hashes as a read, no contents and nothing held,
// and the copy has the bytes
void a_streamed_file_is_hashed_as_a_read_and_copied() throws Error {
    size_t block = BlockReader.BLOCK_SIZE;
    size_t[] sizes = { 1, block, 3 * block + 7 };
    foreach (size_t size in sizes) {
        uint8[] content = make_content(size);
        string path = write_file("stream-%zu".printf(size), content);
        File dest = File.new_for_path(Path.build_filename(temp_dir, "stream-copy-%zu".printf(size)));
        FileUtils.set_data(dest.get_path(), "claimed".data);
        
        FileFacts read = BufferedFileReader.read(path, true);
        FileFacts streamed = BufferedFileReader.stream(path, dest, true);
        assert(streamed.size == read.size && streamed.mtime == read.mtime);
        assert(streamed.hashes.xxh3 == read.hashes.xxh3 && streamed.hashes.md5 == read.hashes.md5);
        assert(streamed.contents == null && streamed.hold == null && streamed.copy == dest);
        uint8[] copied;
        FileUtils.get_data(dest.get_path(), out copied);
        assert(copied.length == size && Memory.cmp(copied, content, size) == 0);
        
        FileFacts hashed_only = BufferedFileReader.stream(path, null, false);
        assert(hashed_only.copy == null && hashed_only.hashes.xxh3 == read.hashes.xxh3);
        
        // a download that was written to its file is hashed from it
        FileFacts downloaded = new FileFacts.downloaded_to(dest, null);
        BufferedFileReader.hash(downloaded, false);
        assert(downloaded.size == (int64) size && downloaded.hashes.xxh3 == read.hashes.xxh3);
    }
}

// the names claimed for a unit go with its facts: release() deletes them unless the write took them
void a_claim_that_is_not_taken_is_undone() throws Error {
    File kept = File.new_for_path(write_file("claim-kept", make_content(10)));
    File dropped = File.new_for_path(write_file("claim-dropped", make_content(10)));
    
    var taken_record = new ImportMadeFiles();
    taken_record.record(kept);
    FileFacts taken = new FileFacts(10, 0, null, null);
    taken.set_claim({ kept }, taken_record);
    File[]? names;
    assert(taken.take_claim(out names) == taken_record && names.length == 1);
    taken.release();
    assert(kept.query_exists(null));
    
    var dropped_record = new ImportMadeFiles();
    dropped_record.record(dropped);
    FileFacts dropped_facts = new FileFacts(10, 0, null, null);
    dropped_facts.set_claim({ dropped }, dropped_record);
    dropped_facts.release();
    assert(!dropped.query_exists(null));
    dropped_facts.release();
}

// a write to /dev/full fails with ENOSPC: the import's writes give it as a full disk
void a_write_that_finds_the_disk_full_is_disk_full() throws Error {
    int fd = Posix.open("/dev/full", Posix.O_WRONLY | Posix.O_CLOEXEC);
    assert(fd >= 0);
    uint8[] block = new uint8[16];
    try {
        BlockReader.write_all(fd, block, block.length, "/dev/full");
        assert_not_reached();
    } catch (Error err) {
        assert(err is FileError.NOSPC);
        assert(ImportResult.convert_error(err, ImportResult.FILE_ERROR) == ImportResult.DISK_FULL);
    } finally {
        Posix.close(fd);
    }
}

void main(string[] args) {
    Test.init(ref args);
    try {
        temp_dir = DirUtils.make_tmp("shotwell-buffered-reader-XXXXXX");
    } catch (Error err) {
        error("%s", err.message);
    }

    Test.add_func("/buffered-file-reader/stream", () => { try { a_streamed_file_is_hashed_as_a_read_and_copied(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/buffered-file-reader/disk-full", () => { try { a_write_that_finds_the_disk_full_is_disk_full(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/buffered-file-reader/claim", () => { try { a_claim_that_is_not_taken_is_undone(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/buffered-file-reader/sizes", () => { try { reads_files_of_every_size_around_a_block(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/buffered-file-reader/md5", () => { try { the_md5_is_made_when_asked(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/buffered-file-reader/errors", () => { try { a_file_that_cannot_be_read_holds_nothing(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/buffered-file-reader/cancelled", () => { try { a_cancelled_read_holds_nothing(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/buffered-file-reader/budget", () => { try { waits_for_room_in_the_budget(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/buffered-file-reader/shrinks", () => { try { a_file_that_shrinks_is_a_failure_of_the_file(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/buffered-file-reader/grows", () => { try { a_file_that_grows_is_a_failure_of_the_file(); } catch (Error err) { error("%s", err.message); } });
    int result = Test.run();

    try {
        Dir dir = Dir.open(temp_dir);
        string? name;
        while ((name = dir.read_name()) != null)
            FileUtils.remove(Path.build_filename(temp_dir, name));
        DirUtils.remove(temp_dir);
    } catch (Error err) {
        warning("%s", err.message);
    }
    Posix.exit(result);
}
