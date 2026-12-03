/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Moves a file that the import staged to its final name: `basename` in a folder, or, when that name is taken, the
// first of `name_1.ext`, `name_2.ext` and so on that is free (the names generate_unique_file() gives). The name is
// claimed and the file moved in one step, so that nothing is ever renamed over a file that is there:
//
//   LINK          link() to the final name, which fails if it exists, then unlink() of the staged name
//   NO_REPLACE    for a file system without hard links: renameat2(RENAME_NOREPLACE), which fails if it exists
//   CLAIM         for one without either: the name is claimed by creating it empty (as claim_file() does) and the
//                 staged file is renamed over it
//
// The order is tried on each call, from the first that the file system has; tests can start from a later one.
// This file uses nothing of the rest of Shotwell.

[CCode (cname = "shotwell_rename_noreplace")]
private extern int shotwell_rename_noreplace(string from, string to);

public enum ImportNamingWay {
    LINK,
    NO_REPLACE,
    CLAIM
}

namespace ImportNaming {
    // the way to start from (a test sets it), and the way the last move was made (a test checks it)
    public ImportNamingWay first_way = ImportNamingWay.LINK;
    public ImportNamingWay last_way = ImportNamingWay.LINK;

    // Moves `staged` to `basename` in `dir`, or the first free name after it. Returns the final file. `dir` must be
    // on the same file system as `staged`.
    public File move_unique(File staged, File dir, string basename) throws Error {
        string name, ext;
        split_basename(basename, out name, out ext);

        ImportNamingWay way = first_way;
        for (int ctr = 0; ctr < int.MAX; ctr++) {
            string candidate_name = (ctr == 0) ? basename
                : (ext != null) ? "%s_%d.%s".printf(name, ctr, ext) : "%s_%d".printf(name, ctr);
            File candidate = dir.get_child(candidate_name);
            for (;;) {
                int result = try_way(way, staged, candidate);
                if (result == 0) {
                    last_way = way;

                    return candidate;
                }
                if (result == Posix.EEXIST)
                    break;

                // this file system cannot do it this way: the next way, for the same name
                if (way != ImportNamingWay.CLAIM && is_unsupported(result)) {
                    way = (way == ImportNamingWay.LINK) ? ImportNamingWay.NO_REPLACE : ImportNamingWay.CLAIM;

                    continue;
                }

                throw new FileError.FAILED("Unable to move %s to %s: %s", staged.get_path(), candidate.get_path(),
                    strerror(result));
            }
        }

        throw new FileError.FAILED("Unable to find a free name for %s in %s", basename, dir.get_path());
    }

    // 0, or the errno of the failure
    private int try_way(ImportNamingWay way, File staged, File candidate) {
        switch (way) {
            case ImportNamingWay.LINK:
                if (Posix.link(staged.get_path(), candidate.get_path()) != 0)
                    return Posix.errno;
                if (Posix.unlink(staged.get_path()) != 0)
                    warning("Unable to remove the staged %s: %s", staged.get_path(), strerror(Posix.errno));

                return 0;

            case ImportNamingWay.NO_REPLACE:
                return (shotwell_rename_noreplace(staged.get_path(), candidate.get_path()) == 0) ? 0 : Posix.errno;

            default:
                int fd = Posix.open(candidate.get_path(), Posix.O_CREAT | Posix.O_EXCL | Posix.O_WRONLY, 0644);
                if (fd < 0)
                    return Posix.errno;
                Posix.close(fd);

                return (FileUtils.rename(staged.get_path(), candidate.get_path()) == 0) ? 0 : Posix.errno;
        }
    }

    // the errors of a file system that does not have this way of moving a file
    private bool is_unsupported(int error) {
        return error == Posix.EPERM || error == Posix.ENOTSUP || error == Posix.EOPNOTSUPP || error == Posix.ENOSYS
            || error == Posix.EINVAL;
    }

    // "name.ext" into "name" and "ext" (null if there is none), as disassemble_filename() does it
    private void split_basename(string basename, out string name, out string? ext) {
        int offset = basename.last_index_of_char('.');
        if (offset <= 0) {
            name = basename;
            ext = null;
        } else {
            name = basename.substring(0, offset);
            ext = basename.substring(offset + 1);
        }
    }
}
