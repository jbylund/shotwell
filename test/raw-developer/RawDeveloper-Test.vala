// SPDX-FileCopyrightText: Software Freedom Conservancy Inc.
// SPDX-License-Identifier: LGPL-2.1-or-later

[CCode (cname="TEST_DATA_DIR")]
extern const string TEST_DATA_DIR;

// Stands in for the RawReader of the master file
class TestRawReader : PhotoFileReader {
    public Gdk.Pixbuf? pixbuf = null;
    public PhotoMetadata metadata = new PhotoMetadata();

    public TestRawReader(string filepath) {
        base (filepath, PhotoFileFormat.RAW);
    }

    public override PhotoMetadata read_metadata() throws Error {
        return metadata;
    }

    public override Gdk.Pixbuf unscaled_read() throws Error {
        if (pixbuf == null)
            throw new IOError.FAILED("decode failure requested by the test");

        return pixbuf;
    }
}

class BytesPreview : PhotoPreview {
    private Bytes bytes;

    public BytesPreview(Bytes bytes) {
        this.bytes = bytes;
    }

    public override Bytes flatten() throws Error {
        return bytes;
    }
}

string[] temp_dirs;

// A fresh directory with an (empty) master file in it, as after the copy into the library
string make_master() {
    try {
        string dir = DirUtils.make_tmp("raw-developer-test-XXXXXX");
        temp_dirs += dir;
        string master = Path.build_filename(dir, "IMG_0001.CR2");
        FileUtils.set_contents(master, "");

        return master;
    } catch (Error err) {
        error("%s", err.message);
    }
}

void reset_stubs() {
    MetadataStub.previews = {};
    MetadataStub.fail_write = false;
    MetadataStub.write_count = 0;
}

Bytes load_bytes(string path) {
    try {
        uint8[] contents;
        FileUtils.get_data(path, out contents);

        return new Bytes(contents);
    } catch (Error err) {
        error("%s", err.message);
    }
}

Gdk.Pixbuf make_pixbuf(int width, int height) {
    var pixbuf = new Gdk.Pixbuf(Gdk.Colorspace.RGB, false, 8, width, height);
    pixbuf.fill(0x336699ff);

    return pixbuf;
}

Dimensions decoded_dimensions(string path) {
    try {
        return Dimensions.for_pixbuf(new JfifReader(path).unscaled_read());
    } catch (Error err) {
        error("%s: %s", path, err.message);
    }
}

bool is_jpeg(string path) {
    try {
        return Jpeg.is_jpeg(File.new_for_path(path));
    } catch (Error err) {
        return false;
    }
}

void add_embedded_tests() {
    Test.add_func("/functional/photos/raw/develop_embedded_jpeg", () => {
        reset_stubs();
        Bytes jpeg = load_bytes(TEST_DATA_DIR + "/shotwell-street.jpg");
        // A small preview first: the largest (last) one must be used
        MetadataStub.previews = {
            new BytesPreview(load_bytes(TEST_DATA_DIR + "/shotwell-street-rotated.jpg")),
            new BytesPreview(jpeg)
        };
        string master = make_master();

        BackingPhotoRow? row = RawDeveloper.EMBEDDED.develop(new TestRawReader(master));
        assert(row != null);
        assert(row.file_format == PhotoFileFormat.JFIF);
        assert(row.filepath == Path.build_filename(Path.get_dirname(master), "IMG_0001_CR2_embedded.jpg"));
        // A JPEG preview is written as it is, then the master's metadata is added
        assert(load_bytes(row.filepath).compare(jpeg) == 0);
        assert(MetadataStub.write_count == 1);
    });

    Test.add_func("/functional/photos/raw/develop_embedded_not_jpeg", () => {
        reset_stubs();
        uint8[] png;
        try {
            make_pixbuf(41, 29).save_to_buffer(out png, "png");
        } catch (Error err) {
            error("%s", err.message);
        }
        MetadataStub.previews = { new BytesPreview(new Bytes(png)) };
        string master = make_master();

        BackingPhotoRow? row = RawDeveloper.EMBEDDED.develop(new TestRawReader(master));
        assert(row != null);
        // Other preview formats are decoded and encoded as JPEG
        assert(is_jpeg(row.filepath));
        assert(decoded_dimensions(row.filepath).equals(Dimensions(41, 29)));
        assert(MetadataStub.write_count == 1);
    });

    Test.add_func("/functional/photos/raw/develop_embedded_no_preview", () => {
        reset_stubs();
        string master = make_master();

        assert(RawDeveloper.EMBEDDED.develop(new TestRawReader(master)) == null);
        // Nothing is created when there is no preview to write
        assert(!FileUtils.test(Path.build_filename(Path.get_dirname(master), "IMG_0001_CR2_embedded.jpg"),
            FileTest.EXISTS));
    });
}

void add_shotwell_tests() {
    Test.add_func("/functional/photos/raw/develop_shotwell", () => {
        reset_stubs();
        string master = make_master();
        var reader = new TestRawReader(master);
        reader.pixbuf = make_pixbuf(37, 23);

        BackingPhotoRow? row = RawDeveloper.SHOTWELL.develop(reader);
        assert(row != null);
        assert(row.file_format == PhotoFileFormat.JFIF);
        assert(row.filepath == Path.build_filename(Path.get_dirname(master), "IMG_0001_CR2_shotwell.jpg"));
        assert(is_jpeg(row.filepath));
        // Not rotated: the photo is displayed with the orientation of the master
        assert(decoded_dimensions(row.filepath).equals(Dimensions(37, 23)));
        assert(MetadataStub.write_count == 1);
    });

    Test.add_func("/functional/photos/raw/develop_shotwell_metadata_failure", () => {
        reset_stubs();
        MetadataStub.fail_write = true;
        string master = make_master();
        var reader = new TestRawReader(master);
        reader.pixbuf = make_pixbuf(37, 23);

        // The image was written, so the development is usable without the metadata
        BackingPhotoRow? row = RawDeveloper.SHOTWELL.develop(reader);
        assert(row != null);
        assert(decoded_dimensions(row.filepath).equals(Dimensions(37, 23)));
    });

    Test.add_func("/functional/photos/raw/develop_shotwell_decode_failure", () => {
        reset_stubs();
        string master = make_master();

        assert(RawDeveloper.SHOTWELL.develop(new TestRawReader(master)) == null);
        assert(MetadataStub.write_count == 0);
    });
}

void add_camera_tests() {
    Test.add_func("/functional/photos/raw/develop_camera", () => {
        reset_stubs();
        string master = make_master();
        var reader = new TestRawReader(master);
        reader.pixbuf = make_pixbuf(37, 23);

        // The camera supplies this development, there is nothing to do
        assert(RawDeveloper.CAMERA.develop(reader) == null);
    });
}

// RawDevelopment.choose(): one row for each developer that is asked for and each thing a RAW file can have
struct Choice {
    public RawDeveloper wanted;
    public bool has_camera;
    public bool embedded_available;
    public RawDeveloper expected;
}

const Choice[] CHOICES = {
    // the camera's JPEG, if there is one; else the embedded preview, if it is large enough; else Shotwell's
    { RawDeveloper.CAMERA, true, true, RawDeveloper.CAMERA },
    { RawDeveloper.CAMERA, true, false, RawDeveloper.CAMERA },
    { RawDeveloper.CAMERA, false, true, RawDeveloper.EMBEDDED },
    { RawDeveloper.CAMERA, false, false, RawDeveloper.SHOTWELL },
    // the camera's JPEG is taken in place of the embedded preview
    { RawDeveloper.EMBEDDED, true, true, RawDeveloper.CAMERA },
    { RawDeveloper.EMBEDDED, true, false, RawDeveloper.CAMERA },
    { RawDeveloper.EMBEDDED, false, true, RawDeveloper.EMBEDDED },
    { RawDeveloper.EMBEDDED, false, false, RawDeveloper.SHOTWELL },
    // Shotwell's is always possible
    { RawDeveloper.SHOTWELL, true, true, RawDeveloper.SHOTWELL },
    { RawDeveloper.SHOTWELL, true, false, RawDeveloper.SHOTWELL },
    { RawDeveloper.SHOTWELL, false, true, RawDeveloper.SHOTWELL },
    { RawDeveloper.SHOTWELL, false, false, RawDeveloper.SHOTWELL }
};

void add_choice_tests() {
    Test.add_func("/unit/photos/raw/choose", () => {
        foreach (Choice c in CHOICES) {
            RawDeveloper got = RawDevelopment.choose(c.wanted, c.has_camera, c.embedded_available);
            if (got != c.expected)
                error("choose(%s, camera %s, embedded %s) gave %s, not %s", c.wanted.to_string(),
                    c.has_camera.to_string(), c.embedded_available.to_string(), got.to_string(),
                    c.expected.to_string());
            // choosing again gives the same developer: the photo chooses again what the import's worker chose
            assert(RawDevelopment.choose(got, c.has_camera, c.embedded_available) == got);
        }
    });
}

BytesPreview preview_of(string name, int width, int height) {
    var preview = new BytesPreview(load_bytes(TEST_DATA_DIR + "/" + name));
    preview.dimensions = Dimensions(width, height);

    return preview;
}

void add_development_tests() {
    Test.add_func("/functional/photos/raw/make_camera", () => {
        reset_stubs();
        MetadataStub.previews = { preview_of("shotwell-street.jpg", 2048, 1536) };
        string master = make_master();

        // nothing is made for the camera's JPEG, but what the file has is known
        RawDevelopment development = RawDevelopment.make(new TestRawReader(master), RawDeveloper.EMBEDDED, true);
        assert(development.wanted == RawDeveloper.EMBEDDED);
        assert(development.developer == RawDeveloper.CAMERA);
        assert(development.embedded_available);
        assert(development.row == null);
    });

    Test.add_func("/functional/photos/raw/make_small_preview", () => {
        reset_stubs();
        // too small for the EMBEDDED developer
        MetadataStub.previews = { preview_of("shotwell-street.jpg", 1023, 700) };
        string master = make_master();
        var reader = new TestRawReader(master);
        reader.pixbuf = make_pixbuf(37, 23);
        string development_path = Path.build_filename(Path.get_dirname(master), "IMG_0001_CR2_shotwell.jpg");
        string[] named = {};
        bool existed = true;

        RawDevelopment development = RawDevelopment.make(reader, RawDeveloper.EMBEDDED, false, (file) => {
            named += file.get_path();
            existed = file.query_exists(null);
        });
        assert(!development.embedded_available);
        assert(development.developer == RawDeveloper.SHOTWELL);
        assert(development.row != null && development.row.filepath == development_path);
        // the name is told before the file is made
        assert(named.length == 1 && named[0] == development_path);
        assert(!existed);
        // the row is read from the file that was made
        assert(development.readable && development.read_error == null);
        assert(development.row.dim.equals(Dimensions(37, 23)));
        assert(development.row.filesize > 0);
    });

    Test.add_func("/functional/photos/raw/make_embedded", () => {
        reset_stubs();
        MetadataStub.previews = { preview_of("shotwell-street.jpg", 1536, 2048) };
        string master = make_master();

        RawDevelopment development = RawDevelopment.make(new TestRawReader(master), RawDeveloper.CAMERA, false);
        assert(development.developer == RawDeveloper.EMBEDDED);
        assert(development.row.filepath == Path.build_filename(Path.get_dirname(master), "IMG_0001_CR2_embedded.jpg"));
        assert(development.readable);
        assert(development.row.dim.equals(decoded_dimensions(development.row.filepath)));
    });

    Test.add_func("/functional/photos/raw/camera_from_file", () => {
        reset_stubs();
        string master = make_master();
        string jpeg = Path.build_filename(Path.get_dirname(master), "IMG_0001.JPG");
        try {
            FileUtils.set_data(jpeg, load_bytes(TEST_DATA_DIR + "/shotwell-street.jpg").get_data());
        } catch (Error err) {
            error("%s", err.message);
        }

        // without what the bytes told, the row is read from the file
        RawDevelopment development = RawDevelopment.camera(null, File.new_for_path(jpeg), null);
        assert(development.developer == RawDeveloper.CAMERA);
        assert(development.row.filepath == jpeg);
        assert(development.readable);
        assert(development.row.dim.equals(decoded_dimensions(jpeg)));
        assert(development.row.timestamp != null);

        // it is the camera's file: it is never deleted as an unused development
        development.delete_if_unused();
        assert(FileUtils.test(jpeg, FileTest.EXISTS));
    });

    Test.add_func("/functional/photos/raw/delete_if_unused", () => {
        reset_stubs();
        string master = make_master();
        var reader = new TestRawReader(master);
        reader.pixbuf = make_pixbuf(37, 23);

        RawDevelopment used = RawDevelopment.make_with(reader, RawDeveloper.SHOTWELL);
        string path = used.row.filepath;
        used.used = true;
        used.delete_if_unused();
        assert(FileUtils.test(path, FileTest.EXISTS));

        FileUtils.unlink(path);
        RawDevelopment unused = RawDevelopment.make_with(reader, RawDeveloper.SHOTWELL);
        assert(unused.row.filepath == path);
        unused.delete_if_unused();
        assert(!FileUtils.test(path, FileTest.EXISTS));
        assert(unused.row == null);
    });
}

int main(string[] args) {
    Test.init(ref args);
    // develop() writes the JPEG with the JFIF writers
    PhotoFileFormat.JFIF.init();
    add_embedded_tests();
    add_shotwell_tests();
    add_camera_tests();
    add_choice_tests();
    add_development_tests();
    int result = Test.run();

    foreach (string dir in temp_dirs) {
        try {
            Dir d = Dir.open(dir);
            string? name;
            while ((name = d.read_name()) != null)
                FileUtils.unlink(Path.build_filename(dir, name));
        } catch (Error err) {
            // leave it
        }
        DirUtils.remove(dir);
    }

    return result;
}
