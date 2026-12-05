/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Reads a file once, from the front to the end, in large blocks, and hands every block to a
// function (C2 of docs/import-performance-plan.md). The function can hash the bytes, write them
// somewhere, or both: whatever needs the contents of the file gets them from this one read,
// instead of every user reading the file again.
//
// The blocks are large (1 MB): with the 64 KB reads that md5_file() and content_hash_file() make,
// a RAW file of 20 MB is 320 read() calls. The file is declared as read sequentially, so the kernel
// reads ahead further. The buffer is allocated once per call and reused, so a call holds one block
// of memory however large the file is. Calls from several threads at the same time are fine: they
// share nothing.
public class BlockReader {
    public const size_t BLOCK_SIZE = 1024 * 1024;

    // Gets the first `length` bytes of `buffer`. The buffer is only valid during the call and is
    // reused for the next block, so the function copies what it keeps. It can throw to stop the
    // read: the error is thrown by read_file().
    public delegate void BlockFunc(uint8[] buffer, size_t length) throws Error;

    // Calls `func` for every block of the file in order and returns the number of bytes read. An
    // empty file gives no call. Throws if the file cannot be opened or read, if the cancellable is
    // cancelled (checked before every block: IOError.CANCELLED), or if `func` throws.
    public static int64 read_file(string path, BlockFunc func, Cancellable? cancellable = null,
        size_t block_size = BLOCK_SIZE) throws Error {
        return read_blocks(path, null, func, cancellable, block_size);
    }

    // The same, but the blocks are read straight into `target`, one after the other, and `func` (if
    // there is one) gets the part of `target` that each block is in, which stays valid: the whole
    // file is in `target` at the end, and no block is copied. Stops at the end of `target`, so a
    // file that is longer than it is not read to its end; the number of bytes read tells.
    public static int64 read_file_into(string path, uint8[] target, BlockFunc? func = null,
        Cancellable? cancellable = null, size_t block_size = BLOCK_SIZE) throws Error {
        return read_blocks(path, target, func, cancellable, block_size);
    }

    private static int64 read_blocks(string path, uint8[]? target, BlockFunc? func,
        Cancellable? cancellable, size_t block_size) throws Error {
        assert(block_size > 0);

        int fd = Posix.open(path, Posix.O_RDONLY | Posix.O_CLOEXEC);
        if (fd < 0)
            throw make_error(path, Posix.errno);

        // the whole file, read from front to end; an error here only means no read ahead
        Posix.posix_fadvise(fd, 0, 0, Posix.POSIX_FADV_SEQUENTIAL);

        // one block that is reused, unless the blocks are read into the target
        uint8[]? buffer = (target == null) ? new uint8[block_size] : null;
        int64 total = 0;
        try {
            for (;;) {
                if (cancellable != null)
                    cancellable.set_error_if_cancelled();

                uint8* destination;
                size_t wanted = block_size;
                if (target != null) {
                    if (total >= target.length)
                        break;

                    destination = (uint8*) target + total;
                    if (wanted > target.length - total)
                        wanted = (size_t) (target.length - total);
                } else {
                    destination = (uint8*) buffer;
                }

                ssize_t count = Posix.read(fd, destination, wanted);
                if (count < 0) {
                    if (Posix.errno == Posix.EINTR)
                        continue;

                    throw make_error(path, Posix.errno);
                }

                if (count == 0)
                    break;

                total += count;
                if (func != null) {
                    unowned uint8[] block = (uint8[]) destination;
                    block.length = (int) count;
                    func(block, (size_t) count);
                }
            }
        } finally {
            Posix.close(fd);
        }

        return total;
    }

    // Writes the `length` bytes of `block` to `fd`, which is the file at `path`
    public static void write_all(int fd, uint8[] block, size_t length, string path) throws Error {
        size_t done = 0;
        while (done < length) {
            ssize_t count = Posix.write(fd, (uint8*) block + done, length - done);
            if (count < 0) {
                if (Posix.errno == Posix.EINTR)
                    continue;

                throw make_write_error(path, Posix.errno);
            }
            done += count;
        }
    }

    // The error of `errno_value` (an IOError), with the path in its message
    public static Error make_error(string path, int errno_value) {
        Error error = IOError.from_errno(errno_value);

        return new Error.literal(error.domain, error.code, "%s: %s".printf(path, error.message));
    }

    // The error of `errno_value` for a write: the FileError that FileUtils.set_contents_full() gives, so that every
    // write of the import fails the same way (a full disk is FileError.NOSPC)
    public static Error make_write_error(string path, int errno_value) {
        return new Error.literal(FileError.quark(), FileUtils.error_from_errno(errno_value),
            "%s: %s".printf(path, strerror(errno_value)));
    }
}
