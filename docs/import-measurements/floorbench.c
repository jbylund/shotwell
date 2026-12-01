// The floor: per file, read it once (1 MB blocks), XXH3 it, and decode a JPEG (or the embedded preview
// of a RAW file) at the smallest scale that covers a 512 x 341 thumbnail. Nothing else.
#define XXH_INLINE_ALL
#include "xxhash.h"
#include "jpeg-scaled-shim.h"
#include <libraw/libraw.h>
#include <pthread.h>
#include <fcntl.h>
#include <unistd.h>
#include <stdatomic.h>
#include <time.h>
#include <string.h>
#include <strings.h>
#include <stdio.h>
static char **files; static int nfiles; static atomic_int next_i; static int is_raw, full_raw, jpg_steps; static const char *outdir;
static atomic_long bytes_read, decoded;
static double now(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec+t.tv_nsec*1e-9;}
static void *worker(void *arg){
  (void)arg; unsigned char *buf = malloc(1<<20);
  for(;;){
    int i = atomic_fetch_add(&next_i,1); if(i>=nfiles) break;
    int fd = open(files[i], O_RDONLY); if(fd<0) continue;
    posix_fadvise(fd,0,0,POSIX_FADV_SEQUENTIAL);
    XXH3_state_t *st = XXH3_createState(); XXH3_128bits_reset(st);
    ssize_t n; long total=0;
    while((n=read(fd,buf,1<<20))>0){ XXH3_128bits_update(st,buf,n); total+=n; }
    XXH128_hash_t h = XXH3_128bits_digest(st); (void)h; XXH3_freeState(st); close(fd);
    atomic_fetch_add(&bytes_read,total);
    if(full_raw){ // the copy into the library: written once from the bytes read again (a second pass over the page cache is the cost of not keeping them)
      char dst[4096]; snprintf(dst,sizeof dst,"%s/%d.raw",outdir,i);
      int in = open(files[i],O_RDONLY), out = open(dst,O_WRONLY|O_CREAT|O_TRUNC,0644);
      if(in>=0&&out>=0){ ssize_t m; while((m=read(in,buf,1<<20))>0){ if(write(out,buf,m)!=m) break; } }
      if(in>=0) close(in); if(out>=0) close(out);
    }
    int w,hh,r; GBytes *px = NULL;
    if(!is_raw){ px = shotwell_jpeg_decode_scaled(files[i],512,341,&w,&hh,&r); }
    else {
      libraw_data_t *lr = libraw_init(0);
      if(full_raw && libraw_open_file(lr,files[i])==0 && libraw_unpack_thumb(lr)==0 && lr->thumbnail.twidth < 1024 && lr->thumbnail.theight < 1024){
        // the largest embedded preview is smaller than 1024 px (Photo.MIN_EMBEDDED_SIZE): the Shotwell developer makes the development, at
        // import time: demosaic and a quality 90 JPEG, with the settings of GRaw.Processor.configure_for_rgb_display(false)
        libraw_close(lr); lr = libraw_init(0);
        lr->params.output_bps = 8; lr->params.user_qual = 2; lr->params.use_camera_wb = 1; lr->params.use_auto_wb = 1;
        lr->params.no_auto_bright = 1; lr->params.output_color = 1; lr->params.bright = 1.0f; lr->params.gamm[0] = 1/2.4; lr->params.gamm[1] = 12.92;
        if(libraw_open_file(lr,files[i])==0 && libraw_unpack(lr)==0 && libraw_dcraw_process(lr)==0){
          int err=0; libraw_processed_image_t *m = libraw_dcraw_make_mem_image(lr,&err);
          if(m){ GBytes *j = shotwell_jpeg_encode(m->data,m->width,m->height,m->width*3,90); if(j) g_bytes_unref(j); libraw_dcraw_clear_mem(m); }
        }
      }
      libraw_close(lr); lr = libraw_init(0);
      if(libraw_open_file(lr,files[i])==0 && libraw_unpack_thumb(lr)==0){
        int err=0; libraw_processed_image_t *t = libraw_dcraw_make_mem_thumb(lr,&err);
        if(t){ px = shotwell_jpeg_decode_scaled_mem(t->data,t->data_size,512,341,&w,&hh,&r); libraw_dcraw_clear_mem(t); }
      }
      libraw_close(lr);
    }
    if(px && jpg_steps){
      // what the import does for a JPEG after the decode: the three thumbnails (each an area average of the one before,
      // encoded as it is made), written as files, and the copy of the source into the library
      int sizes[3] = {512,360,128}; const guchar *cur = g_bytes_get_data(px,NULL); GBytes *hold = NULL; int cw=w, ch=hh, crs=r;
      for(int t=0;t<3;t++){
        int dw = cw >= ch ? sizes[t] : sizes[t]*cw/ch, dh = cw >= ch ? sizes[t]*ch/cw : sizes[t];
        if(dw > cw || dh > ch){ dw = cw; dh = ch; }
        if(dw != cw || dh != ch){ GBytes *sc = shotwell_scale_area(cur,cw,ch,crs,dw,dh); if(!sc) break; if(hold) g_bytes_unref(hold); hold = sc; cur = g_bytes_get_data(sc,NULL); cw=dw; ch=dh; crs=dw*3; }
        if(jpg_steps & 1){
          GBytes *e = shotwell_jpeg_encode(cur,cw,ch,crs,90);
          if(e){
            if(jpg_steps & 2){ char dst[4096]; snprintf(dst,sizeof dst,"%s/%d.t%d.jpg",outdir,i,t); int out=open(dst,O_WRONLY|O_CREAT|O_TRUNC,0644); if(out>=0){ gsize len; const void *d=g_bytes_get_data(e,&len); if(write(out,d,len)!=(ssize_t)len){} close(out); } }
            g_bytes_unref(e);
          }
        }
      }
      if(hold) g_bytes_unref(hold);
      if(jpg_steps & 4){ char dst[4096]; snprintf(dst,sizeof dst,"%s/%d.jpg",outdir,i); int in=open(files[i],O_RDONLY), out=open(dst,O_WRONLY|O_CREAT|O_TRUNC,0644);
        if(in>=0&&out>=0){ ssize_t m; while((m=read(in,buf,1<<20))>0){ if(write(out,buf,m)!=m) break; } } if(in>=0) close(in); if(out>=0) close(out); }
    }
    if(px){ atomic_fetch_add(&decoded,1); g_bytes_unref(px); }
  }
  free(buf); return NULL;
}
int main(int argc,char **argv){
  // floorbench KIND THREADS EVICT LISTFILE
  is_raw = argv[1][0]=='r'; full_raw = argv[1][0]=='f'; if(full_raw){ is_raw = 1; outdir = getenv("FLOOR_COPY_DIR"); } if(getenv("FLOOR_STEPS")){ jpg_steps = atoi(getenv("FLOOR_STEPS")); outdir = getenv("FLOOR_COPY_DIR"); } int threads = atoi(argv[2]); int evict = atoi(argv[3]);
  FILE *f = fopen(argv[4],"r"); files = malloc(sizeof(char*)*200000); char line[4096];
  while(fgets(line,sizeof line,f)){ line[strcspn(line,"\n")]=0; files[nfiles++]=strdup(line); }
  if(evict){ for(int i=0;i<nfiles;i++){ int fd=open(files[i],O_RDONLY); if(fd>=0){ posix_fadvise(fd,0,0,POSIX_FADV_DONTNEED); close(fd);} } }
  double t0=now(); pthread_t th[256];
  for(int i=0;i<threads;i++) pthread_create(&th[i],NULL,worker,NULL);
  for(int i=0;i<threads;i++) pthread_join(th[i],NULL);
  double dt=now()-t0;
  printf("%s, %2d threads, %s cache: %d files in %.2f s = %5.0f files/s, %.2f GB/s read, %ld decoded\n", full_raw?"RAW+copy+DNG development":(is_raw?"RAW ":"JPEG"), threads, evict?"cold":"warm", nfiles, dt, nfiles/dt, bytes_read/1e9/dt, (long)decoded);
  return 0; }
