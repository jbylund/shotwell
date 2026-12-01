// A stand-alone model of the import pipeline of docs/import-pipeline-design.md, to find its ceiling
// before the stages are built into the application (section 9). No GUI, no GObject beyond gexiv2.
//
// Per file, in one worker thread (the read pool and the analysis pool of the design are one pool here):
//   1. read the file once into one buffer in 1 MB blocks and XXH3-128 each block as it arrives   (P1, P2)
//   2. parse the metadata from the buffer with gexiv2 (open_buf)                                 (P3)
//   3. decode the JPEG from the buffer at the smallest DCT scale that has 512 px                 (P5)
//   4. make the three thumbnails 512, 360 and 128 px, each from the one before, area averaging   (P5)
//   5. encode them with libjpeg(-turbo), quality 90, and write the three files                   (P16)
//   6. optionally write the copy of the file into the library from the buffer                    (--copy)
// One committer thread takes the results in file order (a reorder buffer) and inserts the rows of
// 500 files per transaction into a PhotoTable with the schema and the indexes of the application   (P10)
//
//   proto [--threads N] [--copy] [--no-write] [--no-db] [--no-meta] [--no-encode] LIST OUTDIR
//
// The switches leave one stage out, to see what each costs. Build: see run.sh.

#include <stdio.h>
#define XXH_INLINE_ALL
#include "xxhash.h"
#include <glib.h>
#include <gexiv2/gexiv2.h>
#include <jpeglib.h>
#include <setjmp.h>
#include <sqlite3.h>
#include <pthread.h>
#include <fcntl.h>
#include <unistd.h>
#include <stdatomic.h>
#include <stdint.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <time.h>
#include <errno.h>

#define BLOCK (1 << 20)
#define BATCH 500
#define QUALITY 90

static int opt_copy, opt_nowrite, opt_nodb, opt_nometa, opt_noencode, opt_threads = 18;

static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }
static double thread_cpu(void) { struct timespec t; clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t); return t.tv_sec + t.tv_nsec * 1e-9; }

// ---- the work list and the reorder buffer --------------------------------------------------------

typedef struct {
    int ok;
    char xxh3[33], thumb_xxh3[33];
    int width, height, orientation;
    long size;
    long mtime;
    long exposure;
} Result;

static char **files; static int nfiles;
static Result *results; static atomic_int *ready;
static atomic_int next_item;
static pthread_mutex_t rb_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t rb_cond = PTHREAD_COND_INITIALIZER;

// seconds of thread CPU time per stage, summed over the workers (doubles, added under a lock)
static pthread_mutex_t stat_lock = PTHREAD_MUTEX_INITIALIZER;
static double t_read, t_meta, t_decode, t_resize, t_encode, t_write, t_commit;
static atomic_long bytes_read, n_ok, n_fail;
static char *outdir;

// ---- libjpeg helpers -----------------------------------------------------------------------------

typedef struct { struct jpeg_error_mgr pub; jmp_buf jump; } JErr;
static void jerr_exit(j_common_ptr c) { longjmp(((JErr *) c->err)->jump, 1); }
static void jerr_msg(j_common_ptr c) { (void) c; }

// Decodes at the smallest scale whose long side is at least min_long. Returns malloc'd RGB or NULL.
static uint8_t *decode_scaled(const uint8_t *data, size_t size, int min_long, int *w, int *h, int *full_w, int *full_h) {
    struct jpeg_decompress_struct c; JErr je; uint8_t *volatile px = NULL;
    c.err = jpeg_std_error(&je.pub); je.pub.error_exit = jerr_exit; je.pub.output_message = jerr_msg;
    if (setjmp(je.jump)) { jpeg_destroy_decompress(&c); free(px); return NULL; }
    jpeg_create_decompress(&c);
    jpeg_mem_src(&c, data, size);
    jpeg_read_header(&c, TRUE);
    *full_w = c.image_width; *full_h = c.image_height;
    c.out_color_space = JCS_RGB;
    int long_side = c.image_width > c.image_height ? c.image_width : c.image_height;
    int denom = 1;
    for (int d = 8; d >= 2; d /= 2) if ((long_side + d - 1) / d >= min_long) { denom = d; break; }
    c.scale_num = 1; c.scale_denom = denom;
    jpeg_start_decompress(&c);
    if (c.output_components != 3) longjmp(je.jump, 1);
    size_t stride = (size_t) c.output_width * 3;
    px = malloc(stride * c.output_height);
    if (!px) longjmp(je.jump, 1);
    while (c.output_scanline < c.output_height) {
        JSAMPROW rows[16]; JDIMENSION todo = c.output_height - c.output_scanline; if (todo > 16) todo = 16;
        for (JDIMENSION i = 0; i < todo; i++) rows[i] = px + (size_t) (c.output_scanline + i) * stride;
        jpeg_read_scanlines(&c, rows, todo);
    }
    *w = c.output_width; *h = c.output_height;
    jpeg_finish_decompress(&c); jpeg_destroy_decompress(&c);
    return px;
}

// Encodes RGB to a JPEG in memory (malloc'd by libjpeg, free() it).
static uint8_t *encode_jpeg(const uint8_t *px, int w, int h, unsigned long *out_size) {
    struct jpeg_compress_struct c; struct jpeg_error_mgr er; uint8_t *out = NULL; *out_size = 0;
    c.err = jpeg_std_error(&er);
    jpeg_create_compress(&c);
    jpeg_mem_dest(&c, &out, out_size);
    c.image_width = w; c.image_height = h; c.input_components = 3; c.in_color_space = JCS_RGB;
    jpeg_set_defaults(&c); jpeg_set_quality(&c, QUALITY, TRUE);
    jpeg_start_compress(&c, TRUE);
    while (c.next_scanline < c.image_height) {
        JSAMPROW row = (JSAMPROW) (px + (size_t) c.next_scanline * w * 3);
        jpeg_write_scanlines(&c, &row, 1);
    }
    jpeg_finish_compress(&c); jpeg_destroy_compress(&c);
    return out;
}

// ---- area averaging resize (a box filter with fractional coverage: what a "hyper" downscale is) ----

static uint8_t *resize_area(const uint8_t *src, int sw, int sh, int dw, int dh) {
    float *tmp = malloc(sizeof(float) * (size_t) dw * sh * 3);
    uint8_t *dst = malloc((size_t) dw * dh * 3);
    double xs = (double) sw / dw, ys = (double) sh / dh;
    // horizontal pass: sh rows of sw pixels to dw pixels
    for (int x = 0; x < dw; x++) {
        double a = x * xs, b = a + xs; int i0 = (int) a, i1 = (int) b; if (i1 >= sw) i1 = sw - 1;
        for (int y = 0; y < sh; y++) {
            const uint8_t *row = src + (size_t) y * sw * 3; float acc[3] = {0, 0, 0}; double wsum = 0;
            for (int i = i0; i <= i1; i++) {
                double lo = i > a ? i : a, hi = i + 1 < b ? i + 1 : b, wgt = hi - lo; if (wgt <= 0) continue;
                acc[0] += wgt * row[i * 3]; acc[1] += wgt * row[i * 3 + 1]; acc[2] += wgt * row[i * 3 + 2]; wsum += wgt;
            }
            float *o = tmp + ((size_t) y * dw + x) * 3; o[0] = acc[0] / wsum; o[1] = acc[1] / wsum; o[2] = acc[2] / wsum;
        }
    }
    // vertical pass
    for (int y = 0; y < dh; y++) {
        double a = y * ys, b = a + ys; int j0 = (int) a, j1 = (int) b; if (j1 >= sh) j1 = sh - 1;
        for (int x = 0; x < dw; x++) {
            float acc[3] = {0, 0, 0}; double wsum = 0;
            for (int j = j0; j <= j1; j++) {
                double lo = j > a ? j : a, hi = j + 1 < b ? j + 1 : b, wgt = hi - lo; if (wgt <= 0) continue;
                const float *p = tmp + ((size_t) j * dw + x) * 3;
                acc[0] += wgt * p[0]; acc[1] += wgt * p[1]; acc[2] += wgt * p[2]; wsum += wgt;
            }
            uint8_t *o = dst + ((size_t) y * dw + x) * 3;
            o[0] = (uint8_t) (acc[0] / wsum + 0.5); o[1] = (uint8_t) (acc[1] / wsum + 0.5); o[2] = (uint8_t) (acc[2] / wsum + 0.5);
        }
    }
    free(tmp);
    return dst;
}

static void to_hex(XXH128_hash_t h, char *out) { snprintf(out, 33, "%016llx%016llx", (unsigned long long) h.high64, (unsigned long long) h.low64); }

static atomic_long write_fail, bytes_written;
static void write_file(const char *path, const void *data, size_t len) {
    int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) { atomic_fetch_add(&write_fail, 1); return; }
    const char *p = data; size_t left = len;
    while (left > 0) { ssize_t n = write(fd, p, left); if (n <= 0) { atomic_fetch_add(&write_fail, 1); break; } p += n; left -= n; }
    atomic_fetch_add(&bytes_written, len - left);
    close(fd);
}

static void process(int seq, const char *path, uint8_t **bufp, size_t *capp) {
    Result *r = &results[seq]; memset(r, 0, sizeof *r);
    double c0, c1;
    int fd = open(path, O_RDONLY); if (fd < 0) return;
    struct stat st; if (fstat(fd, &st) != 0) { close(fd); return; }
    size_t size = st.st_size;
    if (size > *capp) { free(*bufp); *capp = size + BLOCK; *bufp = malloc(*capp); }
    uint8_t *buf = *bufp;
    posix_fadvise(fd, 0, 0, POSIX_FADV_SEQUENTIAL);

    // 1. read once, hash as the blocks arrive
    c0 = thread_cpu();
    XXH3_state_t *hs = XXH3_createState(); XXH3_128bits_reset(hs);
    size_t off = 0;
    while (off < size) {
        size_t want = size - off < BLOCK ? size - off : BLOCK;
        ssize_t n = read(fd, buf + off, want); if (n <= 0) break;
        XXH3_128bits_update(hs, buf + off, n); off += n;
    }
    close(fd);
    to_hex(XXH3_128bits_digest(hs), r->xxh3); XXH3_freeState(hs);
    c1 = thread_cpu(); double d_read = c1 - c0;
    if (off != size) return;
    atomic_fetch_add(&bytes_read, size);
    r->size = size; r->mtime = st.st_mtime; r->exposure = st.st_mtime; r->orientation = 1;

    // 2. metadata from the buffer
    c0 = thread_cpu();
    if (!opt_nometa) {
        GExiv2Metadata *m = gexiv2_metadata_new();
        if (gexiv2_metadata_open_buf(m, buf, size, NULL)) {
            gchar *dt = gexiv2_metadata_get_tag_string(m, "Exif.Photo.DateTimeOriginal", NULL);
            g_free(dt);
            r->orientation = (int) gexiv2_metadata_get_tag_long(m, "Exif.Image.Orientation", NULL);
            if (r->orientation < 1) r->orientation = 1;
        }
        g_object_unref(m);
    }
    c1 = thread_cpu(); double d_meta = c1 - c0;

    // 3. one scaled decode
    c0 = thread_cpu();
    int dw, dh, full_w = 0, full_h = 0; uint8_t *px = decode_scaled(buf, size, 512, &dw, &dh, &full_w, &full_h);
    c1 = thread_cpu(); double d_decode = c1 - c0;
    if (!px) return;

    // 4. the thumbnails, each from the one before
    c0 = thread_cpu();
    int long_side = dw > dh ? dw : dh;
    int sizes[3] = {512, 360, 128}; uint8_t *thumb[3]; int tw[3], th[3];
    const uint8_t *from = px; int fw = dw, fh = dh; r->width = full_w; r->height = full_h;
    for (int k = 0; k < 3; k++) {
        int target = sizes[k];
        if (k == 0 && long_side <= target) { target = long_side; }
        int nw = fw >= fh ? target : (int) ((double) fw * target / fh + 0.5), nh = fw >= fh ? (int) ((double) fh * target / fw + 0.5) : target;
        if (nw < 1) nw = 1; if (nh < 1) nh = 1;
        if (nw >= fw && nh >= fh) { thumb[k] = malloc((size_t) fw * fh * 3); memcpy(thumb[k], from, (size_t) fw * fh * 3); nw = fw; nh = fh; }
        else thumb[k] = resize_area(from, fw, fh, nw, nh);
        tw[k] = nw; th[k] = nh; from = thumb[k]; fw = nw; fh = nh;
    }
    XXH128_hash_t th128 = XXH3_128bits(thumb[2], (size_t) tw[2] * th[2] * 3); to_hex(th128, r->thumb_xxh3);
    c1 = thread_cpu(); double d_resize = c1 - c0;

    // 5. encode and write
    c0 = thread_cpu(); double d_encode = 0, d_write = 0;
    for (int k = 0; k < 3; k++) {
        unsigned long osz = 0; uint8_t *jp = NULL;
        double e0 = thread_cpu();
        if (!opt_noencode) jp = encode_jpeg(thumb[k], tw[k], th[k], &osz);
        d_encode += thread_cpu() - e0;
        if (jp && !opt_nowrite) {
            double w0 = thread_cpu(); char p[4096];
            snprintf(p, sizeof p, "%s/thumbs%d/%02x/%08d.jpg", outdir, sizes[k], seq & 0xff, seq);
            write_file(p, jp, osz); d_write += thread_cpu() - w0;
        }
        free(jp); free(thumb[k]);
    }
    free(px);
    // 6. the copy into the library
    if (opt_copy && !opt_nowrite) {
        double w0 = thread_cpu(); char p[4096];
        snprintf(p, sizeof p, "%s/library/%02x/IMG_%08d.JPG", outdir, seq & 0xff, seq);
        write_file(p, buf, size); d_write += thread_cpu() - w0;
    }
    (void) c0;
    r->ok = 1;
    pthread_mutex_lock(&stat_lock);
    t_read += d_read; t_meta += d_meta; t_decode += d_decode; t_resize += d_resize; t_encode += d_encode; t_write += d_write;
    pthread_mutex_unlock(&stat_lock);
}

static void *worker(void *arg) {
    (void) arg; uint8_t *buf = NULL; size_t cap = 0;
    for (;;) {
        int i = atomic_fetch_add(&next_item, 1); if (i >= nfiles) break;
        process(i, files[i], &buf, &cap);
        if (results[i].ok) atomic_fetch_add(&n_ok, 1); else atomic_fetch_add(&n_fail, 1);
        pthread_mutex_lock(&rb_lock); atomic_store(&ready[i], 1); pthread_cond_broadcast(&rb_cond); pthread_mutex_unlock(&rb_lock);
    }
    free(buf); return NULL;
}

// ---- the committer: results in file order, BATCH rows per transaction ---------------------------

static const char *schema =
    "CREATE TABLE PhotoTable (id INTEGER PRIMARY KEY, filename TEXT UNIQUE NOT NULL, width INTEGER, height INTEGER, "
    "filesize INTEGER, timestamp INTEGER, exposure_time INTEGER, orientation INTEGER, original_orientation INTEGER, "
    "import_id INTEGER, event_id INTEGER, transformations TEXT, md5 TEXT, thumbnail_md5 TEXT, exif_md5 TEXT, xxh3 TEXT, "
    "thumbnail_xxh3 TEXT, time_created INTEGER, flags INTEGER DEFAULT 0, rating INTEGER DEFAULT 0, file_format INTEGER DEFAULT 0, "
    "title TEXT, backlinks TEXT, time_reimported INTEGER, editable_id INTEGER DEFAULT -1, metadata_dirty INTEGER DEFAULT 0, "
    "developer TEXT, develop_shotwell_id INTEGER DEFAULT -1, develop_camera_id INTEGER DEFAULT -1, develop_embedded_id INTEGER DEFAULT -1, "
    "has_gps INTEGER DEFAULT -1, gps_lat REAL, gps_lon REAL, comment TEXT);"
    "CREATE INDEX PhotoEventIDIndex ON PhotoTable (event_id);"
    "CREATE INDEX PhotoTableMD5FormatV2 ON PhotoTable(md5, file_format);"
    "CREATE INDEX PhotoTableThumbnailMD5Format ON PhotoTable(thumbnail_md5, file_format);"
    "CREATE INDEX PhotoTableThumbnailMD5MD5 ON PhotoTable(thumbnail_md5, md5);"
    "CREATE INDEX PhotoTableXxh3Format ON PhotoTable(xxh3, file_format);"
    "CREATE INDEX PhotoTableThumbnailXxh3Format ON PhotoTable(thumbnail_xxh3, file_format);"
    "CREATE INDEX PhotoTableLegacyFilesize ON PhotoTable(filesize) WHERE xxh3 IS NULL;";

static void *committer(void *arg) {
    (void) arg; sqlite3 *db = NULL; sqlite3_stmt *ins = NULL; double cpu0 = thread_cpu();
    if (!opt_nodb) {
        char p[4096]; snprintf(p, sizeof p, "%s/photo.db", outdir);
        sqlite3_open(p, &db); sqlite3_exec(db, "PRAGMA synchronous=OFF", 0, 0, 0);
        char *err = NULL; if (sqlite3_exec(db, schema, 0, 0, &err) != SQLITE_OK) { fprintf(stderr, "schema: %s\n", err); exit(1); }
        sqlite3_prepare_v2(db, "INSERT INTO PhotoTable (filename,width,height,filesize,timestamp,exposure_time,orientation,original_orientation,"
            "import_id,event_id,xxh3,thumbnail_xxh3,time_created,file_format,flags,rating) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", -1, &ins, 0);
    }
    int next = 0;
    while (next < nfiles) {
        pthread_mutex_lock(&rb_lock);
        while (!atomic_load(&ready[next])) pthread_cond_wait(&rb_cond, &rb_lock);
        pthread_mutex_unlock(&rb_lock);
        int end = next; while (end < nfiles && end - next < BATCH && atomic_load(&ready[end])) end++;
        if (db) sqlite3_exec(db, "BEGIN", 0, 0, 0);
        for (int i = next; i < end; i++) {
            Result *r = &results[i]; if (!r->ok || !db) continue;
            sqlite3_bind_text(ins, 1, files[i], -1, SQLITE_STATIC); sqlite3_bind_int(ins, 2, r->width); sqlite3_bind_int(ins, 3, r->height);
            sqlite3_bind_int64(ins, 4, r->size); sqlite3_bind_int64(ins, 5, r->mtime); sqlite3_bind_int64(ins, 6, r->exposure);
            sqlite3_bind_int(ins, 7, r->orientation); sqlite3_bind_int(ins, 8, r->orientation); sqlite3_bind_int(ins, 9, 1); sqlite3_bind_int(ins, 10, 1);
            sqlite3_bind_text(ins, 11, r->xxh3, -1, SQLITE_STATIC); sqlite3_bind_text(ins, 12, r->thumb_xxh3, -1, SQLITE_STATIC);
            sqlite3_bind_int64(ins, 13, time(NULL)); sqlite3_bind_int(ins, 14, 0); sqlite3_bind_int(ins, 15, 0); sqlite3_bind_int(ins, 16, 0);
            sqlite3_step(ins); sqlite3_reset(ins);
        }
        if (db) sqlite3_exec(db, "COMMIT", 0, 0, 0);
        next = end;
    }
    if (db) { sqlite3_finalize(ins); sqlite3_close(db); }
    pthread_mutex_lock(&stat_lock); t_commit = thread_cpu() - cpu0; pthread_mutex_unlock(&stat_lock);
    return NULL;
}

int main(int argc, char **argv) {
    int ai = 1;
    for (; ai < argc && argv[ai][0] == '-'; ai++) {
        if (!strcmp(argv[ai], "--threads")) opt_threads = atoi(argv[++ai]);
        else if (!strcmp(argv[ai], "--copy")) opt_copy = 1;
        else if (!strcmp(argv[ai], "--no-write")) opt_nowrite = 1;
        else if (!strcmp(argv[ai], "--no-db")) opt_nodb = 1;
        else if (!strcmp(argv[ai], "--no-meta")) opt_nometa = 1;
        else if (!strcmp(argv[ai], "--no-encode")) opt_noencode = 1;
        else { fprintf(stderr, "unknown option %s\n", argv[ai]); return 2; }
    }
    if (argc - ai != 2) { fprintf(stderr, "usage: proto [options] LIST OUTDIR\n"); return 2; }
    outdir = argv[ai + 1];
    FILE *f = fopen(argv[ai], "r"); if (!f) { perror("list"); return 1; }
    files = malloc(sizeof(char *) * 200000); char line[4096];
    while (fgets(line, sizeof line, f)) { line[strcspn(line, "\n")] = 0; files[nfiles++] = strdup(line); }
    fclose(f);
    results = calloc(nfiles, sizeof(Result)); ready = calloc(nfiles, sizeof(atomic_int));
    // the output directories
    char p[4096];
    snprintf(p, sizeof p, "mkdir -p %s", outdir); if (system(p)) return 1;
    int sz[3] = {512, 360, 128};
    for (int k = 0; k < 3; k++) { snprintf(p, sizeof p, "%s/thumbs%d", outdir, sz[k]); mkdir(p, 0755); }
    snprintf(p, sizeof p, "%s/library", outdir); mkdir(p, 0755);
    for (int h = 0; h < 256; h++) {
        for (int k = 0; k < 3; k++) {
            snprintf(p, sizeof p, "%s/thumbs%d/%02x", outdir, sz[k], h);
            if (mkdir(p, 0755) != 0 && errno != EEXIST) { perror(p); return 1; }
        }
        snprintf(p, sizeof p, "%s/library/%02x", outdir, h);
        if (mkdir(p, 0755) != 0 && errno != EEXIST) { perror(p); return 1; }
    }
    gexiv2_initialize();
    double t0 = now(); pthread_t cm; pthread_create(&cm, NULL, committer, NULL);
    pthread_t th[256]; for (int i = 0; i < opt_threads; i++) pthread_create(&th[i], NULL, worker, NULL);
    for (int i = 0; i < opt_threads; i++) pthread_join(th[i], NULL);
    double t_workers = now() - t0;
    pthread_join(cm, NULL);
    double dt = now() - t0;
    int n = (int) n_ok;
    printf("%d files (%d failed), %d threads%s%s%s%s%s%s: %.2f s = %.0f files/s, %.2f GB/s read (workers done at %.2f s)\n",
        nfiles, (int) n_fail, opt_threads, opt_copy ? ", copy" : "", opt_nowrite ? ", no-write" : "", opt_nodb ? ", no-db" : "",
        opt_nometa ? ", no-meta" : "", opt_noencode ? ", no-encode" : "", "", dt, nfiles / dt, bytes_read / 1e9 / dt, t_workers);
    printf("  written: %.2f GB, %ld write failures\n", bytes_written / 1e9, (long) write_fail);
    if (n) printf("  CPU ms per file: read+hash %.2f, metadata %.2f, decode %.2f, resize %.2f, encode %.2f, write %.2f; committer %.2f ms per file\n",
        t_read / n * 1e3, t_meta / n * 1e3, t_decode / n * 1e3, t_resize / n * 1e3, t_encode / n * 1e3, t_write / n * 1e3, t_commit / n * 1e3);
    return 0;
}
