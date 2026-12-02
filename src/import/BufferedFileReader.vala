/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The reader stage of the import (docs/import-pipeline-design.md, P1 and P2): reads a file once, in large
// blocks straight into one buffer, and hashes each block as it arrives. What comes out is a FileFacts
// that holds the whole file, so nothing after this has to read the file again.
//
// The bytes are counted in the ByteBudget before they are read, so that a reader that is ahead of the
// stages after it waits instead of filling the memory with files; a file larger than the whole budget is
// let through alone (ByteBudget does that). The hold goes with the FileFacts.
public class BufferedFileReader {
    // Reads the file at `path`. `budget` can be null (the bytes are then not counted). Throws if the file
    // cannot be read, if it is not the size it had when it was looked at (it changed while it was read),
    // or if the cancellable is cancelled; in every case nothing is left held in the budget.
    //
    // `extra_bytes` are held in the budget with the file, for a file that may be read with it
    // (read_associated()), so that a reader never holds one file and waits for room for the other.
    public static FileFacts read(int64 sequence, string path, bool with_md5, ByteBudget? budget = null,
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
            
            if (read != size)
                throw new IOError.FAILED("%s: %s bytes were read of %s", path, read.to_string(), size.to_string());
        } catch (Error err) {
            if (hold != null)
                hold.release();
            
            throw err;
        }
        
        return new FileFacts(sequence, path, size, (int64) info.st_mtime, builder.get_hashes(),
            new Bytes.take((owned) data), hold);
    }
    
    // The facts of a file whose bytes are in memory already (a download), hashed as read() hashes them; `hold` is
    // what they hold in the budget. An associated file with its bytes goes into `associated`.
    public static FileFacts from_memory(int64 sequence, string path, Bytes contents, bool with_md5,
        BudgetHold? hold, string? associated_path = null, Bytes? associated_contents = null) {
        FileFacts facts = new FileFacts(sequence, path, contents.length, 0, hash(contents, with_md5), contents, hold);
        if (associated_path != null && associated_contents != null)
            facts.associated = new FileFacts(sequence, associated_path, associated_contents.length, 0,
                hash(associated_contents, false), associated_contents);
        
        return facts;
    }
    
    private static ContentHashes hash(Bytes contents, bool with_md5) {
        // the hashes are streamed, so one update over the whole is the same as one for each block
        ContentHashesBuilder builder = new ContentHashesBuilder(with_md5);
        builder.update(contents.get_data(), contents.length);
        
        return builder.get_hashes();
    }
    
    // The size of a regular file, or 0 if it is not one or cannot be looked at
    public static int64 size_of(string path) {
        Posix.Stat info;
        if (Posix.stat(path, out info) != 0 || !Posix.S_ISREG(info.st_mode))
            return 0;
        
        return (int64) info.st_size;
    }
    
    // Reads the file that goes with `facts` (the JPEG of a RAW+JPEG pair) into facts.associated, counted in the
    // hold of `facts` (read() with extra_bytes). A file that cannot be read is left out, with no error; only a
    // cancel throws.
    public static void read_associated(FileFacts facts, string path, Cancellable? cancellable = null) throws Error {
        try {
            int64 size = size_of(path);
            if (size == 0)
                throw new IOError.NOT_FOUND("%s: not a regular file with contents", path);
            
            uint8[] data = new uint8[size];
            ContentHashesBuilder builder = new ContentHashesBuilder(false);
            int64 read = BlockReader.read_file_into(path, data, (block, length) => {
                builder.update(block, length);
            }, cancellable);
            if (read != size)
                throw new IOError.FAILED("%s: %s bytes were read of %s", path, read.to_string(), size.to_string());
            
            facts.associated = new FileFacts(facts.sequence, path, size, 0, builder.get_hashes(),
                new Bytes.take((owned) data));
        } catch (Error err) {
            if (err is IOError.CANCELLED)
                throw err;
            
            debug("Not reading %s with %s: %s", path, facts.path, err.message);
        }
    }
}
