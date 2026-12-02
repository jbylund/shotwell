// The floor of the objects at start-up: read the rows of PhotoTable with the SELECT of
// PhotoTable.get_all, and make one object per row with the fields of PhotoRow, in C.
//
//   rowfloor DB MODE REPEAT
//
// MODE: step   step through the rows, read no column
//       read   step and read every column, keep nothing
//       struct read, copy into a malloc'd struct (strings strdup'd, two GDateTime)
//       gobject  read, copy into a GObject with the same fields
//       hash     gobject, plus one GHashTable entry from the id to the object
//       hash2    hash, plus a second GHashTable entry from the file path to the object
// Prints the time of each repetition; the objects of a repetition are freed before the next.
// Build (in the benchmark container):
//   gcc -O2 -o rowfloor rowfloor.c $(pkg-config --cflags --libs glib-2.0 gobject-2.0 sqlite3)
#include <glib-object.h>
#include <sqlite3.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static const char *SQL =
    "SELECT id, filename, width, height, filesize, timestamp, exposure_time, orientation, "
    "original_orientation, import_id, event_id, transformations, md5, thumbnail_md5, "
    "exif_md5, time_created, flags, rating, file_format, title, backlinks, time_reimported, "
    "editable_id, metadata_dirty, developer, develop_shotwell_id, develop_camera_id, "
    "develop_embedded_id, has_gps, gps_lat, gps_lon, comment, "
    "xxh3, thumbnail_xxh3 FROM PhotoTable";

typedef struct {
    gint64 id, filesize, import_id, event_id, time_created, time_reimported, editable_id;
    gint64 dev[3];
    guint64 flags;
    int width, height, orientation, original_orientation, rating, file_format, metadata_dirty, has_gps;
    double lat, lon;
    char *filepath, *transformations, *md5, *thumbnail_md5, *exif_md5, *title, *backlinks, *developer,
        *comment, *xxh3, *thumbnail_xxh3;
    GDateTime *timestamp, *exposure_time;
} Fields;

typedef struct { GObject parent; Fields f; } FloorPhoto;
typedef struct { GObjectClass parent; } FloorPhotoClass;
G_DEFINE_TYPE(FloorPhoto, floor_photo, G_TYPE_OBJECT)

static void fields_clear(Fields *f) {
    g_free(f->filepath); g_free(f->transformations); g_free(f->md5); g_free(f->thumbnail_md5);
    g_free(f->exif_md5); g_free(f->title); g_free(f->backlinks); g_free(f->developer); g_free(f->comment);
    g_free(f->xxh3); g_free(f->thumbnail_xxh3);
    if (f->timestamp) g_date_time_unref(f->timestamp);
    if (f->exposure_time) g_date_time_unref(f->exposure_time);
}
static void floor_photo_finalize(GObject *o) {
    fields_clear(&((FloorPhoto *) o)->f);
    G_OBJECT_CLASS(floor_photo_parent_class)->finalize(o);
}
static void floor_photo_class_init(FloorPhotoClass *k) { G_OBJECT_CLASS(k)->finalize = floor_photo_finalize; }
static void floor_photo_init(FloorPhoto *p) { (void) p; }

static char *dup(sqlite3_stmt *s, int i) {
    const unsigned char *t = sqlite3_column_text(s, i);
    return t ? g_strdup((const char *) t) : NULL;
}

static void fill(Fields *f, sqlite3_stmt *s) {
    f->id = sqlite3_column_int64(s, 0);
    f->filepath = dup(s, 1);
    f->width = sqlite3_column_int(s, 2);
    f->height = sqlite3_column_int(s, 3);
    f->filesize = sqlite3_column_int64(s, 4);
    f->timestamp = g_date_time_new_from_unix_utc(sqlite3_column_int64(s, 5));
    f->exposure_time = sqlite3_column_type(s, 6) == SQLITE_NULL ? NULL
        : g_date_time_new_from_unix_utc(sqlite3_column_int64(s, 6));
    f->orientation = sqlite3_column_int(s, 7);
    f->original_orientation = sqlite3_column_int(s, 8);
    f->import_id = sqlite3_column_int64(s, 9);
    f->event_id = sqlite3_column_int64(s, 10);
    f->transformations = dup(s, 11);
    f->md5 = dup(s, 12);
    f->thumbnail_md5 = dup(s, 13);
    f->exif_md5 = dup(s, 14);
    f->time_created = sqlite3_column_int64(s, 15);
    f->flags = sqlite3_column_int64(s, 16);
    f->rating = sqlite3_column_int(s, 17);
    f->file_format = sqlite3_column_int(s, 18);
    f->title = dup(s, 19);
    f->backlinks = dup(s, 20);
    f->time_reimported = sqlite3_column_int64(s, 21);
    f->editable_id = sqlite3_column_int64(s, 22);
    f->metadata_dirty = sqlite3_column_int(s, 23);
    f->developer = dup(s, 24);
    f->dev[0] = sqlite3_column_int64(s, 25);
    f->dev[1] = sqlite3_column_int64(s, 26);
    f->dev[2] = sqlite3_column_int64(s, 27);
    f->has_gps = sqlite3_column_int(s, 28);
    f->lat = sqlite3_column_double(s, 29);
    f->lon = sqlite3_column_double(s, 30);
    f->comment = dup(s, 31);
    f->xxh3 = dup(s, 32);
    f->thumbnail_xxh3 = dup(s, 33);
}

static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }

int main(int argc, char **argv) {
    if (argc < 4) { fprintf(stderr, "rowfloor DB step|read|struct|gobject|hash|hash2 REPEAT\n"); return 2; }
    const char *mode = argv[2];
    int repeat = atoi(argv[3]);
    sqlite3 *db;
    if (sqlite3_open_v2(argv[1], &db, SQLITE_OPEN_READONLY, NULL) != SQLITE_OK) { fprintf(stderr, "open\n"); return 1; }
    g_type_ensure(floor_photo_get_type());
    for (int r = 0; r < repeat; r++) {
        GPtrArray *all = g_ptr_array_new();
        GHashTable *by_id = g_hash_table_new(g_int64_hash, g_int64_equal);
        GHashTable *by_path = g_hash_table_new(g_str_hash, g_str_equal);
        double t0 = now();
        sqlite3_stmt *s;
        if (sqlite3_prepare_v2(db, SQL, -1, &s, NULL) != SQLITE_OK) { fprintf(stderr, "%s\n", sqlite3_errmsg(db)); return 1; }
        long n = 0, sum = 0;
        while (sqlite3_step(s) == SQLITE_ROW) {
            n++;
            if (strcmp(mode, "step") == 0) {
                sum++;
            } else if (strcmp(mode, "read") == 0) {
                int cols = sqlite3_column_count(s);
                for (int i = 0; i < cols; i++) {
                    if (sqlite3_column_type(s, i) == SQLITE_TEXT) sum += sqlite3_column_bytes(s, i);
                    else sum += sqlite3_column_int64(s, i);
                }
            } else if (strcmp(mode, "struct") == 0) {
                Fields *f = g_new0(Fields, 1);
                fill(f, s);
                g_ptr_array_add(all, f);
            } else {
                FloorPhoto *p = g_object_new(floor_photo_get_type(), NULL);
                fill(&p->f, s);
                g_ptr_array_add(all, p);
                if (strncmp(mode, "hash", 4) == 0) g_hash_table_insert(by_id, &p->f.id, p);
                if (strcmp(mode, "hash2") == 0) g_hash_table_insert(by_path, p->f.filepath, p);
            }
        }
        sqlite3_finalize(s);
        double t1 = now();
        printf("rowfloor mode=%s rows=%ld s=%.3f us_per_row=%.2f (checksum %ld)\n", mode, n, t1 - t0, (t1 - t0) * 1e6 / n, sum);
        fflush(stdout);
        g_hash_table_destroy(by_id);
        g_hash_table_destroy(by_path);
        for (guint i = 0; i < all->len; i++) {
            if (strcmp(mode, "struct") == 0) { fields_clear(all->pdata[i]); g_free(all->pdata[i]); }
            else g_object_unref(all->pdata[i]);
        }
        g_ptr_array_free(all, TRUE);
    }
    sqlite3_close(db);
    return 0;
}
