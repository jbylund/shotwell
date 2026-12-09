/* SPDX-FileCopyrightText: 2016 Software Freedom Conservancy Inc.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

public struct TagID {
    public const int64 INVALID = -1;

    public int64 id;

    public TagID(int64 id = INVALID) {
        this.id = id;
    }

    public bool is_invalid() {
        return (id == INVALID);
    }

    public bool is_valid() {
        return (id != INVALID);
    }
}

// What a tag is in the database: a row of the Tag table, which is a node of the tree of tags.
public class TagRow {
    public TagID tag_id;
    // The tag this one is below; invalid for a root.
    public TagID parent_id;
    // A root's name is its whole path as the user wrote it ("Places" for a flat tag, "/Places" for the root
    // of a hierarchy); the name of a tag below another is its last part ("Oregon" for /Places/Oregon).
    public string name;
    public int64 time_created;
}

// A photo or a video, as a tag holds it: the type of the media (TagTable.PHOTO or TagTable.VIDEO) and its id in
// that type's table.
public struct TagMedia {
    public int media_type;
    public int64 media_id;

    public TagMedia(int media_type, int64 media_id) {
        this.media_type = media_type;
        this.media_id = media_id;
    }
}

// The tags are a tree: Tag has a row for each tag, with the id of its parent, and TagMembership has a row for each
// photo or video that a tag holds. A tag's photos are the rows of its tag_id (the primary key's order); a photo's tags
// are the rows of its media_type and media_id (the second index).
public class TagTable : DatabaseTable {
    public const int PHOTO = 0;
    public const int VIDEO = 1;

    private const string LEGACY_TABLE = "TagTable";
    private const string PATH_SEPARATOR = "/";

    public delegate void MembershipFunc(TagID tag_id, int media_type, int64 media_id);

    private static TagTable instance = null;

    private TagTable() {
        set_table_name("Tag");
        ensure_tables();
    }

    // Makes the tables and their indexes if the database does not have them
    public static void ensure_tables() {
        exec_or_fatal("create Tag", "CREATE TABLE IF NOT EXISTS Tag ("
            + "id INTEGER PRIMARY KEY, "
            + "parent_id INTEGER, "
            + "name TEXT NOT NULL, "
            + "time_created INTEGER"
            + ")");
        // A name is unique among the tags below one parent; SQLite treats each NULL as different from every other in
        // a unique index, so the roots' parent is 0 in it. The names compare as bytes.
        exec_or_fatal("create TagParentName", "CREATE UNIQUE INDEX IF NOT EXISTS TagParentName "
            + "ON Tag (coalesce(parent_id, 0), name)");
        exec_or_fatal("create TagParent", "CREATE INDEX IF NOT EXISTS TagParent ON Tag (parent_id)");
        exec_or_fatal("create TagMembership", "CREATE TABLE IF NOT EXISTS TagMembership ("
            + "tag_id INTEGER NOT NULL, "
            + "media_type INTEGER NOT NULL, "
            + "media_id INTEGER NOT NULL, "
            + "PRIMARY KEY (tag_id, media_type, media_id)"
            + ") WITHOUT ROWID");
        exec_or_fatal("create TagMembershipMedia", "CREATE INDEX IF NOT EXISTS TagMembershipMedia "
            + "ON TagMembership (media_type, media_id, tag_id)");
    }

    private static void exec_or_fatal(string what, string sql) {
        Sqlite.Statement stmt;
        int res = db.prepare_v2(sql, -1, out stmt);
        assert(res == Sqlite.OK);

        res = stmt.step();
        if (res != Sqlite.DONE)
            fatal(what, res);
    }

    public static TagTable get_instance() {
        if (instance == null)
            instance = new TagTable();

        return instance;
    }

    // The tag names of a database made before the tags could be hierarchical had no "/" in them.
    public static void upgrade_for_htags() {
        if (!has_table(LEGACY_TABLE))
            return;

        exec_or_fatal("upgrade tag names for hierarchical tags", "UPDATE %s SET name = replace(name, '%s', '-')"
            .printf(LEGACY_TABLE, PATH_SEPARATOR));
    }

    // Schema 26: the tags of the old TagTable (a path and the list of its photos in one string, for each tag) become
    // the rows of Tag and TagMembership, in one transaction, and the old table is dropped. The ids of the tags are kept.
    // A path whose parent has no row gets rows for its parents (empty tags), because every row of the tree has its
    // parent. Returns the number of memberships that could not be converted (an id that names no type), which are not
    // kept. Does nothing when there is no old table.
    public static int upgrade_to_rows() throws DatabaseError {
        if (!has_table(LEGACY_TABLE))
            return 0;

        ensure_tables();
        begin_transaction();
        int dropped = 0;
        DatabaseError? failure = null;
        try {
            dropped = convert_legacy_rows();
            exec_or_fatal("drop the old tag table", "DROP TABLE %s".printf(LEGACY_TABLE));
        } catch (DatabaseError err) {
            failure = err;
        }
        commit_transaction();
        if (failure != null)
            throw failure;

        return dropped;
    }

    private class LegacyTag {
        public int64 id;
        public string name;
        public string? list;
        public int64 time_created;
        public bool done = false;
    }

    // The rows made so far, to give a tag whose normalised path is already a row the id of that row
    private class Placed {
        public Gee.HashMap<string, LegacyTag> by_path = new Gee.HashMap<string, LegacyTag>();
        public Gee.HashMap<string, int64?> by_parent_and_name = new Gee.HashMap<string, int64?>();
        public int64 max_id = 0;
        public Sqlite.Statement insert_tag;

        public int64 place(int64 id, int64 parent_id, string name, int64 time_created) throws DatabaseError {
            string key = "%s|%s".printf(parent_id.to_string(), name);
            int64? existing = by_parent_and_name.get(key);
            if (existing != null)
                return existing;

            insert_tag.reset();
            insert_tag.bind_int64(1, id);
            if (parent_id != 0)
                insert_tag.bind_int64(2, parent_id);
            else
                insert_tag.bind_null(2);
            insert_tag.bind_text(3, name);
            insert_tag.bind_int64(4, time_created);
            int res = insert_tag.step();
            if (res != Sqlite.DONE)
                throw_error("TagTable.upgrade_to_rows tag", res);
            by_parent_and_name.set(key, id);

            return id;
        }
    }

    private static int convert_legacy_rows() throws DatabaseError {
        Sqlite.Statement select;
        int res = db.prepare_v2("SELECT id, name, photo_id_list, time_created FROM %s ORDER BY id".printf(LEGACY_TABLE),
            -1, out select);
        assert(res == Sqlite.OK);

        Gee.ArrayList<LegacyTag> legacy = new Gee.ArrayList<LegacyTag>();
        Placed placed = new Placed();
        while ((res = select.step()) == Sqlite.ROW) {
            LegacyTag tag = new LegacyTag();
            tag.id = select.column_int64(0);
            tag.name = select.column_text(1);
            tag.list = select.column_text(2);
            tag.time_created = select.column_int64(3);
            legacy.add(tag);
            placed.by_path.set(tag.name, tag);
            if (tag.id > placed.max_id)
                placed.max_id = tag.id;
        }
        if (res != Sqlite.DONE)
            throw_error("TagTable.upgrade_to_rows", res);

        res = db.prepare_v2("INSERT INTO Tag (id, parent_id, name, time_created) VALUES (?, ?, ?, ?)", -1,
            out placed.insert_tag);
        assert(res == Sqlite.OK);
        Sqlite.Statement insert_member;
        res = db.prepare_v2("INSERT OR IGNORE INTO TagMembership (tag_id, media_type, media_id) VALUES (?, ?, ?)", -1,
            out insert_member);
        assert(res == Sqlite.OK);

        int dropped = 0;
        foreach (LegacyTag tag in legacy) {
            int64 id = place_legacy(tag, placed);
            if (tag.list == null)
                continue;

            foreach (string token in tag.list.split(",")) {
                int media_type;
                int64 media_id;
                if (token.length == 0)
                    continue;
                if (!parse_legacy_source_id(token, out media_type, out media_id)) {
                    dropped++;
                    continue;
                }
                insert_member.reset();
                insert_member.bind_int64(1, id);
                insert_member.bind_int(2, media_type);
                insert_member.bind_int64(3, media_id);
                res = insert_member.step();
                if (res != Sqlite.DONE)
                    throw_error("TagTable.upgrade_to_rows membership", res);
            }
        }

        return dropped;
    }

    // Makes the row of the tag, after the rows of its parents, and returns its id.
    private static int64 place_legacy(LegacyTag tag, Placed placed) throws DatabaseError {
        if (tag.done)
            return tag.id;

        string[] parts = split_path(tag.name);
        int64 parent_id = 0;
        string name = tag.name;
        if (parts.length > 1) {
            string parent_path = PATH_SEPARATOR + string.joinv(PATH_SEPARATOR, parts[0:parts.length - 1]);
            LegacyTag? parent = placed.by_path.get(parent_path);
            if (parent == null) {
                parent = new LegacyTag();
                parent.id = ++placed.max_id;
                parent.name = parent_path;
                parent.time_created = tag.time_created;
                placed.by_path.set(parent_path, parent);
            }
            parent_id = place_legacy(parent, placed);
            name = parts[parts.length - 1];
        }
        tag.id = placed.place(tag.id, parent_id, name, tag.time_created);
        tag.done = true;

        return tag.id;
    }

    // The parts of a hierarchical path ("/Places/Oregon" is Places and Oregon); a path that does not start with the
    // separator is one part, its whole text.
    public static string[] split_path(string path) {
        if (!path.has_prefix(PATH_SEPARATOR))
            return { path };

        string[] parts = {};
        foreach (string part in path.split(PATH_SEPARATOR)) {
            if (part.length > 0)
                parts += part;
        }
        if (parts.length == 0)
            return { path };

        return parts;
    }

    // An id of the old format: a plain number (a photo's id, from when only photos had tags), the source id of a photo
    // ("thumb" and 16 hexadecimal digits) or of a video ("video-" and the same).
    private static bool parse_legacy_source_id(string token, out int media_type, out int64 media_id) {
        media_type = PHOTO;
        media_id = 0;
        if (token[0].isdigit()) {
            media_id = int64.parse(token, 10);

            return true;
        }
        if (token.has_prefix("thumb")) {
            media_id = int64.parse(token.substring(5), 16);

            return true;
        }
        if (token.has_prefix("video-")) {
            media_type = VIDEO;
            media_id = int64.parse(token.substring(6), 16);

            return true;
        }

        return false;
    }

    public TagRow add(TagID parent_id, string name) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("INSERT INTO Tag (parent_id, name, time_created) VALUES (?, ?, ?)", -1, out stmt);
        assert(res == Sqlite.OK);

        int64 time_created = new DateTime.now_utc().to_unix();

        bind_parent(stmt, 1, parent_id);
        res = stmt.bind_text(2, name);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(3, time_created);
        assert(res == Sqlite.OK);

        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("TagTable.add", res);

        TagRow row = new TagRow();
        row.tag_id = TagID(db.last_insert_rowid());
        row.parent_id = parent_id;
        row.name = name;
        row.time_created = time_created;

        return row;
    }

    private static void bind_parent(Sqlite.Statement stmt, int index, TagID parent_id) {
        int res = parent_id.is_valid() ? stmt.bind_int64(index, parent_id.id) : stmt.bind_null(index);
        assert(res == Sqlite.OK);
    }

    // A tag that was removed and comes back: all fields but tag_id are respected in TagRow; the memberships are put back
    // with add_memberships().
    public TagID create_from_row(TagRow row) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("INSERT INTO Tag (parent_id, name, time_created) VALUES (?, ?, ?)", -1, out stmt);
        assert(res == Sqlite.OK);

        bind_parent(stmt, 1, row.parent_id);
        res = stmt.bind_text(2, row.name);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(3, row.time_created);
        assert(res == Sqlite.OK);

        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("TagTable.create_from_row", res);

        return TagID(db.last_insert_rowid());
    }

    // Removes the tag and the rows of the photos it holds.
    public void remove(TagID tag_id) throws DatabaseError {
        begin_transaction();
        DatabaseError? failure = null;
        try {
            Sqlite.Statement stmt;
            int res = db.prepare_v2("DELETE FROM TagMembership WHERE tag_id=?", -1, out stmt);
            assert(res == Sqlite.OK);
            res = stmt.bind_int64(1, tag_id.id);
            assert(res == Sqlite.OK);
            res = stmt.step();
            if (res != Sqlite.DONE)
                throw_error("TagTable.remove memberships", res);

            delete_by_id(tag_id.id);
        } catch (DatabaseError err) {
            failure = err;
        }
        commit_transaction();
        if (failure != null)
            throw failure;
    }

    public void rename(TagID tag_id, string new_name) throws DatabaseError {
        update_text_by_id_2(tag_id.id, "name", new_name);
    }

    // Every tag, in the order of their ids.
    public Gee.List<TagRow?> get_all_rows() throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT id, parent_id, name, time_created FROM Tag ORDER BY id", -1, out stmt);
        assert(res == Sqlite.OK);

        Gee.List<TagRow?> rows = new Gee.ArrayList<TagRow?>();

        for (;;) {
            res = stmt.step();
            if (res == Sqlite.DONE)
                break;
            else if (res != Sqlite.ROW)
                throw_error("TagTable.get_all_rows", res);

            TagRow row = new TagRow();
            row.tag_id = TagID(stmt.column_int64(0));
            row.parent_id = (stmt.column_type(1) == Sqlite.NULL) ? TagID() : TagID(stmt.column_int64(1));
            row.name = stmt.column_text(2);
            row.time_created = stmt.column_int64(3);

            rows.add(row);
        }

        return rows;
    }

    // Calls `func` for every membership, in no particular order.
    public void for_each_membership(MembershipFunc func) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT tag_id, media_type, media_id FROM TagMembership", -1, out stmt);
        assert(res == Sqlite.OK);

        while ((res = stmt.step()) == Sqlite.ROW)
            func(TagID(stmt.column_int64(0)), stmt.column_int(1), stmt.column_int64(2));
        if (res != Sqlite.DONE)
            throw_error("TagTable.for_each_membership", res);
    }

    public void add_memberships(TagID tag_id, TagMedia[] media) throws DatabaseError {
        run_memberships("INSERT OR IGNORE INTO TagMembership (tag_id, media_type, media_id) VALUES (?, ?, ?)", tag_id,
            media);
    }

    public void remove_memberships(TagID tag_id, TagMedia[] media) throws DatabaseError {
        run_memberships("DELETE FROM TagMembership WHERE tag_id=? AND media_type=? AND media_id=?", tag_id, media);
    }

    // One statement for all the rows, in one transaction.
    private void run_memberships(string sql, TagID tag_id, TagMedia[] media) throws DatabaseError {
        if (media.length == 0)
            return;

        begin_transaction();
        DatabaseError? failure = null;
        Sqlite.Statement? own;
        unowned Sqlite.Statement stmt = statement_of(sql, out own);
        try {
            foreach (TagMedia item in media) {
                stmt.bind_int64(1, tag_id.id);
                stmt.bind_int(2, item.media_type);
                stmt.bind_int64(3, item.media_id);
                int res = stmt.step();
                stmt.reset();
                if (res != Sqlite.DONE)
                    throw_error("TagTable.run_memberships", res);
            }
        } catch (DatabaseError err) {
            failure = err;
        }
        commit_transaction();
        if (failure != null)
            throw failure;
    }

    // The number of memberships of photos and videos that also have a membership of a tag below the tag: the rows that
    // a store of only the terminal tags does not have.
    public int64 count_memberships_with_a_descendant() throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("WITH RECURSIVE ancestors(tag_id, ancestor_id) AS ("
            + "SELECT id, parent_id FROM Tag WHERE parent_id IS NOT NULL "
            + "UNION SELECT ancestors.tag_id, Tag.parent_id FROM ancestors JOIN Tag ON Tag.id = ancestors.ancestor_id "
            + "WHERE Tag.parent_id IS NOT NULL) "
            + "SELECT COUNT(*) FROM TagMembership AS child JOIN ancestors ON child.tag_id = ancestors.tag_id "
            + "JOIN TagMembership AS parent ON parent.tag_id = ancestors.ancestor_id "
            + "AND parent.media_type = child.media_type AND parent.media_id = child.media_id", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.ROW)
            throw_error("TagTable.count_memberships_with_a_descendant", res);

        return stmt.column_int64(0);
    }

    // The number of photos and videos that the tag holds
    public int64 get_membership_count(TagID tag_id) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT COUNT(*) FROM TagMembership WHERE tag_id=?", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, tag_id.id);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.ROW)
            throw_error("TagTable.get_membership_count", res);

        return stmt.column_int64(0);
    }
}
