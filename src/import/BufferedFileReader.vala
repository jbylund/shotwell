/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// A file that is not the size it had when the reader looked at it: it changed while it was read. It is a failure of
// the file (ImportResult.convert_error() gives FILE_ERROR), not of the disk.
public errordomain FileReadError {
    CHANGED
}

// The reader stage of the import (docs/import-pipeline-design.md, P1 and P2): reads a file once, in large
// blocks straight into one buffer, and hashes each block as it arrives. What comes out is a FileFacts
// that holds the whole file, so nothing after this has to read the file again.
//
// The bytes are counted in the ByteBudget before they are read, so that a reader that is ahead of the
// stages after it waits instead of filling the memory with files; a file larger than the whole budget is
// let through alone (ByteBudget does that). The hold goes with the FileFacts.
public class BufferedFileReader {
    // Reads the file at `path`. `budget` can be null (the bytes are then not counted). Throws if the file
    // cannot be read, if it changed while it was read (FileReadError.CHANGED), or if the cancellable is
    // cancelled; in every case nothing is left held in the budget.
    //
    // `extra_bytes` are held in the budget with the file, for a file that may be read with it
    // (read_member()), so that a reader never holds one file and waits for room for the other.
    public static FileFacts read(string path, bool with_md5, ByteBudget? budget = null,
        Cancellable? cancellable = null, int64 extra_bytes = 0) throws Error {
        Posix.Stat info;
        if (Posix.stat(path, out info) != 0)
            throw new Error.literal(IOError.quark(), (int) IOError.from_errno(Posix.errno),
                "%s: %s".printf(path, strerror(Posix.errno)));
        
        if (!Posix.S_ISREG(info.st_mode))
            throw new IOError.NOT_REGULAR_FILE("%s: not a regular file", path);
        
        int64 size = (int64) info.st_size;
        
        BudgetHold? hold = null;
        if (budget != null) {
            hold = new BudgetHold(budget, size + extra_bytes);
            if (cancellable != null) {
                if (!hold.acquire(cancellable))
                    throw new IOError.CANCELLED("%s: cancelled while waiting for room", path);
            } else {
                hold.acquire(new Cancellable());
            }
        }
        
        uint8[] data = new uint8[size];
        ContentHashesBuilder builder = new ContentHashesBuilder(with_md5);
        try {
            int64 read = BlockReader.read_file_into(path, data, (block, length) => {
                builder.update(block, length);
            }, cancellable);
            
            check_unchanged(path, size, read);
        } catch (Error err) {
            if (hold != null)
                hold.release();
            
            throw err;
        }
        
        return new FileFacts(size, (int64) info.st_mtime, builder.get_hashes(), new Bytes.take((owned) data), hold);
    }
    
    // Hashes the bytes of facts that were made without hashes (a download's, FileFacts.downloaded()), as read()
    // hashes a file: in memory, or in the file it was written to (FileFacts.downloaded_to())
    public static void hash(FileFacts facts, bool with_md5, Cancellable? cancellable = null) throws Error {
        // the hashes are streamed, so one update over the whole is the same as one for each block
        ContentHashesBuilder builder = new ContentHashesBuilder(with_md5);
        if (facts.contents != null) {
            builder.update(facts.contents.get_data(), facts.contents.length);
        } else {
            string path = facts.copy.get_path();
            check_unchanged(path, facts.size, BlockReader.read_file(path, (block, length) => {
                builder.update(block, length);
            }, cancellable));
        }
        facts.hashes = builder.get_hashes();
    }
    
    // Reads the file at `path` in blocks, without holding it, hashes each block, and writes it to `dest` (an empty
    // file that was claimed for it) if there is one. The facts have no contents: their bytes are in `dest`
    // (FileFacts.copy), or only in the file. Throws as read() throws, and for an error of the write.
    public static FileFacts stream(string path, File? dest, bool with_md5, Cancellable? cancellable = null)
        throws Error {
        Posix.Stat info;
        if (Posix.stat(path, out info) != 0)
            throw BlockReader.make_error(path, Posix.errno);
        if (!Posix.S_ISREG(info.st_mode))
            throw new IOError.NOT_REGULAR_FILE("%s: not a regular file", path);
        
        string? dest_path = (dest != null) ? dest.get_path() : null;
        int fd = -1;
        if (dest_path != null && (fd = Posix.open(dest_path, Posix.O_WRONLY | Posix.O_TRUNC | Posix.O_CLOEXEC)) < 0)
            throw BlockReader.make_error(dest_path, Posix.errno);
        
        ContentHashesBuilder builder = new ContentHashesBuilder(with_md5);
        try {
            int64 read = BlockReader.read_file(path, (block, length) => {
                builder.update(block, length);
                if (fd >= 0)
                    write_all(fd, block, length, dest_path);
            }, cancellable);
            check_unchanged(path, (int64) info.st_size, read);
        } finally {
            if (fd >= 0)
                Posix.close(fd);
        }
        
        FileFacts facts = new FileFacts((int64) info.st_size, (int64) info.st_mtime, builder.get_hashes(), null);
        facts.copy = dest;
        
        return facts;
    }
    
    private static void write_all(int fd, uint8[] block, size_t length, string path) throws Error {
        size_t done = 0;
        while (done < length) {
            ssize_t count = Posix.write(fd, (uint8*) block + done, length - done);
            if (count < 0) {
                if (Posix.errno == Posix.EINTR)
                    continue;
                
                throw BlockReader.make_error(path, Posix.errno);
            }
            done += count;
        }
    }
    
    // Throws FileReadError.CHANGED if the file is not `size` bytes long, as it was when it was looked at before it was
    // read: `read` bytes of it were read (into a buffer of `size` bytes, so a file that grew reads `size`), and it is
    // looked at again
    private static void check_unchanged(string path, int64 size, int64 read) throws FileReadError {
        int64 now = (read == size) ? size_of(path) : read;
        if (read != size || now != size)
            throw new FileReadError.CHANGED("%s: changed while it was read: %s bytes when it was looked at, %s now",
                path, size.to_string(), now.to_string());
    }
    
    // The size of a regular file, or 0 if it is not one or cannot be looked at
    public static int64 size_of(string path) {
        Posix.Stat info;
        if (Posix.stat(path, out info) != 0 || !Posix.S_ISREG(info.st_mode))
            return 0;
        
        return (int64) info.st_size;
    }
    
    // Reads a member of a unit after the first (the JPEG of a RAW+JPEG pair), hashed without MD5, in the hold of the
    // first member (read() with extra_bytes). A file that cannot be read has no facts (null), with no error; only a
    // cancel throws.
    public static FileFacts? read_member(string path, Cancellable? cancellable = null) throws Error {
        try {
            int64 size = size_of(path);
            if (size == 0)
                throw new IOError.NOT_FOUND("%s: not a regular file with contents", path);
            
            uint8[] data = new uint8[size];
            ContentHashesBuilder builder = new ContentHashesBuilder(false);
            int64 read = BlockReader.read_file_into(path, data, (block, length) => {
                builder.update(block, length);
            }, cancellable);
            check_unchanged(path, size, read);
            
            return new FileFacts(size, 0, builder.get_hashes(), new Bytes.take((owned) data));
        } catch (Error err) {
            if (err is IOError.CANCELLED)
                throw err;
            
            debug("Not reading %s with the file it goes with: %s", path, err.message);
            
            return null;
        }
    }
}
