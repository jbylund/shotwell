// SPDX-FileCopyrightText: Software Freedom Conservancy Inc.
// SPDX-License-Identifier: LGPL-2.1-or-later
// Stubs for the parts of the application that RawDeveloper.develop() and RawDevelopment need

// What the PhotoMetadata stub returns. This is not kept in static class fields, because the
// class initializer would reset them the first time a PhotoMetadata is created.
namespace MetadataStub {
    public PhotoPreview[] previews;
    public bool fail_write;
    public int write_count;
}

public class PhotoMetadata {
    public PhotoMetadata() { }
    public void read_from_file(File file) throws Error { }
    public void read_from_buffer(uint8[] buffer, int length = 0) throws Error { }

    public void write_to_file(File file) throws Error {
        if (MetadataStub.fail_write)
            throw new IOError.FAILED("metadata write failure requested by the test");
        MetadataStub.write_count++;
    }

    public ContentHashes thumbnail_hashes(bool with_md5) { return new ContentHashes(null, null); }
    public Orientation get_orientation() { return Orientation.TOP_LEFT; }
    public uint get_preview_count() { return MetadataStub.previews.length; }
    public PhotoPreview? get_preview(uint number) { return MetadataStub.previews[number]; }
}

// Same interface as the PhotoPreview in src/photos/PhotoMetadata.vala
public abstract class PhotoPreview {
    public Dimensions dimensions = Dimensions(0, 0);

    public abstract Bytes flatten() throws Error;

    public Dimensions get_pixel_dimensions() {
        return dimensions;
    }

    public virtual Gdk.Pixbuf? get_pixbuf() throws Error {
        try {
            return new Gdk.Pixbuf.from_stream(new MemoryInputStream.from_bytes(flatten()));
        } catch (Error err) {
            return null;
        }
    }
}

public struct BackingPhotoID {
    public const int64 INVALID = -1;
    public int64 id;
}

public class BackingPhotoRow {
    public BackingPhotoID id;
    public string? filepath = null;
    public int64 filesize;
    public DateTime? timestamp;
    public PhotoFileFormat file_format;
    public Dimensions dim;
    public Orientation original_orientation;
}

public enum Orientation {
    TOP_LEFT = 1
}

namespace Util {
    public const string FILE_ATTRIBUTES = "standard::*,time::*";
}

namespace LibraryFiles {
    public class Naming {
        public string basename(string basename) { return basename; }
    }
}
