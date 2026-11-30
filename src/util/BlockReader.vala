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
        assert(block_size > 0);

        int fd = Posix.open(path, Posix.O_RDONLY | Posix.O_CLOEXEC);
        if (fd < 0)
            throw make_error(path, Posix.errno);

        // the whole file, read from front to end; an error here only means no read ahead
        Posix.posix_fadvise(fd, 0, 0, Posix.POSIX_FADV_SEQUENTIAL);

        uint8[] buffer = new uint8[block_size];
        int64 total = 0;
        try {
            for (;;) {
                if (cancellable != null)
                    cancellable.set_error_if_cancelled();

                ssize_t count = Posix.read(fd, buffer, block_size);
                if (count < 0) {
                    if (Posix.errno == Posix.EINTR)
                        continue;

                    throw make_error(path, Posix.errno);
                }

                if (count == 0)
                    break;

                total += count;
                func(buffer, (size_t) count);
            }
        } finally {
            Posix.close(fd);
        }

        return total;
    }

    private static Error make_error(string path, int errno_value) {
        Error error = IOError.from_errno(errno_value);

        return new Error.literal(error.domain, error.code, "%s: %s".printf(path, error.message));
    }
}
