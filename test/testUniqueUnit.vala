/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// util/file.vala needs these from core/util.vala and util/string.vala
public delegate bool ProgressMonitor(uint64 current, uint64 total, bool do_event_loop = true);

public DateTime? coarsify_date_time(DateTime? dt) {
    return (dt == null) ? null : dt.add(-dt.get_microsecond());
}

public long find_last_offset(string str, char c) {
    long offset = str.length;
    while (--offset >= 0) {
        if (str[offset] == c)
            return offset;
    }

    return -1;
}

File make_dir() throws Error {
    return File.new_for_path(DirUtils.make_tmp("unique-unit-XXXXXX"));
}

void touch(File dir, string name) throws Error {
    FileUtils.set_contents(dir.get_child(name).get_path(), "taken");
}

string names(Gee.List<string> told) {
    return string.joinv(" ", told.to_array());
}

// A stem whose second name is taken is given back: only the names of the stem that is claimed are told
void a_stem_given_back_is_not_told() throws Error {
    File dir = make_dir();
    touch(dir, "IMG_1.jpg");
    Gee.ArrayList<string> told = new Gee.ArrayList<string>();
    File[]? unit = generate_unique_unit(dir, "IMG_1", { "cr2", "jpg" }, (file) => { told.add(file.get_basename()); });
    assert(unit != null);
    assert(unit[0].get_basename() == "IMG_1_1.cr2" && unit[1].get_basename() == "IMG_1_1.jpg");
    assert(!dir.get_child("IMG_1.cr2").query_exists(null));
    if (names(told) != "IMG_1_1.cr2 IMG_1_1.jpg")
        error("told %s, not IMG_1_1.cr2 IMG_1_1.jpg", names(told));
}

// A free stem is claimed whole, and told in the order of the extensions
void a_free_stem_is_claimed() throws Error {
    File dir = make_dir();
    Gee.ArrayList<string> told = new Gee.ArrayList<string>();
    File[]? unit = generate_unique_unit(dir, "IMG_2", { "cr2", "jpg" }, (file) => { told.add(file.get_basename()); });
    assert(unit != null && unit.length == 2);
    assert(unit[0].query_exists(null) && unit[1].query_exists(null));
    if (names(told) != "IMG_2.cr2 IMG_2.jpg")
        error("told %s", names(told));
}

// A stem whose first name is taken is passed over without claiming anything of it
void a_taken_first_name_is_passed_over() throws Error {
    File dir = make_dir();
    touch(dir, "IMG_3.cr2");
    Gee.ArrayList<string> told = new Gee.ArrayList<string>();
    File[]? unit = generate_unique_unit(dir, "IMG_3", { "cr2", "jpg" }, (file) => { told.add(file.get_basename()); });
    assert(unit != null && unit[0].get_basename() == "IMG_3_1.cr2");
    assert(!dir.get_child("IMG_3.jpg").query_exists(null));
    if (names(told) != "IMG_3_1.cr2 IMG_3_1.jpg")
        error("told %s", names(told));
}

void main(string[] args) {
    Test.init(ref args);
    Test.add_func("/unique-unit/given-back", () => { try { a_stem_given_back_is_not_told(); } catch (Error e) { error("%s", e.message); } });
    Test.add_func("/unique-unit/free", () => { try { a_free_stem_is_claimed(); } catch (Error e) { error("%s", e.message); } });
    Test.add_func("/unique-unit/first-taken", () => { try { a_taken_first_name_is_passed_over(); } catch (Error e) { error("%s", e.message); } });
    Test.run();
}
