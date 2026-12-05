/* SPDX-FileCopyrightText: 2016 Software Freedom Conservancy Inc.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */


// A BatchImportJob describes a unit of work the BatchImport object should perform.  It returns
// a file to be imported.  If the file is a directory, it is automatically recursed by BatchImport
// to find all files that need to be imported into the library.
//
// NOTE: All methods may be called from the context of a background thread or the main GTK thread.
// Implementations should be able to handle either situation.  The prepare method will always be
// called by the same thread context.
public abstract class BatchImportJob {
    public abstract string get_dest_identifier();
    
    public abstract string get_source_identifier();
    
    public abstract bool is_directory();
    
    public abstract string get_basename();
    
    public abstract string get_path();
    
    public virtual DuplicatedFile? get_duplicated_file() {
        return null;
    }
    
    // Returns the file size of the BatchImportJob or returns a file/directory which can be queried
    // by BatchImportJob to determine it.  Returns true if the size is return, false if the File is
    // specified.
    // 
    // filesize should only be returned if BatchImportJob represents a single file.
    public abstract bool determine_file_size(out uint64 filesize, out File file_or_dir);
    
    // The file or the folder of a job whose files are there (not downloads()), and whether it is copied into the
    // library. Called by the listing, from a background thread.
    public virtual bool prepare(out File file_to_import, out bool copy_to_library,
        Cancellable? cancellable = null) throws Error {
        file_to_import = null;
        copy_to_library = false;
        
        return false;
    }
    
    // A job whose file is not there yet (a camera): the import downloads it into memory with download() when its
    // turn comes, and names and writes it in the library as it writes a copy. Until then, the file is named by the
    // path the job has it under (get_path() and get_basename(): the path on the camera).
    public virtual bool downloads() {
        return false;
    }
    
    // The bytes of the file of a job that downloads(). Throws IOError.CANCELLED if `cancellable` is cancelled first.
    //
    // NOTE: called from a background thread, one file at a time and in the order of the files.
    public virtual Bytes download(Cancellable? cancellable = null) throws Error {
        throw new IOError.NOT_SUPPORTED("%s is not downloaded".printf(get_source_identifier()));
    }
    
    // Downloads the file of a job that downloads() into `dest`, an empty file that the import claimed for it in the
    // library, for a file too large to hold in memory. By default the bytes of download() are written to it.
    //
    // NOTE: called as download() is.
    public virtual void download_to(File dest, Cancellable? cancellable = null) throws Error {
        Bytes bytes = download(cancellable);
        FileUtils.set_data(dest.get_path(), bytes.get_data());
    }
    
    // The bytes that download() gives, held in the budget of the import while they are in memory; 0 if not known
    public virtual uint64 get_download_size() {
        return 0;
    }
    
    // What the name of a download in the library is made from, as LibraryFiles.write_unit() takes it:
    // get_basename(), and the time of the file, which picks its folder when the metadata in its bytes has no date
    public virtual DateTime? get_download_time() {
        return null;
    }
    
    // A file whose attributes the download is given in the library (as File.copy() gives them), or null: a
    // camera's file has none of its own
    public virtual File? get_download_attributes() {
        return null;
    }
    
    // Completes the import for the new library photo once it's been imported.
    // If the job is directory based, this method will be called for each photo
    // discovered in the directory. This method is only called for photographs
    // that have been successfully imported.
    //
    // Returns true if any action was taken, false otherwise.
    //
    // NOTE: complete( )is called from the foreground thread
    public virtual bool complete(MediaSource source, BatchImportRoll import_roll) throws Error {
        return false;
    }
    
    // returns a non-null DateTime value if this has a valid exposure time override, returns zero
    // otherwise
    public virtual DateTime? get_exposure_time_override() {
        return null;
    }

    public virtual bool recurse() {
        return true;
    }
}

public class FileImportJob : BatchImportJob {
    private File file_or_dir;
    private bool copy_to_library;
    private bool _recurse;
    
    public FileImportJob(File file_or_dir, bool copy_to_library, bool recurse) {
        this.file_or_dir = file_or_dir;
        this.copy_to_library = copy_to_library;
        this._recurse = recurse;
    }
    
    public override string get_dest_identifier() {
        return file_or_dir.get_path();
    }
    
    public override string get_source_identifier() {
        return file_or_dir.get_path();
    }
    
    public override bool is_directory() {
        return query_is_directory(file_or_dir);
    }
    
    public override string get_basename() {
        return file_or_dir.get_basename();
    }
    
    public override string get_path() {
        return is_directory() ? file_or_dir.get_path() : file_or_dir.get_parent().get_path();
    }
    
    public override bool determine_file_size(out uint64 filesize, out File file) {
        filesize = 0;
        file = file_or_dir;
        
        return false;
    }
    
    public override bool prepare(out File file_to_import, out bool copy,
        Cancellable? cancellable = null) {
        file_to_import = file_or_dir;
        copy = copy_to_library;
        
        return true;
    }
    
    public File get_file() {
        return file_or_dir;
    }

    public override bool recurse() {
        return this._recurse;
    }
}
