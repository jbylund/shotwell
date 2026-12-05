/* SPDX-FileCopyrightText: 2016 Software Freedom Conservancy Inc.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

namespace LibraryFiles {

static bool use_fallback_copy_func = false;

public void select_copy_function() {
    var import_dir = AppDirs.get_import_dir();

    try {
        var info = import_dir.query_filesystem_info("filesystem::type", null);
        use_fallback_copy_func = info.get_attribute_as_string("filesystem::type") == "nfs";
    } catch (Error error) {
        critical ("Failed to query fs type: %s", error.message);
        use_fallback_copy_func = true;
    }

    info ("Using fallback copy: %s", use_fallback_copy_func.to_string());
}

// This method uses global::generate_unique_file_at in order to "claim" a file in the filesystem.
// Thus, when the method returns success a file may exist already, and should be overwritten.
//
// This function is thread safe.
private File? generate_unique_file(string basename, MediaMetadata? metadata, DateTime ts, out bool collision)
    throws Error {
    File dir = make_folder_for(metadata, ts);
    
    // Optionally convert to lower-case.
    string newbasename = convert_basename(basename);
    
    return global::generate_unique_file(dir, newbasename, out collision);
}

// The date folder of the library for a file, made if it is not there: by the creation time in `metadata`, else by
// `ts` (which probably comes from the file's modified time), else by the current time.
private File make_folder_for(MediaMetadata? metadata, DateTime? ts) throws Error {
    DateTime? timestamp = ts;
    if (metadata != null) {
        MetadataDateTime? date_time = metadata.get_creation_date_time();
        if (date_time != null)
            timestamp = date_time.get_timestamp();
        else if (timestamp == null)
            timestamp = new DateTime.now_utc();
    }
    
    // build a directory tree inside the library
    File dir = AppDirs.get_baked_import_dir(timestamp);
    try {
        dir.make_directory_with_parents(null);
    } catch (Error err) {
        if (!(err is IOError.EXISTS))
            throw err;
        
        // silently ignore not creating a directory that already exists
    }
    
    return dir;
}

// Create the basename for files in the library.
// Depending on the setting USE_LOWERCASE_FILENAMES the basename will be converted to lower case or not
public string convert_basename(string basename) {
    if (Config.Facade.get_instance().get_use_lowercase_filenames()) {
        return basename.down();
    } else {
        return basename;
    }

}


// A copy of a file of the library, for LibraryPhoto.duplicate().
//
// This function is thread-safe.
private File duplicate(File src, FileProgressCallback? progress_callback, bool blacklist) throws Error {
    DateTime? timestamp = null;
    try {
        timestamp = query_file_modified(src);
    } catch (Error err) {
        critical("Unable to access file modification for %s: %s", src.get_path(), err.message);
    }
       
    MediaMetadata? metadata = null;
    if (VideoReader.is_supported_video_file(src)) {
        VideoReader reader = new VideoReader(src);
        try {
            metadata = reader.read_metadata();
        } catch (Error err) {
            // ignored, leave metadata as null
        }
    } else {
        PhotoFileReader reader = PhotoFileFormat.get_by_file_extension(src).create_reader(
            src.get_path());
        try {
            metadata = reader.read_metadata();
        } catch (Error err) {
            // ignored, leave metadata as null
        }
    }
    
    bool collision;
    File? dest = generate_unique_file(src.get_basename(), metadata, timestamp, out collision);
    if (dest == null)
        throw new FileError.FAILED("Unable to generate unique pathname for destination");
    
    if (blacklist)
        LibraryMonitor.blacklist_file(dest, "LibraryFiles.duplicate");
    
    try {
#if BENCHMARK
        var bench_scope = new BenchCounters.Scope.file(BenchCounters.Probe.LIBRARY_COPY, src); bench_scope.start();
#endif
        if (use_fallback_copy_func) {
            fallback_copy(src, dest, progress_callback);
        } else {
            src.copy(dest, FileCopyFlags.ALL_METADATA | FileCopyFlags.OVERWRITE, null, progress_callback);
        }
        if (blacklist)
            LibraryMonitor.unblacklist_file(dest);
    } catch (Error err) {
        message("There was a problem copying %s: %s", src.get_path(), err.message);
        if (blacklist && (content_hash_file(src) != content_hash_file(dest)))
            LibraryMonitor.unblacklist_file(dest);
    }
    
    make_writable(dest);
    
    return dest;
}

// One file of a unit that the import writes into the library (write_unit()): its bytes, the name it has outside
// the library, and the file whose attributes it is given (as File.copy() with ALL_METADATA gives them), or null: a
// camera's file has none of its own.
// `contents` is null for a file that was streamed into its claimed name (write_claimed()).
public class UnitFile {
    public string basename;
    public Bytes? contents;
    public File? attributes_of;
    
    public UnitFile(string basename, Bytes? contents, File? attributes_of) {
        this.basename = basename;
        this.contents = contents;
        this.attributes_of = attributes_of;
    }
}

// Writes a unit of files (a master, and the files that go with it, such as the JPEG of a RAW+JPEG pair) from the
// bytes in memory into the library, in one flow, whatever their source:
//
// 1. It names the unit. The master, the first of `files`, gets the date folder (make_folder_for(), from `metadata`
//    and `time`) and its own name; every other file takes the master's stem with its own extension, next to it.
//    The names are made lower-case if that is set (convert_basename()).
// 2. It claims the names together (generate_unique_unit(), `named` told of each one first): a collision numbers the
//    stem of the whole unit.
// 3. It blacklists the files from the LibraryMonitor, where they stay for the caller to take off (the import: when
//    the photo is in the collections of the library), and writes the bytes.
// 4. It gives each file the attributes of its `attributes_of`, and adds 0600 (user read and write) to its mode.
//
// Returns the files in the order of `files`. If a file cannot be written, the files of the unit are deleted and
// taken off the blacklist, and the error is thrown.
//
// This function is thread-safe.
public File[] write_unit(UnitFile[] files, MediaMetadata? metadata, DateTime? time, ClaimFunc? named = null)
    throws Error {
    string[] basenames = {};
    foreach (UnitFile file in files)
        basenames += file.basename;
    File[] dests = claim_unit(basenames, metadata, time, named);
    write_claimed(dests, files);
    
    return dests;
}

// write_unit() up to the write: the names of the unit, claimed and blacklisted, in the order of `basenames`
public File[] claim_unit(string[] basenames, MediaMetadata? metadata, DateTime? time, ClaimFunc? named = null)
    throws Error {
    File dir = make_folder_for(metadata, time);
    string stem, master_ext;
    disassemble_filename(convert_basename(basenames[0]), out stem, out master_ext);
    string?[] extensions = { master_ext };
    for (int i = 1; i < basenames.length; i++) {
        string name, ext;
        disassemble_filename(convert_basename(basenames[i]), out name, out ext);
        extensions += ext;
    }
    
    File[]? dests = global::generate_unique_unit(dir, stem, extensions, named);
    if (dests == null)
        throw new FileError.FAILED("Unable to generate a unique name for %s".printf(basenames[0]));
    
    foreach (File dest in dests)
        LibraryMonitor.blacklist_file(dest, "LibraryFiles.write_unit");
    
    return dests;
}

// The date folder that write_unit() puts a unit in, made if it is not there
public File folder_for(MediaMetadata? metadata, DateTime? time) throws Error {
    return make_folder_for(metadata, time);
}

// The rest of write_unit(): writes the files that have contents into their claimed names. If one cannot be written,
// the files of the unit are deleted and taken off the blacklist, and the error is thrown.
public void write_claimed(File[] dests, UnitFile[] files) throws Error {
    try {
        for (int i = 0; i < files.length; i++) {
            if (files[i].contents != null)
                write_file(dests[i], files[i]);
        }
    } catch (Error err) {
        message("There was a problem writing %s: %s", dests[0].get_path(), err.message);
        foreach (File dest in dests) {
            try {
                dest.delete(null);
            } catch (Error delete_err) {
                // nothing more to do about it
            }
            LibraryMonitor.unblacklist_file(dest);
        }
        
        throw err;
    }
}

private void write_file(File dest, UnitFile file) throws Error {
#if BENCHMARK
    var bench_scope = new BenchCounters.Scope.file(BenchCounters.Probe.LIBRARY_COPY, dest); bench_scope.start();
#endif
    // in place: the claimed file is emptied and written, with no temporary file renamed over it
    unowned uint8[] data = file.contents.get_data();
    FileUtils.set_contents_full(dest.get_path(), (string) data, data.length, FileSetContentsFlags.NONE, 0666);
    finish_file(dest, file.attributes_of);
}

// Gives a file that was written into the library the attributes of `attributes_of` (as File.copy() with
// ALL_METADATA gives them) if there is one, and adds 0600 to its mode
public void finish_file(File dest, File? attributes_of) {
    if (attributes_of != null) {
        try {
            FileInfo info = attributes_of.query_info(dest.build_attribute_list_for_copy(
                FileCopyFlags.ALL_METADATA, null), FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
            dest.set_attributes_from_info(info, FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
        } catch (Error err) {
            // File.copy() does not fail for the attributes either. An attribute that the file system cannot
            // set (the list has a few like that) is reported after all the others have been set.
            if (!(err is IOError.NOT_SUPPORTED))
                warning("Could not give the attributes of %s to %s: %s", attributes_of.get_path(),
                    dest.get_path(), err.message);
        }
    }
    
    make_writable(dest);
}

// Adds 0600 (user read and write) to the mode of a file
private void make_writable(File dest) {
    try {
        FileInfo info = dest.query_info(FileAttribute.UNIX_MODE, FileQueryInfoFlags.NONE);
        uint32 mode = info.get_attribute_uint32(FileAttribute.UNIX_MODE) | 0600;
        if (!dest.set_attribute_uint32(FileAttribute.UNIX_MODE, mode, FileQueryInfoFlags.NONE)) {
            warning("Could not make file writable");
        }
    } catch (Error err) {
        warning("Could not make file writable: %s", err.message);
    }
}

public void fallback_copy(File? src, File? dst, FileProgressCallback? callback) throws Error {
    if (src == null || dst == null) {
        return;
    }

    var f = FileStream.open(src.get_path(), "rb");
    if (f != null) {
        f.seek(0, FileSeek.END);
        var size = f.tell();
        f.seek(0, FileSeek.SET);
        debug ("Copying %s to %s, size is %ld", src.get_path(), dst.get_path(), size);

        var g = FileStream.open(dst.get_path(), "wb");
        if (g != null) {
            uint8 buffer[4096];
            size_t written = 0;

            while (!f.eof()) {
                var len = f.read(buffer);
                if (len > 0) {
                    var out_len = g.write(buffer[0:len]);
                    if (out_len < 0) {
                        critical("Failed to write to file %s: %m", dst.get_path());
                        throw new IOError.FAILED("Failed to write to %s", dst.get_path());
                    }
                    written += len;

                    if (callback != null)
                        callback (written, size);
                } else if (len < 0) {
                    critical("Failed to read from file %s: %m", src.get_path());
                    throw new IOError.FAILED("Failed to read from %s", src.get_path());
                }
            }
        } else {
            critical ("Failed to open %s: %m", dst.get_path());
            throw new IOError.FAILED("Failed to open %s", dst.get_path());
        }

        // Preserve the source's modification time so imports record the same
        // timestamp regardless of which copy path is used (File.copy() with
        // ALL_METADATA already does this).
        try {
            var src_info = src.query_info(FileAttribute.TIME_MODIFIED,
                FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
            var mtime = src_info.get_modification_date_time();
            if (mtime != null)
                dst.set_attribute_uint64(FileAttribute.TIME_MODIFIED,
                    mtime.to_unix(), FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
        } catch (Error err) {
            warning("Unable to preserve modification time for %s: %s", dst.get_path(), err.message);
        }
    } else {
        critical ("Failed to open %s: %m", src.get_path());
        throw new IOError.FAILED("Failed to open %s", src.get_path());
    }
}
}
