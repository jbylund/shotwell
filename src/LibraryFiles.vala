/* SPDX-FileCopyrightText: 2016 Software Freedom Conservancy Inc.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

namespace LibraryFiles {

static bool use_fallback_copy_func = false;

// Told of the name of a copy as soon as it is claimed, before the copy is written (the import's record and journal)
public delegate void NamedFunc(File file);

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
public File? generate_unique_file(string basename, MediaMetadata? metadata, DateTime ts, out bool collision)
    throws Error {
    // use exposure timestamp over the supplied one (which probably comes from the file's
    // modified time, or is simply time()), unless it's zero, in which case use current time
    
    DateTime timestamp = ts;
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
    
    // Optionally convert to lower-case.
    string newbasename = convert_basename(basename);
    
    return global::generate_unique_file(dir, newbasename, out collision);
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


// With `keep_blacklisted`, a copy that is written stays blacklisted from the LibraryMonitor, for the caller to take
// off (the import: when the photo is in the collections of the library).
//
// This function is thread-safe.
private File duplicate(File src, FileProgressCallback? progress_callback, bool blacklist,
    bool keep_blacklisted = false, NamedFunc? named = null) throws Error {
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
    
    if (named != null)
        named(dest);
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
        if (blacklist && !keep_blacklisted)
            LibraryMonitor.unblacklist_file(dest);
    } catch (Error err) {
        message("There was a problem copying %s: %s", src.get_path(), err.message);
        if (blacklist && (content_hash_file(src, HashAlgorithm.XXH3_128) != content_hash_file(dest, HashAlgorithm.XXH3_128)))
            LibraryMonitor.unblacklist_file(dest);
    }
    
    // Make file writable by getting current Unix mode and or it with 600 (user read/write)
    try {
        FileInfo info = dest.query_info(FileAttribute.UNIX_MODE, FileQueryInfoFlags.NONE);
        uint32 mode = info.get_attribute_uint32(FileAttribute.UNIX_MODE) | 0600;
        if (!dest.set_attribute_uint32(FileAttribute.UNIX_MODE, mode, FileQueryInfoFlags.NONE)) {
            warning("Could not make file writable");
        }
    } catch (Error err) {
        warning("Could not make file writable: %s", err.message);
    }
    
    return dest;
}

// Writes the bytes of a download (BatchImportJob.download()) into the library: under `basename` in the folder that
// `metadata` and `time` pick, as generate_unique_file() takes them (the name is claimed, then `named` is told of it,
// then the bytes are written), with the attributes of `attributes_of` if there is one (a camera's file has none of
// its own). The file is blacklisted from the LibraryMonitor and stays so, for the caller to take off. On a failure
// the file is deleted and taken off the blacklist.
//
// This function is thread-safe.
public File write_download(string basename, MediaMetadata? metadata, DateTime? time, Bytes contents,
    File? attributes_of, NamedFunc? named = null) throws Error {
    bool collision;
    File? dest = generate_unique_file(basename, metadata, time, out collision);
    if (dest == null)
        throw new FileError.FAILED("Unable to generate a unique name for %s".printf(basename));
    
    write_download_into(dest, contents, attributes_of, named);
    
    return dest;
}

// The same for the JPEG that a camera made with a RAW file: next to `master`, under its own name, as
// RawDeveloper.create_backing_row_for_development() names it.
//
// This function is thread-safe.
public File write_download_next_to(File master, string basename, Bytes contents, File? attributes_of,
    NamedFunc? named = null) throws Error {
    File dest = File.new_for_path(RawDeveloper.CAMERA.create_backing_row_for_development(master.get_path(),
        basename).filepath);
    write_download_into(dest, contents, attributes_of, named);
    
    return dest;
}

private void write_download_into(File dest, Bytes contents, File? attributes_of, NamedFunc? named) throws Error {
    if (named != null)
        named(dest);
    LibraryMonitor.blacklist_file(dest, "LibraryFiles.write_download");
    try {
#if BENCHMARK
        var bench_scope = new BenchCounters.Scope.file(BenchCounters.Probe.LIBRARY_COPY, dest); bench_scope.start();
#endif
        FileUtils.set_data(dest.get_path(), contents.get_data());
        if (attributes_of != null) {
            try {
                FileInfo info = attributes_of.query_info(dest.build_attribute_list_for_copy(
                    FileCopyFlags.ALL_METADATA, null), FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
                dest.set_attributes_from_info(info, FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
            } catch (Error err) {
                if (!(err is IOError.NOT_SUPPORTED))
                    warning("Could not give the attributes of %s to %s: %s", attributes_of.get_path(),
                        dest.get_path(), err.message);
            }
        }
    } catch (Error err) {
        try {
            dest.delete(null);
        } catch (Error delete_err) {
            // nothing more to do about it
        }
        LibraryMonitor.unblacklist_file(dest);
        
        throw err;
    }
}

// Writes a file whose bytes are in memory to the library, where duplicate() would have copied it from `src`: the
// same choice of the folder (by the creation time in the metadata, else by the modification time of `src`) and
// of the name, and the same attributes of `src` given to the copy (the ones File.copy() carries with
// ALL_METADATA, which `src` is asked for here, without reading it). `contents` are the bytes of `src`, and the
// metadata is what the caller has read from them already; null if there is none. With `blacklist` the copy is
// blacklisted from the LibraryMonitor, and stays so when it is written: the import takes it off when the photo is
// in the collections of the library.
//
// This function is thread-safe.
public File write_bytes(File src, MediaMetadata? metadata, Bytes contents, bool blacklist,
    NamedFunc? named = null) throws Error {
    DateTime? timestamp = null;
    try {
        timestamp = query_file_modified(src);
    } catch (Error err) {
        critical("Unable to access file modification for %s: %s", src.get_path(), err.message);
    }
    
    bool collision;
    File? dest = generate_unique_file(src.get_basename(), metadata, timestamp, out collision);
    if (dest == null)
        throw new FileError.FAILED("Unable to generate unique pathname for destination");
    
    if (named != null)
        named(dest);
    if (blacklist)
        LibraryMonitor.blacklist_file(dest, "LibraryFiles.write_bytes");
    
    try {
        FileUtils.set_data(dest.get_path(), contents.get_data());
        
        try {
            FileInfo info = src.query_info(dest.build_attribute_list_for_copy(FileCopyFlags.ALL_METADATA,
                null), FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
            dest.set_attributes_from_info(info, FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
        } catch (Error err) {
            // File.copy() does not fail for the attributes either. An attribute that the file system cannot
            // set (the list has a few like that) is reported after all the others have been set.
            if (!(err is IOError.NOT_SUPPORTED))
                warning("Could not give the attributes of %s to %s: %s", src.get_path(), dest.get_path(),
                    err.message);
        }
    } catch (Error err) {
        message("There was a problem writing %s: %s", dest.get_path(), err.message);
        try {
            dest.delete(null);
        } catch (Error delete_err) {
            // nothing more to do about it
        }
        if (blacklist)
            LibraryMonitor.unblacklist_file(dest);
        
        throw err;
    }
    
    // the copy stays blacklisted, for the caller (the import) to take off when the photo is in the collections
    
    // Make file writable by getting current Unix mode and or it with 600 (user read/write)
    try {
        FileInfo info = dest.query_info(FileAttribute.UNIX_MODE, FileQueryInfoFlags.NONE);
        uint32 mode = info.get_attribute_uint32(FileAttribute.UNIX_MODE) | 0600;
        if (!dest.set_attribute_uint32(FileAttribute.UNIX_MODE, mode, FileQueryInfoFlags.NONE)) {
            warning("Could not make file writable");
        }
    } catch (Error err) {
        warning("Could not make file writable: %s", err.message);
    }
    
    return dest;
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
