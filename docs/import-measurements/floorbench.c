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
static char **files; static int nfiles; static atomic_int next_i; static int is_raw;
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
    int w,hh,r; GBytes *px = NULL;
    if(!is_raw){ px = shotwell_jpeg_decode_scaled(files[i],512,341,&w,&hh,&r); }
    else {
      libraw_data_t *lr = libraw_init(0);
      if(libraw_open_file(lr,files[i])==0 && libraw_unpack_thumb(lr)==0){
        int err=0; libraw_processed_image_t *t = libraw_dcraw_make_mem_thumb(lr,&err);
        if(t){ px = shotwell_jpeg_decode_scaled_mem(t->data,t->data_size,512,341,&w,&hh,&r); libraw_dcraw_clear_mem(t); }
      }
      libraw_close(lr);
    }
    if(px){ atomic_fetch_add(&decoded,1); g_bytes_unref(px); }
  }
  free(buf); return NULL;
}
int main(int argc,char **argv){
  // floorbench KIND THREADS EVICT LISTFILE
  is_raw = argv[1][0]=='r'; int threads = atoi(argv[2]); int evict = atoi(argv[3]);
  FILE *f = fopen(argv[4],"r"); files = malloc(sizeof(char*)*200000); char line[4096];
  while(fgets(line,sizeof line,f)){ line[strcspn(line,"\n")]=0; files[nfiles++]=strdup(line); }
  if(evict){ for(int i=0;i<nfiles;i++){ int fd=open(files[i],O_RDONLY); if(fd>=0){ posix_fadvise(fd,0,0,POSIX_FADV_DONTNEED); close(fd);} } }
  double t0=now(); pthread_t th[256];
  for(int i=0;i<threads;i++) pthread_create(&th[i],NULL,worker,NULL);
  for(int i=0;i<threads;i++) pthread_join(th[i],NULL);
  double dt=now()-t0;
  printf("%s, %2d threads, %s cache: %d files in %.2f s = %5.0f files/s, %.2f GB/s read, %ld decoded\n", is_raw?"RAW ":"JPEG", threads, evict?"cold":"warm", nfiles, dt, nfiles/dt, bytes_read/1e9/dt, (long)decoded);
  return 0; }
