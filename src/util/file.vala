/* SPDX-FileCopyrightText: 2016 Software Freedom Conservancy Inc.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Returns true if the file is claimed, false if it exists, and throws an Error otherwise.  The file
// will be created when the function exits and should be overwritten.  Note that the file is not
// held open; claiming a file is merely based on its existence.
//
// This function is thread-safe.
public bool claim_file(File file) throws Error {
    try {
        file.create(FileCreateFlags.NONE, null);
        
        // created; success
        return true;
    } catch (Error err) {
        // check for file-exists error
        if (!(err is IOError.EXISTS)) {
            warning("claim_file %s: %s", file.get_path(), err.message);
            
            throw err;
        }
        
        return false;
    }
}

// This function "claims" a file on the filesystem in the directory specified with a basename the
// same or similar as what has been requested (adds numerals to the end of the name until a unique
// one has been found).  The file may exist when this function returns, and it should be
// overwritten.  It does *not* attempt to create the parent directory, however.
// The used parameter allows you to pass in a collection of names which should be deemed to be
// already claimed but which may not yet exist in the file system.
//
// This function is thread-safe.
// Told of a name that is free, before the file is made under it (the import's journal: a process that is killed
// after the file is made has the name in its journal)
public delegate void ClaimFunc(File file);

// The claims that tell of their names, made one at a time, so that a name that one of them was told is free is not
// claimed by another in between
private Mutex told_claims_mutex;

// With `before_claim`, a name that exists already is passed over, and a name that is free is told to it before the
// file is made. A name that another process makes in between is not claimed, though `before_claim` was told of it.
private bool claim_telling(File file, ClaimFunc? before_claim) throws Error {
    if (before_claim == null)
        return claim_file(file);

    told_claims_mutex.lock();
    try {
        return claim_told(file, before_claim);
    } finally {
        told_claims_mutex.unlock();
    }
}

// claim_telling(), with told_claims_mutex held
private bool claim_told(File file, ClaimFunc before_claim) throws Error {
    if (file.query_exists(null))
        return false;
    before_claim(file);

    return claim_file(file);
}

public File? generate_unique_file(File dir, string basename, out bool collision, Gee.Collection<string>? used = null,
    ClaimFunc? before_claim = null) throws Error {
    // create the file to atomically "claim" it
    File file = dir.get_child(basename);
    if (claim_telling(file, before_claim)) {
        collision = false;
        
        return file;
    }
    
    // file exists, note collision and keep searching
    collision = true;
    
    string name, ext;
    disassemble_filename(basename, out name, out ext);
    
    // generate a unique filename
    for (int ctr = 1; ctr < int.MAX; ctr++) {
        string new_name = (ext != null) ? "%s_%d.%s".printf(name, ctr, ext) : "%s_%d".printf(name, ctr);
        if (used != null && used.contains(new_name)) {
            continue;
        }
        file = dir.get_child(new_name);
        if (claim_telling(file, before_claim))
            return file;
    }
    
    warning("generate_unique_filename %s for %s: unable to claim file", dir.get_path(), basename);
    
    return null;
}

// Claims the names of a unit of files in `dir` together: `stem` with each of `extensions` (null: no extension). A
// stem is free only if every name of it is free; a stem with a name taken is passed over, and the next stem is
// tried, numbered as generate_unique_file() numbers a name (STEM_1, STEM_2, ...). With `before_claim`, the names of a
// stem are looked at and claimed under one lock, and each is told to it before it is claimed: only a name that
// another process makes in between can be told and then given back. Returns the files in the order of
// `extensions`, or null if no stem could be claimed.
public File[]? generate_unique_unit(File dir, string stem, string?[] extensions, ClaimFunc? before_claim = null)
    throws Error {
    for (int ctr = 0; ctr < int.MAX; ctr++) {
        string unit_stem = (ctr == 0) ? stem : "%s_%d".printf(stem, ctr);
        File[] names = {};
        foreach (string? ext in extensions)
            names += dir.get_child((ext != null) ? "%s.%s".printf(unit_stem, ext) : unit_stem);

        File[]? claimed = null;
        if (before_claim != null)
            told_claims_mutex.lock();
        try {
            claimed = claim_unit(names, before_claim);
        } finally {
            if (before_claim != null)
                told_claims_mutex.unlock();
        }
        if (claimed != null)
            return claimed;
    }
    
    warning("generate_unique_unit %s for %s: unable to claim the files", dir.get_path(), stem);
    
    return null;
}

// The names of one stem, all of them or none: null if one is taken, or is made by another process before it is
// claimed (the names claimed then are given back). With `before_claim`, told_claims_mutex is held.
private File[]? claim_unit(File[] names, ClaimFunc? before_claim) throws Error {
    foreach (File name in names) {
        if (name.query_exists(null))
            return null;
    }

    File[] claimed = {};
    foreach (File name in names) {
        bool got = (before_claim != null) ? claim_told(name, before_claim) : claim_file(name);
        if (!got) {
            foreach (File file in claimed)
                file.delete(null);

            return null;
        }
        claimed += name;
    }

    return claimed;
}

public void disassemble_filename(string basename, out string name, out string ext) {
    long offset = find_last_offset(basename, '.');
    if (offset <= 0) {
        name = basename;
        ext = null;
    } else {
        name = basename.substring(0, offset);
        ext = basename.substring(offset + 1, -1);
    }
}

// This function is thread-safe.
public uint64 query_total_file_size(File file_or_dir, Cancellable? cancellable = null) throws Error {
    FileType type = file_or_dir.query_file_type(FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
    if (type == FileType.REGULAR) {
        FileInfo info = null;
        try {
            info = file_or_dir.query_info(FileAttribute.STANDARD_SIZE, 
                FileQueryInfoFlags.NOFOLLOW_SYMLINKS, cancellable);
        } catch (Error err) {
            if (err is IOError.CANCELLED)
                throw err;
            
            debug("Unable to query filesize for %s: %s", file_or_dir.get_path(), err.message);

            return 0;
        }
        
        return info.get_size();
    } else if (type != FileType.DIRECTORY) {
        return 0;
    }
        
    FileEnumerator enumerator;
    try {
        enumerator = file_or_dir.enumerate_children(FileAttribute.STANDARD_NAME,
            FileQueryInfoFlags.NOFOLLOW_SYMLINKS, cancellable);
        if (enumerator == null)
            return 0;
    } catch (Error err) {
        // Don't treat a permissions failure as a hard failure, just skip the directory
        if (err is FileError.PERM || err is IOError.PERMISSION_DENIED)
            return 0;
        
        throw err;
    }
    
    uint64 total_bytes = 0;
        
    FileInfo info = null;
    while ((info = enumerator.next_file(cancellable)) != null)
        total_bytes += query_total_file_size(file_or_dir.get_child(info.get_name()), cancellable);
    
    return total_bytes;
}

// Does not currently recurse.  Could be modified to do so.  Does not error out on first file that
// does not delete, but logs a warning and continues.
// Note: if supplying a progress monitor, a file count is also required.  The count_files_in_directory()
// function below should do the trick.
public void delete_all_files(File dir, Gee.Set<string>? exceptions = null, ProgressMonitor? monitor = null, 
    uint64 file_count = 0, Cancellable? cancellable = null) throws Error {
    FileType type = dir.query_file_type(FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
    if (type != FileType.DIRECTORY)
        throw new IOError.NOT_DIRECTORY("%s is not a directory".printf(dir.get_path()));
    
    FileEnumerator enumerator = dir.enumerate_children("standard::name,standard::type",
        FileQueryInfoFlags.NOFOLLOW_SYMLINKS, cancellable);
    FileInfo info = null;
    uint64 i = 0;
    while ((info = enumerator.next_file(cancellable)) != null) {
        if (info.get_file_type() != FileType.REGULAR)
            continue;
        
        if (exceptions != null && exceptions.contains(info.get_name()))
            continue;
        
        File file = dir.get_child(info.get_name());
        try {
            file.delete(cancellable);
        } catch (Error err) {
            warning("Unable to delete file %s: %s", file.get_path(), err.message);
        }
        
        if (monitor != null && file_count > 0)
            monitor(file_count, ++i);
    }
}

public DateTime query_file_modified(File file) throws Error {
    FileInfo info = file.query_info(FileAttribute.TIME_MODIFIED, FileQueryInfoFlags.NOFOLLOW_SYMLINKS, 
        null);
    
    return coarsify_date_time(info.get_modification_date_time());
}

public bool query_is_directory(File file) {
    return file.query_file_type(FileQueryInfoFlags.NONE, null) == FileType.DIRECTORY;
}

public bool query_is_directory_empty(File dir) throws Error {
    if (dir.query_file_type(FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null) != FileType.DIRECTORY)
        return false;
    
    FileEnumerator enumerator = dir.enumerate_children("standard::name",
        FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
    if (enumerator == null)
        return false;
    
    return enumerator.next_file(null) == null;
}

public string get_display_pathname(File file) {
    // attempt to replace home path with tilde in a user-pleasable way
    string path = file.get_parse_name();
    string home = Environment.get_home_dir();

    if (path == home)
        return "~";
    
    if (path.has_prefix(home))
        return "~%s".printf(path.substring(home.length));

    return path;
}

public string strip_pretty_path(string path) {
    if (!path.has_prefix("~"))
        return path;
    
    return Environment.get_home_dir() + path.substring(1);
}

public string? get_file_info_id(FileInfo info) {
    return info.get_attribute_string(FileAttribute.ID_FILE);
}

// Returns the number of files (and/or directories) within a directory.
public uint64 count_files_in_directory(File dir) throws GLib.Error {
    if (!query_is_directory(dir))
        return 0;
    
    uint64 count = 0;
    FileEnumerator enumerator = dir.enumerate_children("standard::*",
        FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
    
    FileInfo info = null;
    while ((info = enumerator.next_file()) != null)
        count++;
    
    return count;
}

// Replacement for deprecated Gio.file_equal
public bool file_equal(File? a, File? b) {
    return (a != null && b != null) ? a.equal(b) : false;
}

// Replacement for deprecated Gio.file_hash
public uint file_hash(File? file) {
    return file != null ? file.hash() : 0;
}

