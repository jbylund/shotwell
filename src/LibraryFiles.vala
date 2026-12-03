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
public File? generate_unique_file(string basename, MediaMetadata? metadata, DateTime ts, out bool collision)
    throws Error {
    // build a directory tree inside the library
    File dir = AppDirs.get_baked_import_dir(placement_time(metadata, ts));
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

// The time that picks the folder of a file in the library, as generate_unique_file() takes it: the creation time in
// the metadata, else `ts` (the modification time of the file, or the time of a camera's listing), else now.
public DateTime? placement_time(MediaMetadata? metadata, DateTime? ts) {
    DateTime? timestamp = ts;
    if (metadata != null) {
        MetadataDateTime? date_time = metadata.get_creation_date_time();
        if (date_time != null)
            timestamp = date_time.get_timestamp();
        else if (timestamp == null)
            timestamp = new DateTime.now_utc();
    }
    
    return timestamp;
}

// Gives `dest` the attributes of `src` that File.copy() carries with ALL_METADATA (`src` is asked for them, not
// read), and makes it writable for its owner, as a copy into the library is
private void give_attributes(File? src, File dest) {
    if (src != null) {
        try {
            FileInfo info = src.query_info(dest.build_attribute_list_for_copy(FileCopyFlags.ALL_METADATA, null),
                FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
            dest.set_attributes_from_info(info, FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
        } catch (Error err) {
            // File.copy() does not fail for the attributes either. An attribute that the file system cannot
            // set (the list has a few like that) is reported after all the others have been set.
            if (!(err is IOError.NOT_SUPPORTED))
                warning("Could not give the attributes of %s to %s: %s", src.get_path(), dest.get_path(),
                    err.message);
        }
    }
    
    make_writable(dest);
}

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

// Writes `contents`, the bytes of `src`, into `folder` (a staging folder of an import), under the name of `src` and
// with its attributes, and returns it with what its final name is made from: the name of `src`, and the folder of
// the creation time in `metadata` (what the caller has read from the bytes) or else of the modification time of
// `src`. The main thread gives it its name (StagedFile.place_in_library()). Any thread.
public StagedFile stage_bytes(File folder, File src, MediaMetadata? metadata, Bytes contents) throws Error {
    DateTime? modified = null;
    try {
        modified = query_file_modified(src);
    } catch (Error err) {
        critical("Unable to access file modification for %s: %s", src.get_path(), err.message);
    }
    
    File staged = folder.get_child(src.get_basename());
    stage_contents(staged, contents, src);
    
    return new StagedFile.by_date(staged, src.get_basename(), placement_time(metadata, modified));
}

// Writes `contents` into `staged`, with the attributes of `attributes_of` if there is one (a download has none of
// its own). Any thread.
public void stage_contents(File staged, Bytes contents, File? attributes_of) throws Error {
#if BENCHMARK
    var bench_scope = new BenchCounters.Scope.file(BenchCounters.Probe.LIBRARY_COPY, staged); bench_scope.start();
#endif
    FileUtils.set_data(staged.get_path(), contents.get_data());
    give_attributes(attributes_of, staged);
}

// Copies `src` into `folder`, as duplicate() copies it into the library, for a file whose bytes the import does not
// have (the JPEG of a pair that could not be read with its RAW file). Any thread.
public StagedFile stage_copy(File folder, File src) throws Error {
    DateTime? modified = null;
    try {
        modified = query_file_modified(src);
    } catch (Error err) {
        critical("Unable to access file modification for %s: %s", src.get_path(), err.message);
    }
    
    MediaMetadata? metadata = null;
    try {
        if (VideoReader.is_supported_video_file(src))
            metadata = new VideoReader(src).read_metadata();
        else
            metadata = PhotoFileFormat.get_by_file_extension(src).create_reader(src.get_path()).read_metadata();
    } catch (Error err) {
        // ignored, leave metadata as null
    }
    
    File staged = folder.get_child(src.get_basename());
#if BENCHMARK
    var bench_scope = new BenchCounters.Scope.file(BenchCounters.Probe.LIBRARY_COPY, src); bench_scope.start();
#endif
    if (use_fallback_copy_func)
        fallback_copy(src, staged, null);
    else
        src.copy(staged, FileCopyFlags.ALL_METADATA | FileCopyFlags.OVERWRITE, null, null);
    make_writable(staged);
    
    return new StagedFile.by_date(staged, src.get_basename(), placement_time(metadata, modified));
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
