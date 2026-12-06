// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

// The parts of Shotwell that ImportList uses, for its test (testImportList.vala). A file's kind is its extension.

namespace Util {
    public bool is_dir_nomedia_ignored(File dir) {
        return dir.get_child(".nomedia").query_exists(null);
    }
}

public class MediaSource {
}

public class BatchImportRoll {
}

public class DuplicatedFile : Object {
}

public class BatchImportResult {
    public BatchImportJob job;
    public File? file;
    public string src_identifier;
    public string dest_identifier;
    public ImportResult result;
    public string? errmsg = null;

    public BatchImportResult(BatchImportJob job, File? file, string src_identifier, string dest_identifier,
        DuplicatedFile? duplicate_of, ImportResult result) {
        this.job = job;
        this.file = file;
        this.src_identifier = src_identifier;
        this.dest_identifier = dest_identifier;
        this.result = result;
    }

    public BatchImportResult.of_job(BatchImportJob job, ImportResult result) {
        this(job, null, job.get_source_identifier(), job.get_dest_identifier(), null, result);
    }

    public BatchImportResult.from_error(BatchImportJob job, File? file, string src_identifier,
        string dest_identifier, Error err, ImportResult default_result) {
        this(job, file, src_identifier, dest_identifier, null, ImportResult.convert_error(err, default_result));
        this.errmsg = err.message;
    }
}

public enum ImportFileKind {
    PHOTO,
    VIDEO,
    UNSUPPORTED,
    NOT_AN_IMAGE;

    public static ImportFileKind of(File file) {
        string name = file.get_basename();
        if (name.has_suffix(".jpg") || name.has_suffix(".cr2"))
            return PHOTO;
        if (name.has_suffix(".mp4"))
            return VIDEO;

        return name.has_suffix(".psd") ? UNSUPPORTED : NOT_AN_IMAGE;
    }

    public bool is_imported() {
        return this == PHOTO || this == VIDEO;
    }

    public ImportResult refusal() {
        return (this == UNSUPPORTED) ? ImportResult.UNSUPPORTED_FORMAT : ImportResult.NOT_AN_IMAGE;
    }
}

public class ImportRequest : Object {
    public BatchImportJob job;
    public File file;
    public int member_count = 1;
    public File? jpeg_file = null;
    public ImportFileKind kind;
    public uint64 listed_size;
    public bool downloads;

    public ImportRequest(BatchImportJob job, File file, bool copy_to_library, uint64 listed_size) {
        this.job = job;
        this.file = file;
        this.listed_size = listed_size;
        kind = ImportFileKind.of(file);
        downloads = job.downloads();
    }

    public ImportRequest.paired(ImportRequest raw, ImportRequest jpeg) {
        job = raw.job;
        file = raw.file;
        member_count = 2;
        jpeg_file = jpeg.file;
        downloads = raw.downloads;
        kind = raw.kind;
        listed_size = raw.listed_size + jpeg.listed_size;
    }

    public string get_path() {
        return file.get_path();
    }
}

public class RawFileFormatProperties {
    private static RawFileFormatProperties? instance = null;

    public static RawFileFormatProperties get_instance() {
        if (instance == null)
            instance = new RawFileFormatProperties();

        return instance;
    }

    public bool is_recognized_extension(string extension) {
        return extension == "cr2";
    }
}

public class JfifFileFormatProperties {
    private static JfifFileFormatProperties? instance = null;

    public static JfifFileFormatProperties get_instance() {
        if (instance == null)
            instance = new JfifFileFormatProperties();

        return instance;
    }

    public bool is_recognized_extension(string extension) {
        return extension == "jpg";
    }
}
