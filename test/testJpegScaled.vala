// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

[CCode(cname = "TEST_DATA_DIR")]
extern const string TEST_DATA_DIR;

string path_of(string name) {
    return TEST_DATA_DIR + "/" + name;
}

uint8[] contents_of(string name) throws Error {
    uint8[] data;
    FileUtils.get_data(path_of(name), out data);

    return data;
}

// the pixels of a file at the smallest scale that has at least min_width x min_height
Bytes? decode(string name, int min_width, int min_height, out int width, out int height,
    out int rowstride) {
    return JpegScaled.decode(path_of(name), min_width, min_height, out width, out height,
        out rowstride);
}

void check_size(string name, int min_width, int min_height, int expected_width, int expected_height) {
    int width, height, rowstride;
    Bytes? pixels = decode(name, min_width, min_height, out width, out height, out rowstride);

    assert(pixels != null);
    assert(width == expected_width);
    assert(height == expected_height);
    assert(rowstride == width * 3);
    assert(pixels.get_size() == (size_t) rowstride * height);
}

void picks_the_smallest_scale_that_keeps_the_pixels() {
    // shotwell-street.jpg is 360 x 236
    check_size("shotwell-street.jpg", 360, 236, 360, 236);
    check_size("shotwell-street.jpg", 150, 100, 180, 118);
    // 1/2 has 180 px of width, which is not 200
    check_size("shotwell-street.jpg", 200, 100, 360, 236);
    check_size("shotwell-street.jpg", 180, 118, 180, 118);
    check_size("shotwell-street.jpg", 90, 59, 90, 59);
    check_size("shotwell-street.jpg", 45, 30, 45, 30);
    check_size("shotwell-street.jpg", 1, 1, 45, 30);

    // both sides have to keep their pixels: 90 is not enough for the width of 100
    check_size("shotwell-street.jpg", 100, 10, 180, 118);
    check_size("shotwell-street.jpg", 10, 100, 180, 118);

    // never a size that is smaller than asked for: a picture that is too small stays as it is
    check_size("shotwell-street.jpg", 1000, 1000, 360, 236);
}

void a_jpeg_in_memory_gives_the_same_pixels_as_the_file() throws Error {
    int[] sizes = { 1, 100, 200, 1000 };
    foreach (int size in sizes) {
        uint8[] data = contents_of("shotwell-street.jpg");

        int file_width, file_height, file_stride;
        Bytes? from_file = decode("shotwell-street.jpg", size, size, out file_width, out file_height,
            out file_stride);

        int memory_width, memory_height, memory_stride;
        Bytes? from_memory = JpegScaled.decode_mem(data, size, size, out memory_width,
            out memory_height, out memory_stride);

        assert(from_file != null && from_memory != null);
        assert(file_width == memory_width);
        assert(file_height == memory_height);
        assert(file_stride == memory_stride);
        assert(from_file.compare(from_memory) == 0);
    }
}

void a_picture_with_one_component_gives_rgb() {
    int width, height, rowstride;
    Bytes? pixels = decode("shotwell-street-gray.jpg", 1, 1, out width, out height, out rowstride);

    assert(pixels != null);
    assert(width == 45 && height == 30);
    assert(rowstride == width * 3);

    unowned uint8[] data = pixels.get_data();
    for (int i = 0; i < width * height; i++) {
        assert(data[i * 3] == data[i * 3 + 1]);
        assert(data[i * 3] == data[i * 3 + 2]);
    }
}

void a_progressive_picture_and_a_rotated_one_are_decoded() {
    // the size is the one in the file: libjpeg does not turn the picture, whatever its EXIF says
    check_size("shotwell-street-progressive.jpg", 357, 233, 357, 233);
    check_size("shotwell-street-progressive.jpg", 1, 1, 45, 30);
    check_size("shotwell-street-rotated.jpg", 341, 223, 341, 223);
    check_size("shotwell-street-rotated.jpg", 1, 1, 43, 28);
}

// The scaled picture has to be the same picture, not only the same size: the average color of 1/8
// of the pixels is the average color of all of them (a few levels of rounding aside).
void the_scaled_picture_is_the_same_picture() {
    double[] full = average_color(1000);
    double[] small = average_color(1);

    for (int c = 0; c < 3; c++)
        assert((full[c] - small[c]).abs() < 3.0);
}

double[] average_color(int min_size) {
    int width, height, rowstride;
    Bytes? pixels = decode("shotwell-street.jpg", min_size, min_size, out width, out height,
        out rowstride);
    assert(pixels != null);

    unowned uint8[] data = pixels.get_data();
    double[] sum = { 0.0, 0.0, 0.0 };
    for (int y = 0; y < height; y++) {
        for (int x = 0; x < width; x++) {
            for (int c = 0; c < 3; c++)
                sum[c] += data[y * rowstride + x * 3 + c];
        }
    }
    for (int c = 0; c < 3; c++)
        sum[c] /= width * height;

    return sum;
}

void what_is_not_a_jpeg_gives_null() throws Error {
    int width, height, rowstride;

    assert(JpegScaled.decode_mem(new uint8[0], 1, 1, out width, out height, out rowstride) == null);

    var garbage = new uint8[4096];
    for (int i = 0; i < garbage.length; i++)
        garbage[i] = (uint8) ((i * 131 + 17) % 251);
    assert(JpegScaled.decode_mem(garbage, 1, 1, out width, out height, out rowstride) == null);

    // the start of a JPEG, with no picture in it
    uint8[] data = contents_of("shotwell-street.jpg");
    assert(JpegScaled.decode_mem(data[0:100], 1, 1, out width, out height, out rowstride) == null);

    assert(decode("does-not-exist.jpg", 1, 1, out width, out height, out rowstride) == null);
    assert(decode("shotwell-street.svg", 1, 1, out width, out height, out rowstride) == null);
}

void several_threads_decode_the_same_picture_at_the_same_time() throws Error {
    uint8[] data = contents_of("shotwell-street.jpg");
    int width, height, rowstride;
    Bytes? expected = JpegScaled.decode_mem(data, 100, 100, out width, out height, out rowstride);
    assert(expected != null);

    var threads = new Thread<bool>[6];
    for (int t = 0; t < threads.length; t++) {
        threads[t] = new Thread<bool>("decoder", () => {
            for (int i = 0; i < 50; i++) {
                int w, h, r;
                Bytes? pixels = JpegScaled.decode_mem(data, 100, 100, out w, out h, out r);
                if (pixels == null || w != width || h != height || pixels.compare(expected) != 0)
                    return false;
            }

            return true;
        });
    }

    foreach (Thread<bool> thread in threads)
        assert(thread.join());
}

delegate void TestFunc() throws Error;

void run(TestFunc test_func) {
    try {
        test_func();
    } catch (Error err) {
        error("Unexpected error: %s", err.message);
    }
}

int main(string[] args) {
    Test.init(ref args);

    Test.add_func("/scale", picks_the_smallest_scale_that_keeps_the_pixels);
    Test.add_func("/memory-equals-file", () => { run(a_jpeg_in_memory_gives_the_same_pixels_as_the_file); });
    Test.add_func("/one-component", a_picture_with_one_component_gives_rgb);
    Test.add_func("/progressive-and-rotated", a_progressive_picture_and_a_rotated_one_are_decoded);
    Test.add_func("/same-picture", the_scaled_picture_is_the_same_picture);
    Test.add_func("/not-a-jpeg", () => { run(what_is_not_a_jpeg_gives_null); });
    Test.add_func("/threads", () => { run(several_threads_decode_the_same_picture_at_the_same_time); });

    return Test.run();
}
