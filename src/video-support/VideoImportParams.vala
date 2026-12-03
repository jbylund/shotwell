/* SPDX-FileCopyrightText: 2016 Software Freedom Conservancy Inc.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

public class VideoImportParams {
    // IN:
    public File file;
    public ImportID import_id = ImportID();
    public string? xxh3;
    public DateTime? exposure_time_override;
    // the metadata of the video, if the caller has read it (`metadata_read`): null with the error if it could not
    // be read. If not, prepare_for_import() reads it.
    public bool metadata_read = false;
    public VideoMetadata? metadata = null;
    public Error? metadata_error = null;

    // IN/OUT:
    public Thumbnails? thumbnails;

    // OUT:
    public VideoRow row = new VideoRow();

    public VideoImportParams(File file, ImportID import_id, string? xxh3,
        Thumbnails? thumbnails = null, DateTime? exposure_time_override = null) {
        this.file = file;
        this.import_id = import_id;
        this.xxh3 = xxh3;
        this.thumbnails = thumbnails;
        this.exposure_time_override = exposure_time_override;
    }
}
