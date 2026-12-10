// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

// The Tag and TagMembership tables with SQLite itself: the migration of the old TagTable (a path and a string of the
// ids of its photos for each tag) to the rows of a tree and of memberships, and what the table does with the rows.

namespace Db {
    public static unowned string IN_MEMORY_NAME = ":memory:";
}

class AppWindow {
    public static void panic(string args) {}
}

abstract class TestDb : DatabaseTable {
    public static unowned Sqlite.Database get_db() {
        DatabaseTable.init(Db.IN_MEMORY_NAME);
        return DatabaseTable.db;
    }
}

const string LEGACY_SCHEMA = "CREATE TABLE TagTable (id INTEGER PRIMARY KEY, name TEXT UNIQUE NOT NULL, "
    + "photo_id_list TEXT, time_created INTEGER)";

void legacy_tag(Sqlite.Database db, int64 id, string name, string? list) {
    Sqlite.Statement stmt;
    assert(db.prepare_v2("INSERT INTO TagTable (id, name, photo_id_list, time_created) VALUES (?, ?, ?, 100)", -1,
        out stmt) == Sqlite.OK);
    stmt.bind_int64(1, id);
    stmt.bind_text(2, name);
    if (list != null)
        stmt.bind_text(3, list);
    assert(stmt.step() == Sqlite.DONE);
}

int64 scalar(Sqlite.Database db, string sql) {
    Sqlite.Statement stmt;
    assert(db.prepare_v2(sql, -1, out stmt) == Sqlite.OK);
    assert(stmt.step() == Sqlite.ROW);

    return stmt.column_int64(0);
}

string text_of(Sqlite.Database db, string sql) {
    Sqlite.Statement stmt;
    assert(db.prepare_v2(sql, -1, out stmt) == Sqlite.OK);
    StringBuilder result = new StringBuilder();
    while (stmt.step() == Sqlite.ROW) {
        if (result.len > 0)
            result.append(" ");
        result.append(stmt.column_text(0));
    }

    return result.str;
}

// The tags as "id:parent:name", in the order of the ids
string tags_of(Sqlite.Database db) {
    return text_of(db, "SELECT id || ':' || coalesce(parent_id, '') || ':' || name FROM Tag ORDER BY id");
}

void main(string[] args) {
    Test.init(ref args);
    Test.add_func("/tag-table/migration", () => {
        unowned Sqlite.Database db = TestDb.get_db();
        assert(db.exec(LEGACY_SCHEMA) == Sqlite.OK);
        // a flat tag, a hierarchy, and what the old lists held: source ids of photos and videos, the plain number of a
        // photo that an old database has, an id of a type that does not exist, an empty entry and a duplicate
        legacy_tag(db, 1, "Flat", "thumb0000000000000001,video-0000000000000002,");
        legacy_tag(db, 2, "/Places", "thumb0000000000000001,thumb000000000000000a,17,");
        legacy_tag(db, 3, "/Places/Oregon", "thumb000000000000000a,thumb000000000000000a,mystery-5,");
        legacy_tag(db, 4, "/Places/Oregon/Portland", "thumb000000000000000a");
        legacy_tag(db, 5, "Empty", null);
        legacy_tag(db, 6, "/Alone", "");
        // a path whose parents have no rows
        legacy_tag(db, 9, "/Lost/Branch/Leaf", "thumb0000000000000001");

        int dropped = 0;
        try {
            dropped = TagTable.upgrade_to_rows();
        } catch (DatabaseError err) {
            error("%s", err.message);
        }

        // only the type that does not exist is not kept
        assert(dropped == 1);
        assert(!DatabaseTable.has_table("TagTable"));
        // the ids of the tags are kept; a root's name is its whole path and the others' is their last part; the
        // parents of a path that had none have rows of their own, with new ids
        assert(tags_of(db) == "1::Flat 2::/Places 3:2:Oregon 4:3:Portland 5::Empty 6::/Alone 9:10:Leaf "
            + "10:11:Branch 11::/Lost");
        // the memberships of the terminal tags: 17 is a photo's plain number, the id of a photo and of a video are
        // different rows, and photo 10 that was in /Places, /Places/Oregon and /Places/Oregon/Portland is in the last
        assert(text_of(db, "SELECT tag_id || '/' || media_type || '/' || media_id FROM TagMembership "
            + "ORDER BY tag_id, media_type, media_id") ==
            "1/0/1 1/1/2 2/0/1 2/0/17 4/0/10 9/0/1");

        // a second time there is nothing to do
        try {
            assert(TagTable.upgrade_to_rows() == 0);
        } catch (DatabaseError err) {
            error("%s", err.message);
        }
        assert(scalar(db, "SELECT COUNT(*) FROM TagMembership") == 6);
    });

    Test.add_func("/tag-table/names-compare-as-bytes", () => {
        unowned Sqlite.Database db = TestDb.get_db();
        assert(db.exec(LEGACY_SCHEMA) == Sqlite.OK);
        // the same text in two spellings: the precomposed e with an acute accent, and an e and the combining accent
        legacy_tag(db, 1, "/Café", "thumb0000000000000001");
        legacy_tag(db, 2, "/Café", "thumb0000000000000002");
        legacy_tag(db, 3, "Café", "thumb0000000000000003");
        legacy_tag(db, 4, "Café", "thumb0000000000000004");
        try {
            assert(TagTable.upgrade_to_rows() == 0);
        } catch (DatabaseError err) {
            error("%s", err.message);
        }

        // as the old table's UNIQUE did, the names are different tags
        assert(scalar(db, "SELECT COUNT(*) FROM Tag") == 4);
        assert(scalar(db, "SELECT COUNT(*) FROM TagMembership") == 4);
        // and a tag of the same name is refused below the same parent
        TagTable.ensure_tables();
        try {
            TagTable.get_instance().add(TagID(), "Café");
            assert_not_reached();
        } catch (DatabaseError err) {
        }
    });

    Test.add_func("/tag-table/old-names-with-the-separator", () => {
        unowned Sqlite.Database db = TestDb.get_db();
        assert(db.exec(LEGACY_SCHEMA) == Sqlite.OK);
        // a database from before the tags were hierarchical
        legacy_tag(db, 1, "A/B", null);
        TagTable.upgrade_for_htags();
        assert(text_of(db, "SELECT name FROM TagTable") == "A-B");
    });

    Test.add_func("/tag-table/rows", () => {
        unowned Sqlite.Database db = TestDb.get_db();
        TagTable.ensure_tables();
        TagTable table = TagTable.get_instance();
        try {
            TagRow places = table.add(TagID(), "/Places");
            TagRow oregon = table.add(places.tag_id, "Oregon");
            TagRow portland = table.add(oregon.tag_id, "Portland");
            // a name is unique below its parent, and the same name below another parent is another tag
            try {
                table.add(places.tag_id, "Oregon");
                assert_not_reached();
            } catch (DatabaseError err) {
            }
            TagRow other = table.add(TagID(), "Oregon");
            assert(other.tag_id.id != oregon.tag_id.id);
            // and two roots of the same name are one too
            try {
                table.add(TagID(), "Oregon");
                assert_not_reached();
            } catch (DatabaseError err) {
            }

            TagMedia[] photos = { TagMedia(TagTable.PHOTO, 1), TagMedia(TagTable.PHOTO, 2), TagMedia(TagTable.VIDEO, 1) };
            table.add_memberships(portland.tag_id, photos);
            table.add_memberships(portland.tag_id, photos);
            assert(table.get_membership_count(portland.tag_id) == 3);

            // the parents hold the photo too: rows that the terminal tags do not need
            table.add_memberships(oregon.tag_id, { TagMedia(TagTable.PHOTO, 1) });
            assert(table.count_memberships_with_a_descendant() == 1);
            table.add_memberships(places.tag_id, { TagMedia(TagTable.PHOTO, 1), TagMedia(TagTable.PHOTO, 2) });
            assert(table.count_memberships_with_a_descendant() == 4);

            // the rows of the tags above a photo's tags are the ones that are dropped, and no others
            assert(TagTable.drop_ancestor_memberships() == 3);
            assert(table.count_memberships_with_a_descendant() == 0);
            assert(table.get_membership_total() == 3);
            assert(TagTable.drop_ancestor_memberships() == 0);

            table.remove_memberships(portland.tag_id, { TagMedia(TagTable.PHOTO, 1) });
            assert(table.get_membership_count(portland.tag_id) == 2);
            // a photo and a video with the same number are two
            assert(scalar(db, "SELECT COUNT(*) FROM TagMembership WHERE tag_id = %s AND media_id = 1"
                .printf(portland.tag_id.id.to_string())) == 1);

            table.rename(oregon.tag_id, "Washington");
            assert(text_of(db, "SELECT name FROM Tag WHERE id = %s".printf(oregon.tag_id.id.to_string())) == "Washington");

            // removing a tag removes its memberships
            table.remove(portland.tag_id);
            assert(table.get_membership_count(portland.tag_id) == 0);
            assert(scalar(db, "SELECT COUNT(*) FROM Tag") == 3);
            assert(table.get_all_rows().size == 3);
        } catch (DatabaseError err) {
            error("%s", err.message);
        }
    });

    Test.run();
}
