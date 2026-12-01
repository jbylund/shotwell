// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

[CCode(cname = "TEST_DATA_DIR")]
extern const string TEST_DATA_DIR;

Bytes contents_of(string name) throws Error {
    uint8[] data;
    FileUtils.get_data(TEST_DATA_DIR + "/" + name, out data);

    return new Bytes.take((owned) data);
}

// the luma sampling factors (h, v) of the first start of frame in a JPEG, or 0 if there is none
void sampling_of(Bytes jpeg, out int h, out int v) {
    unowned uint8[] d = jpeg.get_data();
    h = 0;
    v = 0;
    int i = 2;
    while (i + 9 < d.length) {
        if (d[i] != 0xFF) {
            i++;
            continue;
        }
        uint8 marker = d[i + 1];
        if (marker == 0xC0 || marker == 0xC1 || marker == 0xC2) {
            h = d[i + 11] >> 4;
            v = d[i + 11] & 15;

            return;
        }
        i += 2 + ((d[i + 2] << 8) | d[i + 3]);
    }
}

void makes_the_sizes_asked_for() throws Error {
    // shotwell-street.jpg is 360 x 236
    int[] widths = { 300, 180, 90 };
    int[] heights = { 197, 118, 59 };
    EncodedThumbnail[]? thumbnails = ThumbnailMaker.from_jpeg(contents_of("shotwell-street.jpg"), widths, heights);

    assert(thumbnails != null);
    assert(thumbnails.length == 3);
    for (int ctr = 0; ctr < 3; ctr++) {
        assert(thumbnails[ctr].width == widths[ctr]);
        assert(thumbnails[ctr].height == heights[ctr]);

        // what was written is a JPEG of that size
        int width, height, rowstride;
        Bytes? pixels = JpegScaled.decode_mem(thumbnails[ctr].jpeg.get_data(), 1, 1, out width, out height, out rowstride);
        assert(pixels != null);
        Bytes? exact = JpegScaled.decode_mem(thumbnails[ctr].jpeg.get_data(), widths[ctr], heights[ctr], out width, out height, out rowstride);
        assert(exact != null && width == widths[ctr] && height == heights[ctr]);
    }
}

void the_colour_is_not_subsampled() throws Error {
    int[] widths = { 300 };
    int[] heights = { 197 };
    EncodedThumbnail[]? thumbnails = ThumbnailMaker.from_jpeg(contents_of("shotwell-street.jpg"), widths, heights);
    int h, v;
    sampling_of(thumbnails[0].jpeg, out h, out v);

    assert(h == 1 && v == 1);
}

// the mean difference to an area average of the full size picture is small (it is JPEG quality 90 and a
// second scaling of what the first made)
void is_close_to_scaling_the_whole_picture() throws Error {
    Bytes file = contents_of("shotwell-street.jpg");
    int[] widths = { 300, 150 };
    int[] heights = { 197, 98 };
    EncodedThumbnail[]? thumbnails = ThumbnailMaker.from_jpeg(file, widths, heights);
    assert(thumbnails != null);

    int full_width, full_height, full_stride;
    Bytes full = JpegScaled.decode_mem(file.get_data(), 1000, 1000, out full_width, out full_height, out full_stride);
    for (int ctr = 0; ctr < 2; ctr++) {
        Bytes? reference = JpegScaled.scale_area(full.get_data(), full_width, full_height, full_stride, widths[ctr], heights[ctr]);
        int width, height, rowstride;
        Bytes made = JpegScaled.decode_mem(thumbnails[ctr].jpeg.get_data(), widths[ctr], heights[ctr], out width, out height, out rowstride);
        assert(reference != null && width == widths[ctr] && height == heights[ctr]);

        unowned uint8[] a = reference.get_data();
        unowned uint8[] b = made.get_data();
        double total = 0;
        for (int i = 0; i < a.length; i++)
            total += (a[i] > b[i]) ? a[i] - b[i] : b[i] - a[i];
        double mean = total / a.length;
        assert(mean < 6.0);
    }
}

void gives_nothing_when_it_cannot_make_what_was_asked() throws Error {
    int[] big_w = { 400 };
    int[] big_h = { 300 };
    // larger than the picture is not made: a thumbnail is never scaled up
    assert(ThumbnailMaker.from_jpeg(contents_of("shotwell-street.jpg"), big_w, big_h) == null);

    // a size that is larger than the one before is not a chain
    int[] up_w = { 100, 200 };
    int[] up_h = { 66, 131 };
    assert(ThumbnailMaker.from_jpeg(contents_of("shotwell-street.jpg"), up_w, up_h) == null);

    // not a JPEG
    int[] w = { 10 };
    int[] h = { 10 };
    assert(ThumbnailMaker.from_jpeg(new Bytes({ 1, 2, 3, 4, 5 }), w, h) == null);
}

void a_picture_with_one_component_works() throws Error {
    int[] w = { 200, 100 };
    int[] h = { 130, 65 };
    EncodedThumbnail[]? thumbnails = ThumbnailMaker.from_jpeg(contents_of("shotwell-street-gray.jpg"), w, h);

    assert(thumbnails != null);
    assert(thumbnails.length == 2);
}

// 2 x 3 pixels, each with its own red value: (x, y) has 10 * y + x
Bytes small_picture() {
    uint8[] pixels = new uint8[2 * 3 * 3];
    for (int y = 0; y < 3; y++)
        for (int x = 0; x < 2; x++)
            pixels[(y * 2 + x) * 3] = (uint8) (10 * y + x);

    return new Bytes(pixels);
}

uint8 red_at(Bytes pixels, int width, int x, int y) {
    return pixels.get_data()[(y * width + x) * 3];
}

void turns_the_pixels_as_the_orientation_says() {
    Bytes source = small_picture();
    int w, h;

    // 2 mirror, 4 flipped, 3 upside down: the same size
    Bytes? r = JpegScaled.rotate(source.get_data(), 2, 3, 6, 2, out w, out h);
    assert(r != null && w == 2 && h == 3);
    assert(red_at(r, w, 0, 0) == 1 && red_at(r, w, 1, 0) == 0 && red_at(r, w, 0, 2) == 21);
    r = JpegScaled.rotate(source.get_data(), 2, 3, 6, 4, out w, out h);
    assert(w == 2 && h == 3 && red_at(r, w, 0, 0) == 20 && red_at(r, w, 1, 2) == 1);
    r = JpegScaled.rotate(source.get_data(), 2, 3, 6, 3, out w, out h);
    assert(w == 2 && h == 3 && red_at(r, w, 0, 0) == 21 && red_at(r, w, 1, 2) == 0);

    // 6 clockwise: the top left pixel goes to the top right; 8 counterclockwise: to the bottom left
    r = JpegScaled.rotate(source.get_data(), 2, 3, 6, 6, out w, out h);
    assert(w == 3 && h == 2 && red_at(r, w, 2, 0) == 0 && red_at(r, w, 0, 0) == 20 && red_at(r, w, 2, 1) == 1);
    r = JpegScaled.rotate(source.get_data(), 2, 3, 6, 8, out w, out h);
    assert(w == 3 && h == 2 && red_at(r, w, 0, 1) == 0 && red_at(r, w, 2, 0) == 21 && red_at(r, w, 0, 0) == 1);

    // 5 transposed: (x, y) goes to (y, x); 7: (x, y) goes to (h - 1 - y, w - 1 - x)
    r = JpegScaled.rotate(source.get_data(), 2, 3, 6, 5, out w, out h);
    assert(w == 3 && h == 2 && red_at(r, w, 1, 0) == 10 && red_at(r, w, 0, 1) == 1);
    r = JpegScaled.rotate(source.get_data(), 2, 3, 6, 7, out w, out h);
    assert(w == 3 && h == 2 && red_at(r, w, 2, 1) == 0 && red_at(r, w, 0, 0) == 21);

    // no such orientation
    assert(JpegScaled.rotate(source.get_data(), 2, 3, 6, 0, out w, out h) == null);
    assert(JpegScaled.rotate(source.get_data(), 2, 3, 6, 9, out w, out h) == null);
}

// the thumbnails of a picture shown turned a quarter are the sizes of the picture turned
void makes_the_thumbnails_of_the_turned_picture() throws Error {
    // 360 x 236 turned is 236 x 360
    int[] widths = { 118, 59 };
    int[] heights = { 180, 90 };
    foreach (int orientation in new int[] { 1, 2, 3, 4, 5, 6, 7, 8 }) {
        bool turned = orientation >= 5;
        int[] w = turned ? widths : new int[] { 180, 90 };
        int[] h = turned ? heights : new int[] { 118, 59 };
        EncodedThumbnail[]? thumbnails = ThumbnailMaker.from_jpeg(contents_of("shotwell-street.jpg"), w, h, orientation);
        assert(thumbnails != null);
        assert(thumbnails.length == 2 && thumbnails[0].width == w[0] && thumbnails[0].height == h[0]);
    }

    // the sizes of the unturned picture do not fit a picture turned
    assert(ThumbnailMaker.from_jpeg(contents_of("shotwell-street.jpg"), new int[] { 300 }, new int[] { 197 }, 6) == null);
}

void main(string[] args) {
    Test.init(ref args);
    Test.add_func("/thumbnail-maker/sizes", () => { try { makes_the_sizes_asked_for(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/thumbnail-maker/colour", () => { try { the_colour_is_not_subsampled(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/thumbnail-maker/close-to-reference", () => { try { is_close_to_scaling_the_whole_picture(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/thumbnail-maker/refuses", () => { try { gives_nothing_when_it_cannot_make_what_was_asked(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/thumbnail-maker/gray", () => { try { a_picture_with_one_component_works(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/thumbnail-maker/turns", () => { turns_the_pixels_as_the_orientation_says(); });
    Test.add_func("/thumbnail-maker/turned-sizes", () => { try { makes_the_thumbnails_of_the_turned_picture(); } catch (Error err) { error("%s", err.message); } });
    Test.run();
}
