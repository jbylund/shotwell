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
    public static FileFacts read(int64 sequence, string path, bool with_md5, ByteBudget? budget = null,
        Cancellable? cancellable = null) throws Error {
        Posix.Stat info;
        if (Posix.stat(path, out info) != 0)
            throw new Error.literal(IOError.quark(), (int) IOError.from_errno(Posix.errno),
                "%s: %s".printf(path, strerror(Posix.errno)));
        
        if (!Posix.S_ISREG(info.st_mode))
            throw new IOError.NOT_REGULAR_FILE("%s: not a regular file", path);
        
        int64 size = (int64) info.st_size;
        
        BudgetHold? hold = null;
        if (budget != null) {
            hold = new BudgetHold(budget, size);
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
}
