// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

bool is_raw(string extension) {
    return extension.down() == "cr2" || extension.down() == "arw" || extension.down() == "dng";
}

bool is_jpeg(string extension) {
    return extension.down() == "jpg" || extension.down() == "jpeg";
}

Gee.Map<int, int> pairs_of(string[] names) {
    Gee.ArrayList<string> paths = new Gee.ArrayList<string>();
    foreach (string name in names)
        paths.add(name);

    return RawJpegPairing.find_pairs(paths, is_raw, is_jpeg, (a, b) => { return strcmp(a, b); });
}

void a_raw_file_and_its_jpeg_are_a_pair() {
    // the JPEG after the RAW file, and before it (a name that sorts before it)
    Gee.Map<int, int> pairs = pairs_of({ "/a/IMG_1.CR2", "/a/IMG_1.JPG", "/a/IMG_2.JPG", "/a/IMG_2.dng" });
    assert(pairs.size == 2);
    assert(pairs.get(0) == 1);
    assert(pairs.get(3) == 2);
}

void the_order_of_the_names_given_does_not_matter() {
    Gee.Map<int, int> pairs = pairs_of({ "/a/IMG_1.JPG", "/a/z.txt", "/a/IMG_1.CR2" });
    assert(pairs.size == 1);
    assert(pairs.get(2) == 0);
}

void the_folder_and_the_whole_name_must_be_the_same() {
    // another folder, another name, a name that only starts the same
    assert(pairs_of({ "/a/IMG_1.CR2", "/b/IMG_1.JPG" }).size == 0);
    assert(pairs_of({ "/a/IMG_1.CR2", "/a/IMG_2.JPG" }).size == 0);
    assert(pairs_of({ "/a/IMG_1.CR2", "/a/IMG_1x.JPG" }).size == 0);
    // a JPEG with a second extension is not the one of the file
    assert(pairs_of({ "/a/IMG_1.CR2", "/a/IMG_1.CR2.JPG" }).size == 0);
}

void only_a_raw_file_with_a_jpeg_is_a_pair() {
    // two JPEGs, two RAW files, a RAW file with a file that is not a JPEG
    assert(pairs_of({ "/a/IMG_1.JPG", "/a/IMG_1.jpeg" }).size == 0);
    assert(pairs_of({ "/a/IMG_1.CR2", "/a/IMG_1.ARW" }).size == 0);
    assert(pairs_of({ "/a/IMG_1.CR2", "/a/IMG_1.xmp" }).size == 0);
    // no extension, and a name that begins with a dot
    assert(pairs_of({ "/a/.CR2", "/a/.JPG", "/a/IMG", "/a/IMG.JPG" }).size == 0);
}

void a_jpeg_has_one_raw_file() {
    // IMG_1.ARW and IMG_1.CR2 both want IMG_1.JPG; the first of them has it
    Gee.Map<int, int> pairs = pairs_of({ "/a/IMG_1.ARW", "/a/IMG_1.CR2", "/a/IMG_1.JPG" });
    assert(pairs.size == 1);
    assert(pairs.get(1) == 2);
}

void nothing_is_a_pair_of_nothing() {
    assert(pairs_of({}).size == 0);
    assert(pairs_of({ "/a/IMG_1.CR2" }).size == 0);
}

void main(string[] args) {
    Test.init(ref args);
    Test.add_func("/raw-jpeg-pairing/pair", a_raw_file_and_its_jpeg_are_a_pair);
    Test.add_func("/raw-jpeg-pairing/order", the_order_of_the_names_given_does_not_matter);
    Test.add_func("/raw-jpeg-pairing/same-name", the_folder_and_the_whole_name_must_be_the_same);
    Test.add_func("/raw-jpeg-pairing/kinds", only_a_raw_file_with_a_jpeg_is_a_pair);
    Test.add_func("/raw-jpeg-pairing/one-raw-per-jpeg", a_jpeg_has_one_raw_file);
    Test.add_func("/raw-jpeg-pairing/nothing", nothing_is_a_pair_of_nothing);
    Test.run();
}
