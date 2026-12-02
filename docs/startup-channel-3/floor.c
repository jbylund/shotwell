// Floor of channel 3: read the rows of PhotoTable (same SELECT as PhotoTable.get_all), fill plain
// structs like PhotoRow (strings and two GDateTimes each), and make 1,000,000 GObjects of about the
// size of a LibraryPhoto, in one thread, as a lower bound for what the Vala code does.
#include <glib-object.h>
#include <sqlite3.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec / 1e9; }

typedef struct {
    gint64 id; char *filepath; int w, h; gint64 filesize; GDateTime *timestamp, *exposure;
    int orientation, orig_orientation; gint64 import_id, event_id; char *transformations, *md5, *thumbnail_md5, *exif_md5;
    gint64 time_created, flags; int rating, format; char *title, *backlinks; gint64 time_reimported, editable_id;
    int dirty; char *developer; gint64 dev[3]; int has_gps; double lat, lon; char *comment;
} Row;

typedef struct { GObject parent; Row *row; gpointer pad[40]; } Obj;   // 40 pointers of fields
typedef struct { GObjectClass parent; } ObjClass;
G_DEFINE_TYPE(Obj, obj, G_TYPE_OBJECT)
static void obj_init(Obj *o) {}
static void obj_class_init(ObjClass *c) {}

static const char *SQL = "SELECT id, filename, width, height, filesize, timestamp, exposure_time, orientation, "
    "original_orientation, import_id, event_id, transformations, md5, thumbnail_md5, exif_md5, time_created, flags, "
    "rating, file_format, title, backlinks, time_reimported, editable_id, metadata_dirty, developer, develop_shotwell_id, "
    "develop_camera_id, develop_embedded_id, has_gps, gps_lat, gps_lon, comment FROM PhotoTable";

int main(int argc, char **argv) {
    sqlite3 *db; sqlite3_open_v2(argv[1], &db, SQLITE_OPEN_READONLY, NULL);
    sqlite3_stmt *st;
    double t0, t1, t2, t3;
    // (a) step and read every column, keep nothing
    t0 = now(); sqlite3_prepare_v2(db, SQL, -1, &st, NULL); long n = 0, sink = 0;
    while (sqlite3_step(st) == SQLITE_ROW) {
        for (int c = 0; c < 32; c++) {
            if (c == 1 || c == 11 || c == 12 || c == 13 || c == 14 || c == 19 || c == 20 || c == 24 || c == 31) { const unsigned char *t = sqlite3_column_text(st, c); if (t) sink += t[0]; }
            else if (c == 29 || c == 30) sink += (long) sqlite3_column_double(st, c);
            else sink += sqlite3_column_int64(st, c);
        }
        n++;
    }
    sqlite3_finalize(st); t1 = now();
    printf("rows %ld; (a) step + read all columns, keep nothing: %.3f s (sink %ld)\n", n, t1 - t0, sink);
    // (b) fill Row structs (strdup of the text columns, two GDateTimes)
    Row **rows = g_new(Row *, n);
    t1 = now(); sqlite3_prepare_v2(db, SQL, -1, &st, NULL); long i = 0;
    while (sqlite3_step(st) == SQLITE_ROW) {
        Row *r = g_new0(Row, 1);
        r->id = sqlite3_column_int64(st, 0); r->filepath = g_strdup((char *) sqlite3_column_text(st, 1));
        r->w = sqlite3_column_int(st, 2); r->h = sqlite3_column_int(st, 3); r->filesize = sqlite3_column_int64(st, 4);
        r->timestamp = g_date_time_new_from_unix_utc(sqlite3_column_int64(st, 5));
        if (sqlite3_column_type(st, 6) != SQLITE_NULL) r->exposure = g_date_time_new_from_unix_utc(sqlite3_column_int64(st, 6));
        r->orientation = sqlite3_column_int(st, 7); r->orig_orientation = sqlite3_column_int(st, 8);
        r->import_id = sqlite3_column_int64(st, 9); r->event_id = sqlite3_column_int64(st, 10);
        r->transformations = g_strdup((char *) sqlite3_column_text(st, 11)); r->md5 = g_strdup((char *) sqlite3_column_text(st, 12));
        r->thumbnail_md5 = g_strdup((char *) sqlite3_column_text(st, 13)); r->exif_md5 = g_strdup((char *) sqlite3_column_text(st, 14));
        r->time_created = sqlite3_column_int64(st, 15); r->flags = sqlite3_column_int64(st, 16);
        r->rating = sqlite3_column_int(st, 17); r->format = sqlite3_column_int(st, 18);
        r->title = g_strdup((char *) sqlite3_column_text(st, 19)); r->backlinks = g_strdup((char *) sqlite3_column_text(st, 20));
        r->time_reimported = sqlite3_column_int64(st, 21); r->editable_id = sqlite3_column_int64(st, 22); r->dirty = sqlite3_column_int(st, 23);
        r->developer = g_strdup((char *) sqlite3_column_text(st, 24));
        r->dev[0] = sqlite3_column_int64(st, 25); r->dev[1] = sqlite3_column_int64(st, 26); r->dev[2] = sqlite3_column_int64(st, 27);
        r->has_gps = sqlite3_column_int(st, 28); r->lat = sqlite3_column_double(st, 29); r->lon = sqlite3_column_double(st, 30);
        r->comment = g_strdup((char *) sqlite3_column_text(st, 31));
        rows[i++] = r;
    }
    sqlite3_finalize(st); t2 = now();
    printf("(b) step + fill 1 struct per row (strdup of 9 text columns, 2 GDateTimes): %.3f s\n", t2 - t1);
    // (c) 1,000,000 GObjects holding the rows
    Obj **objs = g_new(Obj *, n);
    t2 = now();
    for (long k = 0; k < n; k++) { objs[k] = g_object_new(obj_get_type(), NULL); objs[k]->row = rows[k]; }
    t3 = now();
    printf("(c) %ld GObjects of %zu bytes: %.3f s\n", n, sizeof(Obj), t3 - t2);
    return 0;
}
